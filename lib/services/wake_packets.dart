import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:wake_on_lan/wake_on_lan.dart';

import 'ipv4_network.dart';

enum BroadcastResult { sent, offSubnet, unavailable }

typedef WakePacketSender = Future<void> Function(
    IPv4Address address, MACAddress macAddress, int port);

Future<BroadcastResult> sendWakePackets({
  required IPv4Address address,
  required MACAddress macAddress,
  required int port,
  @visibleForTesting WakePacketSender? sender,
}) async {
  final send = sender ??
      (IPv4Address address, MACAddress mac, int port) =>
          WakeOnLAN(address, mac, port: port).wake(repeat: 3);
  await send(address, macAddress, port);

  String? localAddress;
  String? subnetMask;
  try {
    final info = NetworkInfo();
    final values = await Future.wait([info.getWifiIP(), info.getWifiSubmask()])
        .timeout(const Duration(seconds: 3));
    localAddress = values[0];
    subnetMask = values[1];
  } on Exception catch (error) {
    debugPrint('Could not read the local subnet (${error.runtimeType}).');
  }

  final localBroadcast = localDirectedBroadcast(
    localAddress: localAddress,
    subnetMask: subnetMask,
    targetAddress: localAddress,
  );
  if (localBroadcast == null) return BroadcastResult.unavailable;

  final broadcast = localDirectedBroadcast(
    localAddress: localAddress,
    subnetMask: subnetMask,
    targetAddress: address.address,
  );
  if (broadcast == null) return BroadcastResult.offSubnet;
  if (broadcast != address.address) {
    await Future.delayed(const Duration(seconds: 1));
    await send(IPv4Address(broadcast), macAddress, port);
  }
  return BroadcastResult.sent;
}
