import 'dart:convert';
import 'dart:io';

import 'package:simple_wake_on_lan/services/discovery_test.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

String wsReply(String id, String address) => '''
<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope"
 xmlns:a="http://schemas.xmlsoap.org/ws/2004/08/addressing"
 xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery">
 <s:Header><a:RelatesTo>$id</a:RelatesTo></s:Header>
 <s:Body><d:ProbeMatches><d:ProbeMatch>
 <a:EndpointReference><a:Address>urn:uuid:device</a:Address></a:EndpointReference>
 <d:XAddrs>$address</d:XAddrs>
 </d:ProbeMatch></d:ProbeMatches></s:Body></s:Envelope>''';

List<int> netbiosReply(int id, List<List<int>> names,
    {List<int> unitId = const []}) {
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
  final length = 1 + names.length * 18 + unitId.length;
  data.addAll([length >> 8, length & 255, names.length]);
  for (final name in names) {
    data.addAll(name);
  }
  data.addAll(unitId);
  return data;
}

List<int> netbiosName(String name, int suffix, {bool group = false}) => [
      ...ascii.encode(name.padRight(15)),
      suffix,
      group ? 0x80 : 0,
      0,
    ];

void main() {
  group('WS-Discovery', () {
    test('discovers a responding host and retrieves its metadata', () async {
      final metadata = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final responder =
          await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final metadataRequests = <String>[];
      metadata.listen((request) async {
        metadataRequests.add(await utf8.decoder.bind(request).join());
        request.response.write(
            '<root><Computer>DESKTOP/Workgroup:WORKGROUP</Computer></root>');
        await request.response.close();
      });
      responder.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = responder.receive();
        if (packet == null) return;
        final probe = XmlDocument.parse(utf8.decode(packet.data));
        final messageId = probe
            .findAllElements('MessageID',
                namespace: 'http://schemas.xmlsoap.org/ws/2004/08/addressing')
            .single
            .innerText;
        responder.send(
            utf8.encode(
                wsReply(messageId, 'http://127.0.0.1:${metadata.port}/wsd')),
            packet.address,
            packet.port);
      });

      try {
        final devices = await findDevicesByWsDiscovery('127.0.0.1', '127.0.0',
                probeTarget: InternetAddress.loopbackIPv4,
                probePort: responder.port,
                wait: const Duration(milliseconds: 500))
            .toList();
        expect(
            devices.map((device) => device.ipAddress), contains('127.0.0.1'));
        expect(devices.map((device) => device.hostName), contains('DESKTOP'));
        expect(metadataRequests.single, contains('transfer/Get'));
        expect(metadataRequests.single, contains('urn:uuid:device'));
      } finally {
        responder.close();
        await metadata.close(force: true);
      }
    });

    test('accepts a matching reply and metadata address on the sender', () {
      final result = parseWsDiscoveryReply(
          utf8.encode(wsReply('urn:uuid:probe', 'http://192.168.1.7:5357/wsd')),
          'urn:uuid:probe',
          '192.168.1.7');
      expect(result?.endpoint, 'urn:uuid:device');
      expect(result?.metadataUrl.toString(), 'http://192.168.1.7:5357/wsd');
    });

    test('rejects unrelated and malformed replies', () {
      expect(
          parseWsDiscoveryReply(utf8.encode(wsReply('other', '')),
              'urn:uuid:probe', '192.168.1.7'),
          isNull);
      expect(parseWsDiscoveryReply([0xff], 'urn:uuid:probe', '192.168.1.7'),
          isNull);
    });

    test('does not fetch metadata from a different host', () {
      final result = parseWsDiscoveryReply(
          utf8.encode(wsReply('probe', 'http://192.168.1.8:5357/wsd')),
          'probe',
          '192.168.1.7');
      expect(result, isNotNull);
      expect(result!.metadataUrl, isNull);
    });

    test('prefers computer name and falls back to friendly name', () {
      expect(
          parseWsMetadataName('<root><FriendlyName>Printer</FriendlyName>'
              '<Computer>DESKTOP/Workgroup:WORKGROUP</Computer></root>'),
          'DESKTOP');
      expect(
          parseWsMetadataName(
              '<root><FriendlyName>Printer</FriendlyName></root>'),
          'Printer');
    });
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
        responder.send(
            netbiosReply(id, [netbiosName('DESKTOP', 0)],
                unitId: [0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc]),
            packet.address,
            packet.port);
      });
      try {
        final devices = await findDevicesByNetbios('127.0.0.1', '127.0.0',
                port: responder.port,
                hostSuffixes: [1],
                wait: const Duration(milliseconds: 300))
            .toList();
        expect(devices.single.ipAddress, '127.0.0.1');
        expect(devices.single.hostName, 'DESKTOP');
        expect(devices.single.macAddress, '12:34:56:78:9a:bc');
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
      expect(parseNetbiosStatus(reply, 123)?.name, 'DESKTOP');
    });

    test('accepts a valid response without a usable name', () {
      final reply =
          netbiosReply(123, [netbiosName('WORKGROUP', 0, group: true)]);
      expect(parseNetbiosStatus(reply, 123)?.name, '');
    });

    test('handles missing, truncated and invalid unit IDs', () {
      for (final unitId in [
        <int>[],
        [0x12, 0x34, 0x56],
        [0, 0, 0, 0, 0, 0],
        [0xff, 0xff, 0xff, 0xff, 0xff, 0xff],
      ]) {
        final reply =
            netbiosReply(123, [netbiosName('DESKTOP', 0)], unitId: unitId);
        final status = parseNetbiosStatus(reply, 123);
        expect(status?.name, 'DESKTOP');
        expect(status?.macAddress, '');
      }
    });

    test('reads a unit ID even when no usable name is advertised', () {
      final reply = netbiosReply(
          123, [netbiosName('WORKGROUP', 0, group: true)],
          unitId: [0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc]);
      final status = parseNetbiosStatus(reply, 123);
      expect(status?.name, '');
      expect(status?.macAddress, '12:34:56:78:9a:bc');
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
