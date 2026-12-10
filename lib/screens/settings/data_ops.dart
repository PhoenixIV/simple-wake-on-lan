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

Future<void> exportDeviceData(DeviceStorage storage) async {
  final file = await createDeviceExport(storage);
  if (defaultTargetPlatform == TargetPlatform.linux) {
    await FilePicker.saveFile(
      fileName: file.name,
      bytes: await file.readAsBytes(),
      mimeType: 'application/json',
      linuxOptions: const LinuxOptions(saveExtensions: ['json']),
    );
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
