import 'dart:convert';
import 'dart:io';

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
