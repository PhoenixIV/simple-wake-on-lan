import 'dart:io';

import 'package:simple_wake_on_lan/services/network.dart';
import 'package:test/test.dart';

void main() {
  test('a listening port confirms the host and completes all probes', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final results = await probeSocketHost(
          '127.0.0.1', [server.port, server.port, server.port]);
      expect(results, hasLength(3));
      expect(results, contains('open'));
      expect(
          results.every((result) => result == 'open' || result == 'cancelled'),
          isTrue);
      expect(
          await isDeviceReachable('127.0.0.1', ports: [server.port]), isTrue);
    } finally {
      await server.close();
    }
  });

  test('a refused port also confirms the host', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    expect(await probeSocketHost('127.0.0.1', [port]), ['refused']);
    expect(await isDeviceReachable('127.0.0.1', ports: [port]), isTrue);
  });
}
