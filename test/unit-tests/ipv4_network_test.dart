import 'package:flutter_test/flutter_test.dart';
import 'package:simple_wake_on_lan/services/ipv4_network.dart';

void main() {
  String? broadcast(String? local, String? mask, String? target) =>
      localDirectedBroadcast(
        localAddress: local,
        subnetMask: mask,
        targetAddress: target,
      );

  test('calculates broadcasts for local /24, /23 and /16 targets', () {
    expect(broadcast('192.168.1.10', '255.255.255.0', '192.168.1.200'),
        '192.168.1.255');
    expect(broadcast('192.168.2.10', '255.255.254.0', '192.168.3.200'),
        '192.168.3.255');
    expect(broadcast('172.16.200.5', '255.255.0.0', '172.16.0.1'),
        '172.16.255.255');
  });

  test('rejects targets outside the local subnet', () {
    expect(broadcast('192.168.2.10', '255.255.254.0', '192.168.4.1'), isNull);
    expect(broadcast('192.168.3.10', '255.255.254.0', '192.168.1.255'), isNull);
  });

  test('handles subnet and address-space boundaries', () {
    expect(broadcast('10.0.0.0', '255.255.255.252', '10.0.0.3'), '10.0.0.3');
    expect(broadcast('255.255.255.254', '255.255.255.252', '255.255.255.252'),
        '255.255.255.255');
    expect(broadcast('0.0.0.0', '128.0.0.0', '127.255.255.255'),
        '127.255.255.255');
    expect(broadcast('0.0.0.0', '128.0.0.0', '128.0.0.0'), isNull);
  });

  test('rejects /0, /31, /32 and noncontiguous subnet masks', () {
    for (final mask in [
      '0.0.0.0',
      '255.255.255.254',
      '255.255.255.255',
      '255.255.255.253',
      '255.0.255.0',
      '127.255.255.255',
    ]) {
      expect(broadcast('192.168.1.1', mask, '192.168.1.1'), isNull,
          reason: mask);
    }
  });

  test('rejects missing and malformed inputs in every position', () {
    for (final invalid in <String?>[
      null,
      '',
      '192.168.1',
      '192.168.1.1.0',
      '192.168..1',
      '192.168.1.256',
      '192.168.1.-1',
      '192.168.1.+1',
      '192.168.1.01',
      ' 192.168.1.1',
      '192.168.1.1\n',
      '0xC0.168.1.1',
      '１２７.0.0.1',
    ]) {
      expect(broadcast(invalid, '255.255.255.0', '192.168.1.1'), isNull,
          reason: '$invalid as local address');
      expect(broadcast('192.168.1.1', invalid, '192.168.1.1'), isNull,
          reason: '$invalid as mask');
      expect(broadcast('192.168.1.1', '255.255.255.0', invalid), isNull,
          reason: '$invalid as target');
    }
  });

  test('discovery sweeps the whole subnet, clamped to /22../30', () {
    final lan = discoveryBlock(
        localAddress: '192.168.1.20', subnetMask: '255.255.255.0')!;
    expect(lan.cidr, '192.168.1.0/24');
    expect(lan.hosts.length, 254);

    final wide = discoveryBlock(
        localAddress: '192.168.5.20', subnetMask: '255.255.254.0')!;
    expect(wide.cidr, '192.168.4.0/23');
    expect(wide.hosts.first, '192.168.4.1');
    expect(wide.hosts.last, '192.168.5.254');

    final huge =
        discoveryBlock(localAddress: '10.1.2.3', subnetMask: '255.0.0.0')!;
    expect(huge.cidr, '10.1.0.0/22');
    expect(huge.hosts.length, 1022);

    expect(
        discoveryBlock(localAddress: '10.0.0.9', subnetMask: '255.255.255.254')!
            .cidr,
        '10.0.0.8/30');
    expect(discoveryBlock(localAddress: '10.0.0.9', subnetMask: null)!.cidr,
        '10.0.0.0/24');
    expect(discoveryBlock(localAddress: null, subnetMask: null), isNull);
  });
}
