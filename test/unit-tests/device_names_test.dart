import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/services/device_names.dart';
import 'package:test/test.dart';

List<int> netbiosReply(int id, List<List<int>> names) {
  final data = <int>[
    id >> 8,
    id & 255,
    0x80,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    0,
    0,
    0x21,
    0,
    1,
    0,
    0,
    0,
    0,
  ];
  final length = 1 + names.length * 18;
  data.addAll([length >> 8, length & 255, names.length]);
  for (final name in names) {
    data.addAll(name);
  }
  return data;
}

List<int> netbiosName(String name, int suffix, {bool group = false}) => [
      ...ascii.encode(name.padRight(15)),
      suffix,
      group ? 0x80 : 0,
      0,
    ];

void main() {
  final methods =
      <String, Stream<NetworkDevice> Function(Stream<int>, int, Duration)>{
    'NetBIOS': (targets, port, wait) => findDevicesByNetbios(
        '127.0.0.1', '127.0.0',
        port: port, hostSuffixStream: targets, wait: wait),
    'PTR': (targets, port, wait) => findDevicesByUnicastPtr(
        '127.0.0.1', '127.0.0',
        port: port, label: 'PTR', hostSuffixStream: targets, wait: wait),
  };
  for (final entry in methods.entries) {
    group('${entry.key} dynamic targets', () {
      test('sends and receives before targets close, then waits for replies',
          () async {
        final responder =
            await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
        final targets = StreamController<int>.broadcast();
        final queried = Completer<Datagram>();
        final firstReply = Completer<void>();
        final secondReply = Completer<void>();
        final done = Completer<void>();
        List<int> reply(Datagram packet) {
          if (entry.key == 'NetBIOS') {
            final id = (packet.data[0] << 8) | packet.data[1];
            return netbiosReply(id, [netbiosName('DESKTOP', 0)]);
          }
          return [
            0,
            1,
            0x80,
            0,
            0,
            0,
            0,
            1,
            0,
            0,
            0,
            0,
            0,
            0,
            12,
            0,
            1,
            0,
            0,
            0,
            0,
            0,
            9,
            7,
            ...ascii.encode('DESKTOP'),
            0,
          ];
        }

        responder.listen((event) {
          if (event != RawSocketEvent.read) return;
          final packet = responder.receive();
          if (packet == null) return;
          if (!queried.isCompleted) queried.complete(packet);
          responder.send(reply(packet), packet.address, packet.port);
        });
        final subscription = entry
            .value(targets.stream, responder.port,
                const Duration(milliseconds: 250))
            .listen((device) {
          expect(device.hostName, 'DESKTOP');
          expect(device.ipAddress, '127.0.0.1');
          if (!firstReply.isCompleted) {
            firstReply.complete();
          } else if (!secondReply.isCompleted) {
            secondReply.complete();
          }
        }, onDone: () => done.complete());
        try {
          targets.add(1);
          final packet =
              await queried.future.timeout(const Duration(seconds: 2));
          await firstReply.future.timeout(const Duration(seconds: 2));
          expect(done.isCompleted, isFalse);
          await targets.close();
          responder.send(reply(packet), packet.address, packet.port);
          await secondReply.future.timeout(const Duration(seconds: 2));
          expect(done.isCompleted, isFalse);
          await done.future.timeout(const Duration(seconds: 2));
        } finally {
          await subscription.cancel();
          if (!targets.isClosed) await targets.close();
          responder.close();
        }
      });

      test('cancellation stops target subscription and socket', () async {
        final responder =
            await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
        final listened = Completer<void>();
        final cancelled = Completer<void>();
        final targets = StreamController<int>(
            onListen: () => listened.complete(),
            onCancel: () => cancelled.complete());
        var queries = 0;
        responder.listen((event) {
          if (event == RawSocketEvent.read && responder.receive() != null) {
            queries++;
          }
        });
        final subscription = entry
            .value(targets.stream, responder.port, const Duration(seconds: 2))
            .listen((_) {});
        try {
          await listened.future.timeout(const Duration(seconds: 2));
          await subscription.cancel();
          await cancelled.future.timeout(const Duration(seconds: 2));
          targets.add(1);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(queries, 0);
        } finally {
          await targets.close();
          responder.close();
        }
      });

      test('cancellation during binding cancels target subscription', () async {
        var cancelled = false;
        final targets =
            StreamController<int>.broadcast(onCancel: () => cancelled = true);
        final subscription = entry
            .value(targets.stream, 12345, const Duration(milliseconds: 50))
            .listen((_) {});
        await subscription.cancel();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(cancelled, isTrue);
        await targets.close();
      });

      test('empty target stream closes without waiting', () async {
        await entry
            .value(const Stream<int>.empty(), 12345, const Duration(seconds: 5))
            .toList()
            .timeout(const Duration(seconds: 2));
      });

      test('does not wait again after the last query has timed out', () async {
        final responder =
            await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
        final queried = Completer<void>();
        responder.listen((event) {
          if (event == RawSocketEvent.read && responder.receive() != null) {
            queried.complete();
          }
        });
        final targets = StreamController<int>();
        final done = entry
            .value(targets.stream, responder.port,
                const Duration(milliseconds: 500))
            .drain<void>();
        try {
          targets.add(1);
          await queried.future.timeout(const Duration(seconds: 2));
          await Future<void>.delayed(const Duration(milliseconds: 600));
          await targets.close();
          await done.timeout(const Duration(milliseconds: 300));
        } finally {
          if (!targets.isClosed) await targets.close();
          responder.close();
        }
      });

      test('cancellation during reply wait suppresses later events', () async {
        final responder =
            await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
        final queried = Completer<void>();
        responder.listen((event) {
          if (event == RawSocketEvent.read && responder.receive() != null) {
            queried.complete();
          }
        });
        final targets = StreamController<int>();
        var done = false;
        final subscription = entry
            .value(targets.stream, responder.port,
                const Duration(milliseconds: 100))
            .listen((_) => fail('Unexpected response'), onDone: () {
          done = true;
        });
        try {
          targets.add(1);
          await queried.future.timeout(const Duration(seconds: 2));
          await targets.close();
          await subscription.cancel();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          expect(done, isFalse);
        } finally {
          responder.close();
        }
      });

      test('target errors terminate discovery', () async {
        final targets = StreamController<int>();
        final listened = Completer<void>();
        final error = StateError('target failure');
        final events = <Object>[];
        final done = Completer<void>();
        targets.onListen = () => listened.complete();
        entry.value(targets.stream, 12345, const Duration(seconds: 1)).listen(
            (_) {},
            onError: (Object error) => events.add(error),
            onDone: () => done.complete());
        await listened.future.timeout(const Duration(seconds: 2));
        targets.addError(error);
        await done.future.timeout(const Duration(seconds: 2));
        expect(events, [error]);
        await targets.close();
      });

      test('invalid target reports a send error and closes', () async {
        final targets = StreamController<int>();
        final errors = <Object>[];
        final done = Completer<void>();
        entry.value(targets.stream, 12345, const Duration(seconds: 1)).listen(
            (_) {},
            onError: (Object error) => errors.add(error),
            onDone: () => done.complete());
        targets.add(999);
        await done.future.timeout(const Duration(seconds: 2));
        expect(errors, hasLength(1));
        await targets.close();
      });
    });
  }

  test('iterable and stream targets are mutually exclusive', () {
    expect(
        () => findDevicesByNetbios('127.0.0.1', '127.0.0',
            hostSuffixes: [1], hostSuffixStream: const Stream<int>.empty()),
        throwsArgumentError);
    expect(
        () => findDevicesByUnicastPtr('127.0.0.1', '127.0.0',
            port: 5353,
            label: 'PTR',
            hostSuffixes: [1],
            hostSuffixStream: const Stream<int>.empty()),
        throwsArgumentError);
  });

  test('binding error is reported and cancels the target stream', () async {
    for (final makeStream in [
      (Stream<int> targets) =>
          findDevicesByNetbios('invalid', '127.0.0', hostSuffixStream: targets),
      (Stream<int> targets) => findDevicesByUnicastPtr('invalid', '127.0.0',
          port: 5353, label: 'PTR', hostSuffixStream: targets),
    ]) {
      var cancelled = false;
      final targets = StreamController<int>(onCancel: () => cancelled = true);
      final errors = <Object>[];
      final done = Completer<void>();
      makeStream(targets.stream).listen((_) {},
          onError: (Object error) => errors.add(error),
          onDone: () => done.complete());
      await done.future.timeout(const Duration(seconds: 2));
      expect(errors, hasLength(1));
      expect(cancelled, isTrue);
      await targets.close();
    }
  });

  group('NetBIOS', () {
    test('discovers and names a responding host', () async {
      final responder =
          await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final queries = <List<int>>[];
      responder.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = responder.receive();
        if (packet == null) return;
        queries.add(packet.data);
        final id = (packet.data[0] << 8) | packet.data[1];
        responder.send(netbiosReply(id, [netbiosName('DESKTOP', 0)]),
            packet.address, packet.port);
      });
      try {
        final devices = await findDevicesByNetbios('127.0.0.1', '127.0.0',
                port: responder.port,
                hostSuffixes: [1],
                wait: const Duration(milliseconds: 300))
            .toList();
        expect(devices.single.ipAddress, '127.0.0.1');
        expect(devices.single.hostName, 'DESKTOP');
        expect(queries.single.sublist(12, 15), [32, 0x43, 0x4b]);
        expect(queries.single.sublist(45), [0, 0, 0x21, 0, 1]);
      } finally {
        responder.close();
      }
    });

    test('prefers a unique workstation name over a group or server name', () {
      final reply = netbiosReply(123, [
        netbiosName('WORKGROUP', 0, group: true),
        netbiosName('SERVER', 0x20),
        netbiosName('DESKTOP', 0),
      ]);
      expect(parseNetbiosStatus(reply, 123), 'DESKTOP');
    });

    test('accepts a valid response without a usable name', () {
      final reply =
          netbiosReply(123, [netbiosName('WORKGROUP', 0, group: true)]);
      expect(parseNetbiosStatus(reply, 123), '');
    });

    test('rejects unrelated and truncated responses', () {
      final reply = netbiosReply(123, [netbiosName('DESKTOP', 0)]);
      expect(parseNetbiosStatus(reply, 124), isNull);
      expect(
          parseNetbiosStatus(reply.sublist(0, reply.length - 1), 123), isNull);
    });
  });

  group('unicast PTR (mDNS/LLMNR)', () {
    test('builds a reverse query and parses a compressed answer', () {
      final query = buildPtrQuery('192.168.1', 7);
      expect(query.sublist(0, 2), [0, 7]);
      expect(ascii.decode(query.sublist(13, 14)), '7');

      final reply = [
        0,
        7,
        0x84,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        ...query.sublist(12, query.length - 4),
        0,
        12,
        0,
        1,
        0,
        0,
        0,
        120,
        0,
        14,
        7,
        ...ascii.encode('DESKTOP'),
        5,
        ...ascii.encode('local'),
        0,
      ];
      expect(parsePtrReply(reply, 7), 'DESKTOP');
      expect(parsePtrReply(reply, 8), isNull);
      expect(parsePtrReply(reply.sublist(0, reply.length - 3), 7), isNull);
    });
  });
}
