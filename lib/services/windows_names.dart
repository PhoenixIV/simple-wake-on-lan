import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// DCE/RPC bind to IObjectExporter, followed by ServerAlive2 (opnum 5).
// https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-dcom/
const _bind = <int>[
  5,
  0,
  11,
  3,
  0x10,
  0,
  0,
  0,
  72,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  0xb8,
  0x10,
  0xb8,
  0x10,
  0,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
  0xc4,
  0xfe,
  0xfc,
  0x99,
  0x60,
  0x52,
  0x1b,
  0x10,
  0xbb,
  0xcb,
  0,
  0xaa,
  0,
  0x21,
  0x34,
  0x7a,
  0,
  0,
  0,
  0,
  0x04,
  0x5d,
  0x88,
  0x8a,
  0xeb,
  0x1c,
  0xc9,
  0x11,
  0x9f,
  0xe8,
  0x08,
  0x00,
  0x2b,
  0x10,
  0x48,
  0x60,
  2,
  0,
  0,
  0,
];
const _serverAlive2 = <int>[
  5,
  0,
  0,
  3,
  0x10,
  0,
  0,
  0,
  24,
  0,
  0,
  0,
  2,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  5,
  0,
];

/// Read a TCP/135 DCOM resolver's advertised hostname without authenticating.
Future<String?> lookupWindowsRpcName(String address,
    {int port = 135, Duration timeout = const Duration(seconds: 2)}) async {
  final socket = await Socket.connect(address, port, timeout: timeout);
  final reader = _RpcReader(socket);
  try {
    socket.add(_bind);
    final bind = await reader.readPacket().timeout(timeout);
    if (bind[2] != 12 || _u32(bind, 12) != 1) {
      throw const FormatException('RPC bind rejected');
    }
    socket.add(_serverAlive2);
    final response = await reader.readPacket().timeout(timeout);
    if (response[2] != 2 || _u32(response, 12) != 2) {
      throw const FormatException('RPC ServerAlive2 rejected');
    }
    return parseWindowsRpcName(response.sublist(24));
  } finally {
    socket.destroy();
    await reader.close();
  }
}

int _u16(List<int> data, int offset) => data[offset] | (data[offset + 1] << 8);
int _u32(List<int> data, int offset) =>
    _u16(data, offset) | (_u16(data, offset + 2) << 16);

/// Parses the ServerAlive2 NDR response's TCP string bindings.
String? parseWindowsRpcName(List<int> data) {
  if (data.length < 20 || _u32(data, 4) == 0) {
    throw const FormatException('Missing DCOM bindings');
  }
  if (_u32(data, data.length - 4) != 0) {
    throw const FormatException('ServerAlive2 returned an error');
  }
  final count = _u32(data, 8);
  final entries = _u16(data, 12);
  final securityOffset = _u16(data, 14);
  if (entries > count ||
      securityOffset > entries ||
      16 + entries * 2 > data.length - 4) {
    throw const FormatException('Invalid DCOM bindings length');
  }
  var index = 0;
  while (index < securityOffset) {
    final tower = _u16(data, 16 + index++ * 2);
    if (tower == 0) break;
    final chars = <int>[];
    var terminated = false;
    while (index < securityOffset) {
      final char = _u16(data, 16 + index++ * 2);
      if (char == 0) {
        terminated = true;
        break;
      }
      chars.add(char);
    }
    if (!terminated) throw const FormatException('Unterminated DCOM binding');
    final address = String.fromCharCodes(chars).split('[').first;
    if (tower == 7 &&
        address.isNotEmpty &&
        InternetAddress.tryParse(address) == null &&
        !address.contains(':')) {
      return address;
    }
  }
  return null;
}

class _RpcReader {
  final StreamIterator<Uint8List> _stream;
  final List<int> _buffer = [];
  _RpcReader(Socket socket) : _stream = StreamIterator(socket);

  Future<List<int>> readPacket() async {
    while (_buffer.length < 16) {
      if (!await _stream.moveNext()) throw const FormatException('RPC closed');
      _buffer.addAll(_stream.current);
    }
    if (_buffer[0] != 5 || _buffer[4] != 0x10 || (_buffer[3] & 3) != 3) {
      throw const FormatException('Unsupported RPC packet');
    }
    final length = _u16(_buffer, 8);
    if (length < 24 || length > 16384) {
      throw const FormatException('Invalid RPC packet length');
    }
    while (_buffer.length < length) {
      if (!await _stream.moveNext()) {
        throw const FormatException('RPC truncated');
      }
      _buffer.addAll(_stream.current);
    }
    final packet = _buffer.sublist(0, length);
    _buffer.removeRange(0, length);
    return packet;
  }

  Future<void> close() => _stream.cancel();
}
