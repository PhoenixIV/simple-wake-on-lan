import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import '../../services/database.dart';

Future<XFile> createDeviceExport(DeviceStorage storage) async {
  final devices = await storage.loadDevices();
  final contents =
      json.encode(devices.map((device) => device.toJson()).toList());
  return XFile.fromData(Uint8List.fromList(utf8.encode(contents)),
      name: 'devices.json', mimeType: 'application/json');
}

Future<void> shareJsonFile() async {
  final file = await createDeviceExport(DeviceStorage());
  await Share.shareXFiles([file], subject: 'devices.json');
}

Future<File?> getJsonFile() async {
  FilePickerResult? result = await FilePicker.platform.pickFiles();

  if (result == null || result.files.single.path == null) return null;

  File file = File(result.files.single.path!);

  //if (file.path.split('.').last != 'json') return null;

  return file;
}
