import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'bottom_sheet_form.dart';
import '../../services/data.dart';
import '../../services/network.dart';
import '../../services/discovery_test.dart';
import '../../widgets/layout_elements.dart';
import '../../widgets/universal_ui_components.dart';

class DiscoverPage extends StatefulWidget {
  final Function(List<StorageDevice>, String?) updateDevicesList;
  final List<StorageDevice> devices;

  const DiscoverPage(
      {Key? key, required this.updateDevicesList, required this.devices})
      : super(key: key);

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  @override
  void initState() {
    super.initState();
    _subnetFuture = initSubnet();
    _deviceDiscovery();
  }

  String? _subnet;
  late Future<String?> _subnetFuture;

  Future<String?> initSubnet() async {
    final ip = await NetworkInfo().getWifiIP();
    final address = ip == null ? null : InternetAddress.tryParse(ip);
    final subnet = address?.type == InternetAddressType.IPv4
        ? ip!.substring(0, ip.lastIndexOf('.'))
        : null;

    if (!mounted) return ip;

    setState(() {
      _subnet = subnet;
    });
    return subnet == null ? null : ip;
  }

  StreamSubscription<NetworkDevice>? _subscription;
  Completer<void>? _scanCompletion;
  final Map<String, Map<String, NetworkDevice>> _results = {
    'sockets': {},
    'WS-Discovery': {},
    'NetBIOS': {},
    'mDNS': {},
    'LLMNR': {},
    'ping': {},
  };
  final Map<String, String> _socketDetails = {};
  final List<String> _log = [];
  final Stopwatch _clock = Stopwatch();

  void _addLog(String line) {
    final entry = '[${_clock.elapsedMilliseconds} ms] $line';
    if (!mounted) return;
    setState(() => _log.add(entry));
  }

  final Map<String, int> _timings = {};
  final Map<String, String> _errors = {};
  final Set<String> _finished = {};
  String _phase = 'starting';
  bool _running = false;
  final ValueNotifier<double> _progress = ValueNotifier<double>(0.0);

  Future<void> _deviceDiscovery() async {
    setState(() {
      for (final results in _results.values) {
        results.clear();
      }
      _timings.clear();
      _errors.clear();
      _finished.clear();
      _socketDetails.clear();
      _log.clear();
      _clock
        ..reset()
        ..start();
      _phase = 'starting';
      _running = true;
    });
    _progress.value = 0.0;
    String? ip;
    try {
      ip = await _subnetFuture;
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = 'network error: $error';
        _running = false;
      });
      return;
    }
    if (!mounted) return;
    if (ip == null) {
      setState(() {
        _phase = 'no IPv4 Wi-Fi address';
        _running = false;
      });
      return;
    }
    final subnet = ip.substring(0, ip.lastIndexOf('.'));
    void progress(double value) {
      if (mounted) _progress.value = value;
    }

    _addLog('own IP $ip, scanning $subnet.1-254 on ${Platform.operatingSystem} '
        '${Platform.operatingSystemVersion}');
    await _runMethod(
        'sockets',
        findDevicesBySockets(subnet, progress,
            onDetail: (address, detail) => _socketDetails[address] = detail));
    if (!mounted) return;
    if (Platform.isIOS) {
      setState(() {
        _errors['WS-Discovery'] = 'skipped: iOS multicast entitlement required';
        _finished.add('WS-Discovery');
      });
    } else {
      await _runMethod(
          'WS-Discovery', findDevicesByWsDiscovery(ip, subnet, log: _addLog));
    }
    if (!mounted) return;
    await _runMethod('NetBIOS', findDevicesByNetbios(ip, subnet, log: _addLog));
    await _runMethod(
        'mDNS',
        findDevicesByUnicastPtr(ip, subnet,
            port: 5353, label: 'mDNS', log: _addLog));
    await _runMethod(
        'LLMNR',
        findDevicesByUnicastPtr(ip, subnet,
            port: 5355, label: 'LLMNR', log: _addLog));
    if (!mounted) return;
    await _runMethod('ping', findDevicesInNetwork(subnet, progress));
    if (!mounted) return;
    setState(() {
      _phase = 'done';
      _running = false;
    });
  }

  Future<void> _runMethod(String method, Stream<NetworkDevice> stream) async {
    setState(() => _phase = method);
    _addLog('$method started');
    _progress.value = 0;
    final watch = Stopwatch()..start();
    final completion = Completer<void>();
    _scanCompletion = completion;
    _subscription = stream.listen((device) {
      if (!mounted) return;
      setState(() {
        final previous = _results[method]![device.ipAddress];
        if (previous == null || device.hostName.isNotEmpty) {
          _results[method]![device.ipAddress] = device;
        }
      });
    }, onError: (Object error, StackTrace stack) {
      _addLog('$method ERROR: $error');
      if (mounted) setState(() => _errors[method] = error.toString());
      if (!completion.isCompleted) completion.complete();
    }, onDone: () {
      if (!completion.isCompleted) completion.complete();
    }, cancelOnError: true);
    await completion.future;
    _subscription = null;
    _scanCompletion = null;
    if (mounted) {
      setState(() {
        _timings[method] = watch.elapsedMilliseconds;
        _finished.add(method);
        _log.add('[${_clock.elapsedMilliseconds} ms] $method finished in '
            '${watch.elapsedMilliseconds} ms, found ${_results[method]!.length}');
      });
    }
  }

  List<NetworkDevice> get _devices {
    final merged = <String, NetworkDevice>{};
    for (final results in _results.values) {
      for (final device in results.values) {
        final existing = merged[device.ipAddress];
        if (existing == null ||
            (existing.hostName.isEmpty && device.hostName.isNotEmpty)) {
          merged[device.ipAddress] = device;
        }
      }
    }
    return merged.values.toList()..sort((a, b) => a.compareTo(b));
  }

  @override
  void dispose() {
    _subscription?.cancel();
    if (_scanCompletion != null && !_scanCompletion!.isCompleted) {
      _scanCompletion!.complete();
    }
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.discoverTitle),
        actions: [
          IconButton(
              tooltip: 'Copy debug output',
              icon: const Icon(Icons.copy),
              onPressed: _copyDebug),
        ],
      ),
      floatingActionButton: ActionButton(
          onPressed: () => showCustomBottomSheet(
              context: context,
              formPage: NetworkDeviceFormPage(
                  title:
                      AppLocalizations.of(context)!.discoverAddDeviceAlertTitle,
                  device: NetworkDevice(),
                  devices: widget.devices,
                  onSubmitDeviceCallback: widget.updateDevicesList)),
          text: AppLocalizations.of(context)!.discoverAddCustomDeviceButton,
          icon: const Icon(Icons.add)),
      body: buildListview(),
      // This trailing comma makes auto-formatting nicer for build methods.
    );
  }

  Widget buildListview() {
    final devices = _devices;
    return RefreshIndicator(
      // on refresh call network method and update the list
      onRefresh: () async {
        // on refresh should just be called when a scan of the network is done
        if (!_running) {
          _subnetFuture = initSubnet();
          _deviceDiscovery();
        }
      },
      child: Column(
        children: [
          Visibility(
              visible: _running,
              child: ValueListenableBuilder<double>(
                  valueListenable: _progress,
                  builder: (context, value, _) => LinearProgressIndicator(
                      value: _phase == 'WS-Discovery' || _phase == 'NetBIOS'
                          ? null
                          : value))),
          Expanded(
            child: ListView(
              padding: AppConstants.screenPaddingScrollView,
              children: [
                TextTitle(
                  children: [
                    getSubnetInfo(),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: SelectableText(_debugOutput(),
                      style: const TextStyle(fontSize: 11)),
                ),
                TextTitle(
                  title:
                      AppLocalizations.of(context)!.discoverNetworkDevicesTitle,
                  children: [
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (devices.isNotEmpty)
                          ListView.builder(
                            physics: const NeverScrollableScrollPhysics(),
                            shrinkWrap: true,
                            itemCount: devices.length,
                            itemBuilder: (context, index) {
                              String? title, subtitle;
                              if (devices[index].hostName != "") {
                                title = devices[index].hostName;
                                subtitle = devices[index].ipAddress;
                              } else {
                                title = devices[index].ipAddress;
                              }
                              return DeviceCard(
                                title: title,
                                subtitle: subtitle,
                                onTap: () => showCustomBottomSheet(
                                    context: context,
                                    formPage: NetworkDeviceFormPage(
                                        title: AppLocalizations.of(context)!
                                            .discoverAddDeviceAlertTitle,
                                        device:
                                            devices[index].copyWith(wolPort: 9),
                                        devices: widget.devices,
                                        onSubmitDeviceCallback:
                                            widget.updateDevicesList)),
                              );
                            },
                          ),
                        // if (_subscription == null)
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _testReport() {
    final ips = {for (final results in _results.values) ...results.keys}
        .toList()
      ..sort((a, b) =>
          int.parse(a.split('.').last).compareTo(int.parse(b.split('.').last)));
    final lines = StringBuffer()
      ..writeln('TEST phase: $_phase (unique machines: ${ips.length})');
    for (final method in _results.keys) {
      lines.writeln('$method: ${_timings[method] ?? "..."} ms, '
          'found ${_results[method]!.length}'
          '${_errors.containsKey(method) ? " (${_errors[method]})" : ""}');
    }
    lines
      ..writeln('')
      ..writeln('IP | socket | WS | NB | mDNS | LLMNR | ping | name (source)');
    for (final ip in ips) {
      String result(String method) {
        if (_results[method]!.containsKey(ip)) return 'YES';
        if (!_finished.contains(method)) return '...';
        if (_errors.containsKey(method)) return 'error';
        return 'no';
      }

      final named = _results.entries
          .where((entry) => entry.value[ip]?.hostName.isNotEmpty == true);
      final names = named
          .map((entry) => '${entry.value[ip]!.hostName} (${entry.key})')
          .join(', ');
      lines.writeln('${ip.split('.').last} | ${result("sockets")} | '
          '${result("WS-Discovery")} | ${result("NetBIOS")} | '
          '${result("mDNS")} | ${result("LLMNR")} | '
          '${result("ping")} | $names');
    }
    lines
      ..writeln('')
      ..writeln('Socket details per host:');
    for (final entry in _socketDetails.entries) {
      lines.writeln('${entry.key}: ${entry.value}');
    }
    return lines.toString();
  }

  String _debugOutput() => '${_testReport()}\nLog:\n${_log.join('\n')}';

  Future<void> _copyDebug() async {
    await Clipboard.setData(ClipboardData(text: _debugOutput()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Debug output copied to clipboard')));
  }

  Widget getSubnetInfo() {
    String subnet =
        _subnet ?? AppLocalizations.of(context)!.discoverCardSubnetNoNetwork;
    return Card(
        elevation: 0,
        color:
            Theme.of(context).colorScheme.secondaryContainer, //primaryContainer
        child: InkWell(
            borderRadius: AppConstants.borderRadius,
            child: ListTile(
              title: Text(AppLocalizations.of(context)!.discoverCardTitle),
              subtitle: Text(
                  "${AppLocalizations.of(context)!.discoverCardSubnet} $subnet"),
              minLeadingWidth: 0,
              leading: const SizedBox(
                height: double.infinity,
                child: Icon(
                  Icons.wifi,
                ),
              ),
            )));
  }

  void showBottomSheet(
      {required String title, required NetworkDevice device, int? port}) {
    showModalBottomSheet<dynamic>(
      isScrollControlled: true,
      // only expand the bottom sheet to 85% of the screen height
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => NetworkDeviceFormPage(
          title: title,
          device: device.copyWith(wolPort: port),
          devices: widget.devices,
          onSubmitDeviceCallback: widget.updateDevicesList),
    );
  }
}
