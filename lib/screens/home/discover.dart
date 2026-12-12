import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:simple_wake_on_lan/l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'bottom_sheet_form.dart';
import '../../services/data.dart';
import '../../services/ipv4_network.dart';
import '../../services/discovery_settings.dart';
import '../../services/network.dart';
import '../../services/device_names.dart';
import '../../services/device_types.dart';
import '../../services/ssdp_discovery.dart';
import '../../services/windows_names.dart';
import '../../widgets/layout_elements.dart';
import '../../widgets/universal_ui_components.dart';

typedef DiscoveryNameScan = Stream<NetworkDevice> Function(
    String wifiIp, String subnet, Stream<int> hosts);

class _NameLookupQueue {
  _NameLookupQueue(this.concurrency, this.onError);

  final int concurrency;
  final void Function(Object, StackTrace) onError;
  final Queue<Future<void> Function()> _waiting = Queue();
  final Completer<void> _done = Completer<void>();
  int _running = 0;
  bool _closed = false;
  bool _cancelled = false;

  void add(Future<void> Function() task) {
    if (_closed) return;
    _waiting.add(task);
    _drain();
  }

  Future<void> finish() {
    _closed = true;
    _drain();
    return _done.future;
  }

  void cancel() {
    _cancelled = true;
    _closed = true;
    _waiting.clear();
    if (!_done.isCompleted) _done.complete();
  }

  void _drain() {
    while (!_cancelled && _running < concurrency && _waiting.isNotEmpty) {
      final task = _waiting.removeFirst();
      _running++;
      _run(task);
    }
    if (_closed && _running == 0 && _waiting.isEmpty && !_done.isCompleted) {
      _done.complete();
    }
  }

  Future<void> _run(Future<void> Function() task) async {
    try {
      await task();
    } catch (error, stack) {
      if (!_cancelled) onError(error, stack);
    } finally {
      _running--;
      _drain();
    }
  }
}

class DiscoverPage extends StatefulWidget {
  final Function(List<StorageDevice>, String?) updateDevicesList;
  final List<StorageDevice> devices;
  final Future<String?> Function()? wifiIp;
  final Future<String?> Function()? wifiSubmask;
  final Future<bool> Function()? thoroughDiscovery;
  final Stream<NetworkDevice> Function(String, void Function(double),
      void Function(String, Map<int, String>), bool)? scan;
  @visibleForTesting
  final List<DiscoveryNameScan>? nameScans;
  @visibleForTesting
  final Future<String> Function(String)? reverseLookup;
  @visibleForTesting
  final Future<String?> Function(String)? rpcLookup;
  @visibleForTesting
  final Stream<SsdpDetails> Function(String, Set<String>)? ssdpScan;

  const DiscoverPage(
      {super.key,
      required this.updateDevicesList,
      required this.devices,
      this.wifiIp,
      this.wifiSubmask,
      this.thoroughDiscovery,
      this.scan,
      this.nameScans,
      this.reverseLookup,
      this.rpcLookup,
      this.ssdpScan});

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  @override
  void initState() {
    super.initState();
    _subnetFuture = initSubnet();
    // Starting the scan mid push-transition drops frames; wait for it to settle.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final animation = ModalRoute.of(context)?.animation;
      if (animation == null || animation.isCompleted) {
        _deviceDiscovery();
      } else {
        _routeAnimation = animation..addStatusListener(_startScanWhenSettled);
      }
    });
  }

  Animation<double>? _routeAnimation;

  void _startScanWhenSettled(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _routeAnimation?.removeStatusListener(_startScanWhenSettled);
    _routeAnimation = null;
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
  final List<StreamController<int>> _nameTargets = [];
  final List<_NameLookupQueue> _nameQueues = [];
  final Map<String, NetworkDevice> _devices = {};
  final Map<String, SsdpDetails> _ssdp = {};
  StreamSubscription<SsdpDetails>? _ssdpSubscription;
  Completer<void>? _ssdpCompletion;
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
      _ssdp.clear();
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
    String? submask;
    try {
      submask =
          await (widget.wifiSubmask?.call() ?? NetworkInfo().getWifiSubmask());
    } catch (error) {
      // The sweep falls back to the /24 it always assumed.
      debugPrint('Could not obtain the subnet mask: $error');
    }
    if (!mounted || generation != _generation) return;
    final subnet = ip.substring(0, ip.lastIndexOf('.'));
    final block = discoveryBlock(localAddress: ip, subnetMask: submask);
    setState(() => _subnet = block?.cidr ?? subnet);
    final allowedHosts = block?.hosts.toSet() ?? <String>{};
    final ssdpCompletion = Completer<void>();
    _ssdpCompletion = ssdpCompletion;
    final ssdpStream = widget.ssdpScan?.call(ip, allowedHosts) ??
        (widget.scan == null
            ? discoverSsdp(ip, allowedHosts)
            : const Stream<SsdpDetails>.empty());
    _ssdpSubscription = ssdpStream.listen((details) {
      if (!mounted ||
          generation != _generation ||
          !allowedHosts.contains(details.address)) {
        return;
      }
      final previous = _ssdp[details.address];
      setState(() => _ssdp[details.address] =
          previous == null ? details : betterSsdpDetails(previous, details));
    }, onError: (Object error) {
      debugPrint('SSDP discovery failed: $error');
      if (!ssdpCompletion.isCompleted) ssdpCompletion.complete();
    }, onDone: () {
      if (!ssdpCompletion.isCompleted) ssdpCompletion.complete();
    }, cancelOnError: true);
    void progress(double value) {
      if (!mounted || generation != _generation) return;
      // Probes finish in bursts; the bar cannot show finer than a percent.
      final samePercent =
          (value * 100).floor() == (_progress.value * 100).floor();
      if (value < 1 && samePercent) return;
      _progress.value = value;
    }

    void onPorts(String address, Map<int, String> results) {
      if (generation == _generation &&
          (results[135] == 'open' || results[135] == 'cancelled')) {
        _rpcCandidates.add(address);
      }
    }

    final scans = widget.nameScans ??
        <DiscoveryNameScan>[
          (ip, subnet, hosts) =>
              findDevicesByNetbios(ip, subnet, hostSuffixStream: hosts),
          (ip, subnet, hosts) => findDevicesByUnicastPtr(ip, subnet,
              port: 5353, label: 'mDNS', hostSuffixStream: hosts),
          (ip, subnet, hosts) => findDevicesByUnicastPtr(ip, subnet,
              port: 5355, label: 'LLMNR', hostSuffixStream: hosts),
        ];
    final targets = List.generate(scans.length, (_) => StreamController<int>());
    _nameTargets.addAll(targets);
    final nameTasks = List.generate(
        scans.length,
        (i) => _runMethod('name lookup',
            scans[i](ip!, subnet, targets[i].stream), generation));

    void updateName(String address, String? name) {
      if (!mounted ||
          generation != _generation ||
          name == null ||
          name.isEmpty) {
        return;
      }
      final previous = _devices[address];
      if (previous != null && previous.hostName.isEmpty) {
        setState(() {
          _devices[address] = previous.copyWith(hostName: name);
        });
      }
    }

    void lookupError(Object error, StackTrace stack) {
      debugPrint('Device name lookup failed: $error');
      if (mounted && generation == _generation) {
        setState(() => _scanFailed = true);
      }
    }

    final reverseQueue = _NameLookupQueue(8, lookupError);
    final rpcQueue = _NameLookupQueue(8, lookupError);
    _nameQueues.addAll([reverseQueue, rpcQueue]);

    void onDevice(NetworkDevice device) {
      final address = device.ipAddress;
      // The name protocols only sweep the local /24; devices elsewhere in a
      // wider subnet still get reverse DNS below.
      final suffix = int.tryParse(address.split('.').last);
      if (suffix != null &&
          suffix >= 1 &&
          suffix <= 254 &&
          address.startsWith('$subnet.')) {
        for (final target in targets) {
          target.add(suffix);
        }
      }
      reverseQueue.add(() async {
        if (!mounted ||
            generation != _generation ||
            _devices[address]?.hostName.isNotEmpty != false) {
          return;
        }
        try {
          final name = widget.reverseLookup != null
              ? await widget.reverseLookup!(address)
              : (await InternetAddress(address)
                      .reverse()
                      .timeout(const Duration(seconds: 2)))
                  .host;
          if (name != address) updateName(address, name);
        } on SocketException catch (error) {
          debugPrint('Reverse DNS failed: ${error.message}');
        } on TimeoutException {
          debugPrint('Reverse DNS timed out');
        }
      });
      if (_rpcCandidates.contains(address)) {
        rpcQueue.add(() async {
          if (!mounted ||
              generation != _generation ||
              _devices[address]?.hostName.isNotEmpty != false) {
            return;
          }
          try {
            final name = await (widget.rpcLookup?.call(address) ??
                lookupWindowsRpcName(address));
            updateName(address, name);
          } on SocketException catch (error) {
            debugPrint('Windows RPC failed: ${error.message}');
          } on TimeoutException {
            debugPrint('Windows RPC timed out');
          } on FormatException catch (error) {
            debugPrint('Windows RPC failed: ${error.message}');
          }
        });
      }
    }

    await _runMethod(
        'discovery',
        widget.scan?.call(subnet, progress, onPorts, thorough) ??
            findDevices(subnet, progress,
                onPortResults: onPorts,
                thorough: thorough,
                hosts: block?.hosts),
        generation,
        onDevice: onDevice);
    if (!mounted || generation != _generation) return;
    for (final target in targets) {
      target.close();
    }
    if (_devices.isNotEmpty) setState(() => _resolvingNames = true);
    await Future.wait([
      ...nameTasks,
      reverseQueue.finish(),
      rpcQueue.finish(),
      ssdpCompletion.future
    ]);
    if (!mounted || generation != _generation) return;
    _nameTargets.removeWhere(targets.contains);
    _nameQueues.remove(reverseQueue);
    _nameQueues.remove(rpcQueue);
    _ssdpSubscription = null;
    _ssdpCompletion = null;
    setState(() {
      _running = false;
    });
  }

  Future<void> _runMethod(
      String method, Stream<NetworkDevice> stream, int generation,
      {void Function(NetworkDevice)? onDevice}) async {
    final completion = Completer<void>();
    _completions.add(completion);
    late final StreamSubscription<NetworkDevice> subscription;
    subscription = stream.listen((device) {
      if (!mounted || generation != _generation) return;
      final previous = _devices[device.ipAddress];
      if (method == 'discovery' && previous == null) {
        setState(() {
          _devices[device.ipAddress] = device;
        });
        onDevice?.call(device);
      } else if (previous != null &&
          previous.hostName.isEmpty &&
          device.hostName.isNotEmpty) {
        setState(() {
          _devices[device.ipAddress] =
              previous.copyWith(hostName: device.hostName);
        });
      }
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

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_startScanWhenSettled);
    _cancelDiscovery();
    _progress.dispose();
    super.dispose();
  }

  void _cancelDiscovery() {
    _generation++;
    _ssdpSubscription?.cancel();
    _ssdpSubscription = null;
    if (_ssdpCompletion?.isCompleted == false) _ssdpCompletion!.complete();
    _ssdpCompletion = null;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    for (final completion in _completions) {
      if (!completion.isCompleted) completion.complete();
    }
    for (final target in _nameTargets) {
      target.close();
    }
    for (final queue in _nameQueues) {
      queue.cancel();
    }
    _subscriptions.clear();
    _completions.clear();
    _nameTargets.clear();
    _nameQueues.clear();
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
                              final device = devices[index];
                              final details = _ssdp[device.ipAddress];
                              final name =
                                  discoveryName(device.hostName, details);
                              final type =
                                  device.deviceType != DeviceTypes.generic
                                      ? device.deviceType
                                      : guessDiscoveryType(
                                          device.hostName, details);
                              String? title, subtitle;
                              if (name.isNotEmpty) {
                                title = name;
                                subtitle = device.ipAddress;
                              } else {
                                title = device.ipAddress;
                              }
                              if (details?.manufacturer.isNotEmpty == true) {
                                subtitle = [
                                  if (subtitle != null) subtitle,
                                  details!.manufacturer,
                                ].join(' • ');
                              }
                              return DeviceCard(
                                title: title,
                                subtitle: subtitle,
                                deviceType: type,
                                showStatus: false,
                                onTap: () => showCustomBottomSheet(
                                    context: context,
                                    formPage: NetworkDeviceFormPage(
                                        title: AppLocalizations.of(context)!
                                            .discoverAddDeviceAlertTitle,
                                        device: device.copyWith(
                                            hostName: name,
                                            deviceType: type,
                                            wolPort: 9),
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
              leading: SizedBox(
                height: double.infinity,
                child: _ScanningIcon(spinning: _running),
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

class _ScanningIcon extends StatefulWidget {
  final bool spinning;
  const _ScanningIcon({required this.spinning});

  @override
  State<_ScanningIcon> createState() => _ScanningIconState();
}

class _ScanningIconState extends State<_ScanningIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(seconds: 2));

  @override
  void initState() {
    super.initState();
    if (widget.spinning) _controller.repeat();
  }

  @override
  void didUpdateWidget(_ScanningIcon old) {
    super.didUpdateWidget(old);
    if (widget.spinning) {
      if (_controller.value == 1) _controller.value = 0;
      _controller.repeat();
    } else if (_controller.isAnimating) {
      // Finish the current turn instead of stopping mid-rotation.
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
      turns: _controller, child: const Icon(Icons.radar, size: 40));
}
