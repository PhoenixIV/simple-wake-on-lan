import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'data.dart';

List<int> _tlv(int tag, List<int> value) {
  if (value.length >= 128) throw const FormatException('SNMP value too long');
  return [tag, value.length, ...value];
}

List<int> _integer(int value) {
  final bytes = <int>[];
  do {
    bytes.insert(0, value & 0xff);
    value >>= 8;
  } while (value > 0);
  if (bytes.first & 0x80 != 0) bytes.insert(0, 0);
  return _tlv(2, bytes);
}

List<int> _oid(List<int> components) {
  final bytes = <int>[components[0] * 40 + components[1]];
  for (final component in components.skip(2)) {
    var value = component;
    final encoded = <int>[value & 0x7f];
    while ((value >>= 7) > 0) {
      encoded.insert(0, (value & 0x7f) | 0x80);
    }
    bytes.addAll(encoded);
  }
  return bytes;
}

List<int> buildSnmpGet(int id, List<int> oid) => _tlv(0x30, [
      ..._integer(1),
      ..._tlv(4, ascii.encode('public')),
      ..._tlv(0xa0, [
        ..._integer(id),
        ..._integer(0),
        ..._integer(0),
        ..._tlv(0x30, [
          ..._tlv(0x30, [
            ..._tlv(6, _oid(oid)),
            ..._tlv(5, []),
          ])
        ])
      ])
    ]);

class _BerReader {
  final List<int> bytes;
  int offset = 0;
  _BerReader(this.bytes);

  List<int> read(int tag) {
    if (offset + 2 > bytes.length || bytes[offset++] != tag) {
      throw const FormatException('Unexpected SNMP field');
    }
    var length = bytes[offset++];
    if ((length & 0x80) != 0) {
      final count = length & 0x7f;
      if (count == 0 || count > 2 || offset + count > bytes.length) {
        throw const FormatException('Invalid SNMP length');
      }
      length = 0;
      for (var i = 0; i < count; i++) {
        length = (length << 8) | bytes[offset++];
      }
    }
    if (offset + length > bytes.length) {
      throw const FormatException('Truncated SNMP field');
    }
    final value = bytes.sublist(offset, offset + length);
    offset += length;
    return value;
  }
}

int _readInteger(List<int> value) {
  if (value.isEmpty || value.length > 4 || value.first & 0x80 != 0) {
    throw const FormatException('Invalid SNMP integer');
  }
  return value.fold(0, (result, byte) => (result << 8) | byte);
}

/// Returns the value of the requested OID in a matching SNMP v2c reply.
List<int>? parseSnmpReply(
    List<int> bytes, int id, List<int> oid, int valueTag) {
  try {
    final outer = _BerReader(_BerReader(bytes).read(0x30));
    if (_readInteger(outer.read(2)) != 1 ||
        ascii.decode(outer.read(4)) != 'public') return null;
    final pdu = _BerReader(outer.read(0xa2));
    if (_readInteger(pdu.read(2)) != id ||
        _readInteger(pdu.read(2)) != 0 ||
        _readInteger(pdu.read(2)) != 0) return null;
    final bindings = _BerReader(pdu.read(0x30));
    final binding = _BerReader(bindings.read(0x30));
    final actualOid = binding.read(6);
    final expectedOid = _oid(oid);
    if (actualOid.length != expectedOid.length ||
        !List.generate(actualOid.length, (i) => actualOid[i] == expectedOid[i])
            .every((same) => same)) return null;
    return binding.read(valueTag);
  } on FormatException {
    return null;
  }
}

/// SNMP v2c read-only queries using the common "public" community.
Stream<NetworkDevice> findSnmpMacs(String wifiIp, Iterable<String> hosts,
    {int port = 161,
    Duration wait = const Duration(milliseconds: 900),
    void Function(String)? log}) async* {
  final addresses = hosts.toList();
  final random = Random.secure();
  for (var start = 0; start < addresses.length; start += 32) {
    final batch = addresses.skip(start).take(32);
    final found = await Future.wait(batch.map((address) async {
      final socket = await RawDatagramSocket.bind(InternetAddress(wifiIp), 0);
      Completer<List<int>?>? pending;
      int? expectedId;
      List<int>? expectedOid;
      int? expectedTag;
      final subscription = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        while ((datagram = socket.receive()) != null) {
          if (datagram!.address.address != address ||
              datagram.port != port ||
              pending == null ||
              pending!.isCompleted) continue;
          final value = parseSnmpReply(
              datagram.data, expectedId!, expectedOid!, expectedTag!);
          if (value != null) pending!.complete(value);
        }
      }, onError: (Object error, StackTrace stack) {
        if (pending != null && !pending!.isCompleted) {
          pending!.completeError(error, stack);
        }
      });
      try {
        Future<List<int>?> query(List<int> oid, int tag) async {
          final id = random.nextInt(0x7fffffff);
          final result = Completer<List<int>?>();
          pending = result;
          expectedId = id;
          expectedOid = oid;
          expectedTag = tag;
          try {
            if (socket.send(
                    buildSnmpGet(id, oid), InternetAddress(address), port) ==
                0) {
              throw const SocketException('Could not send SNMP query');
            }
            return await result.future.timeout(wait, onTimeout: () => null);
          } finally {
            pending = null;
          }
        }

        final ip = address.split('.').map(int.parse).toList();
        final index = await query([1, 3, 6, 1, 2, 1, 4, 20, 1, 2, ...ip], 2);
        if (index == null) {
          log?.call('SNMP $address: no IP interface response');
          return null;
        }
        final ifIndex = _readInteger(index);
        if (ifIndex == 0) {
          log?.call('SNMP $address: invalid interface index');
          return null;
        }
        final mac = await query([1, 3, 6, 1, 2, 1, 2, 2, 1, 6, ifIndex], 4);
        if (mac == null ||
            mac.length != 6 ||
            (mac.first & 1) != 0 ||
            mac.every((byte) => byte == 0)) {
          log?.call('SNMP $address: no valid interface MAC');
          return null;
        }
        final formatted =
            mac.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(':');
        log?.call('SNMP $address: $formatted (interface $ifIndex)');
        return NetworkDevice(ipAddress: address, macAddress: formatted);
      } on SocketException catch (error) {
        log?.call('SNMP $address: $error');
        return null;
      } on FormatException catch (error) {
        log?.call('SNMP $address: $error');
        return null;
      } finally {
        await subscription.cancel();
        socket.close();
      }
    }));
    for (final device in found.whereType<NetworkDevice>()) {
      yield device;
    }
  }
}
