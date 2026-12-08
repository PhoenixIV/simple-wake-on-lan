import 'dart:async';
import 'dart:io';

import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/services/host_address.dart';
import 'package:test/test.dart';

void main() {
  test('accepts strict IPv4 and useful ASCII DNS names', () {
    for (final value in [
      '0.0.0.0',
      '192.168.1.1',
      '255.255.255.255',
      'nas',
      'My-PC2.local',
      'machine.example.com.',
      '${'a' * 63}.${'b' * 63}.${'c' * 63}.${'d' * 61}',
    ]) {
      expect(isValidHostAddress(value), isTrue, reason: value);
    }
  });

  test('rejects malformed addresses and DNS names', () {
    for (final value in [
      '',
      '192.168.1',
      '192.168.1.256',
      '192.168.01.1',
      '192.168.1.1.',
      '1..2.3',
      '::1',
      'fe80::1',
      '-nas.local',
      'nas-.local',
      'nas..local',
      '.nas',
      'nas..',
      'nas_name.local',
      'näs.local',
      'nas.local\n',
      '${'a' * 64}.local',
      '${'a' * 63}.${'b' * 63}.${'c' * 63}.${'d' * 62}',
    ]) {
      expect(isValidHostAddress(value), isFalse, reason: value);
    }
  });

  test('literal bypasses lookup; DNS selects an IPv4 result', () async {
    var calls = 0;
    Future<List<InternetAddress>> lookup(String host) async {
      calls++;
      expect(host, 'server.local.');
      return [InternetAddress('::1'), InternetAddress('10.0.0.5')];
    }

    expect((await resolveHostAddress('192.168.1.1', lookup: lookup)).address,
        '192.168.1.1');
    expect(calls, 0);
    expect((await resolveHostAddress('server.local.', lookup: lookup)).address,
        '10.0.0.5');
    expect(calls, 1);
    await expectLater(
        resolveHostAddress('bad..name', lookup: lookup), throwsFormatException);
    expect(calls, 1);
  });

  test('DNS timeout, lookup failure and missing IPv4 are clear', () async {
    await expectLater(
      resolveHostAddress('server', timeout: Duration.zero, lookup: (_) {
        return Completer<List<InternetAddress>>().future;
      }),
      throwsA(isA<TimeoutException>()
          .having((error) => error.message, 'message', contains('timed out'))),
    );
    await expectLater(
      resolveHostAddress('server',
          lookup: (_) async => throw const SocketException('unavailable')),
      throwsA(isA<SocketException>().having(
          (error) => error.message, 'message', contains('DNS lookup failed'))),
    );
    await expectLater(
      resolveHostAddress('server',
          lookup: (_) async => [InternetAddress('::1')]),
      throwsA(isA<SocketException>().having(
          (error) => error.message, 'message', contains('no IPv4 address'))),
    );
  });

  test('legacy JSON and hostname both round-trip through ipAddress', () {
    final json = {
      'id': '1',
      'hostName': 'Computer',
      'ipAddress': '192.168.1.1',
      'macAddress': '00:11:22:33:44:55',
      'modified': '2024-01-01T00:00:00.000Z',
    };
    final legacy = StorageDevice.fromJson(json);
    expect(legacy.ipAddress, '192.168.1.1');
    expect(legacy.toJson()['ipAddress'], '192.168.1.1');
    final hostname = legacy.copyWith(ipAddress: 'computer.local.');
    expect(
        StorageDevice.fromJson(hostname.toJson()).ipAddress, 'computer.local.');
  });
}
