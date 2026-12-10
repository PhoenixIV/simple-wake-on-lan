import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:simple_wake_on_lan/screens/settings/data_ops.dart';
import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/services/database.dart';
import 'package:test/test.dart';

class TestDeviceStorage extends DeviceStorage {
  TestDeviceStorage(this.path);

  final String path;

  @override
  Future<String> getFilePath() async => path;
}

class UnserializableDevice extends StorageDevice {
  UnserializableDevice()
      : super(
            id: 'bad',
            hostName: 'bad',
            ipAddress: '127.0.0.1',
            macAddress: '00:00:00:00:00:00',
            modified: DateTime.utc(2024));

  @override
  Map<String, dynamic> toJson() => throw StateError('serialization failed');
}

void main() {
  late Directory directory;
  late TestDeviceStorage storage;
  late File file;
  final device = StorageDevice(
      id: '1',
      hostName: 'Computer',
      ipAddress: '192.168.1.1',
      macAddress: '00:11:22:33:44:55',
      modified: DateTime.utc(2024));

  setUp(() async {
    directory = await Directory('test').createTemp('device_storage_');
    file = File('${directory.path}/devices.json');
    storage = TestDeviceStorage(file.path);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('missing storage is empty and exports valid JSON without creating it',
      () async {
    expect(await storage.loadDevices(), isEmpty);
    final exported = await createDeviceExport(storage);
    expect(json.decode(await exported.readAsString()), isEmpty);
    expect(await file.exists(), isFalse);
  });

  test('save replaces data and export contains the saved devices', () async {
    await storage.saveDevices([device]);
    expect((await storage.loadDevices()).single.id, device.id);
    final exported = await createDeviceExport(storage);
    expect(json.decode(await exported.readAsString()), [device.toJson()]);
    await storage.saveDevices([]);
    expect(json.decode(await file.readAsString()), isEmpty);
  });

  test('malformed data and read errors are not treated as empty', () async {
    for (final contents in ['', '{', '{}', '[{}]', '[null]']) {
      await file.writeAsString(contents);
      await expectLater(storage.loadDevices(), throwsFormatException);
      await expectLater(createDeviceExport(storage), throwsFormatException);
    }
    await file.delete();
    await Directory(file.path).create();
    await expectLater(
        storage.loadDevices(), throwsA(isA<FileSystemException>()));
    await expectLater(
        createDeviceExport(storage), throwsA(isA<FileSystemException>()));
  });

  test('failed serialization leaves the previous file intact', () async {
    await storage.saveDevices([device]);
    final before = await file.readAsString();
    await expectLater(
        storage.saveDevices([UnserializableDevice()]), throwsStateError);
    expect(await file.readAsString(), before);
  });

  test('failed replacement leaves the destination and cleans up staging',
      () async {
    final destination = await Directory(file.path).create();
    final marker = File('${destination.path}/marker');
    await marker.writeAsString('original');
    await expectLater(
        storage.saveDevices([device]), throwsA(isA<FileSystemException>()));
    expect(await marker.readAsString(), 'original');
    expect(await directory.list().length, 1);
  });

  test('invalid imports are rejected before replacement', () async {
    await storage.saveDevices([device]);
    final before = await file.readAsString();
    expect(
        () => DeviceStorage.parseDevices('[{"id": 1}]'), throwsFormatException);
    expect(await file.readAsString(), before);
  });

  test('a saved export contains the same JSON as the shared file', () async {
    await storage.saveDevices([device]);
    String? savedName;
    Uint8List? savedBytes;
    await shareJsonFile(
        storage: storage,
        save: (name, bytes) async {
          savedName = name;
          savedBytes = bytes;
          return Uri.file('${directory.path}/export.json');
        });
    final shared = await createDeviceExport(storage);
    expect(savedName, shared.name);
    expect(savedBytes, await shared.readAsBytes());
  });

  test('cancelling the save dialog discards the export', () async {
    await expectLater(
        shareJsonFile(storage: storage, save: (_, __) async => null),
        completes);
  });
}
