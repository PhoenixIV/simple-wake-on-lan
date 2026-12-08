import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'bottom_sheet_form.dart';
import '../../services/arp_lookup.dart';
import '../../services/data.dart';
import '../../services/network.dart';
import '../../services/discovery_test.dart';
import '../../services/mac_mdns.dart';
import '../../services/mac_netlink.dart';
import '../../services/mac_snmp.dart';
import '../../services/windows_names.dart';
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

  final Map<String, StreamSubscription<NetworkDevice>> _subscriptions = {};
  final Map<String, Completer<void>> _scanCompletions = {};
  final Map<String, Map<String, NetworkDevice>> _results = {
    'sockets': {},
    'NetBIOS': {},
    'mDNS': {},
    'LLMNR': {},
    'Windows RPC': {},
    'mDNS MAC': {},
    'SNMP MAC': {},
  };
  final Map<String, String> _socketDetails = {};
  final Map<String, Set<String>> _macConflicts = {};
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
  ArpLookupResult? _arp;
  int? _arpMs;
  ArpLookupResult? _netlink;
  int? _netlinkMs;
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
      _arp = null;
      _arpMs = null;
      _netlink = null;
      _netlinkMs = null;
      _socketDetails.clear();
      _macConflicts.clear();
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
    final hosts = _results['sockets']!
        .keys
        .map((address) => int.parse(address.split('.').last))
        .toList();
    setState(() => _phase = 'name and MAC lookups');
    await Future.wait([
      _readCaches(),
      if (hosts.isNotEmpty) ...[
        _runMethod(
            'NetBIOS',
            findDevicesByNetbios(ip, subnet,
                hostSuffixes: hosts, log: _addLog)),
        _runMethod(
            'mDNS',
            findDevicesByUnicastPtr(ip, subnet,
                port: 5353, label: 'mDNS', hostSuffixes: hosts, log: _addLog)),
        _runMethod(
            'LLMNR',
            findDevicesByUnicastPtr(ip, subnet,
                port: 5355, label: 'LLMNR', hostSuffixes: hosts, log: _addLog)),
        _runMethod('Windows RPC', _windowsNames()),
        _runMethod('mDNS MAC', findMdnsMacs(ip, log: _addLog)),
        _runMethod('SNMP MAC',
            findSnmpMacs(ip, _results['sockets']!.keys, log: _addLog)),
      ]
    ]);
    if (!mounted) return;
    setState(() {
      _phase = 'done';
      _running = false;
    });
  }

  Future<void> _readCaches() async {
    Future<void> read(String name, Future<ArpLookupResult> Function() lookup,
        void Function(ArpLookupResult, int) update) async {
      final watch = Stopwatch()..start();
      final result = await lookup();
      if (!mounted) return;
      setState(() => update(result, watch.elapsedMilliseconds));
      _addLog('$name ${result.status} in ${watch.elapsedMilliseconds} ms');
    }

    await Future.wait([
      read('MAC cache', readArpTable, (result, ms) {
        _arp = result;
        _arpMs = ms;
      }),
      read('Netlink MAC', readNetlinkNeighbors, (result, ms) {
        _netlink = result;
        _netlinkMs = ms;
      }),
    ]);
  }

  Future<void> _runMethod(String method, Stream<NetworkDevice> stream) async {
    if (method == 'sockets') {
      setState(() => _phase = method);
    } else {
      setState(() => _phase = 'name and MAC lookups');
    }
    _addLog('$method started');
    _progress.value = 0;
    final watch = Stopwatch()..start();
    final completion = Completer<void>();
    _scanCompletions[method] = completion;
    _subscriptions[method] = stream.listen((device) {
      if (!mounted) return;
      if (method != 'sockets' &&
          !_results['sockets']!.containsKey(device.ipAddress)) {
        return;
      }
      setState(() {
        final previous = _results[method]![device.ipAddress];
        if (previous != null &&
            previous.macAddress.isNotEmpty &&
            device.macAddress.isNotEmpty &&
            previous.macAddress != device.macAddress) {
          _macConflicts.putIfAbsent(method, () => {}).add(device.ipAddress);
        }
        if (previous == null) {
          _results[method]![device.ipAddress] = device;
        } else {
          _results[method]![device.ipAddress] = NetworkDevice(
            ipAddress: device.ipAddress,
            hostName: device.hostName.isNotEmpty
                ? device.hostName
                : previous.hostName,
            macAddress: previous.macAddress.isNotEmpty
                ? previous.macAddress
                : device.macAddress,
          );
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
    _subscriptions.remove(method);
    _scanCompletions.remove(method);
    if (mounted) {
      setState(() {
        _timings[method] = watch.elapsedMilliseconds;
        _finished.add(method);
        _log.add('[${_clock.elapsedMilliseconds} ms] $method finished in '
            '${watch.elapsedMilliseconds} ms, found ${_results[method]!.length}');
      });
    }
  }

  Stream<NetworkDevice> _windowsNames() async* {
    final candidates = _socketDetails.entries
        .where((entry) =>
            entry.value.split(' ').contains('135=open') ||
            entry.value.split(' ').contains('135=cancelled'))
        .map((entry) => entry.key)
        .toList();
    final results = await Future.wait(candidates.map((address) async {
      try {
        final name = await lookupWindowsRpcName(address);
        _addLog('Windows RPC $address: ${name ?? "no hostname advertised"}');
        return name == null
            ? null
            : NetworkDevice(ipAddress: address, hostName: name);
      } on SocketException catch (error) {
        _addLog('Windows RPC $address: $error');
      } on TimeoutException catch (error) {
        _addLog('Windows RPC $address: $error');
      } on FormatException catch (error) {
        _addLog('Windows RPC $address: $error');
      }
      return null;
    }));
    for (final device in results.whereType<NetworkDevice>()) {
      yield device;
    }
  }

  List<NetworkDevice> get _devices {
    final merged = Map<String, NetworkDevice>.from(_results['sockets']!);
    for (final results in _results.values.skip(1)) {
      for (final device in results.values) {
        final existing = merged[device.ipAddress];
        if (existing != null &&
            existing.hostName.isEmpty &&
            device.hostName.isNotEmpty) {
          merged[device.ipAddress] = NetworkDevice(
              ipAddress: existing.ipAddress,
              hostName: device.hostName,
              macAddress: existing.macAddress);
        }
      }
    }
    return merged.values.toList()..sort((a, b) => a.compareTo(b));
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions.values) {
      subscription.cancel();
    }
    for (final completion in _scanCompletions.values) {
      if (!completion.isCompleted) completion.complete();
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
                      value: _phase == 'name and MAC lookups' ? null : value))),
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
    final arp = _arp;
    if (arp == null) {
      lines.writeln('MAC cache: pending');
    } else if (arp.status != 'available') {
      lines.writeln('MAC cache: ${arp.status}, $_arpMs ms');
    } else {
      final count =
          _results['sockets']!.keys.where(arp.addresses.containsKey).length;
      lines.writeln('MAC cache: available, $count/'
          '${_results['sockets']!.length} MACs, $_arpMs ms');
    }
    final netbiosMacs = _results['NetBIOS']!
        .values
        .where((device) => device.macAddress.isNotEmpty)
        .length;
    lines.writeln('NetBIOS MAC candidates: $netbiosMacs/'
        '${_results['sockets']!.length}');
    final netlink = _netlink;
    if (netlink == null) {
      lines.writeln('Netlink MAC: pending');
    } else if (netlink.status != 'available') {
      lines.writeln('Netlink MAC: ${netlink.status}, $_netlinkMs ms');
    } else {
      final count =
          _results['sockets']!.keys.where(netlink.addresses.containsKey).length;
      lines.writeln('Netlink MAC: available, $count/'
          '${_results['sockets']!.length} MACs, $_netlinkMs ms');
    }
    lines
      ..writeln('MAC candidates may be stale or identify a different adapter; '
          'verify before use.')
      ..writeln('')
      ..writeln('IP | socket | NB | mDNS | LLMNR | RPC | name (source) '
          '| cache MAC | NetBIOS MAC | mDNS MAC | SNMP MAC | Netlink MAC');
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
      String mac(String method) {
        if (_macConflicts[method]?.contains(ip) == true) return 'conflict';
        final value = _results[method]![ip]?.macAddress ?? '';
        return value.isEmpty ? '-' : value;
      }

      lines.writeln('${ip.split('.').last} | ${result("sockets")} | '
          '${result("NetBIOS")} | '
          '${result("mDNS")} | ${result("LLMNR")} | '
          '${result("Windows RPC")} | $names | ${arp?.addresses[ip] ?? "-"} '
          '| ${mac("NetBIOS")} | ${mac("mDNS MAC")} '
          '| ${mac("SNMP MAC")} | ${netlink?.status == "available" ? netlink?.addresses[ip] ?? "-" : "-"}');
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
