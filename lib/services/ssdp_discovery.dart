import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import 'device_types.dart';

class SsdpDetails {
  const SsdpDetails(
      {required this.address,
      required this.name,
      required this.manufacturer,
      required this.model,
      required this.deviceType});

  final String address;
  final String name;
  final String manufacturer;
  final String model;
  final String deviceType;
}

String _clean(String value) =>
    value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();

/// Only fetch literal IPv4 addresses belonging to the responding device.
Uri? ssdpLocation(String response, String sender) {
  final lines = const LineSplitter().convert(response);
  if (lines.isEmpty ||
      !RegExp(r'^HTTP/1\.[01] 200(?:\s|$)', caseSensitive: false)
          .hasMatch(lines.first)) {
    return null;
  }
  final locations = <String>[];
  for (final line in lines.skip(1)) {
    final colon = line.indexOf(':');
    if (colon > 0 &&
        line.substring(0, colon).trim().toLowerCase() == 'location') {
      locations.add(line.substring(colon + 1).trim());
    }
  }
  if (locations.length != 1) return null;
  if (locations.single.length > 2048) return null;
  final uri = Uri.tryParse(locations.single);
  final address = InternetAddress.tryParse(sender);
  if (uri == null ||
      address?.type != InternetAddressType.IPv4 ||
      uri.scheme != 'http' ||
      uri.host != sender ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      !uri.hasAuthority ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  return uri;
}

SsdpDetails? parseSsdpDescription(String address, String xml) {
  // UPnP descriptions do not need a DTD or its entity declarations.
  if (RegExp(r'<!DOCTYPE', caseSensitive: false).hasMatch(xml)) return null;
  final document = XmlDocument.parse(xml);
  if (document.rootElement.name.local != 'root') return null;
  final roots = document.rootElement.childElements
      .where((element) => element.name.local == 'device');
  if (roots.isEmpty) return null;
  final root = roots.first;
  String field(String key) {
    final elements = root.childElements.where((e) => e.name.local == key);
    if (elements.isEmpty) return '';
    final value = _clean(elements.first.innerText);
    return value.length > 160 ? '' : value;
  }

  return SsdpDetails(
    address: address,
    name: field('friendlyName'),
    manufacturer: field('manufacturer'),
    model: field('modelName'),
    deviceType: field('deviceType'),
  );
}

int _nameScore(SsdpDetails details) {
  final name = details.name.toLowerCase();
  if (name.isEmpty) return -100;
  var score = 20;
  if (name.contains('#') || name.contains('%')) score -= 15;
  if (RegExp(r'media\s*server|internetgatewaydevice|service|renderer')
      .hasMatch(name)) {
    score -= 20;
  }
  if (details.model.isNotEmpty && name.contains(details.model.toLowerCase())) {
    score += 5;
  }
  if (RegExp(r'\b(router|gateway|bridge|printer|fritz!box)\b').hasMatch(name)) {
    score += 5;
  }
  return score;
}

/// Stable ordering regardless of response or HTTP completion order.
SsdpDetails betterSsdpDetails(SsdpDetails a, SsdpDetails b) {
  final score = _nameScore(a).compareTo(_nameScore(b));
  if (score != 0) return score > 0 ? a : b;
  String key(SsdpDetails d) =>
      [d.name, d.manufacturer, d.model, d.deviceType].join('\u0000');
  return key(a).compareTo(key(b)) <= 0 ? a : b;
}

String discoveryName(String hostname, SsdpDetails? details) {
  if (details == null || _nameScore(details) < 10) return hostname;
  final host = hostname.trim();
  final opaque = host.isEmpty ||
      RegExp(r'^[0-9a-f]{8,}$', caseSensitive: false).hasMatch(host) ||
      RegExp(r'^(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}$', caseSensitive: false)
          .hasMatch(host) ||
      RegExp(r'^(?:unknown|android|device|host)[-_]?[0-9a-f]{6,}(?:\.local)?$',
              caseSensitive: false)
          .hasMatch(host);
  if (!opaque) return hostname;
  return details.name
      .replaceAll(RegExp(r'#NAME#', caseSensitive: false), '')
      .trim();
}

String guessDiscoveryType(String hostname, SsdpDetails? details) {
  final type = details?.deviceType.toLowerCase() ?? '';
  if (type.contains('internetgatewaydevice') ||
      RegExp(r'\b(router|gateway)\b').hasMatch(type)) {
    return DeviceTypes.router;
  }
  if (type.contains('printer')) return DeviceTypes.printer;
  if (type.contains('mediarenderer')) return DeviceTypes.tv;
  final evidence = '${details?.name ?? ''} ${details?.model ?? ''} '
          '${details?.manufacturer ?? ''} $hostname'
      .toLowerCase();
  if (RegExp(r'\b(router|gateway|fritz!box)\b').hasMatch(evidence)) {
    return DeviceTypes.router;
  }
  if (RegExp(r'\bprinter\b').hasMatch(evidence)) return DeviceTypes.printer;
  if (RegExp(r'\bbridge\b').hasMatch(evidence)) return DeviceTypes.iot;
  if (RegExp(r'\blaptop\b').hasMatch(evidence)) return DeviceTypes.laptop;
  return DeviceTypes.generic;
}

/// Bounded, best-effort enrichment only; this never emits discovered hosts.
Stream<SsdpDetails> discoverSsdp(String localIp, Set<String> allowedHosts) {
  late StreamController<SsdpDetails> controller;
  RawDatagramSocket? socket;
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..findProxy = (_) => 'DIRECT';
  final seen = <String>{};
  final perHost = <String, int>{};
  final pending = <(String, Uri)>[];
  var active = 0;
  var listening = true;
  var cancelled = false;
  Timer? timer;
  Timer? deadline;

  void closeWhenDone() {
    if (!cancelled && !listening && active == 0 && pending.isEmpty) {
      client.close(force: true);
      deadline?.cancel();
      controller.close();
    }
  }

  late void Function() drain;
  Future<void> fetch(String address, Uri uri) async {
    try {
      final request =
          await client.getUrl(uri).timeout(const Duration(seconds: 2));
      request.followRedirects = false;
      final response =
          await request.close().timeout(const Duration(seconds: 2));
      if (response.statusCode != 200 || response.contentLength > 65536) return;
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 2))) {
        if (bytes.length + chunk.length > 65536) return;
        bytes.addAll(chunk);
      }
      if (cancelled) return;
      final details = parseSsdpDescription(address, utf8.decode(bytes));
      if (details != null) controller.add(details);
    } catch (_) {
      // SSDP is optional and responses are untrusted.
    } finally {
      active--;
      drain();
    }
  }

  drain = () {
    while (!cancelled && active < 4 && pending.isNotEmpty) {
      final item = pending.removeAt(0);
      active++;
      fetch(item.$1, item.$2);
    }
    closeWhenDone();
  };
  controller = StreamController<SsdpDetails>(onListen: () async {
    try {
      final bound = await RawDatagramSocket.bind(InternetAddress(localIp), 0);
      if (cancelled) {
        bound.close();
        return;
      }
      socket = bound;
      bound.multicastHops = 1;
      bound.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? packet;
        while ((packet = bound.receive()) != null) {
          final datagram = packet!;
          final address = datagram.address.address;
          if (!allowedHosts.contains(address) || datagram.data.length > 8192) {
            continue;
          }
          final uri = ssdpLocation(
              latin1.decode(datagram.data, allowInvalid: true), address);
          if (uri == null ||
              seen.length >= 64 ||
              (perHost[address] ?? 0) >= 8 ||
              !seen.add(uri.toString())) {
            continue;
          }
          perHost[address] = (perHost[address] ?? 0) + 1;
          pending.add((address, uri));
          drain();
        }
      });
      const request = 'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 2\r\nST: ssdp:all\r\n\r\n';
      bound.send(
          ascii.encode(request), InternetAddress('239.255.255.250'), 1900);
      deadline = Timer(const Duration(seconds: 5), () {
        listening = false;
        pending.clear();
        bound.close();
        client.close(force: true);
        drain();
      });
      timer = Timer(const Duration(seconds: 3), () {
        listening = false;
        bound.close();
        drain();
      });
    } catch (_) {
      listening = false;
      socket?.close();
      drain();
    }
  }, onCancel: () {
    cancelled = true;
    timer?.cancel();
    deadline?.cancel();
    pending.clear();
    socket?.close();
    client.close(force: true);
  });
  return controller.stream;
}
