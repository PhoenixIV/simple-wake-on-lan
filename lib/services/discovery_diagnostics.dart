import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';
import 'package:xml/xml.dart';

import 'data.dart';
import 'device_names.dart';
import 'windows_names.dart';

typedef DiagnosticOutput = void Function(String message);

/// Runs every existing name lookup independently, even if another has succeeded.
Future<void> runNameDiagnostics(
    String wifiIp, List<String> addresses, DiagnosticOutput output) async {
  final prefix = wifiIp.substring(0, wifiIp.lastIndexOf('.'));
  final suffixes = addresses
      .where((ip) => ip.startsWith('$prefix.'))
      .map((ip) => int.tryParse(ip.split('.').last))
      .whereType<int>()
      .where((i) => i > 0 && i < 255)
      .toSet()
      .toList();

  Future<void> streamMethod(String name, Stream<NetworkDevice> stream) async {
    var count = 0;
    try {
      await for (final device in stream) {
        if (device.hostName.isNotEmpty) {
          output('$name | ${device.ipAddress} | name=${device.hostName}');
          count++;
        }
      }
      output('$name | complete | $count response(s)');
    } catch (error) {
      output('$name | error | $error');
    }
  }

  Future<void> hostMethod(
      String name, Future<String?> Function(String) lookup) async {
    var count = 0;
    var next = 0;
    Future<void> worker() async {
      while (next < addresses.length) {
        final ip = addresses[next++];
        try {
          final value = await lookup(ip);
          if (value != null && value.isNotEmpty && value != ip) {
            output('$name | $ip | name=$value');
            count++;
          }
        } on SocketException {
          // A host not answering this optional protocol is expected.
        } on TimeoutException {
          // A host not answering this optional protocol is expected.
        } on FormatException catch (error) {
          output('$name | $ip | invalid response: ${error.message}');
        } catch (error) {
          output('$name | $ip | error: $error');
        }
      }
    }

    await Future.wait(List.generate(8, (_) => worker()));
    output('$name | complete | $count response(s)');
  }

  await Future.wait([
    streamMethod('NetBIOS',
        findDevicesByNetbios(wifiIp, prefix, hostSuffixes: suffixes)),
    streamMethod(
        'mDNS unicast PTR',
        findDevicesByUnicastPtr(wifiIp, prefix,
            port: 5353, label: 'mDNS', hostSuffixes: suffixes)),
    streamMethod(
        'LLMNR PTR',
        findDevicesByUnicastPtr(wifiIp, prefix,
            port: 5355, label: 'LLMNR', hostSuffixes: suffixes)),
    hostMethod(
        'Reverse DNS',
        (ip) async => (await InternetAddress(ip)
                .reverse()
                .timeout(const Duration(seconds: 2)))
            .host),
    hostMethod('Windows RPC', (ip) => lookupWindowsRpcName(ip)),
  ]);
}

const diagnosticServiceTypes = [
  '_http._tcp.local',
  '_https._tcp.local',
  '_ssh._tcp.local',
  '_smb._tcp.local',
  '_device-info._tcp.local',
  '_airplay._tcp.local',
  '_raop._tcp.local',
  '_googlecast._tcp.local',
  '_ipp._tcp.local',
  '_printer._tcp.local',
];

Future<void> runMdnsDiagnostics(DiagnosticOutput output) async {
  final client = MDnsClient();
  var count = 0;
  final tasks = <Future<void>>[];
  final seen = <String>{};
  try {
    await client.start();
    Future<void> resolve(String type, PtrResourceRecord ptr) async {
      try {
        await for (final srv in client.lookup<SrvResourceRecord>(
            ResourceRecordQuery.service(ptr.domainName),
            timeout: const Duration(seconds: 2))) {
          output('mDNS service | ${ptr.domainName} | host=${srv.target} '
              '| port=${srv.port}');
          await for (final ip in client.lookup<IPAddressResourceRecord>(
              ResourceRecordQuery.addressIPv4(srv.target),
              timeout: const Duration(seconds: 2))) {
            output('mDNS service | ${ip.address.address} | '
                'host=${srv.target} | instance=${ptr.domainName} | type=$type');
            count++;
          }
        }
      } catch (error) {
        output('mDNS service | ${ptr.domainName} | error: $error');
      }
    }

    await Future.wait(diagnosticServiceTypes.map((type) async {
      await for (final ptr in client.lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer(type),
          timeout: const Duration(seconds: 3))) {
        if (seen.length < 100 && seen.add('$type|${ptr.domainName}')) {
          output('mDNS service | instance=${ptr.domainName} | type=$type');
          tasks.add(resolve(type, ptr));
        }
      }
    }));
    await Future.wait(tasks);
    output('mDNS service | complete | $count response(s)');
  } catch (error) {
    output('mDNS service | error | $error');
  } finally {
    client.stop();
  }
}

/// Accept only a plain HTTP URL on the device that sent the SSDP response.
Uri? ssdpDescriptionUri(String response, String sender) {
  final match = RegExp(r'^location\s*:\s*(\S+)\s*$',
          caseSensitive: false, multiLine: true)
      .firstMatch(response.replaceAll('\r', ''));
  final uri = match == null ? null : Uri.tryParse(match.group(1)!);
  if (uri == null ||
      uri.scheme != 'http' ||
      uri.host != sender ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

Map<String, String> parseUpnpDescription(String xml) {
  final document = XmlDocument.parse(xml);
  final result = <String, String>{};
  for (final element in document.descendants.whereType<XmlElement>()) {
    final name = element.name.local;
    if (const {'friendlyName', 'manufacturer', 'modelName', 'modelNumber'}
        .contains(name)) {
      final value = element.innerText.trim();
      if (value.isNotEmpty) result.putIfAbsent(name, () => value);
    }
  }
  return result;
}

Future<void> runSsdpDiagnostics(String wifiIp, DiagnosticOutput output,
    {InternetAddress? targetAddress,
    int targetPort = 1900,
    Duration wait = const Duration(seconds: 3)}) async {
  RawDatagramSocket? socket;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  final requests = <Future<void>>[];
  final seen = <String>{};
  final withoutLocation = <String>{};
  var count = 0;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress(wifiIp), 0);
    const request = 'M-SEARCH * HTTP/1.1\r\n'
        'HOST: 239.255.255.250:1900\r\n'
        'MAN: "ssdp:discover"\r\n'
        'MX: 2\r\nST: ssdp:all\r\n\r\n';
    if (socket.send(ascii.encode(request),
            targetAddress ?? InternetAddress('239.255.255.250'), targetPort) ==
        0) {
      throw const SocketException('Could not send SSDP query');
    }
    final finished = Completer<void>();
    final prefix = wifiIp.substring(0, wifiIp.lastIndexOf('.'));

    Future<void> fetch(Uri uri, String ip) async {
      try {
        final req =
            await client.getUrl(uri).timeout(const Duration(seconds: 2));
        req.followRedirects = false;
        final response = await req.close().timeout(const Duration(seconds: 2));
        if (response.statusCode != 200) {
          output('SSDP | $ip | HTTP ${response.statusCode}');
          return;
        }
        Future<List<int>> readBody() async {
          final bytes = <int>[];
          await for (final chunk in response) {
            bytes.addAll(chunk);
            if (bytes.length > 65536) {
              throw const FormatException('UPnP description exceeds 64 KiB');
            }
          }
          return bytes;
        }

        final bytes = await readBody().timeout(const Duration(seconds: 3));
        final fields = parseUpnpDescription(utf8.decode(bytes));
        output(
            'SSDP | $ip | ${fields.isEmpty ? "no description fields" : fields}');
        count++;
      } catch (error) {
        output('SSDP | $ip | description error: $error');
      }
    }

    final subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? packet;
      while ((packet = socket!.receive()) != null) {
        final ip = packet!.address.address;
        if (!ip.startsWith('$prefix.')) continue;
        final uri = ssdpDescriptionUri(
            utf8.decode(packet.data, allowMalformed: true), ip);
        if (uri != null && seen.length < 64 && seen.add(uri.toString())) {
          requests.add(fetch(uri, ip));
        } else if (uri == null && withoutLocation.add(ip)) {
          output('SSDP | $ip | response without an eligible LOCATION');
        }
      }
    }, onError: (Object error, StackTrace stack) {
      if (!finished.isCompleted) finished.completeError(error, stack);
    });
    final timer = Timer(wait, () {
      if (!finished.isCompleted) finished.complete();
    });
    try {
      await finished.future;
    } finally {
      timer.cancel();
      await subscription.cancel();
    }
    await Future.wait(requests);
    output('SSDP | complete | $count description(s)');
  } catch (error) {
    output('SSDP | error | $error');
  } finally {
    socket?.close();
    client.close(force: true);
  }
}
