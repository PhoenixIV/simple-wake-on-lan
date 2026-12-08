import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'arp_lookup.dart';

typedef _SocketNative = Int32 Function(Int32, Int32, Int32);
typedef _SocketDart = int Function(int, int, int);
typedef _SendNative = IntPtr Function(Int32, Pointer<Void>, IntPtr, Int32);
typedef _SendDart = int Function(int, Pointer<Void>, int, int);
typedef _PollNative = Int32 Function(Pointer<Void>, UintPtr, Int32);
typedef _PollDart = int Function(Pointer<Void>, int, int);
typedef _AllocNative = Pointer<Uint8> Function(UintPtr, UintPtr);
typedef _AllocDart = Pointer<Uint8> Function(int, int);
typedef _FreeNative = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);
typedef _CloseNative = Int32 Function(Int32);
typedef _CloseDart = int Function(int);
typedef _ErrnoNative = Pointer<Int32> Function();
typedef _ErrnoDart = Pointer<Int32> Function();

/// Android's netlink behavior varies by version; run the bounded probe off UI.
Future<ArpLookupResult> readNetlinkNeighbors() async {
  if (!Platform.isAndroid && !Platform.isLinux) {
    return const ArpLookupResult({}, 'unsupported on this platform');
  }
  final result = await Isolate.run(_readNetlinkNeighbors);
  return ArpLookupResult(Map<String, String>.from(result['addresses'] as Map),
      result['status'] as String);
}

Map<String, Object> _readNetlinkNeighbors() {
  final addresses = <String, String>{};
  final ambiguous = <String>{};
  Map<String, Object> result(String status) =>
      {'addresses': addresses, 'status': status};
  try {
    final libc =
        DynamicLibrary.open(Platform.isAndroid ? 'libc.so' : 'libc.so.6');
    final socket = libc.lookupFunction<_SocketNative, _SocketDart>('socket');
    final send = libc.lookupFunction<_SendNative, _SendDart>('send');
    final recv = libc.lookupFunction<_SendNative, _SendDart>('recv');
    final poll = libc.lookupFunction<_PollNative, _PollDart>('poll');
    final alloc = libc.lookupFunction<_AllocNative, _AllocDart>('calloc');
    final free = libc.lookupFunction<_FreeNative, _FreeDart>('free');
    final close = libc.lookupFunction<_CloseNative, _CloseDart>('close');
    final errno = libc.lookupFunction<_ErrnoNative, _ErrnoDart>(
        Platform.isAndroid ? '__errno' : '__errno_location');
    final fd = socket(16, 2, 0); // AF_NETLINK, SOCK_DGRAM, NETLINK_ROUTE
    if (fd < 0) return result('unavailable: socket errno ${errno().value}');
    final request = alloc(1, 28);
    final buffer = alloc(1, 65536);
    final pollfd = alloc(1, 8);
    if (request == nullptr || buffer == nullptr || pollfd == nullptr) {
      if (request != nullptr) free(request.cast());
      if (buffer != nullptr) free(buffer.cast());
      if (pollfd != nullptr) free(pollfd.cast());
      close(fd);
      return result('unavailable: allocation failed');
    }
    try {
      final requestData = ByteData.sublistView(request.asTypedList(28));
      requestData.setUint32(0, 28, Endian.host);
      requestData.setUint16(4, 30, Endian.host); // RTM_GETNEIGH
      requestData.setUint16(6, 0x301, Endian.host); // request, dump
      requestData.setUint32(8, 1, Endian.host);
      requestData.setUint8(16, 2); // AF_INET
      if (send(fd, request.cast(), 28, 0) != 28) {
        return result('unavailable: request errno ${errno().value}');
      }
      final pollData = ByteData.sublistView(pollfd.asTypedList(8));
      pollData.setInt32(0, fd, Endian.host);
      pollData.setInt16(4, 1, Endian.host);
      for (var batch = 0; batch < 128; batch++) {
        final ready = poll(pollfd.cast(), 1, 1000);
        if (ready <= 0) {
          return result(ready == 0
              ? 'unavailable: timeout'
              : 'unavailable: poll errno ${errno().value}');
        }
        final length = recv(fd, buffer.cast(), 65536, 0);
        if (length <= 0) {
          return result('unavailable: receive errno ${errno().value}');
        }
        final bytes = buffer.asTypedList(length);
        final data = ByteData.sublistView(bytes);
        var offset = 0;
        while (offset + 16 <= length) {
          final size = data.getUint32(offset, Endian.host);
          if (size < 16 || offset + size > length) {
            return result('unavailable: malformed response');
          }
          final type = data.getUint16(offset + 4, Endian.host);
          final flags = data.getUint16(offset + 6, Endian.host);
          final seq = data.getUint32(offset + 8, Endian.host);
          if (seq == 1) {
            if (flags & 0x10 != 0) {
              return result('unavailable: interrupted dump');
            }
            if (type == 3) {
              if (size >= 20 && data.getInt32(offset + 16, Endian.host) != 0) {
                return result('unavailable: netlink dump error '
                    '${data.getInt32(offset + 16, Endian.host)}');
              }
              return result('available');
            }
            if (type == 2) {
              if (size < 20) return result('unavailable: malformed error');
              final code = data.getInt32(offset + 16, Endian.host);
              if (code != 0) return result('unavailable: netlink error $code');
            }
            if (type == 28 && size >= 28 && bytes[offset + 16] == 2) {
              final state = data.getUint16(offset + 24, Endian.host);
              List<int>? ip;
              List<int>? mac;
              var attr = offset + 28;
              while (attr + 4 <= offset + size) {
                final len = data.getUint16(attr, Endian.host);
                final kind = data.getUint16(attr + 2, Endian.host) & 0x3fff;
                if (len < 4 || attr + len > offset + size) {
                  return result('unavailable: malformed neighbor');
                }
                if (kind == 1 && len == 8) {
                  ip = bytes.sublist(attr + 4, attr + 8);
                }
                if (kind == 2 && len == 10) {
                  mac = bytes.sublist(attr + 4, attr + 10);
                }
                attr += (len + 3) & ~3;
              }
              if ((state & 0x9e) != 0 &&
                  ip != null &&
                  mac != null &&
                  mac.first & 1 == 0 &&
                  mac.any((byte) => byte != 0)) {
                final address = ip.join('.');
                final value = mac
                    .map((b) => b.toRadixString(16).padLeft(2, '0'))
                    .join(':');
                if (addresses.containsKey(address) &&
                    addresses[address] != value) {
                  addresses.remove(address);
                  ambiguous.add(address);
                } else if (!ambiguous.contains(address)) {
                  addresses[address] = value;
                }
              }
            }
          }
          offset += (size + 3) & ~3;
        }
      }
      return result('unavailable: response limit reached');
    } finally {
      free(request.cast());
      free(buffer.cast());
      free(pollfd.cast());
      close(fd);
    }
  } on ArgumentError catch (error) {
    return result('unavailable: $error');
  }
}
