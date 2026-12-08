import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_wake_on_lan/services/wake_packets.dart';
import 'package:wake_on_lan/wake_on_lan.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.fluttercommunity.plus/network_info');

  Future<void> checkPackets(
    WidgetTester tester, {
    required String? localAddress,
    required String? mask,
    required BroadcastResult expected,
    required List<String> destinations,
    String target = '127.0.0.1',
  }) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'wifiIPAddress') return localAddress;
      if (call.method == 'wifiSubmask') return mask;
      return null;
    });

    await tester.runAsync(() async {
      final sent = <String>[];
      final result = await sendWakePackets(
        address: IPv4Address(target),
        macAddress: MACAddress('00:11:22:33:44:55'),
        port: 9,
        sender: (address, mac, port) async {
          expect(mac.address, '00:11:22:33:44:55');
          expect(port, 9);
          sent.add(address.address);
        },
      );
      expect(result, expected);
      expect(sent, destinations);
    });
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('sends direct and subnet broadcast magic packets',
      (tester) async {
    await checkPackets(
      tester,
      localAddress: '127.0.0.2',
      mask: '255.255.255.0',
      expected: BroadcastResult.sent,
      destinations: ['127.0.0.1', '127.0.0.255'],
    );
  });

  testWidgets('does not broadcast remote targets', (tester) async {
    await checkPackets(
      tester,
      localAddress: '192.168.1.5',
      mask: '255.255.255.0',
      expected: BroadcastResult.offSubnet,
      destinations: ['127.0.0.1'],
    );
  });

  testWidgets('uses the real broadcast for a /23 target in the other /24',
      (tester) async {
    await checkPackets(
      tester,
      localAddress: '127.0.0.2',
      mask: '255.255.254.0',
      target: '127.0.1.10',
      expected: BroadcastResult.sent,
      destinations: ['127.0.1.10', '127.0.1.255'],
    );
  });

  testWidgets('reports missing network information after direct sends',
      (tester) async {
    await checkPackets(
      tester,
      localAddress: null,
      mask: null,
      expected: BroadcastResult.unavailable,
      destinations: ['127.0.0.1'],
    );
  });

  testWidgets('surfaces a direct-send failure', (tester) async {
    await tester.runAsync(() async {
      await expectLater(
        sendWakePackets(
          address: IPv4Address('127.0.0.1'),
          macAddress: MACAddress('00:11:22:33:44:55'),
          port: 9,
          sender: (_, __, ___) async => throw const SocketException('failed'),
        ),
        throwsA(isA<SocketException>()),
      );
    });
  });

  testWidgets('sends valid magic packet bytes over UDP', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
    await tester.runAsync(() async {
      final socket =
          await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final received = <Uint8List>[];
      final subscription = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? packet;
        while ((packet = socket.receive()) != null) {
          received.add(packet!.data);
        }
      });
      try {
        expect(
          await sendWakePackets(
            address: IPv4Address('127.0.0.1'),
            macAddress: MACAddress('00:11:22:33:44:55'),
            port: socket.port,
          ),
          BroadcastResult.unavailable,
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(received, hasLength(3));
        for (final packet in received) {
          expect(packet, hasLength(102));
          expect(packet.take(6), everyElement(255));
          for (var index = 6; index < packet.length; index += 6) {
            expect(packet.sublist(index, index + 6),
                [0x00, 0x11, 0x22, 0x33, 0x44, 0x55]);
          }
        }
      } finally {
        await subscription.cancel();
        socket.close();
      }
    });
  });

  test('magic packet appends the SecureOn password', () {
    final packet = magicPacket(MACAddress('00:11:22:33:44:55'),
        secureOn: MACAddress('aa:bb:cc:dd:ee:ff'));
    expect(packet.length, 6 + 16 * 6 + 6);
    expect(packet.sublist(0, 6), List.filled(6, 0xff));
    expect(packet.sublist(6, 12), [0x00, 0x11, 0x22, 0x33, 0x44, 0x55]);
    expect(packet.sublist(packet.length - 6),
        [0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff]);
    expect(magicPacket(MACAddress('00:11:22:33:44:55')).length, 102);
  });
}
