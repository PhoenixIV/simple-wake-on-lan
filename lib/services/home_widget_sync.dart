import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import 'data.dart';
import 'database.dart';
import 'form_input_formatters.dart';
import 'host_address.dart';
import 'wake_packets.dart';
import 'package:wake_on_lan/wake_on_lan.dart';

const _widgetProvider = 'DeviceListWidget';

/// Pushes the device list to the home screen widget. Failures are ignored
/// because the widget is optional (and unavailable off Android).
Future<void> syncDevicesToWidget(List<StorageDevice> devices) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    final payload = json.encode([
      for (final device in devices)
        {
          'id': device.id,
          'name': device.hostName.isEmpty ? device.ipAddress : device.hostName,
        }
    ]);
    await HomeWidget.saveWidgetData<String>('devices', payload);
    await HomeWidget.updateWidget(name: _widgetProvider);
  } catch (error) {
    debugPrint('Could not sync the home screen widget: $error');
  }
}

/// Runs in a background isolate when a row of the widget is tapped.
@pragma('vm:entry-point')
Future<void> widgetBackgroundCallback(Uri? uri) async {
  if (uri == null || uri.host != 'wake') return;
  final id = uri.queryParameters['id'];
  if (id == null) return;

  Future<void> report(String kind, String name) async {
    await HomeWidget.saveWidgetData<String>('statusKind', kind);
    await HomeWidget.saveWidgetData<String>('statusName', name);
    await HomeWidget.updateWidget(name: _widgetProvider);
  }

  List<StorageDevice> devices;
  try {
    devices = await DeviceStorage().loadDevices();
  } catch (_) {
    await report('failed', '');
    return;
  }
  final matches = devices.where((device) => device.id == id);
  if (matches.isEmpty) {
    await report('failed', '');
    return;
  }
  final device = matches.first;
  final name = device.hostName.isEmpty ? device.ipAddress : device.hostName;
  await report('waking', name);
  final ok = await wakeDeviceInBackground(device.toNetworkDevice());
  await report(ok ? 'sent' : 'failed', name);
}

/// Sends the wake packets without any UI; true when they were sent.
Future<bool> wakeDeviceInBackground(NetworkDevice device) async {
  final mac = normalizeMacAddress(device.macAddress);
  final port = device.wolPort;
  final secureOnText = device.secureOnPassword;
  final secureOn =
      secureOnText == null ? null : normalizeMacAddress(secureOnText);
  if (!isValidHostAddress(device.ipAddress) ||
      !MACAddress.validate(mac).state ||
      (secureOn != null && !MACAddress.validate(secureOn).state) ||
      port == null ||
      port < 0 ||
      port > 65535) {
    return false;
  }
  try {
    final target = await resolveHostAddress(device.ipAddress);
    await sendWakePackets(
      address: IPAddress(target.address),
      macAddress: MACAddress(mac),
      port: port,
      secureOn: secureOn == null ? null : MACAddress(secureOn),
    );
    return true;
  } on Exception {
    return false;
  }
}
