import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:multicast_dns/multicast_dns.dart';

import 'data.dart';

const _wifiChannel = MethodChannel('simple_wake_on_lan/multicast');

String? macFromAirplayRecord(String text) {
  for (final line in text.split('\n')) {
    final parts = line.split('=');
    if (parts.length != 2 || parts.first.toLowerCase() != 'deviceid') continue;
    final value = parts.last.toLowerCase();
    if (RegExp(r'^(?:[0-9a-f]{2}:){5}[0-9a-f]{2}$').hasMatch(value) &&
        value != '00:00:00:00:00:00' &&
        (int.parse(value.substring(0, 2), radix: 16) & 1) == 0) {
      return value;
    }
  }
  return null;
}

String? macFromRaopName(String name) {
  final match = RegExp(r'^([0-9a-fA-F]{12})@').firstMatch(name);
  if (match == null) return null;
  final raw = match.group(1)!.toLowerCase();
  return macFromAirplayRecord(
      'deviceid=${List.generate(6, (i) => raw.substring(i * 2, i * 2 + 2)).join(':')}');
}

/// Finds advertised AirPlay/RAOP identifiers and resolves their IP addresses.
Stream<NetworkDevice> findMdnsMacs(String wifiIp,
    {Duration wait = const Duration(seconds: 2),
    void Function(String)? log,
    MDnsClient? mdnsClient}) async* {
  final client = mdnsClient ?? MDnsClient();
  var locked = false;
  var started = false;
  try {
    if (Platform.isAndroid) {
      await _wifiChannel.invokeMethod<void>('acquire');
      locked = true;
    }
    await client.start(interfacesFactory: (type) async {
      final interfaces = await NetworkInterface.list(type: type);
      return interfaces.where((interface) =>
          interface.addresses.any((address) => address.address == wifiIp));
    });
    started = true;
    final records = await Future.wait([
      client
          .lookup<PtrResourceRecord>(
              ResourceRecordQuery.serverPointer('_airplay._tcp.local'),
              timeout: wait)
          .toList(),
      client
          .lookup<PtrResourceRecord>(
              ResourceRecordQuery.serverPointer('_raop._tcp.local'),
              timeout: wait)
          .toList(),
    ]);
    log?.call('mDNS MAC: ${records[0].length} AirPlay and '
        '${records[1].length} RAOP services');

    final serviceNames = [
      for (final group in records)
        group.map((r) => r.domainName).toSet().take(64)
    ];
    if (records.any((group) => group.length > 64)) {
      log?.call('mDNS MAC: limited to 64 services per type');
    }
    final results = await Future.wait([
      for (var type = 0; type < records.length; type++)
        for (final serviceName in serviceNames[type])
          () async {
            final name = serviceName;
            final responses = await Future.wait([
              client
                  .lookup<SrvResourceRecord>(ResourceRecordQuery.service(name),
                      timeout: wait)
                  .toList(),
              client
                  .lookup<TxtResourceRecord>(ResourceRecordQuery.text(name),
                      timeout: wait)
                  .toList(),
            ]);
            final services = responses[0].cast<SrvResourceRecord>();
            final texts = responses[1].cast<TxtResourceRecord>();
            final candidates = <String>{
              if (type == 1 && macFromRaopName(name) != null)
                macFromRaopName(name)!,
              for (final txt in texts)
                if (type == 0 && macFromAirplayRecord(txt.text) != null)
                  macFromAirplayRecord(txt.text)!,
            };
            if (candidates.length != 1) {
              log?.call(
                  'mDNS MAC $name: ${candidates.isEmpty ? "no identifier" : "conflicting identifiers"}');
              return <NetworkDevice>[];
            }
            final addresses = await Future.wait([
              for (final service in services)
                client
                    .lookup<IPAddressResourceRecord>(
                        ResourceRecordQuery.addressIPv4(service.target),
                        timeout: wait)
                    .toList()
            ]);
            final found = <NetworkDevice>[];
            for (final address in addresses.expand((item) => item)) {
              found.add(NetworkDevice(
                  ipAddress: address.address.address,
                  macAddress: candidates.single));
              log?.call('mDNS MAC ${address.address.address}: '
                  '${candidates.single} ($name)');
            }
            if (found.isEmpty) log?.call('mDNS MAC $name: no IPv4 address');
            return found;
          }(),
    ]);
    for (final device in results.expand((items) => items)) {
      yield device;
    }
  } finally {
    if (started) client.stop();
    if (locked) await _wifiChannel.invokeMethod<void>('release');
  }
}
