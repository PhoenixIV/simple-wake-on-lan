import 'dart:convert';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'dart:io';
import 'data.dart';
import 'home_widget_sync.dart';

class DeviceStorage {
  static const _fileName = 'devices.json';

  static List<StorageDevice> parseDevices(String contents) {
    try {
      final jsonData = json.decode(contents) as List<dynamic>;
      return jsonData.map((item) => StorageDevice.fromJson(item)).toList();
    } on TypeError {
      throw const FormatException('Invalid device data');
    }
  }

  Future<String> getFilePath() async {
    final applicationDataDirectory = Platform.isLinux
        ? await getApplicationSupportDirectory()
        : await getApplicationDocumentsDirectory();
    return '${applicationDataDirectory.path}/$_fileName';
  }

  Future<List<StorageDevice>> loadDevices() async {
    final filePath = await getFilePath();
    try {
      return parseDevices(await File(filePath).readAsString());
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode == 2) return [];
      rethrow;
    }
  }

  /// Saves a list of devices to the file [_fileName] in the app data directory.
  /// [devices] the list of devices to save
  Future<void> saveDevices(List<StorageDevice> devices) async {
    final filePath = await getFilePath();
    final jsonData = devices.map((item) => item.toJson()).toList();
    final jsonString = json.encode(jsonData);
    final tempFile = File('$filePath.${const Uuid().v4()}.tmp');
    try {
      await tempFile.writeAsString(jsonString, flush: true);
      await tempFile.rename(filePath);
    } finally {
      try {
        await tempFile.delete();
      } on FileSystemException {
        // The rename normally removes the temporary file.
      }
    }
    await syncDevicesToWidget(devices);
  }

  /// Adds a new device to the list of devices
  /// [device] the device to add
  Future<(List<StorageDevice>, StorageDevice)> addDevice(
      NetworkDevice device, List<StorageDevice> devices) async {
    final storageDevice =
        device.toStorageDevice(id: const Uuid().v1(), modified: DateTime.now());
    final updatedDevices = [...devices, storageDevice];
    await saveDevices(updatedDevices);
    return (updatedDevices, storageDevice);
  }

  /// Updates a device in the list of devices
  /// [updatedDevice] the device to update
  /// [devices] the list of all devices
  Future<(List<StorageDevice>, StorageDevice)> updateDevice(
      StorageDevice updatedDevice, List<StorageDevice> devices) async {
    final updatedDevices = devices.map((device) {
      if (device.id == updatedDevice.id) {
        return updatedDevice.copyWith(modified: DateTime.now());
      }
      return device;
    }).toList();
    await saveDevices(updatedDevices);
    return (updatedDevices, updatedDevice);
  }

  /// Deletes a device from the list of devices
  /// [deviceId] the id of the device to delete
  Future<List<StorageDevice>> deleteDevice(
      String deviceId, List<StorageDevice> devices) async {
    final updatedDevices =
        devices.where((device) => device.id != deviceId).toList();
    await saveDevices(updatedDevices);
    return updatedDevices;
  }

  /// Deletes the devices file
  Future<void> deleteAllDevices() async {
    try {
      final filePath = await getFilePath();
      final file = File(filePath);
      await file.delete();
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode != 2) rethrow;
    }
    await syncDevicesToWidget(const []);
  }
}
