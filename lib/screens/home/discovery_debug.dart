import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/data.dart';
import '../../services/discovery_diagnostics.dart';

class DiscoveryDebugPage extends StatefulWidget {
  const DiscoveryDebugPage({
    super.key,
    required this.devices,
    required this.wifiIp,
  });

  final List<NetworkDevice> devices;
  final Future<String?> wifiIp;

  @override
  State<DiscoveryDebugPage> createState() => _DiscoveryDebugPageState();
}

class _DiscoveryDebugPageState extends State<DiscoveryDebugPage> {
  static const _channel = MethodChannel('simple_wake_on_lan/discovery_debug');
  final _lines = <String>[];
  bool _useMulticastLock = false;
  bool _running = false;

  void _log(String line) {
    if (mounted) setState(() => _lines.add(line));
    debugPrint('Discovery diagnostics: $line');
  }

  Future<void> _run() async {
    setState(() {
      _lines.clear();
      _running = true;
    });
    var lockHeld = false;
    try {
      final ip = await widget.wifiIp;
      if (ip == null) {
        _log('Cannot run: no Wi-Fi IPv4 address.');
        return;
      }
      _log('Wi-Fi IP: $ip | multicast lock requested: $_useMulticastLock');
      _log('Existing scan: ${widget.devices.length} device(s). '
          'Unicast names are tested on these devices only.');
      for (final device in widget.devices) {
        _log('Existing | ${device.ipAddress} | '
            'name=${device.hostName.isEmpty ? "(none)" : device.hostName}');
      }
      if (_useMulticastLock) {
        try {
          await _channel.invokeMethod<void>('acquireMulticast');
          lockHeld = true;
          _log('Multicast lock acquired.');
        } on PlatformException catch (error) {
          _log('Multicast lock failed: ${error.message}; running without it.');
        }
      }
      await Future.wait([
        runNameDiagnostics(ip,
            widget.devices.map((device) => device.ipAddress).toList(), _log),
        runMdnsDiagnostics(_log),
        runSsdpDiagnostics(ip, _log),
      ]);
      _log('Diagnostics complete.');
    } catch (error) {
      _log('Diagnostics failed: $error');
    } finally {
      if (lockHeld) {
        try {
          await _channel.invokeMethod<void>('releaseMulticast');
        } on PlatformException catch (error) {
          _log('Multicast lock release failed: ${error.message}');
        }
      }
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !_running,
      child: Scaffold(
        appBar: AppBar(title: const Text('Discovery diagnostics')),
        body: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                  'Debug only. Run twice with the multicast lock off and on. '
                  'The report contains private network addresses and device names.'),
            ),
            SwitchListTile(
              title: const Text('Use Android multicast lock'),
              subtitle: const Text('No location permission required'),
              value: _useMulticastLock,
              onChanged: _running
                  ? null
                  : (value) => setState(() => _useMulticastLock = value),
            ),
            Wrap(spacing: 8, children: [
              FilledButton(
                  onPressed: _running ? null : _run,
                  child: Text(_running ? 'Running…' : 'Run diagnostics')),
              OutlinedButton(
                  onPressed: _lines.isEmpty
                      ? null
                      : () async {
                          await Clipboard.setData(
                              ClipboardData(text: _lines.join('\n')));
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Report copied')));
                          }
                        },
                  child: const Text('Copy report')),
            ]),
            if (_running) const LinearProgressIndicator(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: SelectableText(_lines.join('\n')),
              ),
            ),
          ],
        ),
      ));
}
