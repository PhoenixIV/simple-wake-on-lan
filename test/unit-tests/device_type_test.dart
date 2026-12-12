import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/services/database.dart';
import 'package:simple_wake_on_lan/services/device_types.dart';
import 'package:test/test.dart';

void main() {
  test('legacy and invalid types load and serialize with a default', () {
    for (final value in [null, '', 'unknown']) {
      final json = <String, dynamic>{
        'id': '1',
        'hostName': 'Computer',
        'ipAddress': '192.168.1.1',
        'macAddress': '00:11:22:33:44:55',
        'modified': '2024-01-01T00:00:00.000Z',
        if (value != null) 'deviceType': value,
      };
      final device = StorageDevice.fromJson(json);
      expect(device.deviceType, DeviceTypes.defaultType);
      expect(device.toJson()['deviceType'], DeviceTypes.defaultType);
    }
    final loaded = DeviceStorage.parseDevices(
        '[{"id":"1","hostName":"Computer","ipAddress":"192.168.1.1",'
        '"macAddress":"00:11:22:33:44:55","modified":"2024-01-01T00:00:00Z",'
        '"deviceType":null}]');
    expect(loaded.single.deviceType, DeviceTypes.defaultType);
  });

  test('new, copied and converted devices retain a valid type', () {
    final device = NetworkDevice();
    expect(device.deviceType, DeviceTypes.defaultType);
    expect(device.copyWith(deviceType: '').deviceType, DeviceTypes.defaultType);
    final stored = device.toStorageDevice(
        id: '1', modified: DateTime.utc(2024), deviceType: 'printer');
    expect(stored.deviceType, DeviceTypes.printer);
    expect(stored.toNetworkDevice().deviceType, DeviceTypes.printer);
  });

  test('router and network types survive storage and conversion', () {
    for (final type in [DeviceTypes.router, DeviceTypes.network]) {
      final stored = NetworkDevice(deviceType: type)
          .toStorageDevice(id: '1', modified: DateTime.utc(2024));
      final restored = StorageDevice.fromJson(stored.toJson());
      expect(restored.deviceType, type);
      expect(restored.toNetworkDevice().deviceType, type);
      expect(restored.toJson()['deviceType'], type);
    }
  });

  test('imported legacy types migrate without changing recognized types', () {
    final devices = DeviceStorage.parseDevices('''
      [
        {"id":"1","hostName":"Old device","ipAddress":"192.168.1.1",
         "macAddress":"00:11:22:33:44:55","wolPort":9,
         "modified":"2024-01-01T00:00:00Z","deviceType":"other"},
        {"id":"2","hostName":"Desktop","ipAddress":"192.168.1.2",
         "macAddress":"00:11:22:33:44:66","wolPort":7,
         "modified":"2024-01-01T00:00:00Z","deviceType":"desktop"}
      ]
    ''');
    expect(devices.first.deviceType, DeviceTypes.generic);
    expect(devices.first.toJson()['deviceType'], 'generic');
    expect(devices.first.id, '1');
    expect(devices.first.hostName, 'Old device');
    expect(devices.first.ipAddress, '192.168.1.1');
    expect(devices.first.macAddress, '00:11:22:33:44:55');
    expect(devices.first.wolPort, 9);
    expect(devices.last.deviceType, DeviceTypes.desktop);
    expect(devices.last.toJson()['deviceType'], 'desktop');
  });
}
