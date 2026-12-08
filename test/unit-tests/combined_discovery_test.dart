import 'dart:async';
import 'dart:io';

import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/services/network.dart';
import 'package:test/test.dart';

void main() {
  test('socket wins and ICMP finds hosts with silent TCP ports', () async {
    final probed = <String>[];
    final progress = <double>[];
    final devices = await findDevices('10.0.0', progress.add,
        thorough: true,
        hostCount: 3,
        concurrency: 2, socketScan: (report) async* {
      report(1);
      yield NetworkDevice(ipAddress: '10.0.0.1', hostName: 'socket');
      yield NetworkDevice(ipAddress: '10.0.0.1', hostName: 'duplicate');
    }, icmpProbe: (address) {
      probed.add(address);
      return Stream.value(address.endsWith('.2'));
    }).toList();

    expect(devices.map((d) => d.ipAddress), ['10.0.0.1', '10.0.0.2']);
    expect(devices.map((d) => d.hostName), ['socket', '']);
    expect(probed, unorderedEquals(['10.0.0.2', '10.0.0.3']));
    expect(progress.last, 1);
    expect(progress, orderedEquals([...progress]..sort()));
  });

  test('ICMP emits a nameless device before remaining probes finish', () async {
    final pending = StreamController<bool>();
    final found = Completer<NetworkDevice>();
    final subscription = findDevices('10.0.0', (_) {},
            thorough: true,
            hostCount: 2,
            concurrency: 1,
            socketScan: (_) => const Stream.empty(),
            icmpProbe: (address) =>
                address.endsWith('.1') ? Stream.value(true) : pending.stream)
        .listen((device) => found.complete(device));
    try {
      final device = await found.future.timeout(const Duration(seconds: 1));
      expect(device.ipAddress, '10.0.0.1');
      expect(device.hostName, isEmpty);
    } finally {
      await subscription.cancel();
      await pending.close();
    }
  });

  test('status checks ICMP only when sockets are inconclusive', () async {
    var calls = 0;
    Stream<bool> ping(String _) {
      calls++;
      return Stream.value(true);
    }

    await expectLater(
        await isDeviceReachable('10.0.0.1',
            socketProbe: (_, __) async => ['refused'], icmpProbe: ping),
        isTrue);
    expect(calls, 0);
    expect(
        await isDeviceReachable('10.0.0.1',
            socketProbe: (_, __) async => ['timeout'], icmpProbe: ping),
        isTrue);
    expect(calls, 1);
    expect(
        await isDeviceReachable('10.0.0.1',
            socketProbe: (_, __) async => ['timeout'],
            icmpProbe: (_) => Stream.value(false)),
        isFalse);
  });

  test('completed status probes distinguish no response from errors', () async {
    expect(
        await deviceReachability('10.0.0.1',
            socketProbe: (_, __) async => ['timeout', 'error 113'],
            icmpProbe: (_) => Stream.value(false)),
        isFalse);
    expect(
        await deviceReachability('10.0.0.1',
            socketProbe: (_, __) async => ['timeout'],
            icmpProbe: (_) => Stream.value(true)),
        isTrue);
  });

  test('socket and ICMP failures are reported', () async {
    await expectLater(
        findDevices('10.0.0', (_) {},
            thorough: true,
            socketScan: (_) => Stream.error(StateError('socket')),
            icmpProbe: (_) => Stream.value(false)),
        emitsError(isA<StateError>()));
    await expectLater(
        findDevices('10.0.0', (_) {},
            thorough: true,
            hostCount: 1,
            socketScan: (_) => const Stream.empty(),
            icmpProbe: (_) => Stream.error(StateError('icmp'))),
        emitsError(isA<StateError>()));
    await expectLater(
        isDeviceReachable('10.0.0.1',
            socketProbe: (_, __) async => ['timeout'],
            icmpProbe: (_) => Stream.error(StateError('icmp'))),
        throwsStateError);
  });

  test('status resolves hostnames and reports lookup errors', () async {
    String? target;
    expect(
        await isDeviceReachable('machine.local',
            lookupHost: (_) async => [InternetAddress('10.0.0.7')],
            socketProbe: (address, _) async {
              target = address;
              return ['open'];
            }),
        isTrue);
    expect(target, '10.0.0.7');
    await expectLater(
        isDeviceReachable('bad.local',
            lookupHost: (_) async =>
                throw const SocketException('DNS failure')),
        throwsA(isA<SocketException>()));
  });

  test('cancellation stops active probes and prevents further discoveries',
      () async {
    final started = Completer<void>();
    var cancelled = 0;
    var count = 0;
    final progress = <double>[];
    final stream = findDevices('10.0.0', progress.add,
        thorough: true,
        hostCount: 5,
        concurrency: 2,
        socketScan: (_) => const Stream.empty(),
        icmpProbe: (_) {
          count++;
          if (count == 2) started.complete();
          return StreamController<bool>(onCancel: () => cancelled++).stream;
        });
    final received = <NetworkDevice>[];
    final subscription = stream.listen(received.add);
    await started.future;
    await subscription.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(cancelled, 2);
    expect(count, 2);
    expect(received, isEmpty);
    expect(progress, isNot(contains(1)));
  });

  test('cancellation also stops an unfinished socket scan', () async {
    var cancelled = false;
    final socket =
        StreamController<NetworkDevice>(onCancel: () => cancelled = true);
    final subscription = findDevices('10.0.0', (_) {},
        socketScan: (_) => socket.stream,
        icmpProbe: (_) => Stream.value(false)).listen((_) {});
    await subscription.cancel();
    expect(cancelled, isTrue);
  });

  test('default discovery skips the ICMP fallback', () async {
    var pingCount = 0;
    final progress = <double>[];
    final devices = await findDevices('10.0.0', progress.add, hostCount: 2,
        socketScan: (report) async* {
      report(1);
      yield NetworkDevice(ipAddress: '10.0.0.1');
    }, icmpProbe: (_) {
      pingCount++;
      return Stream.value(true);
    }).toList();
    expect(devices.map((device) => device.ipAddress), ['10.0.0.1']);
    expect(pingCount, 0);
    expect(progress, [1, 1]);
  });

  test('thorough discovery throttles progress for a full subnet', () async {
    final progress = <double>[];
    await findDevices('10.0.0', progress.add,
        thorough: true,
        socketScan: (_) => const Stream.empty(),
        icmpProbe: (_) => Stream.value(false)).drain<void>();
    expect(progress.length, lessThanOrEqualTo(101));
    expect(progress.last, 1);
  });

  test('isolated ICMP scan finds loopback and skips discovered addresses',
      () async {
    final progress = <double>[];
    final devices = await findDevicesByIcmp(
            '127.0.0', {'127.0.0.2'}, progress.add,
            hostCount: 2, concurrency: 1)
        .toList();
    expect(devices.map((device) => device.ipAddress), ['127.0.0.1']);
    expect(devices.single.hostName, isEmpty);
    expect(progress.last, 1);
  }, skip: !Platform.isLinux || !File('/usr/bin/ping').existsSync());

  test('isolated ICMP scan can be cancelled while starting', () async {
    final events = <NetworkDevice>[];
    final subscription =
        findDevicesByIcmp('127.0.0', {}, (_) {}, hostCount: 2, concurrency: 1)
            .listen(events.add);
    await subscription.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(events, isEmpty);
  }, skip: !Platform.isLinux || !File('/usr/bin/ping').existsSync());

  test('ICMP sweeps an explicit host list across /24 boundaries', () async {
    final probed = <String>[];
    final devices = await findDevices('10.0.0', (_) {},
        thorough: true,
        hosts: ['10.0.0.254', '10.0.1.1'],
        socketScan: (_) => const Stream.empty(),
        icmpProbe: (address) {
          probed.add(address);
          return Stream.value(address == '10.0.1.1');
        }).toList();

    expect(probed, unorderedEquals(['10.0.0.254', '10.0.1.1']));
    expect(devices.map((d) => d.ipAddress), ['10.0.1.1']);
  });
}
