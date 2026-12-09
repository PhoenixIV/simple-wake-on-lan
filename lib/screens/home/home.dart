import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'package:simple_wake_on_lan/screens/home/discover.dart';
import '../../widgets/layout_elements.dart';
import 'bottom_sheet_form.dart';
import 'package:simple_wake_on_lan/l10n/app_localizations.dart';
import '../../services/database.dart';
import '../../services/data.dart';
import '../../services/network.dart';
import '../../widgets/chip_cards.dart';
import '../../widgets/universal_ui_components.dart';

// This is the type used by the popup menu below.
enum SortingOrder { alphabetical, recently, type }

final homeRouteObserver = RouteObserver<PageRoute<dynamic>>();

class HomePage extends StatefulWidget {
  HomePage(
      {super.key,
      required this.title,
      required this.onSelectedMenuChange,
      required this.selectedMenu,
      required this.onSelectedDeviceTypesChange,
      required this.deviceTypesValues,
      this.loadDevices,
      this.statusProbe});

  final String title;

  final ValueChanged<SortingOrder> onSelectedMenuChange;
  final SortingOrder selectedMenu;

  final ValueChanged<List<bool>> onSelectedDeviceTypesChange;
  final List<bool> deviceTypesValues;

  @visibleForTesting
  final Future<List<StorageDevice>> Function()? loadDevices;
  @visibleForTesting
  final Future<bool?> Function(String)? statusProbe;

  final chipsDeviceTypes = AppConstants().getChipsDeviceTypes();

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with WidgetsBindingObserver, RouteAware {
  final _deviceStorage = DeviceStorage();
  List<StorageDevice> _devicesRaw = [];
  List<StorageDevice> _devices = [];
  bool _isLoading = false;
  bool _loadError = false;

  late List<bool> deviceTypesValues = widget.deviceTypesValues;

  late SortingOrder selectedMenu = widget.selectedMenu;

  Timer? _statusTimer;
  int _statusGeneration = 0;
  final Map<String, int> _deviceChecks = {};
  bool _routeVisible = true;
  late bool _foreground;
  PageRoute<dynamic>? _route;

  bool get _statusActive => _foreground && _routeVisible;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _initializeDevices();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && route != _route) {
      homeRouteObserver.unsubscribe(this);
      _route = route;
      _routeVisible = route.isCurrent;
      homeRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    _routeVisible = false;
    _stopStatusChecks();
  }

  @override
  void didPopNext() {
    _routeVisible = true;
    if (_foreground) _restartStatusChecks();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (_statusActive) {
      _restartStatusChecks();
    } else {
      _stopStatusChecks();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    homeRouteObserver.unsubscribe(this);
    _stopStatusChecks();
    super.dispose();
  }

  Future<void> _initializeDevices() async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _loadError = false;
    });

    try {
      final devices =
          await (widget.loadDevices ?? _deviceStorage.loadDevices)();
      if (!mounted) return;
      setState(() {
        _devicesRaw = devices;
      });
      filterDevicesByType();
      sortDevices();
      _restartStatusChecks();
    } on Exception catch (error) {
      debugPrint('Failed to load devices (${error.runtimeType}).');
      if (mounted) {
        setState(() {
          _loadError = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  /// sort Devices by chipsDeviceTypes selection
  void filterDevicesByType() {
    List<StorageDevice> sortedDevices = [];
    for (StorageDevice device in _devicesRaw) {
      if (device.deviceType == null) {
        sortedDevices.add(device);
      } else {
        for (int i = 0; i < widget.chipsDeviceTypes.length; i++) {
          if (deviceTypesValues[i] &&
              device.deviceType == widget.chipsDeviceTypes[i].value) {
            sortedDevices.add(device);
            break;
          }
        }
      }
    }
    setState(() {
      _devices = sortedDevices;
    });
  }

  /// sort devices by selectedMenu value. [alphabetical], [recently] and [type] are possible.
  void sortDevices() {
    switch (selectedMenu) {
      case SortingOrder.alphabetical:
        setState(() {
          _devices.sort((a, b) =>
              a.hostName.toLowerCase().compareTo(b.hostName.toLowerCase()));
        });
        break;
      case SortingOrder.recently:
        setState(() {
          _devices.sort((a, b) => b.modified.compareTo(a.modified));
        });
        break;
      case SortingOrder.type:
        setState(() {
          _devices.sort((a, b) => a.deviceType == null
              ? -1
              : a.deviceType!.compareTo(b.deviceType ?? ''));
        });
        break;
    }
  }

  void _stopStatusChecks() {
    _statusTimer?.cancel();
    _statusTimer = null;
    _statusGeneration++;
    _deviceChecks.clear();
  }

  Future<void> _restartStatusChecks() {
    _stopStatusChecks();
    if (!mounted) return Future.value();
    setState(() {
      for (final device in _devicesRaw) {
        device.isOnline = null;
      }
    });
    if (!_statusActive) return Future.value();
    _statusTimer = Timer.periodic(
        const Duration(seconds: AppConstants.homeStatusInterval), (timer) {
      checkAllDevicesStatus();
    });
    return checkAllDevicesStatus();
  }

  /// Check all devices, including those hidden by the current filter.
  Future<void> checkAllDevicesStatus() async {
    await Future.wait(_devicesRaw.map(checkDeviceStatus));
  }

  /// Check a device and update the UI.
  /// if the widget is not mounted anymore, the function will stop
  Future<void> checkDeviceStatus(StorageDevice device) async {
    final generation = _statusGeneration;
    final check = (_deviceChecks[device.id] ?? 0) + 1;
    _deviceChecks[device.id] = check;
    bool isCurrent() =>
        mounted &&
        _statusActive &&
        generation == _statusGeneration &&
        _deviceChecks[device.id] == check &&
        _devicesRaw.any((item) => identical(item, device));
    void handleError(Object error) {
      debugPrint('Device status check failed (${error.runtimeType}).');
      if (isCurrent()) {
        setState(() {
          device.isOnline = null;
        });
      }
    }

    try {
      final isOnline =
          await (widget.statusProbe ?? deviceReachability)(device.ipAddress);
      if (isCurrent()) {
        setState(() {
          device.isOnline = isOnline;
        });
      }
    } on StateError catch (error) {
      handleError(error);
    } on Exception catch (error) {
      handleError(error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        leading: PopupMenuButton<SortingOrder>(
          icon: AppConstants.sort,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(
              Radius.circular(10.0),
            ),
          ),
          // The menu should appear below the button. The offset is dependent of the selected menu item so the offset is calculated dependent of
          // the current selected menu item.
          offset: Offset(0,
              00 + 50.0 * (SortingOrder.values[selectedMenu.index].index + 1)),
          initialValue: selectedMenu,
          // Callback that sets the selected popup menu item.
          onSelected: (SortingOrder item) {
            setState(() {
              selectedMenu = item;
              widget.onSelectedMenuChange(item);
            });
            sortDevices();
          },
          itemBuilder: (BuildContext context) => <PopupMenuEntry<SortingOrder>>[
            PopupMenuItem<SortingOrder>(
              value: SortingOrder.alphabetical,
              child: Row(children: [
                const Icon(Icons.sort_by_alpha),
                const SizedBox(width: 12),
                Flexible(
                    child: Text(
                        AppLocalizations.of(context)!.homeSortAlphabetical)),
              ]),
            ),
            PopupMenuItem<SortingOrder>(
              value: SortingOrder.recently,
              child: Row(children: [
                const Icon(Icons.update),
                const SizedBox(width: 12),
                Flexible(
                    child: Text(AppLocalizations.of(context)!.homeSortRecent)),
              ]),
            ),
            PopupMenuItem<SortingOrder>(
              value: SortingOrder.type,
              child: Row(children: [
                const Icon(Icons.devices_other),
                const SizedBox(width: 12),
                Flexible(
                    child: Text(AppLocalizations.of(context)!.homeSortType)),
              ]),
            ),
          ],
        ),
      ),
      floatingActionButton: _isLoading || _loadError
          ? null
          : ActionButton(
              onPressed: () async {
                final newDevice = await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (context) => DiscoverPage(
                            updateDevicesList: updateDevicesList,
                            devices: _devicesRaw,
                          )),
                );
                if (newDevice != null) {
                  setState(() {
                    _devicesRaw.add(newDevice);
                  });
                }
              },
              text: AppLocalizations.of(context)!.homeAddDeviceButton,
              icon: AppConstants.add),
      body: _loadError
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(AppLocalizations.of(context)!.settingsDataReadErrorText),
                  TextButton(
                    onPressed: _initializeDevices,
                    child: Text(AppLocalizations.of(context)!.retry),
                  ),
                ],
              ),
            )
          : buildListview(),
    );
  }

  /// callback function for updating the list of devices
  /// [devices] is the list of devices
  /// Refreshes status after changes, including deletion.
  void updateDevicesList(List<StorageDevice> devices, String? deviceId) {
    if (!mounted) return;
    setState(() {
      _devicesRaw = devices;
      filterDevicesByType();
      sortDevices();
    });
    _restartStatusChecks();
  }

  Widget buildListview() {
    return RefreshIndicator(
      onRefresh: () async {
        await _restartStatusChecks();
      },
      child: ListView(
        padding: AppConstants.screenPaddingScrollView,
        children: [
          TextTitle(
            title: AppLocalizations.of(context)!.homeFilterDevicesTitle,
            children: [
              SizedBox(
                height: 50,
                child: filterDevicesChipsV2(),
              ),
            ],
          ),
          TextTitle(
            title: AppLocalizations.of(context)!.homeDeviceListTitle,
            children: [buildDeviceList()],
          ),
        ],
      ),
    );
  }

  /// returns a List of Chips for filtering devices
  ListView filterDevicesChipsV2() {
    List<CustomChoiceChip<String>> chipsDeviceTypes =
        AppConstants().getChipsDeviceTypes(context: context);
    return ListView(
      primary: true,
      shrinkWrap: true,
      scrollDirection: Axis.horizontal,
      children: [
        Wrap(
            spacing: 5.0,
            children: List<Widget>.generate(chipsDeviceTypes.length, (index) {
              String? label = chipsDeviceTypes[index].label;
              IconData? icon = chipsDeviceTypes[index].icon;
              return ActionChip(
                avatar: Icon(icon),
                label: Row(
                  children: [
                    if (label != null) Text(label),
                  ],
                ),
                backgroundColor: deviceTypesValues[index]
                    ? Theme.of(context).colorScheme.secondaryContainer
                    : Theme.of(context).colorScheme.surface,
                side: BorderSide(
                  color: deviceTypesValues[index]
                      ? Theme.of(context).colorScheme.secondaryContainer
                      : Theme.of(context).colorScheme.secondary,
                  width: 1.0,
                ),
                // selected: mode == chipsTheme[index].value,
                onPressed: () {
                  setState(() {
                    deviceTypesValues[index] = !deviceTypesValues[index];
                    filterDevicesByType();
                  });
                },
              );
            })),
      ],
    );
  }

  /// returns a List of Chips for filtering devices
  ListView filterDevicesChipsV1() {
    List<CustomChoiceChip<String>> chipsDeviceTypes =
        AppConstants().getChipsDeviceTypes(context: context);
    return ListView(
      primary: true,
      shrinkWrap: true,
      scrollDirection: Axis.horizontal,
      children: [
        Wrap(
            spacing: 5.0,
            children: List<Widget>.generate(chipsDeviceTypes.length, (index) {
              String? label = chipsDeviceTypes[index].label;
              IconData? icon = chipsDeviceTypes[index].icon;
              return ChoiceChip(
                label: IntrinsicWidth(
                  child: Row(
                    children: [
                      if (label != null) Text(label),
                      if (icon != null) const SizedBox(width: 10.0),
                      if (icon != null) Icon(icon),
                    ],
                  ),
                ),
                selected: deviceTypesValues[index],
                onSelected: (bool selected) {
                  setState(() {
                    deviceTypesValues[index] = selected;
                    filterDevicesByType();
                  });
                },
              );
            })),
      ],
    );
  }

  /// returns the list of devices
  Widget buildDeviceList() {
    return _isLoading
        ? const Center(
            child: CircularProgressIndicator(),
          )
        : _devices.isEmpty
            ? Text(AppLocalizations.of(context)!.homeNoDevices,
                style: Theme.of(context).textTheme.bodyMedium)
            : ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _devices.length,
                itemBuilder: (context, index) {
                  final device = _devices[index];
                  return buildDevice(device);
                },
              );
  }

  /// returns a single device card
  DeviceCard buildDevice(StorageDevice device) {
    String title;
    String? subtitle;
    if (device.hostName != "") {
      title = device.hostName;
      subtitle = device.ipAddress;
    } else {
      title = device.ipAddress;
    }
    return DeviceCard(
      isOnline: device.isOnline,
      title: title,
      subtitle: subtitle,
      deviceType: device.deviceType,
      onTap: () {
        showDeviceOptionsDialog(device: device);
      },
    );
  }

  /// shows the alert dialog for waking and editing the device
  void showDeviceOptionsDialog({required StorageDevice device}) {
    String title = "", subtitle1 = "", subtitle2 = "";
    if (device.hostName != "") {
      title = device.hostName;
      subtitle1 = "${AppConstants.ipText}: ${device.ipAddress}";
      subtitle2 = "${AppConstants.macText}: ${device.macAddress}";
    } else if (device.macAddress != "") {
      title = device.ipAddress;
      subtitle1 = "${AppConstants.macText}: ${device.macAddress}";
    }
    showDialog(
        context: context,
        builder: (BuildContext context) {
          return deviceInfoDialog(
              device: device,
              title: title,
              subtitle1: subtitle1,
              subtitle2: subtitle2);
        });
  }

  /// returns the actual alert dialog for waking and editing the device
  Widget deviceInfoDialog(
      {required StorageDevice device,
      required String title,
      required String subtitle1,
      required String subtitle2}) {
    final strings = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Row(
        children: [
          Icon(getIcon(device.deviceType)),
          const SizedBox(width: 12),
          Expanded(child: Text(title)),
          IconButton(
            tooltip: strings.homeDeviceCardEditButton,
            icon: const Icon(AppConstants.edit),
            onPressed: () {
              Navigator.of(context).pop();
              showCustomBottomSheet(
                  context: context,
                  formPage: EditDeviceFormPage(
                      title: strings.homeEditDeviceAlertTitle,
                      device: device,
                      devices: _devicesRaw,
                      onSubmitDeviceCallback: updateDevicesList));
            },
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (device.isOnline != null)
              Text(
                device.isOnline!
                    ? strings.homeDeviceCardOnline
                    : strings.homeDeviceCardOffline,
                style: TextStyle(
                  color: device.isOnline!
                      ? AppConstants.successMessageColor
                      : Theme.of(context).colorScheme.error,
                ),
              ),
            if (subtitle1 != "") Text(subtitle1),
            if (subtitle2 != "") Text(subtitle2),
            const SizedBox(height: 24),
            SizedBox(
              height: 56,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  showWakeUpDialog(device);
                },
                icon: const Icon(AppConstants.wakeUp),
                label: Text(strings.homeDeviceCardWakeButton),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// shows the Alert Dialog for waking the device.
  /// [device] is the device to wake.
  Future<dynamic> showWakeUpDialog(StorageDevice device) {
    Stream<List<Message>>? wakeStream;
    return showDialog(
        context: context,
        builder: (context) {
          wakeStream ??= sendWolAndGetMessages(
              context: context, device: device.toNetworkDevice());
          return StreamBuilder<List<Message>>(
              stream: wakeStream,
              builder: (BuildContext context,
                  AsyncSnapshot<List<Message>> snapshot) {
                // set color, text and icon of dialog box according to the arrived messages
                Color? color;
                String rightText = AppLocalizations.of(context)!.cancel;
                IconData? rightIcon = AppConstants.denyIcon;
                if (snapshot.hasData &&
                    snapshot.data!.last.type == MsgType.online) {
                  color = AppConstants.successMessageColor;
                  rightText = AppLocalizations.of(context)!.done;
                  rightIcon = AppConstants.checkIcon;
                }

                if (snapshot.hasData &&
                    snapshot.data!.last.type == MsgType.error) {
                  color = Theme.of(context).colorScheme.error;
                  rightText = AppLocalizations.of(context)!.ok;
                  rightIcon = null;
                }

                return customDualChoiceAlertdialog(
                  title: AppLocalizations.of(context)!.homeWolCardTitle,
                  child: snapshot.hasData
                      ? SizedBox(
                          width: 200,
                          child: ListView.separated(
                            separatorBuilder: (context, index) =>
                                const Divider(),
                            shrinkWrap: true,
                            itemCount: snapshot.data!.length,
                            itemBuilder: (context, index) {
                              final Message message = snapshot.data![index];
                              return Text(
                                message.text,
                                style: TextStyle(
                                  color: (message.type == MsgType.error)
                                      ? Theme.of(context).colorScheme.error
                                      : (message.type == MsgType.check ||
                                              message.type == MsgType.online)
                                          ? AppConstants.successMessageColor
                                          : null,
                                ),
                              );
                            },
                          ),
                        )
                      : const Center(
                          child: CircularProgressIndicator(),
                        ),
                  icon: AppConstants.wakeUp,
                  iconColor: color,
                  rightText: rightText,
                  rightIcon: rightIcon,
                  rightOnPressed: () => {Navigator.of(context).pop()},
                );
              });
        });
  }
}
