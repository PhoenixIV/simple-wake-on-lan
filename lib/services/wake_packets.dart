import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:wake_on_lan/wake_on_lan.dart';

import 'ipv4_network.dart';

enum BroadcastResult { sent, offSubnet, unavailable }

typedef WakePacketSender = Future<void> Function(
    IPv4Address address, MACAddress macAddress, int port);

/// The magic packet: six 0xFF bytes, the MAC sixteen times and, for hardware
/// that requires it, the six byte SecureOn password.
@visibleForTesting
Uint8List magicPacket(MACAddress mac, {MACAddress? secureOn}) {
  List<int> bytes(MACAddress address) => address.address
      .split(RegExp('[:-]'))
      .map((pair) => int.parse(pair, radix: 16))
      .toList();

  final macBytes = bytes(mac);
  return Uint8List.fromList([
    ...List.filled(6, 0xff),
    for (var i = 0; i < 16; i++) ...macBytes,
    if (secureOn != null) ...bytes(secureOn),
  ]);
}

Future<void> _sendMagicPacket(
    IPv4Address address, MACAddress mac, int port, MACAddress? secureOn) async {
  // Without a password the plugin builds the same packet itself.
  if (secureOn == null) {
    return WakeOnLAN(address, mac, port: port).wake(repeat: 3);
  }

  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  try {
    socket.broadcastEnabled = true;
    final packet = magicPacket(mac, secureOn: secureOn);
    final destination = InternetAddress(address.address);
    for (var i = 0; i < 3; i++) {
      if (i != 0) await Future.delayed(const Duration(milliseconds: 100));
      socket.send(packet, destination, port);
    }
  } finally {
    socket.close();
  }
}

Future<BroadcastResult> sendWakePackets({
  required IPv4Address address,
  required MACAddress macAddress,
  required int port,
  MACAddress? secureOn,
  @visibleForTesting WakePacketSender? sender,
}) async {
  final send = sender ??
      (IPv4Address address, MACAddress mac, int port) =>
          _sendMagicPacket(address, mac, port, secureOn);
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
