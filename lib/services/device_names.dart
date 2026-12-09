import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'data.dart';

const _netbiosWait = Duration(seconds: 2);

bool _inSubnet(String ip, String prefix) {
  final parts = ip.split('.');
  if (parts.length != 4 || parts.take(3).join('.') != prefix) return false;
  final last = int.tryParse(parts.last);
  return last != null && last > 0 && last < 255;
}

/// Sends queries as targets arrive and listens for [wait] after the last query.
Stream<NetworkDevice> _discoverNames(
    String wifiIp,
    String prefix,
    int port,
    Duration wait,
    Iterable<int>? hostSuffixes,
    Stream<int>? hostSuffixStream,
    List<int> Function(int) buildQuery,
    String? Function(List<int>, int) parseReply,
    String label) {
  if (hostSuffixes != null && hostSuffixStream != null) {
    throw ArgumentError('Specify either hostSuffixes or hostSuffixStream');
  }
  late StreamController<NetworkDevice> controller;
  RawDatagramSocket? socket;
  StreamSubscription<int>? targets;
  Timer? timer;
  var stopped = false;
  var hadTarget = false;
  var targetsDone = false;
  final pendingTargets = <int>[];
  Stopwatch? lastQuery;

  Future<void> stop() async {
    if (stopped) return;
    stopped = true;
    timer?.cancel();
    socket?.close();
    await targets?.cancel();
  }

  Future<void> finish([Object? error, StackTrace? stack]) async {
    if (stopped) return;
    if (error != null) controller.addError(error, stack);
    try {
      await stop();
    } catch (error, stack) {
      controller.addError(error, stack);
    }
    await controller.close();
  }

  void startWait() {
    if (!stopped) {
      final elapsed = lastQuery?.elapsed ?? Duration.zero;
      final remaining = elapsed < wait ? wait - elapsed : Duration.zero;
      timer = Timer(remaining, () => finish());
    }
  }

  void send(int suffix) {
    if (stopped) return;
    hadTarget = true;
    final bound = socket;
    if (bound == null) {
      pendingTargets.add(suffix);
      return;
    }
    try {
      if (bound.send(
              buildQuery(suffix), InternetAddress('$prefix.$suffix'), port) ==
          0) {
        throw SocketException('Could not send $label query');
      }
      lastQuery = Stopwatch()..start();
    } catch (error, stack) {
      finish(error, stack);
    }
  }

  void targetsEnded() {
    targetsDone = true;
    if (stopped) return;
    if (!hadTarget) {
      finish();
    } else if (socket != null) {
      startWait();
    }
  }

  controller = StreamController<NetworkDevice>(
    onListen: () async {
      try {
        if (hostSuffixStream != null) {
          targets = hostSuffixStream.listen(send,
              onError: (Object error, StackTrace stack) => finish(error, stack),
              onDone: targetsEnded);
        }
        final bound = await RawDatagramSocket.bind(InternetAddress(wifiIp), 0);
        if (stopped) {
          bound.close();
          return;
        }
        socket = bound;
        bound.listen((event) {
          if (event != RawSocketEvent.read || stopped) return;
          try {
            Datagram? packet;
            while ((packet = bound.receive()) != null) {
              final datagram = packet!;
              final address = datagram.address.address;
              if (!_inSubnet(address, prefix) || datagram.port != port) {
                continue;
              }
              final last = int.parse(address.split('.').last);
              final name = parseReply(datagram.data, last);
              if (name != null) {
                controller
                    .add(NetworkDevice(ipAddress: address, hostName: name));
              }
            }
          } catch (error, stack) {
            finish(error, stack);
          }
        }, onError: (Object error, StackTrace stack) {
          finish(error, stack);
        });

        if (hostSuffixStream != null) {
          for (final suffix in pendingTargets) {
            if (stopped) break;
            send(suffix);
          }
          pendingTargets.clear();
          if (targetsDone) targetsEnded();
        } else {
          for (final suffix
              in hostSuffixes ?? Iterable.generate(254, (i) => i + 1)) {
            if (stopped) break;
            send(suffix);
          }
          startWait();
        }
      } catch (error, stack) {
        if (!stopped) await finish(error, stack);
      }
    },
    onCancel: stop,
  );
  return controller.stream;
}

/// Queries each address for a NetBIOS node status and its unique workstation name.
/// Specify at most one of [hostSuffixes] and [hostSuffixStream]. When the stream
/// ends, replies are accepted until [wait] after the last query was sent.
Stream<NetworkDevice> findDevicesByNetbios(String wifiIp, String prefix,
    {int port = 137,
    Iterable<int>? hostSuffixes,
    Stream<int>? hostSuffixStream,
    Duration wait = _netbiosWait}) {
  final firstId = Random.secure().nextInt(65536);
  return _discoverNames(
      wifiIp, prefix, port, wait, hostSuffixes, hostSuffixStream, (i) {
    final id = (firstId + i) & 0xffff;
    return <int>[
      id >> 8,
      id & 0xff,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      0,
      32,
      0x43,
      0x4b,
      ...List.filled(30, 0x41),
      0,
      0,
      0x21,
      0,
      1,
    ];
  }, (data, last) => parseNetbiosStatus(data, (firstId + last) & 0xffff),
      'NetBIOS');
}

/// Parses the first unique workstation or server name in an NBSTAT response.
String? parseNetbiosStatus(List<int> data, int expectedId) {
  int word(int offset) => (data[offset] << 8) | data[offset + 1];
  if (data.length < 12 ||
      word(0) != expectedId ||
      (data[2] & 0x80) == 0 ||
      (data[3] & 0x0f) != 0) {
    return null;
  }

  int? skipName(int offset) {
    while (offset < data.length) {
      final length = data[offset++];
      if (length == 0) return offset;
      if ((length & 0xc0) == 0xc0) {
        return offset < data.length ? offset + 1 : null;
      }
      if ((length & 0xc0) != 0 || offset + length > data.length) return null;
      offset += length;
    }
    return null;
  }

  var offset = 12;
  for (var i = 0; i < word(4); i++) {
    final end = skipName(offset);
    if (end == null || end + 4 > data.length) return null;
    offset = end + 4;
  }
  for (var i = 0; i < word(6); i++) {
    final end = skipName(offset);
    if (end == null || end + 10 > data.length) return null;
    final type = word(end);
    final length = word(end + 8);
    final start = end + 10;
    if (start + length > data.length) return null;
    if (type == 0x21 && word(end + 2) == 1 && length >= 1) {
      final count = data[start];
      if (1 + count * 18 > length) return null;
      String? serverName;
      for (var n = 0; n < count; n++) {
        final entry = start + 1 + n * 18;
        final suffix = data[entry + 15];
        final flags = word(entry + 16);
        if ((flags & 0x8000) != 0) continue;
        final name = ascii
            .decode(data.sublist(entry, entry + 15), allowInvalid: true)
            .trim();
        if (name.isEmpty) continue;
        if (suffix == 0) return name;
        if (suffix == 0x20) serverName = name;
      }
      return serverName ?? '';
    }
    offset = start + length;
  }
  return null;
}

/// Asks each address for its own name with a unicast reverse (PTR) DNS query to
/// [port]: 5353 is mDNS, 5355 is LLMNR. Windows hosts commonly answer one of them.
/// Specify at most one of [hostSuffixes] and [hostSuffixStream]. When the stream
/// ends, replies are still accepted for [wait] if it supplied any targets.
Stream<NetworkDevice> findDevicesByUnicastPtr(String wifiIp, String prefix,
    {required int port,
    required String label,
    Iterable<int>? hostSuffixes,
    Stream<int>? hostSuffixStream,
    Duration wait = const Duration(seconds: 2)}) {
  return _discoverNames(wifiIp, prefix, port, wait, hostSuffixes,
      hostSuffixStream, (i) => buildPtrQuery(prefix, i), parsePtrReply, label);
}

/// The query id is the last address octet so replies can be matched to hosts.
List<int> buildPtrQuery(String prefix, int last) {
  final octets = prefix.split('.').reversed.toList();
  final labels = ['$last', ...octets, 'in-addr', 'arpa'];
  return [
    0,
    last,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    0,
    0,
    for (final label in labels) ...[label.length, ...ascii.encode(label)],
    0,
    0,
    12,
    0,
    1,
  ];
}

/// Returns the first PTR target of a response whose id matches [last].
String? parsePtrReply(List<int> data, int last) {
  int word(int offset) => (data[offset] << 8) | data[offset + 1];
  if (data.length < 12 || word(0) != last || (data[2] & 0x80) == 0) return null;

  // Reads a possibly compressed name; returns the name and the offset after it.
  (String, int)? readName(int offset) {
    final labels = <String>[];
    int? end;
    for (var jumps = 0; jumps < 20 && offset < data.length; jumps++) {
      final length = data[offset];
      if (length == 0) return (labels.join('.'), end ?? offset + 1);
      if ((length & 0xc0) == 0xc0) {
        if (offset + 1 >= data.length) return null;
        end ??= offset + 2;
        offset = ((length & 0x3f) << 8) | data[offset + 1];
      } else if ((length & 0xc0) != 0 || offset + 1 + length > data.length) {
        return null;
      } else {
        labels.add(ascii.decode(data.sublist(offset + 1, offset + 1 + length),
            allowInvalid: true));
        offset += 1 + length;
      }
    }
    return null;
  }

  var offset = 12;
  for (var i = 0; i < word(4); i++) {
    final name = readName(offset);
    if (name == null || name.$2 + 4 > data.length) return null;
    offset = name.$2 + 4;
  }
  for (var i = 0; i < word(6); i++) {
    final owner = readName(offset);
    if (owner == null || owner.$2 + 10 > data.length) return null;
    final type = word(owner.$2);
    final length = word(owner.$2 + 8);
    final start = owner.$2 + 10;
    if (start + length > data.length) return null;
    if (type == 12) {
      final target = readName(start);
      if (target == null) return null;
      return target.$1.endsWith('.local')
          ? target.$1.substring(0, target.$1.length - 6)
          : target.$1;
    }
    offset = start + length;
  }
  return null;
}
