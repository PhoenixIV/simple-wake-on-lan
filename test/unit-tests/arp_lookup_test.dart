import 'package:simple_wake_on_lan/services/arp_lookup.dart';
import 'package:test/test.dart';

void main() {
  const header = 'IP address HW type Flags HW address Mask Device\n';

  test('returns complete unicast Ethernet neighbors', () {
    final result = parseArpTable('$header'
        '192.168.1.2 0x1 0x2 AA:BB:CC:DD:EE:FF * wlan0\n'
        '192.168.1.3 0x1 0x0 12:34:56:78:9a:bc * wlan0\n'
        '192.168.1.4 0x1 0x2 00:00:00:00:00:00 * wlan0\n'
        '192.168.1.5 0x1 0x2 01:00:5e:00:00:01 * wlan0\n'
        '192.168.1.6 0x1 0x2 not-a-mac * wlan0\n'
        '192.168.1.7 0x2 0x2 12:34:56:78:9a:bc * wlan0\n'
        'not-an-ip 0x1 0x2 12:34:56:78:9a:bc * wlan0\n');
    expect(result, {'192.168.1.2': 'aa:bb:cc:dd:ee:ff'});
  });

  test('does not choose between conflicting entries for an IP', () {
    final result = parseArpTable('$header'
        '192.168.1.2 0x1 0x2 12:34:56:78:9a:bc * wlan0\n'
        '192.168.1.2 0x1 0x2 22:34:56:78:9a:bc * eth0\n'
        '192.168.1.2 0x1 0x2 12:34:56:78:9a:bc * wlan0\n');
    expect(result, isEmpty);
  });
}
