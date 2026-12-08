import 'dart:io';

class ArpLookupResult {
  final Map<String, String> addresses;
  final String status;

  const ArpLookupResult(this.addresses, this.status);
}

/// Parses complete, unambiguous IPv4 Ethernet entries from a Linux ARP table.
Map<String, String> parseArpTable(String contents) {
  final addresses = <String, String>{};
  final ambiguous = <String>{};
  final macPattern = RegExp(r'^(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$');
  for (final line in contents.split('\n').skip(1)) {
    final fields = line.trim().split(RegExp(r'\s+'));
    if (fields.length < 6) continue;
    final ip = InternetAddress.tryParse(fields[0]);
    final type = int.tryParse(fields[1]);
    final flags = int.tryParse(fields[2]);
    final mac = fields[3].toLowerCase();
    if (ip == null ||
        ip.type != InternetAddressType.IPv4 ||
        type != 1 ||
        flags == null ||
        flags & 2 == 0 ||
        !macPattern.hasMatch(mac) ||
        mac == '00:00:00:00:00:00' ||
        int.parse(mac.substring(0, 2), radix: 16) & 1 != 0) {
      continue;
    }
    if (addresses.containsKey(fields[0]) && addresses[fields[0]] != mac) {
      addresses.remove(fields[0]);
      ambiguous.add(fields[0]);
    } else if (!ambiguous.contains(fields[0])) {
      addresses[fields[0]] = mac;
    }
  }
  return addresses;
}

/// Reads the local cache only; Android 10+ normally denies access to it.
Future<ArpLookupResult> readArpTable() async {
  if (!Platform.isAndroid && !Platform.isLinux) {
    return const ArpLookupResult({}, 'unsupported on this platform');
  }
  try {
    final contents = await File('/proc/net/arp').readAsString();
    return ArpLookupResult(parseArpTable(contents), 'available');
  } on FileSystemException catch (error) {
    return ArpLookupResult(
        const {}, 'unavailable: ${error.osError?.message ?? error.message}');
  }
}
