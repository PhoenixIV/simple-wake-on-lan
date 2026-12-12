import 'package:simple_wake_on_lan/services/device_types.dart';
import 'package:simple_wake_on_lan/services/ssdp_discovery.dart';
import 'package:test/test.dart';

SsdpDetails details(String name,
        {String manufacturer = 'FRITZ! GmbH',
        String model = 'FRITZ!Box',
        String type = ''}) =>
    SsdpDetails(
        address: '192.168.1.1',
        name: name,
        manufacturer: manufacturer,
        model: model,
        deviceType: type);

void main() {
  test('only accepts a single same-sender HTTP location', () {
    String response(String location) => 'HTTP/1.1 200 OK\r\n'
        'LOCATION: $location\r\n\r\n';
    expect(ssdpLocation(response('http://192.168.1.1:8080/a'), '192.168.1.1'),
        isNotNull);
    for (final url in [
      'http://192.168.1.2/a',
      'http://example.com/a',
      'http://192.168.1.1.example.com/a',
      'http://user@192.168.1.1/a',
      'https://192.168.1.1/a',
      'http://192.168.1.1/a#fragment'
    ]) {
      expect(ssdpLocation(response(url), '192.168.1.1'), isNull, reason: url);
    }
    expect(
        ssdpLocation(
            'HTTP/1.1 200 OK\r\nLOCATION: http://192.168.1.1/a\r\n'
                'LOCATION: http://192.168.1.1/b\r\n',
            '192.168.1.1'),
        isNull);
  });

  test('reads root device fields rather than nested services', () {
    final parsed = parseSsdpDescription('192.168.1.1', '''
      <root xmlns="urn:schemas-upnp-org:device-1-0"><device>
      <friendlyName>Smart Bridge (192.168.1.1)</friendlyName>
      <manufacturer>SmartBridgeMaker</manufacturer><modelName>Bridge</modelName>
      <deviceType>urn:example:device:Bridge:1</deviceType>
      <deviceList><device><friendlyName>Nested</friendlyName></device></deviceList>
      </device></root>''')!;
    expect(parsed.name, 'Smart Bridge (192.168.1.1)');
    expect(parsed.manufacturer, 'SmartBridgeMaker');
    expect(guessDiscoveryType('', parsed), DeviceTypes.iot);
    expect(discoveryName('device-aabbcc', parsed), parsed.name);
    expect(discoveryName('Office-PC', parsed), 'Office-PC');
  });

  test('ranking is independent of arrival order and rejects service names', () {
    final choices = [
      details('AVM FRITZ!Mediaserver'),
      details('FRITZ!Box #NAME#'),
      details('InternetGatewayDeviceV2 - FRITZ!Box #NAME#'),
    ];
    final a = choices.reduce(betterSsdpDetails);
    final b = choices.reversed.reduce(betterSsdpDetails);
    expect(a.name, 'FRITZ!Box #NAME#');
    expect(b.name, a.name);
    // Placeholder names do not replace an otherwise useful hostname.
    expect(discoveryName('my-pc', a), 'my-pc');
    expect(discoveryName('', a), 'FRITZ!Box');
    expect(discoveryName('', details('AVM FRITZ!Mediaserver')), '');
    expect(guessDiscoveryType('', a), DeviceTypes.router);
  });

  test('classifies strong router signals without treating switches as routers',
      () {
    for (final sample in [
      details('',
          manufacturer: '',
          model: '',
          type: 'urn:schemas-upnp-org:device:InternetGatewayDevice:1'),
      details('',
          manufacturer: '', model: '', type: 'urn:example:device:Router:1'),
      details('Office Gateway', manufacturer: '', model: ''),
      details('', manufacturer: '', model: 'FRITZ!Box 7590'),
    ]) {
      expect(guessDiscoveryType('', sample), DeviceTypes.router);
    }
    expect(guessDiscoveryType('router.local', null), DeviceTypes.router);
    expect(
        guessDiscoveryType('office-switch',
            details('Network Switch', manufacturer: '', model: '')),
        DeviceTypes.generic);
    expect(
        guessDiscoveryType('',
            details('Printer', manufacturer: '', model: '', type: 'printer')),
        DeviceTypes.printer);
  });

  test('ties are deterministic and unknown evidence stays generic', () {
    final a = details('Alpha', manufacturer: 'A', model: '');
    final b = details('Beta', manufacturer: 'B', model: '');
    expect(betterSsdpDetails(a, b), same(betterSsdpDetails(b, a)));
    expect(guessDiscoveryType('Office-PC', null), DeviceTypes.generic);
  });
}
