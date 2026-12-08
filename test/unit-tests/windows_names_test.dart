import 'dart:async';
import 'dart:io';

import 'package:simple_wake_on_lan/services/windows_names.dart';
import 'package:test/test.dart';

List<int> bindings(List<String> values) {
  final words = <int>[];
  for (final value in values) {
    words.addAll([7, ...value.codeUnits, 0]);
  }
  words.add(0);
  final count = words.length;
  return [
    5, 0, 7, 0, // COMVERSION
    1, 0, 0, 0, // non-null pointer
    count, 0, 0, 0, // conformant array maximum
    count, 0, count, 0, // number of entries and security offset
    for (final word in words) ...[word & 255, word >> 8],
    0, 0, 0, 0, // status
  ];
}

List<int> rpcPacket(int type, int call, List<int> body) {
  final length = 16 + body.length;
  return [
    5,
    0,
    type,
    3,
    0x10,
    0,
    0,
    0,
    length & 255,
    length >> 8,
    0,
    0,
    call,
    0,
    0,
    0,
    ...body,
  ];
}

void main() {
  test('selects a hostname rather than an IP address', () {
    expect(
        parseWindowsRpcName(bindings(['192.168.1.20', 'DESKTOP'])), 'DESKTOP');
    expect(parseWindowsRpcName(bindings(['192.168.1.20'])), isNull);
    expect(() => parseWindowsRpcName(bindings(['DESKTOP']).sublist(0, 18)),
        throwsFormatException);
  });

  test('reads an independently encoded ServerAlive2 response', () {
    // Impacket's NDR encoder, including the reserved pointer and status.
    final response = <int>[
      0x05,
      0,
      0x07,
      0,
      0xa7,
      0x49,
      0,
      0,
      0x0a,
      0,
      0,
      0,
      0x0a,
      0,
      0x0a,
      0,
      0x07,
      0,
      0x44,
      0,
      0x45,
      0,
      0x53,
      0,
      0x4b,
      0,
      0x54,
      0,
      0x4f,
      0,
      0x50,
      0,
      0,
      0,
      0,
      0,
      0x14,
      0xf1,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
    ];
    expect(parseWindowsRpcName(response), 'DESKTOP');
    response[response.length - 1] = 1;
    expect(() => parseWindowsRpcName(response), throwsFormatException);
  });

  test('binds and reads a fragmented ServerAlive2 response', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final finished = Completer<void>();
    server.listen((socket) {
      final buffer = <int>[];
      var step = 0;
      socket.listen((bytes) {
        buffer.addAll(bytes);
        if (step == 0 && buffer.length >= 72) {
          expect(buffer.sublist(0, 4), [5, 0, 11, 3]);
          buffer.removeRange(0, 72);
          socket.add(rpcPacket(12, 1, List.filled(8, 0)));
          step = 1;
        }
        if (step == 1 && buffer.length >= 24) {
          expect(buffer[22], 5);
          final response = rpcPacket(2, 2, [
            ...List.filled(8, 0),
            ...bindings(['192.168.1.20', 'DESKTOP']),
          ]);
          socket.add(response.sublist(0, 12));
          socket.add(response.sublist(12));
          step = 2;
          finished.complete();
        }
      });
    });
    try {
      expect(await lookupWindowsRpcName('127.0.0.1', port: server.port),
          'DESKTOP');
      await finished.future;
    } finally {
      await server.close();
    }
  });
}
