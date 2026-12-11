import 'dart:convert';
import 'dart:io';

import 'package:simple_wake_on_lan/services/discovery_diagnostics.dart';
import 'package:test/test.dart';

void main() {
  test('accepts only a description hosted by the responding device', () {
    expect(
        ssdpDescriptionUri(
            'HTTP/1.1 200 OK\r\nLOCATION: http://192.168.1.2:123/a\r\n',
            '192.168.1.2'),
        Uri.parse('http://192.168.1.2:123/a'));
    expect(
        ssdpDescriptionUri('LOCATION: http://192.168.1.3/a\r\n', '192.168.1.2'),
        isNull);
    expect(
        ssdpDescriptionUri(
            'LOCATION: http://192.168.1.2@192.168.1.3/a\r\n', '192.168.1.3'),
        isNull);
    expect(
        ssdpDescriptionUri(
            'LOCATION: https://192.168.1.2/a\r\n', '192.168.1.2'),
        isNull);
  });

  test('parses UPnP names, vendor and model including XML entities', () {
    expect(parseUpnpDescription('''
          <root xmlns="urn:schemas-upnp-org:device-1-0"><device>
            <friendlyName>Home &amp; Hub</friendlyName>
            <manufacturer>Example</manufacturer><modelName>Router</modelName>
          </device></root>
        '''), {
      'friendlyName': 'Home & Hub',
      'manufacturer': 'Example',
      'modelName': 'Router'
    });
  });

  test('discovers and fetches a local SSDP device description', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final udp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      request.response.write('<root><device><friendlyName>Router</friendlyName>'
          '<manufacturer>Example</manufacturer></device></root>');
      request.response.close();
    });
    udp.listen((event) {
      if (event != RawSocketEvent.read) return;
      final packet = udp.receive();
      if (packet == null) return;
      final reply = 'HTTP/1.1 200 OK\r\n'
          'LOCATION: http://127.0.0.1:${server.port}/description.xml\r\n\r\n';
      udp.send(ascii.encode(reply), packet.address, packet.port);
    });
    final lines = <String>[];
    try {
      await runSsdpDiagnostics('127.0.0.1', lines.add,
          targetAddress: InternetAddress.loopbackIPv4,
          targetPort: udp.port,
          wait: const Duration(milliseconds: 300));
      expect(lines, contains(contains('friendlyName: Router')));
      expect(lines, contains(contains('manufacturer: Example')));
      expect(lines, contains('SSDP | complete | 1 description(s)'));
    } finally {
      udp.close();
      await server.close(force: true);
    }
  });
}
