import 'dart:async';
import 'dart:io';

/// Validates an IPv4 literal or an ASCII DNS hostname without network access.
bool isValidHostAddress(String value) {
  if (value.isEmpty || RegExp(r'[^A-Za-z0-9.-]').hasMatch(value)) {
    return false;
  }
  if (RegExp(r'^[0-9.]+$').hasMatch(value)) {
    final octets = value.split('.');
    return octets.length == 4 &&
        octets.every((octet) =>
            RegExp(r'^(0|[1-9][0-9]{0,2})$').hasMatch(octet) &&
            int.parse(octet) <= 255);
  }

  final hostname =
      value.endsWith('.') ? value.substring(0, value.length - 1) : value;
  if (hostname.length > 253) return false;
  return hostname.split('.').every((label) =>
      label.isNotEmpty &&
      label.length <= 63 &&
      RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?$').hasMatch(label));
}

typedef HostAddressLookup = Future<List<InternetAddress>> Function(String host);

/// Resolves a validated address to IPv4, or throws a clear error on failure.
/// A literal is returned immediately and never invokes [lookup].
Future<InternetAddress> resolveHostAddress(
  String value, {
  Duration timeout = const Duration(seconds: 5),
  HostAddressLookup? lookup,
}) async {
  if (!isValidHostAddress(value)) {
    throw FormatException('Invalid IPv4 address or hostname', value);
  }
  final literal = InternetAddress.tryParse(value);
  if (literal != null && literal.type == InternetAddressType.IPv4) {
    return literal;
  }
  final resolve = lookup ??
      (String host) =>
          InternetAddress.lookup(host, type: InternetAddressType.IPv4);
  final List<InternetAddress> addresses;
  try {
    addresses = await resolve(value).timeout(timeout);
  } on TimeoutException {
    throw TimeoutException('DNS lookup timed out for $value', timeout);
  } on SocketException catch (error) {
    throw SocketException('DNS lookup failed for $value: ${error.message}');
  }
  for (final address in addresses) {
    if (address.type == InternetAddressType.IPv4) return address;
  }
  throw SocketException('DNS lookup returned no IPv4 address for $value');
}
