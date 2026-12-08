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

/// The block a discovery sweep covers: every usable address of the subnet
/// [localAddress] sits on, so a /23 is swept in full instead of just the
/// local /24, plus its CIDR notation. The block is clamped to /22 (1022
/// hosts) at the widest and /30 at the narrowest; a missing or malformed mask
/// falls back to the /24 the sweep always assumed. Null when [localAddress]
/// is not an IPv4 address.
({String cidr, List<String> hosts})? discoveryBlock({
  required String? localAddress,
  required String? subnetMask,
}) {
  final local = _parseIpv4(localAddress);
  if (local == null) return null;

  var prefix = 24;
  final mask = _parseIpv4(subnetMask);
  if (mask != null) {
    final hostBits = 0xffffffff ^ mask;
    // A valid mask is contiguous ones followed by zeros.
    if ((hostBits & (hostBits + 1)) == 0) {
      prefix = 32 - hostBits.bitLength;
    }
  }
  prefix = prefix.clamp(22, 30);

  final network = local & ((0xffffffff << (32 - prefix)) & 0xffffffff);
  final count = (1 << (32 - prefix)) - 2;

  String format(int value) => [
        (value >> 24) & 255,
        (value >> 16) & 255,
        (value >> 8) & 255,
        value & 255,
      ].join('.');

  return (
    cidr: '${format(network)}/$prefix',
    hosts: [for (var i = 1; i <= count; i++) format(network + i)],
  );
}
