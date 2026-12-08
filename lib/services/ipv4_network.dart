/// Returns the local subnet's directed broadcast when [targetAddress] is on
/// that subnet, or null if any input is missing or invalid.
///
/// A /0 mask is deliberately rejected: it cannot establish that a target is
/// local and would produce the limited broadcast address, 255.255.255.255.
/// Point-to-point /31 and host /32 subnets have no directed broadcast.
String? localDirectedBroadcast({
  required String? localAddress,
  required String? subnetMask,
  required String? targetAddress,
}) {
  final local = _parseIpv4(localAddress);
  final mask = _parseIpv4(subnetMask);
  final target = _parseIpv4(targetAddress);
  if (local == null || mask == null || target == null || mask == 0) {
    return null;
  }

  const allBits = 0xffffffff;
  final hostBits = allBits ^ mask;
  if (hostBits < 2 || (hostBits & (hostBits + 1)) != 0) {
    return null;
  }
  if ((local & mask) != (target & mask)) {
    return null;
  }

  final broadcast = (local & mask) | hostBits;
  return [
    (broadcast >> 24) & 255,
    (broadcast >> 16) & 255,
    (broadcast >> 8) & 255,
    broadcast & 255,
  ].join('.');
}

int? _parseIpv4(String? address) {
  if (address == null) return null;
  final octets = address.split('.');
  if (octets.length != 4) return null;

  var result = 0;
  for (final octet in octets) {
    if (!RegExp(r'^(0|[1-9][0-9]{0,2})$').hasMatch(octet)) return null;
    final value = int.parse(octet);
    if (value > 255) return null;
    result = (result << 8) | value;
  }
  return result;
}
