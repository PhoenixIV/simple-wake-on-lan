import 'dart:async';
import 'package:flutter/material.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'bottom_sheet_form.dart';
import '../../services/data.dart';
import '../../services/network.dart';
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
    String? subnet = await NetworkInfo()
        .getWifiIP()
        .then((value) => value?.substring(0, value.lastIndexOf('.')));

    if (!mounted) return subnet;

    setState(() {
      _subnet = subnet;
    });
    return subnet;
  }

  // variables for discovering network devices and showing the progress in the ui
  StreamSubscription<NetworkDevice>? _subscription;
  final List<NetworkDevice> _devices = [];
  // TEST: benchmark results ping vs. sockets
  final List<NetworkDevice> _socketDevices = [];
  String _phase = '';
  int? _pingMs;
  int? _socketMs;
  // only the progress bar listens to this, so the page isn't rebuilt per ping
  final ValueNotifier<double> _progress = ValueNotifier<double>(0.0);

  // method to discover devices on the network
  Future<void> _deviceDiscovery() async {
    setState(() {
      _devices.clear();
      _socketDevices.clear();
      _pingMs = null;
      _socketMs = null;
      _phase = 'ping';
    });
    _progress.value = 0.0;
    final pingWatch = Stopwatch()..start();

    final subnet = await _subnetFuture;
    if (!mounted || subnet == null) return;

    final stream = findDevicesInNetwork(subnet, (progress) {
      if (!mounted) return;
      _progress.value = progress;
    });

    _subscription = stream.listen((device) {
      if (!mounted) {
        // Exit the loop if the widget is no longer mounted.
        _subscription = null;
        return;
      }
      setState(() {
        _devices.add(device);
        //_devices.sort();
        _devices.sort((NetworkDevice a, NetworkDevice b) => -a.compareTo(b));
      });
    }, onDone: () {
      if (!mounted) return;
      setState(() {
        _pingMs = pingWatch.elapsedMilliseconds;
        _phase = 'socket';
      });
      _socketDiscovery(subnet);
    });
  }

  // TEST: runs after the ping scan, same subnet
  void _socketDiscovery(String subnet) {
    _progress.value = 0.0;
    final watch = Stopwatch()..start();
    _subscription = findDevicesBySockets(subnet, (progress) {
      if (!mounted) return;
      _progress.value = progress;
    }).listen((device) {
      if (!mounted) return;
      setState(() {
        _socketDevices.add(device);
        _socketDevices
            .sort((NetworkDevice a, NetworkDevice b) => -a.compareTo(b));
      });
    }, onDone: () {
      if (!mounted) return;
      setState(() {
        _socketMs = watch.elapsedMilliseconds;
        _phase = 'done';
        _subscription = null;
      });
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _progress.dispose();
    super.dispose();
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
    return RefreshIndicator(
      // on refresh call network method and update the list
      onRefresh: () async {
        // on refresh should just be called when a scan of the network is done
        if (_subscription == null) {
          _subnetFuture = initSubnet();
          _deviceDiscovery();
        }
      },
      child: Column(
        children: [
          Visibility(
              visible: _subscription != null,
              child: ValueListenableBuilder<double>(
                  valueListenable: _progress,
                  builder: (context, value, _) =>
                      LinearProgressIndicator(value: value))),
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
                  child: Text(_testReport()),
                ),
                TextTitle(
                  title:
                      AppLocalizations.of(context)!.discoverNetworkDevicesTitle,
                  children: [
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_devices.isNotEmpty)
                          ListView.builder(
                            physics: const NeverScrollableScrollPhysics(),
                            shrinkWrap: true,
                            itemCount: _devices.length,
                            itemBuilder: (context, index) {
                              String? title, subtitle;
                              if (_devices[index].hostName != "") {
                                title = _devices[index].hostName;
                                subtitle = _devices[index].ipAddress;
                              } else {
                                title = _devices[index].ipAddress;
                              }
                              return DeviceCard(
                                title: title,
                                subtitle: subtitle,
                                onTap: () => showCustomBottomSheet(
                                    context: context,
                                    formPage: NetworkDeviceFormPage(
                                        title: AppLocalizations.of(context)!
                                            .discoverAddDeviceAlertTitle,
                                        device: _devices[index]
                                            .copyWith(wolPort: 9),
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

  // TEST: per machine comparison of the ping and socket run
  String _testReport() {
    final ping = {for (final d in _devices) d.ipAddress: d.hostName};
    final sock = {for (final d in _socketDevices) d.ipAddress: d.hostName};
    final ips = {...ping.keys, ...sock.keys}.toList()
      ..sort((a, b) => int.parse(a.split('.').last)
          .compareTo(int.parse(b.split('.').last)));
    final both = ips.where((ip) => ping.containsKey(ip) && sock.containsKey(ip));
    final total = ips.length;
    String pct(int n) => total == 0 ? '-' : '${n * 100 ~/ total}%';
    final lines = StringBuffer()
      ..writeln('TEST phase: $_phase (total unique machines: $total)')
      ..writeln('ping:    ${_pingMs ?? "..."} ms, found ${ping.length} '
          '(${pct(ping.length)})')
      ..writeln('sockets: ${_socketMs ?? "..."} ms, found ${sock.length} '
          '(${pct(sock.length)})')
      ..writeln('found by both: ${both.length}')
      ..writeln('')
      ..writeln('IP | ping | sockets | host');
    for (final ip in ips) {
      final host = ping[ip] ?? sock[ip] ?? '';
      lines.writeln('${ip.split('.').last} | '
          '${ping.containsKey(ip) ? "YES" : "no"} | '
          '${sock.containsKey(ip) ? "YES" : "no"} | $host');
    }
    return lines.toString();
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
