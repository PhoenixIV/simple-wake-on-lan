import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';
import '../../services/database.dart';

Future<XFile> createDeviceExport(DeviceStorage storage) async {
  final devices = await storage.loadDevices();
  final contents =
      json.encode(devices.map((device) => device.toJson()).toList());
  return XFile.fromData(Uint8List.fromList(utf8.encode(contents)),
      name: 'devices.json', mimeType: 'application/json');
}

typedef ExportFileSaver = Future<Uri?> Function(
    String fileName, Uint8List bytes);

/// Writes an export to the location chosen in a save dialog. Null when the
/// user cancels the dialog.
Future<Uri?> saveDeviceExport(String fileName, Uint8List bytes) =>
    FilePicker.saveFile(
        fileName: fileName, bytes: bytes, mimeType: 'application/json');

Future<void> shareJsonFile({
  @visibleForTesting DeviceStorage? storage,
  @visibleForTesting ExportFileSaver? save,
}) async {
  final file = await createDeviceExport(storage ?? DeviceStorage());
  // share_plus cannot share files on Linux, so the export is saved to a
  // location chosen by the user instead.
  if (save != null || Platform.isLinux) {
    await (save ?? saveDeviceExport)(file.name, await file.readAsBytes());
    return;
  }
  await SharePlus.instance
      .share(ShareParams(files: [file], subject: 'devices.json'));
}

Future<File?> getJsonFile() async {
  final picked = await FilePicker.pickFile();

  if (picked == null || picked.path == null) return null;

  File file = File(picked.path!);

  //if (file.path.split('.').last != 'json') return null;

  return file;
}
