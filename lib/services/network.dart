import 'dart:async';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:dart_ping/dart_ping.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import 'package:wake_on_lan/wake_on_lan.dart';
import 'data.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';

// Socket based discovery.
const _socketPorts = [445, 135, 3389, 5357, 80, 22];
const _socketHostConcurrency = 40;
const _socketTimeout = Duration(milliseconds: 400);
// ECONNREFUSED on Linux/Android, macOS/iOS and Windows: host answered with RST
const _refusedCodes = [111, 61, 10061];

/// MAC discovery findings: ../../docs/mac-discovery.md.
Stream<NetworkDevice> findDevicesBySockets(
  String networkPrefix,
  void Function(double) progressCallback, {
  void Function(String ip, String detail)? onDetail,
}) {
  late final StreamController<NetworkDevice> controller;
  ReceivePort? receivePort;
  Isolate? isolate;

  void stop() {
    receivePort?.close();
    receivePort = null;
    isolate?.kill(priority: Isolate.immediate);
    isolate = null;
  }

  controller = StreamController<NetworkDevice>(
    onListen: () async {
      final port = ReceivePort();
      receivePort = port;
      port.listen((message) {
        if (message is double) {
          progressCallback(message);
        } else if (message is List) {
          onDetail?.call(message[0], message[2]);
          controller
              .add(NetworkDevice(ipAddress: message[0], hostName: message[1]));
        } else {
          stop();
          controller.close();
        }
      });
      final spawned = await Isolate.spawn(
          _scanSubnetSockets, [port.sendPort, networkPrefix]);
      if (receivePort == null) {
        spawned.kill(priority: Isolate.immediate);
      } else {
        isolate = spawned;
      }
    },
    onCancel: stop,
  );

  return controller.stream;
}

/// Probe ports concurrently, cancelling outstanding connections once one answers.
Future<List<String>> probeSocketHost(String address, List<int> ports,
    {Duration timeout = _socketTimeout}) async {
  final results = List<String>.filled(ports.length, 'pending');
  final tasks = <ConnectionTask<Socket>>[];
  var found = false;

  void confirmHost() {
    if (found) return;
    found = true;
    for (final task in tasks) {
      task.cancel();
    }
  }

  Future<void> probe(int index) async {
    ConnectionTask<Socket>? task;
    try {
      task = await Socket.startConnect(address, ports[index]);
      tasks.add(task);
      if (found) task.cancel();
      final socket = await task.socket.timeout(timeout, onTimeout: () {
        task!.cancel();
        throw TimeoutException('Connection timed out');
      });
      socket.destroy();
      results[index] = 'open';
      confirmHost();
    } on TimeoutException {
      results[index] = 'timeout';
    } on SocketException catch (error) {
      final code = error.osError?.errorCode;
      if (_refusedCodes.contains(code)) {
        results[index] = 'refused';
        confirmHost();
      } else if (found) {
        results[index] = 'cancelled';
      } else {
        results[index] = 'error ${code ?? error.message}';
      }
    }
  }

  await Future.wait(List.generate(ports.length, probe));
  return results;
}

Future<void> _scanSubnetSockets(List<Object?> args) async {
  final sendPort = args[0] as SendPort;
  final prefix = args[1] as String;
  ui.DartPluginRegistrant.ensureInitialized();

  var nextIndex = 1;
  var done = 0;
  var lastPercent = 0;

  Future<void> worker() async {
    while (nextIndex <= 254) {
      final address = '$prefix.${nextIndex++}';
      final results = await probeSocketHost(address, _socketPorts);
      if (results.any((r) => r == 'open' || r == 'refused')) {
        String host = "";
        String dns;
        try {
          host = (await InternetAddress(address)
                  .reverse()
                  .timeout(const Duration(seconds: 2)))
              .host;
          if (host == address) host = '';
          dns = 'reverse DNS: ${host.isEmpty ? "no name" : host}';
        } on SocketException catch (e) {
          dns = 'reverse DNS failed: ${e.message}';
        } on TimeoutException {
          dns = 'reverse DNS timed out';
        }
        final ports = [
          for (var i = 0; i < _socketPorts.length; i++)
            '${_socketPorts[i]}=${results[i]}'
        ].join(' ');
        sendPort.send([address, host, '$ports; $dns']);
      }
      final percent = ++done * 100 ~/ 254;
      if (percent != lastPercent) {
        lastPercent = percent;
        sendPort.send(done / 254);
      }
    }
  }

  await Future.wait(List.generate(_socketHostConcurrency, (_) => worker()));
  sendPort.send(null);
}

/// sends the magic packet to the [device] that should receive a magic wol package in order to get woken up
Stream<Message> sendWolPackage(
    {required BuildContext context, required NetworkDevice device}) async* {
  // Validate correct formatting of ip and mac addresses
  final ip = device.ipAddress;
  final mac = device.macAddress;
  final int? port = device.wolPort;
  bool invalid = false;

  if (!IPv4Address.validate(ip)) {
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardIp(ip),
        type: MsgType.error);
    invalid = true;
  }

  if (!MACAddress.validate(mac)) {
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardMac(mac),
        type: MsgType.error);
    invalid = true;
  }

  //validate port
  if (port == null || port < 0 || port > 65535) {
    String portString = port == null ? "" : port.toString();
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardPort(portString),
        type: MsgType.error);
    invalid = true;
  }

  if (invalid) {
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardInvalid,
        type: MsgType.error);
    return;
  }

  // if no error occurred: try to send wol package
  yield Message(text: AppLocalizations.of(context)!.homeWolCardValid);
  yield Message(text: AppLocalizations.of(context)!.homeWolCardSendWol);

  IPv4Address ipv4Address = IPv4Address(ip);
  MACAddress macAddress = MACAddress(mac);

  // sometimes only a broadcast works to wake a device so a broadcast is sent additionally

  final subnet = ip.substring(0, ip.lastIndexOf("."));
  final broadcast = "$subnet.255";
  IPv4Address ipv4Broadcast = IPv4Address(broadcast);

  // get localisation string beforehand to avoid using BuildContexts across async gaps
  String homeWolCardSendWolSuccess =
      AppLocalizations.of(context)!.homeWolCardSendWolSuccess(ip);
  String homeWolCardPingInfo =
      AppLocalizations.of(context)!.homeWolCardPingInfo;
  String homeWolCardPingSuccess =
      AppLocalizations.of(context)!.homeWolCardPingSuccess;
  String homeWolCardPingFail =
      AppLocalizations.of(context)!.homeWolCardPingFail;

  try {
    WakeOnLAN wol = WakeOnLAN(ipv4Address, macAddress, port: port!);
    await wol.wake(repeat: 3);
    await Future.delayed(const Duration(seconds: 1));
    WakeOnLAN wolBroadcast = WakeOnLAN(ipv4Broadcast, macAddress, port: port);
    await wolBroadcast.wake(repeat: 3);
    yield Message(text: homeWolCardSendWolSuccess, type: MsgType.check);
  } catch (e) {
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardSendWolFail(ip),
        type: MsgType.error);
  }

  // ping device until it is online
  yield Message(text: homeWolCardPingInfo);
  bool online = false;
  int tries = 0;
  const maxPings = 25;
  while (!online && tries < maxPings) {
    tries++;

    // BuildContext has to be used async here to get the current tries in the message
    // ignore: use_build_context_synchronously
    if (!context.mounted) return;
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardPing(tries),
        type: MsgType.ping);

    final ping = Ping(ip, count: 1, timeout: 5);

    // Wait for the current ping to complete
    await for (final response in ping.stream) {
      if (response.response != null && response.error == null) {
        online = true;
      }
    }
  }
  if (online) {
    yield Message(text: homeWolCardPingSuccess, type: MsgType.online);
  } else {
    yield Message(text: homeWolCardPingFail, type: MsgType.error);
  }
}

/// returns a list of Messages by using the sendWolPackage function
/// accumulates the messages in a list and yields the list after each message
Stream<List<Message>> sendWolAndGetMessages(
    {required BuildContext context, required NetworkDevice device}) async* {
  List<Message> messages = [];
  await for (Message message
      in sendWolPackage(context: context, device: device)) {
    // if last message is ping, replace it with the new one
    if (messages.isNotEmpty &&
        messages.last.type == MsgType.ping &&
        message.type == MsgType.ping) {
      messages.removeLast();
    }
    messages.add(message);
    yield messages;
  }
}

/// ping a list of devices and return their status
Future<bool> pingDevice({required String ipAddress}) async {
  final ping = Ping(ipAddress, count: 1, timeout: 3);

  // Wait for the current ping to complete
  await for (final response in ping.stream) {
    if (response.response != null && response.error == null) {
      return true;
    }
  }
  return false;
}

/// Playground: Test different Discover methods

// void findDevicesMDNS() async {
//   const String name = '_dartobservatory._tcp.local';
//   final MDnsClient client = MDnsClient();
//   // Start the client with default options.
//   await client.start();
//
//   // Get the PTR record for the service.
//   await for (final PtrResourceRecord ptr in client
//       .lookup<PtrResourceRecord>(ResourceRecordQuery.serverPointer(name))) {
//     // Use the domainName from the PTR record to get the SRV record,
//     // which will have the port and local hostname.
//     // Note that duplicate messages may come through, especially if any
//     // other mDNS queries are running elsewhere on the machine.
//     await for (final SrvResourceRecord srv in client.lookup<SrvResourceRecord>(
//         ResourceRecordQuery.service(ptr.domainName))) {
//       // Domain name will be something like "io.flutter.example@some-iphone.local._dartobservatory._tcp.local"
//       final String bundleId =
//           ptr.domainName; //.substring(0, ptr.domainName.indexOf('@'));
//       // print('Dart observatory instance found at '
//       //     '${srv.target}:${srv.port} for "$bundleId".');
//     }
//   }
//   client.stop();
//
//   // print('Done.');
// }
