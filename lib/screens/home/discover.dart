import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'bottom_sheet_form.dart';
import '../../services/data.dart';
import '../../services/discovery_settings.dart';
import '../../services/network.dart';
import '../../services/device_names.dart';
import '../../services/windows_names.dart';
import '../../widgets/layout_elements.dart';
import '../../widgets/universal_ui_components.dart';

class DiscoverPage extends StatefulWidget {
  final Function(List<StorageDevice>, String?) updateDevicesList;
  final List<StorageDevice> devices;
  final Future<String?> Function()? wifiIp;
  final Future<bool> Function()? thoroughDiscovery;
  final Stream<NetworkDevice> Function(String, void Function(double),
      void Function(String, Map<int, String>), bool)? scan;

  const DiscoverPage(
      {Key? key,
      required this.updateDevicesList,
      required this.devices,
      this.wifiIp,
      this.thoroughDiscovery,
      this.scan})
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
    final ip = await (widget.wifiIp?.call() ?? NetworkInfo().getWifiIP());
    final address = ip == null ? null : InternetAddress.tryParse(ip);
    final subnet = address?.type == InternetAddressType.IPv4
        ? ip!.substring(0, ip.lastIndexOf('.'))
        : null;

    return subnet == null ? null : ip;
  }

  final List<StreamSubscription<NetworkDevice>> _subscriptions = [];
  final List<Completer<void>> _completions = [];
  final Map<String, NetworkDevice> _devices = {};
  final Set<String> _rpcCandidates = {};
  bool _running = false;
  bool _resolvingNames = false;
  bool _scanFailed = false;
  int _generation = 0;
  final ValueNotifier<double> _progress = ValueNotifier<double>(0.0);

  Future<void> _deviceDiscovery() async {
    _cancelDiscovery();
    final generation = _generation;
    setState(() {
      _devices.clear();
      _rpcCandidates.clear();
      _running = true;
      _resolvingNames = false;
      _scanFailed = false;
      _subnet = null;
    });
    _progress.value = 0.0;
    String? ip;
    try {
      ip = await _subnetFuture;
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _running = false;
        _scanFailed = true;
      });
      debugPrint('Could not obtain Wi-Fi address: $error');
      return;
    }
    if (!mounted || generation != _generation) return;
    if (ip == null) {
      setState(() {
        _running = false;
      });
      return;
    }
    bool thorough;
    try {
      thorough = await (widget.thoroughDiscovery?.call() ??
          (Platform.isAndroid || Platform.isIOS
              ? DiscoverySettings.getThoroughDiscovery()
              : Future.value(false)));
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _running = false;
        _scanFailed = true;
      });
      debugPrint('Could not read discovery settings: $error');
      return;
    }
    if (!mounted || generation != _generation) return;
    final subnet = ip.substring(0, ip.lastIndexOf('.'));
    setState(() => _subnet = subnet);
    void progress(double value) {
      if (mounted && generation == _generation) _progress.value = value;
    }

    void onPorts(String address, Map<int, String> results) {
      if (generation == _generation &&
          (results[135] == 'open' || results[135] == 'cancelled')) {
        _rpcCandidates.add(address);
      }
    }

    await _runMethod(
        'discovery',
        widget.scan?.call(subnet, progress, onPorts, thorough) ??
            findDevices(subnet, progress,
                onPortResults: onPorts, thorough: thorough),
        generation);
    if (!mounted || generation != _generation) return;
    final hosts = _devices.keys
        .map((address) => int.parse(address.split('.').last))
        .toList();
    if (hosts.isNotEmpty) {
      setState(() => _resolvingNames = true);
      await Future.wait([
        _runMethod('NetBIOS',
            findDevicesByNetbios(ip, subnet, hostSuffixes: hosts), generation),
        _runMethod(
            'mDNS',
            findDevicesByUnicastPtr(ip, subnet,
                port: 5353, label: 'mDNS', hostSuffixes: hosts),
            generation),
        _runMethod(
            'LLMNR',
            findDevicesByUnicastPtr(ip, subnet,
                port: 5355, label: 'LLMNR', hostSuffixes: hosts),
            generation),
        _runMethod('Windows RPC', _windowsNames(), generation),
      ]);
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _running = false;
    });
  }

  Future<void> _runMethod(
      String method, Stream<NetworkDevice> stream, int generation) async {
    final completion = Completer<void>();
    _completions.add(completion);
    late final StreamSubscription<NetworkDevice> subscription;
    subscription = stream.listen((device) {
      if (!mounted || generation != _generation) return;
      setState(() {
        final previous = _devices[device.ipAddress];
        if (method == 'discovery' ||
            (previous != null &&
                previous.hostName.isEmpty &&
                device.hostName.isNotEmpty)) {
          _devices[device.ipAddress] = device;
        }
      });
    }, onError: (Object error, StackTrace stack) {
      debugPrint('Discovery $method failed: $error');
      if (mounted && generation == _generation) {
        setState(() => _scanFailed = true);
      }
      if (!completion.isCompleted) completion.complete();
    }, onDone: () {
      if (!completion.isCompleted) completion.complete();
    }, cancelOnError: true);
    _subscriptions.add(subscription);
    await completion.future;
    _subscriptions.remove(subscription);
    _completions.remove(completion);
  }

  Stream<NetworkDevice> _windowsNames() async* {
    final results = await Future.wait(_rpcCandidates.map((address) async {
      try {
        final name = await lookupWindowsRpcName(address);
        return name == null
            ? null
            : NetworkDevice(ipAddress: address, hostName: name);
      } on SocketException catch (error) {
        debugPrint('Windows RPC $address: $error');
      } on TimeoutException catch (error) {
        debugPrint('Windows RPC $address: $error');
      } on FormatException catch (error) {
        debugPrint('Windows RPC $address: $error');
      }
      return null;
    }));
    for (final device in results.whereType<NetworkDevice>()) {
      yield device;
    }
  }

  @override
  void dispose() {
    _cancelDiscovery();
    _progress.dispose();
    super.dispose();
  }

  void _cancelDiscovery() {
    _generation++;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    for (final completion in _completions) {
      if (!completion.isCompleted) completion.complete();
    }
    _subscriptions.clear();
    _completions.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.discoverTitle),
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
    final devices = _devices.values.toList()..sort((a, b) => a.compareTo(b));
    return RefreshIndicator(
      // on refresh call network method and update the list
      onRefresh: () async {
        _subnetFuture = initSubnet();
        await _deviceDiscovery();
      },
      child: Column(
        children: [
          Visibility(
              visible: _running,
              child: ValueListenableBuilder<double>(
                  valueListenable: _progress,
                  builder: (context, value, _) => LinearProgressIndicator(
                      value: _resolvingNames ? null : value))),
          Expanded(
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: AppConstants.screenPaddingScrollView,
              children: [
                TextTitle(
                  children: [
                    if (_scanFailed)
                      Text(AppLocalizations.of(context)!.discoverScanFailed),
                    getSubnetInfo(),
                  ],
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
