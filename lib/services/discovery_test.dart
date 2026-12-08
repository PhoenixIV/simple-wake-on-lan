import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import 'data.dart';

const _wsdNamespace = 'http://schemas.xmlsoap.org/ws/2005/04/discovery';
const _addressingNamespace = 'http://schemas.xmlsoap.org/ws/2004/08/addressing';
const _wsdWait = Duration(seconds: 4);
const _netbiosWait = Duration(seconds: 2);

String _envelope(String action, String to, String body) => '''
<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope"
 xmlns:a="$_addressingNamespace" xmlns:d="$_wsdNamespace">
 <s:Header><a:Action>$action</a:Action><a:MessageID>urn:uuid:${const Uuid().v4()}</a:MessageID>
 <a:To>${XmlText(to).toXmlString()}</a:To></s:Header><s:Body>$body</s:Body>
</s:Envelope>''';

/// WS-Discovery replies are unicast to the ephemeral sending socket.
Stream<NetworkDevice> findDevicesByWsDiscovery(String wifiIp, String prefix,
    {InternetAddress? probeTarget,
    int probePort = 3702,
    Duration wait = _wsdWait,
    void Function(String)? log}) {
  late StreamController<NetworkDevice> controller;
  RawDatagramSocket? socket;
  Timer? timer;
  final clients = <HttpClient>{};
  final pending = <Future<void>>[];
  final seen = <String>{};
  var stopped = false;

  void stop() {
    stopped = true;
    timer?.cancel();
    socket?.close();
    for (final client in clients.toList()) {
      client.close(force: true);
    }
  }

  controller = StreamController<NetworkDevice>(
    onListen: () async {
      try {
        final bound = await RawDatagramSocket.bind(InternetAddress(wifiIp), 0);
        if (stopped) {
          bound.close();
          return;
        }
        socket = bound;
        final id = 'urn:uuid:${const Uuid().v4()}';
        final probe = '''
<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope"
 xmlns:a="$_addressingNamespace" xmlns:d="$_wsdNamespace">
 <s:Header><a:Action>$_wsdNamespace/Probe</a:Action>
 <a:MessageID>$id</a:MessageID>
 <a:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</a:To>
 <a:ReplyTo><a:Address>$_addressingNamespace/role/anonymous</a:Address></a:ReplyTo>
 </s:Header><s:Body><d:Probe/></s:Body>
</s:Envelope>''';
        bound.listen((event) {
          if (event != RawSocketEvent.read || stopped) return;
          Datagram? packet;
          while ((packet = bound.receive()) != null) {
            final datagram = packet!;
            final address = datagram.address.address;
            if (!_inSubnet(address, prefix) || seen.contains(address)) continue;
            final match = parseWsDiscoveryReply(datagram.data, id, address);
            if (match == null) {
              log?.call(
                  'WS $address: ignored ${datagram.data.length} byte reply '
                  '(not a match for our probe)');
              continue;
            }
            log?.call('WS $address: ProbeMatch endpoint=${match.endpoint} '
                'metadata=${match.metadataUrl}');
            seen.add(address);
            controller.add(NetworkDevice(ipAddress: address));
            if (match.endpoint != null && match.metadataUrl != null) {
              final future = _readWsName(match, clients, log).then((name) {
                log?.call('WS $address: metadata name="$name"');
                if (!stopped && name.isNotEmpty) {
                  controller
                      .add(NetworkDevice(ipAddress: address, hostName: name));
                }
              });
              pending.add(future);
            }
          }
        }, onError: (Object error, StackTrace stack) {
          if (!stopped) {
            controller.addError(error, stack);
            stop();
            controller.close();
          }
        });
        if (bound.send(utf8.encode(probe),
                probeTarget ?? InternetAddress('239.255.255.250'), probePort) ==
            0) {
          throw const SocketException('Could not send WS-Discovery probe');
        }
        timer = Timer(wait, () async {
          socket?.close();
          await Future.wait(pending);
          if (!stopped) {
            stop();
            await controller.close();
          }
        });
      } on SocketException catch (error, stack) {
        if (!stopped) {
          controller.addError(error, stack);
          stop();
          await controller.close();
        }
      }
    },
    onCancel: stop,
  );
  return controller.stream;
}

bool _inSubnet(String ip, String prefix) {
  final parts = ip.split('.');
  if (parts.length != 4 || parts.take(3).join('.') != prefix) return false;
  final last = int.tryParse(parts.last);
  return last != null && last > 0 && last < 255;
}

class WsDiscoveryMatch {
  final String? endpoint;
  final Uri? metadataUrl;
  WsDiscoveryMatch(this.endpoint, this.metadataUrl);
}

/// Returns only responses to this probe, with metadata restricted to the sender.
WsDiscoveryMatch? parseWsDiscoveryReply(
    List<int> bytes, String messageId, String sender) {
  try {
    final document = XmlDocument.parse(utf8.decode(bytes));
    final relates =
        document.findAllElements('RelatesTo', namespace: _addressingNamespace);
    if (!relates.any((e) => e.innerText.trim() == messageId)) return null;
    final matches =
        document.findAllElements('ProbeMatch', namespace: _wsdNamespace);
    if (matches.isEmpty) return null;
    final match = matches.first;
    final addresses =
        match.findAllElements('Address', namespace: _addressingNamespace);
    final endpoint =
        addresses.isEmpty ? null : addresses.first.innerText.trim();
    final xaddrs = match.findAllElements('XAddrs', namespace: _wsdNamespace);
    if (xaddrs.isNotEmpty) {
      for (final value in xaddrs.first.innerText.trim().split(RegExp(r'\s+'))) {
        final uri = Uri.tryParse(value);
        if (uri != null &&
            uri.scheme == 'http' &&
            uri.host == sender &&
            uri.userInfo.isEmpty) {
          return WsDiscoveryMatch(endpoint, uri);
        }
      }
    }
    return WsDiscoveryMatch(endpoint, null);
  } on XmlParserException {
    return null;
  } on FormatException {
    return null;
  }
}

String parseWsMetadataName(String xml) {
  final document = XmlDocument.parse(xml);
  for (final element in document.descendants.whereType<XmlElement>()) {
    if (element.name.local == 'Computer') {
      final name = element.innerText.trim().split('/').first.trim();
      if (name.isNotEmpty) return name;
    }
  }
  for (final element in document.descendants.whereType<XmlElement>()) {
    if (element.name.local == 'FriendlyName' &&
        element.innerText.trim().isNotEmpty) {
      return element.innerText.trim();
    }
  }
  return '';
}

Future<String> _readWsName(WsDiscoveryMatch match, Set<HttpClient> clients,
    void Function(String)? log) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  clients.add(client);
  try {
    final request = await client
        .postUrl(match.metadataUrl!)
        .timeout(const Duration(seconds: 2));
    request.followRedirects = false;
    request.headers.contentType =
        ContentType('application', 'soap+xml', charset: 'utf-8');
    request.write(_envelope(
        'http://schemas.xmlsoap.org/ws/2004/09/transfer/Get',
        match.endpoint!,
        ''));
    final response = await request.close().timeout(const Duration(seconds: 2));
    if (response.statusCode != 200) {
      log?.call('WS-Discovery metadata returned HTTP ${response.statusCode}');
      return '';
    }
    final bytes =
        await _readMetadataBytes(response).timeout(const Duration(seconds: 2));
    return parseWsMetadataName(utf8.decode(bytes));
  } on SocketException catch (error) {
    log?.call('WS-Discovery metadata unavailable: $error');
    return '';
  } on HttpException catch (error) {
    log?.call('WS-Discovery metadata unavailable: $error');
    return '';
  } on TimeoutException catch (error) {
    log?.call('WS-Discovery metadata unavailable: $error');
    return '';
  } on StateError catch (error) {
    log?.call('WS-Discovery metadata unavailable: $error');
    return '';
  } on FormatException catch (error) {
    log?.call('Invalid WS-Discovery metadata: $error');
    return '';
  } finally {
    clients.remove(client);
    client.close(force: true);
  }
}

Future<List<int>> _readMetadataBytes(HttpClientResponse response) async {
  final bytes = <int>[];
  await for (final chunk in response) {
    bytes.addAll(chunk);
    if (bytes.length > 65536) {
      throw const FormatException('Metadata exceeds 64 KiB');
    }
  }
  return bytes;
}

/// Queries each address for a NetBIOS node status, name and possible MAC.
Stream<NetworkDevice> findDevicesByNetbios(String wifiIp, String prefix,
    {int port = 137,
    Iterable<int>? hostSuffixes,
    Duration wait = _netbiosWait,
    void Function(String)? log}) {
  late StreamController<NetworkDevice> controller;
  RawDatagramSocket? socket;
  Timer? timer;
  var stopped = false;
  final firstId = Random.secure().nextInt(65536);

  void stop() {
    stopped = true;
    timer?.cancel();
    socket?.close();
  }

  controller = StreamController<NetworkDevice>(
    onListen: () async {
      try {
        final bound = await RawDatagramSocket.bind(InternetAddress(wifiIp), 0);
        if (stopped) {
          bound.close();
          return;
        }
        socket = bound;
        bound.listen((event) {
          if (event != RawSocketEvent.read || stopped) return;
          Datagram? packet;
          while ((packet = bound.receive()) != null) {
            final datagram = packet!;
            final address = datagram.address.address;
            if (!_inSubnet(address, prefix) || datagram.port != port) continue;
            final last = int.parse(address.split('.').last);
            final status =
                parseNetbiosStatus(datagram.data, (firstId + last) & 0xffff);
            log?.call(
                'NetBIOS $address: ${status == null ? "unparsable reply" : 'name="${status.name}" MAC="${status.macAddress}"'}');
            if (status != null) {
              controller.add(NetworkDevice(
                  ipAddress: address,
                  hostName: status.name,
                  macAddress: status.macAddress));
            }
          }
        }, onError: (Object error, StackTrace stack) {
          if (!stopped) {
            controller.addError(error, stack);
            stop();
            controller.close();
          }
        });
        for (final i in hostSuffixes ?? Iterable.generate(254, (i) => i + 1)) {
          final id = (firstId + i) & 0xffff;
          final query = <int>[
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
          if (bound.send(query, InternetAddress('$prefix.$i'), port) == 0) {
            throw const SocketException('Could not send NetBIOS query');
          }
        }
        timer = Timer(wait, () {
          stop();
          controller.close();
        });
      } on SocketException catch (error, stack) {
        if (!stopped) {
          controller.addError(error, stack);
          stop();
          await controller.close();
        }
      }
    },
    onCancel: stop,
  );
  return controller.stream;
}

class NetbiosStatus {
  final String name;
  final String macAddress;

  const NetbiosStatus(this.name, this.macAddress);
}

/// Parses the name and optional unit ID from an NBSTAT response.
NetbiosStatus? parseNetbiosStatus(List<int> data, int expectedId) {
  int word(int offset) => (data[offset] << 8) | data[offset + 1];
  if (data.length < 12 ||
      word(0) != expectedId ||
      (data[2] & 0x80) == 0 ||
      (data[3] & 0x0f) != 0) return null;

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
      String? workstationName;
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
        if (suffix == 0 && workstationName == null) workstationName = name;
        if (suffix == 0x20) serverName = name;
      }
      final unitId = start + 1 + count * 18;
      var macAddress = '';
      if (unitId + 6 <= start + length) {
        final bytes = data.sublist(unitId, unitId + 6);
        if ((bytes.first & 1) == 0 && bytes.any((byte) => byte != 0)) {
          macAddress = bytes
              .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
              .join(':');
        }
      }
      return NetbiosStatus(workstationName ?? serverName ?? '', macAddress);
    }
    offset = start + length;
  }
  return null;
}

/// Asks each address for its own name with a unicast reverse (PTR) DNS query to
/// [port]: 5353 is mDNS, 5355 is LLMNR. Windows hosts commonly answer one of them.
Stream<NetworkDevice> findDevicesByUnicastPtr(String wifiIp, String prefix,
    {required int port,
    required String label,
    Iterable<int>? hostSuffixes,
    Duration wait = const Duration(seconds: 2),
    void Function(String)? log}) {
  late StreamController<NetworkDevice> controller;
  RawDatagramSocket? socket;
  Timer? timer;
  var stopped = false;

  void stop() {
    stopped = true;
    timer?.cancel();
    socket?.close();
  }

  controller = StreamController<NetworkDevice>(
    onListen: () async {
      try {
        final bound = await RawDatagramSocket.bind(InternetAddress(wifiIp), 0);
        if (stopped) {
          bound.close();
          return;
        }
        socket = bound;
        bound.listen((event) {
          if (event != RawSocketEvent.read || stopped) return;
          Datagram? packet;
          while ((packet = bound.receive()) != null) {
            final datagram = packet!;
            final address = datagram.address.address;
            if (!_inSubnet(address, prefix) || datagram.port != port) continue;
            final last = int.parse(address.split('.').last);
            final name = parsePtrReply(datagram.data, last);
            log?.call('$label $address: '
                '${name == null ? "reply without name" : 'name="$name"'}');
            if (name != null) {
              controller.add(NetworkDevice(ipAddress: address, hostName: name));
            }
          }
        }, onError: (Object error, StackTrace stack) {
          if (!stopped) {
            controller.addError(error, stack);
            stop();
            controller.close();
          }
        });
        for (final i in hostSuffixes ?? Iterable.generate(254, (i) => i + 1)) {
          final query = buildPtrQuery(prefix, i);
          if (bound.send(query, InternetAddress('$prefix.$i'), port) == 0) {
            throw SocketException('Could not send $label query');
          }
        }
        timer = Timer(wait, () {
          stop();
          controller.close();
        });
      } on SocketException catch (error, stack) {
        if (!stopped) {
          controller.addError(error, stack);
          stop();
          await controller.close();
        }
      }
    },
    onCancel: stop,
  );
  return controller.stream;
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
