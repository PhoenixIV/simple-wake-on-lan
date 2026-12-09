import 'dart:async';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'dart:io';
import 'package:wake_on_lan/wake_on_lan.dart';
import 'data.dart';
import 'form_input_formatters.dart';
import 'host_address.dart';
import 'wake_packets.dart';
import 'package:simple_wake_on_lan/l10n/app_localizations.dart';

// Socket based discovery.
const _socketPorts = [445, 135, 3389, 5357, 80, 22];
const _socketHostConcurrency = 40;
const _socketTimeout = Duration(milliseconds: 400);
// ECONNREFUSED on Linux/Android, macOS/iOS and Windows: host answered with RST
const _refusedCodes = [111, 61, 10061];
const _icmpConcurrency = 12;

List<String> _hostsInPrefix(String prefix, int count) =>
    [for (var i = 1; i <= count; i++) '$prefix.$i'];

typedef ReachabilityProbe = Stream<bool> Function(String address);

const _iosIcmpChannel = MethodChannel('simple_wake_on_lan/icmp');
int _nextIcmpRequestId = 0;

/// A cancellable native iOS ping; no response is inconclusive.
Stream<bool> probeIosIcmpHost(String address) {
  final id = _nextIcmpRequestId++;
  var cancelled = false;
  var finished = false;
  late StreamController<bool> controller;
  controller = StreamController<bool>(onListen: () async {
    try {
      final reachable = await _iosIcmpChannel
          .invokeMethod<bool>('probe', {'id': id, 'address': address});
      if (!cancelled) {
        if (reachable == null) {
          throw StateError('ICMP probe returned no result');
        }
        controller.add(reachable);
      }
    } catch (error, stack) {
      if (!cancelled) controller.addError(error, stack);
    } finally {
      finished = true;
      if (!cancelled) await controller.close();
    }
  }, onCancel: () async {
    cancelled = true;
    if (!finished) {
      await _iosIcmpChannel.invokeMethod<void>('cancel', {'id': id});
    }
  });
  return controller.stream;
}

/// A single, cancellable Android ping. A timeout is inconclusive, not offline.
Stream<bool> probeIcmpHost(String address) {
  Process? process;
  var cancelled = false;
  late StreamController<bool> controller;
  controller = StreamController<bool>(onListen: () async {
    try {
      final started =
          await Process.start('ping', ['-c', '1', '-W', '1', address]);
      process = started;
      if (cancelled) {
        started.kill();
        return;
      }
      started.stdout.drain<void>();
      started.stderr.drain<void>();
      final exitCode = await started.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () {
          started.kill();
          return 1;
        },
      );
      if (!cancelled) {
        if (exitCode == 0 || exitCode == 1) {
          controller.add(exitCode == 0);
        } else {
          controller.addError(StateError('ICMP ping failed ($exitCode)'));
        }
      }
    } catch (error, stack) {
      if (!cancelled) controller.addError(error, stack);
    } finally {
      if (!cancelled) await controller.close();
    }
  }, onCancel: () {
    cancelled = true;
    process?.kill();
  });
  return controller.stream;
}

/// Runs the socket scan first, then probes only the remaining addresses.
/// The ICMP implementation is opt-in on Android and iOS.
Stream<NetworkDevice> findDevices(
  String prefix,
  void Function(double) progress, {
  void Function(String ip, Map<int, String> results)? onPortResults,
  Stream<NetworkDevice> Function(void Function(double))? socketScan,
  ReachabilityProbe? icmpProbe,
  bool thorough = false,
  int hostCount = 254,
  int concurrency = _icmpConcurrency,
  List<String>? hosts,
}) {
  final targets = hosts ?? _hostsInPrefix(prefix, hostCount);
  final useIcmp =
      thorough && (icmpProbe != null || Platform.isAndroid || Platform.isIOS);
  final probe =
      icmpProbe ?? (Platform.isIOS ? probeIosIcmpHost : probeIcmpHost);
  final seen = <String>{};
  final active = <StreamSubscription<bool>, Completer<bool>>{};
  StreamSubscription<NetworkDevice>? sockets;
  StreamSubscription<NetworkDevice>? icmpScan;
  final socketDone = Completer<void>();
  final icmpDone = Completer<void>();
  var cancelled = false;
  late StreamController<NetworkDevice> controller;

  Future<void> run() async {
    try {
      final stream = socketScan
              ?.call((v) => progress(v * (useIcmp ? .5 : 1))) ??
          findDevicesBySockets(prefix, (v) => progress(v * (useIcmp ? .5 : 1)),
              onPortResults: onPortResults, hosts: targets);
      sockets = stream.listen((device) {
        if (!cancelled && seen.add(device.ipAddress)) {
          controller.add(device);
        }
      }, onError: (Object error, StackTrace stack) {
        if (!socketDone.isCompleted) socketDone.completeError(error, stack);
      }, onDone: () {
        if (!socketDone.isCompleted) socketDone.complete();
      }, cancelOnError: true);
      await socketDone.future;
      if (cancelled) return;
      if (useIcmp) {
        if (icmpProbe == null && Platform.isAndroid) {
          icmpScan = findDevicesByIcmp(prefix, seen, (value) {
            if (!cancelled) progress(.5 + value * .5);
          }, hosts: targets, concurrency: concurrency)
              .listen((device) {
            if (!cancelled) controller.add(device);
          }, onError: (Object error, StackTrace stack) {
            if (!icmpDone.isCompleted) icmpDone.completeError(error, stack);
          }, onDone: () {
            if (!icmpDone.isCompleted) icmpDone.complete();
          }, cancelOnError: true);
          await icmpDone.future;
        } else {
          var index = 0;
          var completed = 0;
          var lastPercent = 0;
          Future<void> worker() async {
            while (!cancelled && index < targets.length) {
              final address = targets[index++];
              if (!seen.contains(address)) {
                final result = Completer<bool>();
                late StreamSubscription<bool> subscription;
                subscription = probe(address).listen((value) {
                  if (!result.isCompleted) result.complete(value);
                }, onError: (Object error, StackTrace stack) {
                  if (!result.isCompleted) result.completeError(error, stack);
                }, onDone: () {
                  if (!result.isCompleted) result.complete(false);
                });
                active[subscription] = result;
                bool reachable;
                try {
                  reachable = await result.future;
                } finally {
                  active.remove(subscription);
                  await subscription.cancel();
                }
                if (cancelled) return;
                if (reachable && seen.add(address)) {
                  controller.add(NetworkDevice(ipAddress: address));
                }
              }
              if (!cancelled) {
                completed++;
                final percent = completed * 100 ~/ targets.length;
                if (percent != lastPercent) {
                  lastPercent = percent;
                  progress(.5 + .5 * completed / targets.length);
                }
              }
            }
          }

          await Future.wait(List.generate(concurrency, (_) => worker()),
              eagerError: true);
        }
      }
      if (!cancelled) progress(1);
    } catch (error, stack) {
      if (!cancelled) {
        cancelled = true;
        for (final entry in active.entries.toList()) {
          if (!entry.value.isCompleted) entry.value.complete(false);
          entry.key.cancel();
        }
        controller.addError(error, stack);
        await controller.close();
      }
    } finally {
      if (!cancelled) await controller.close();
    }
  }

  controller = StreamController<NetworkDevice>(
      onListen: run,
      onCancel: () async {
        cancelled = true;
        if (!socketDone.isCompleted) socketDone.complete();
        if (!icmpDone.isCompleted) icmpDone.complete();
        final cancellations = <Future<void>>[];
        if (sockets != null) cancellations.add(sockets!.cancel());
        if (icmpScan != null) cancellations.add(icmpScan!.cancel());
        for (final entry in active.entries.toList()) {
          if (!entry.value.isCompleted) entry.value.complete(false);
          cancellations.add(entry.key.cancel());
        }
        await Future.wait(cancellations);
      });
  return controller.stream;
}

/// Runs Android's process-based fallback off the UI isolate.
@visibleForTesting
Stream<NetworkDevice> findDevicesByIcmp(
    String prefix, Set<String> seen, void Function(double) progress,
    {int hostCount = 254,
    int concurrency = _icmpConcurrency,
    List<String>? hosts}) {
  final messages = ReceivePort();
  SendPort? control;
  var cancelled = false;
  late StreamController<NetworkDevice> controller;
  controller = StreamController<NetworkDevice>(onListen: () async {
    messages.listen((message) {
      if (message is SendPort) {
        control = message;
        if (cancelled) {
          control!.send(null);
          messages.close();
        }
      } else if (cancelled) {
        return;
      } else if (message is double) {
        progress(message);
      } else if (message is List && message.length == 2) {
        controller.addError(StateError('ICMP scan failed: ${message[0]}'),
            StackTrace.fromString(message[1]));
        messages.close();
        controller.close();
      } else if (message is List) {
        controller
            .add(NetworkDevice(ipAddress: message[0], hostName: message[1]));
      } else {
        messages.close();
        controller.close();
      }
    });
    try {
      await Isolate.spawn(
        _scanSubnetIcmp,
        [
          messages.sendPort,
          prefix,
          seen.toList(),
          hostCount,
          concurrency,
          hosts
        ],
        onError: messages.sendPort,
      );
    } on Object catch (error, stack) {
      messages.close();
      if (!cancelled) {
        controller.addError(error, stack);
        await controller.close();
      }
    }
  }, onCancel: () {
    cancelled = true;
    if (control != null) {
      control!.send(null);
      messages.close();
    }
  });
  return controller.stream;
}

void _scanSubnetIcmp(List<Object?> args) {
  final output = args[0] as SendPort;
  final prefix = args[1] as String;
  final seen = (args[2] as List).cast<String>().toSet();
  final hostCount = args[3] as int;
  final concurrency = args[4] as int;
  final hosts = (args[5] as List?)?.cast<String>();
  final control = ReceivePort();
  output.send(control.sendPort);
  late StreamSubscription<NetworkDevice> scan;
  scan = findDevices(prefix, (value) {
    output.send((value - .5) * 2);
  },
      thorough: true,
      hostCount: hostCount,
      hosts: hosts,
      concurrency: concurrency,
      socketScan: (_) => const Stream.empty(),
      icmpProbe: (address) => seen.contains(address)
          ? Stream.value(false)
          : probeIcmpHost(address)).listen((device) {
    output.send([device.ipAddress, device.hostName, true]);
  }, onError: (Object error, StackTrace stack) {
    output.send([error.toString(), stack.toString()]);
    control.close();
  }, onDone: () {
    output.send(null);
    control.close();
  }, cancelOnError: true);
  control.listen((_) async {
    await scan.cancel();
    control.close();
  });
}

/// MAC discovery findings: ../../docs/mac-discovery.md.
Stream<NetworkDevice> findDevicesBySockets(
  String networkPrefix,
  void Function(double) progressCallback, {
  void Function(String ip, Map<int, String> results)? onPortResults,
  List<String>? hosts,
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
        } else if (message is List && message.length == 2) {
          controller.addError(StateError('Socket scan failed: ${message[0]}'),
              StackTrace.fromString(message[1]));
          stop();
          controller.close();
        } else if (message is List) {
          onPortResults?.call(message[0], Map<int, String>.from(message[2]));
          controller
              .add(NetworkDevice(ipAddress: message[0], hostName: message[1]));
        } else {
          stop();
          controller.close();
        }
      });
      Isolate spawned;
      try {
        spawned = await Isolate.spawn(_scanSubnetSockets,
            [port.sendPort, hosts ?? _hostsInPrefix(networkPrefix, 254)],
            onError: port.sendPort);
      } on Object catch (error, stack) {
        if (receivePort != null) {
          controller.addError(error, stack);
          stop();
          await controller.close();
        }
        return;
      }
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

/// Returns true on a response and false on a completed, unanswered probe.
/// False indicates no response, not proof that the device is offline.
/// Returns null for socket errors when no ICMP fallback is available.
Future<bool?> deviceReachability(String address,
    {List<int> ports = _socketPorts,
    Future<List<String>> Function(String, List<int>)? socketProbe,
    ReachabilityProbe? icmpProbe,
    Future<List<InternetAddress>> Function(String)? lookupHost}) async {
  var target = address;
  if (InternetAddress.tryParse(address) == null) {
    final addresses = await (lookupHost ?? InternetAddress.lookup)(address)
        .timeout(const Duration(seconds: 2));
    if (addresses.isEmpty) throw SocketException('No address for $address');
    target = addresses
        .firstWhere((a) => a.type == InternetAddressType.IPv4,
            orElse: () => addresses.first)
        .address;
  }
  final results = await (socketProbe ?? probeSocketHost)(target, ports);
  if (results.any((result) => result == 'open' || result == 'refused')) {
    return true;
  }
  if (icmpProbe != null || Platform.isAndroid || Platform.isIOS) {
    final probe =
        icmpProbe ?? (Platform.isIOS ? probeIosIcmpHost : probeIcmpHost);
    return await probe(target).first;
  }
  return results.any((result) => result.startsWith('error')) ? null : false;
}

/// Used by wake polling, where an inconclusive check should be retried.
Future<bool> isDeviceReachable(String address,
    {List<int> ports = _socketPorts,
    Future<List<String>> Function(String, List<int>)? socketProbe,
    ReachabilityProbe? icmpProbe,
    Future<List<InternetAddress>> Function(String)? lookupHost}) async {
  return await deviceReachability(address,
          ports: ports,
          socketProbe: socketProbe,
          icmpProbe: icmpProbe,
          lookupHost: lookupHost) ==
      true;
}

Future<void> _scanSubnetSockets(List<Object?> args) async {
  final sendPort = args[0] as SendPort;
  final hosts = (args[1] as List).cast<String>();
  ui.DartPluginRegistrant.ensureInitialized();

  var nextIndex = 0;
  var done = 0;
  var lastPercent = 0;

  Future<void> worker() async {
    while (nextIndex < hosts.length) {
      final address = hosts[nextIndex++];
      final results = await probeSocketHost(address, _socketPorts);
      if (results.any((r) => r == 'open' || r == 'refused')) {
        final ports = {
          for (var i = 0; i < _socketPorts.length; i++)
            _socketPorts[i]: results[i]
        };
        sendPort.send([address, '', ports]);
      }
      final percent = ++done * 100 ~/ hosts.length;
      if (percent != lastPercent) {
        lastPercent = percent;
        sendPort.send(done / hosts.length);
      }
    }
  }

  await Future.wait(List.generate(_socketHostConcurrency, (_) => worker()));
  sendPort.send(null);
}

/// sends the magic packet to the [device] that should receive a magic wol package in order to get woken up
Stream<Message> sendWolPackage(
    {required BuildContext context,
    required NetworkDevice device,
    @visibleForTesting Future<bool> Function(String)? statusProbe}) async* {
  // Validate correct formatting of ip and mac addresses
  final ip = device.ipAddress;
  final mac = device.macAddress;
  final normalizedMac = normalizeMacAddress(mac);
  final int? port = device.wolPort;
  bool invalid = false;

  if (!isValidHostAddress(ip)) {
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardIp(ip),
        type: MsgType.error);
    invalid = true;
  }

  if (!MACAddress.validate(normalizedMac).state) {
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardMac(mac),
        type: MsgType.error);
    invalid = true;
  }

  final secureOnText = device.secureOnPassword;
  final normalizedSecureOn =
      secureOnText == null ? null : normalizeMacAddress(secureOnText);
  if (normalizedSecureOn != null &&
      !MACAddress.validate(normalizedSecureOn).state) {
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardSecureOn(secureOnText!),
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

  // get localisation string beforehand to avoid using BuildContexts across async gaps
  final homeWolCardSendWolSuccess =
      AppLocalizations.of(context)!.homeWolCardSendWolSuccess(ip);
  final homeWolCardSendWolFail =
      AppLocalizations.of(context)!.homeWolCardSendWolFail(ip);
  final homeWolCardResolveFail =
      AppLocalizations.of(context)!.homeWolCardResolveFail(ip);
  final homeWolCardBroadcastUnavailable =
      AppLocalizations.of(context)!.homeWolCardBroadcastUnavailable;
  final homeWolCardBroadcastOffSubnet =
      AppLocalizations.of(context)!.homeWolCardBroadcastOffSubnet;
  final homeWolCardStatusInfo =
      AppLocalizations.of(context)!.homeWolCardStatusInfo;
  final homeWolCardStatusSuccess =
      AppLocalizations.of(context)!.homeWolCardStatusSuccess;
  final homeWolCardStatusFail =
      AppLocalizations.of(context)!.homeWolCardStatusFail;

  late final InternetAddress target;
  try {
    target = await resolveHostAddress(ip);
  } on SocketException {
    yield Message(text: homeWolCardResolveFail, type: MsgType.error);
    return;
  } on TimeoutException {
    yield Message(text: homeWolCardResolveFail, type: MsgType.error);
    return;
  }

  try {
    final result = await sendWakePackets(
      address: IPAddress(target.address),
      macAddress: MACAddress(normalizedMac),
      port: port!,
      secureOn:
          normalizedSecureOn == null ? null : MACAddress(normalizedSecureOn),
    );
    if (result == BroadcastResult.unavailable) {
      yield Message(text: homeWolCardBroadcastUnavailable);
    } else if (result == BroadcastResult.offSubnet) {
      yield Message(text: homeWolCardBroadcastOffSubnet);
    }
    yield Message(text: homeWolCardSendWolSuccess, type: MsgType.check);
  } on Exception {
    yield Message(text: homeWolCardSendWolFail, type: MsgType.error);
    return;
  }

  yield Message(text: homeWolCardStatusInfo);
  bool online = false;
  int tries = 0;
  const maxChecks = 25;
  const checkInterval = Duration(seconds: 5);
  while (!online && tries < maxChecks) {
    tries++;
    final checkWatch = Stopwatch()..start();

    // BuildContext has to be used async here to get the current tries in the message
    // ignore: use_build_context_synchronously
    if (!context.mounted) return;
    yield Message(
        text: AppLocalizations.of(context)!.homeWolCardStatusCheck(tries),
        type: MsgType.status);

    try {
      online = await (statusProbe ?? isDeviceReachable)(target.address);
    } on StateError catch (error) {
      debugPrint('Device status check failed (${error.runtimeType}).');
      yield Message(text: homeWolCardStatusFail, type: MsgType.error);
      return;
    } on Exception catch (error) {
      debugPrint('Device status check failed (${error.runtimeType}).');
      yield Message(text: homeWolCardStatusFail, type: MsgType.error);
      return;
    }
    if (!online && tries < maxChecks && checkWatch.elapsed < checkInterval) {
      await Future.delayed(checkInterval - checkWatch.elapsed);
    }
  }
  if (online) {
    yield Message(text: homeWolCardStatusSuccess, type: MsgType.online);
  } else {
    yield Message(text: homeWolCardStatusFail, type: MsgType.error);
  }
}

/// returns a list of Messages by using the sendWolPackage function
/// accumulates the messages in a list and yields the list after each message
Stream<List<Message>> sendWolAndGetMessages(
    {required BuildContext context, required NetworkDevice device}) async* {
  List<Message> messages = [];
  await for (Message message
      in sendWolPackage(context: context, device: device)) {
    // Replace the previous status attempt with the latest one.
    if (messages.isNotEmpty &&
        messages.last.type == MsgType.status &&
        message.type == MsgType.status) {
      messages.removeLast();
    }
    messages.add(message);
    yield messages;
  }
}
