import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_wake_on_lan/l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/screens/home/discover.dart';
import 'package:simple_wake_on_lan/screens/home/bottom_sheet_form.dart';
import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/services/device_types.dart';
import 'package:simple_wake_on_lan/services/ssdp_discovery.dart';
import 'package:simple_wake_on_lan/widgets/layout_elements.dart';

void main() {
  testWidgets('refresh cancels a scan and dispose cancels its replacement',
      (tester) async {
    final scans = <StreamController<NetworkDevice>>[];
    var cancellations = 0;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
        wifiSubmask: () async => '255.255.255.0',
        nameScans: const [],
        scan: (_, progress, __, ___) {
          final controller =
              StreamController<NetworkDevice>(onCancel: () => cancellations++);
          scans.add(controller);
          progress(.25);
          return controller.stream;
        },
      ),
    ));
    await tester.pump();
    expect(scans.length, 1);
    expect(
        tester
            .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .value,
        .25);

    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(cancellations, 1);
    expect(scans.length, 2);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(cancellations, 2);
  });

  testWidgets('scan errors are visible', (tester) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
        wifiSubmask: () async => '255.255.255.0',
        nameScans: const [],
        scan: (_, __, ___, ____) => Stream.error(StateError('scan failed')),
      ),
    ));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'The network scan failed. Results may be incomplete; try refreshing.'),
        findsOneWidget);
  });

  testWidgets('each scan uses the current thorough discovery preference',
      (tester) async {
    var enabled = false;
    final selected = <bool>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
        wifiSubmask: () async => '255.255.255.0',
        thoroughDiscovery: () async => enabled,
        nameScans: const [],
        scan: (_, __, ___, thorough) {
          selected.add(thorough);
          return StreamController<NetworkDevice>().stream;
        },
      ),
    ));
    await tester.pump();
    expect(selected, [false]);

    enabled = true;
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(selected, [false, true]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('names appear while discovery is still running', (tester) async {
    final scan = StreamController<NetworkDevice>();
    final reverse = Completer<String>();
    final name = Completer<void>();
    final requested = <int>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
        wifiSubmask: () async => '255.255.255.0',
        reverseLookup: (_) => reverse.future,
        nameScans: [
          (_, __, hosts) async* {
            await for (final suffix in hosts) {
              requested.add(suffix);
              await name.future;
              yield NetworkDevice(ipAddress: '10.0.0.$suffix', hostName: 'NAS');
            }
          },
        ],
        scan: (_, __, ___, ____) => scan.stream,
      ),
    ));
    await tester.pump();
    await tester.pump(); // the scan starts after the first frame
    scan.add(NetworkDevice(ipAddress: '10.0.0.2'));
    await tester.pump();
    await tester.pump();
    expect(find.text('10.0.0.2'), findsOneWidget);
    final deviceCard = find.byType(DeviceCard);
    expect(
        tester
            .widget<ListTile>(find.descendant(
              of: deviceCard,
              matching: find.byType(ListTile),
            ))
            .leading,
        isNotNull);
    expect(requested, [2]);
    expect(find.text('NAS'), findsNothing);

    name.complete();
    await tester.pump();
    expect(find.text('NAS'), findsOneWidget);
    expect(
        tester
            .widget<ListTile>(find.descendant(
              of: deviceCard,
              matching: find.byType(ListTile),
            ))
            .leading,
        isNotNull);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    reverse.complete('later-name');
    scan.add(NetworkDevice(ipAddress: '10.0.0.2'));
    await tester.pump();
    expect(find.text('NAS'), findsOneWidget);
    expect(find.text('later-name'), findsNothing);
    expect(requested, [2]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'SSDP arriving early enriches only scanned devices and refresh clears it',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scans = <StreamController<NetworkDevice>>[];
    final enrichments = <StreamController<SsdpDetails>>[];
    var cancelled = 0;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
        wifiSubmask: () async => '255.255.255.0',
        nameScans: const [],
        reverseLookup: (ip) async => ip,
        scan: (_, __, ___, ____) {
          final controller = StreamController<NetworkDevice>();
          scans.add(controller);
          return controller.stream;
        },
        ssdpScan: (_, __) {
          final controller =
              StreamController<SsdpDetails>(onCancel: () => cancelled++);
          enrichments.add(controller);
          return controller.stream;
        },
      ),
    ));
    await tester.pump();
    await tester.pump();
    enrichments.first.add(const SsdpDetails(
        address: '10.0.0.2',
        name: 'Smart Bridge (10.0.0.2)',
        manufacturer: 'SmartBridgeMaker',
        model: 'Bridge',
        deviceType: ''));
    await tester.pump();
    expect(find.text('Smart Bridge (10.0.0.2)'), findsNothing);
    scans.first
        .add(NetworkDevice(ipAddress: '10.0.0.2', hostName: 'device-aabbcc'));
    await tester.pump();
    expect(find.text('Smart Bridge (10.0.0.2)'), findsOneWidget);
    expect(find.text('10.0.0.2 • SmartBridgeMaker'), findsOneWidget);
    await tester.tap(find.text('Smart Bridge (10.0.0.2)'));
    await tester.pumpAndSettle();
    final form = tester
        .widget<NetworkDeviceFormPage>(find.byType(NetworkDeviceFormPage));
    expect(form.device.deviceType, DeviceTypes.iot);
    expect(form.device.hostName, 'Smart Bridge (10.0.0.2)');
    final generic = find.ancestor(
        of: find.text('Generic'), matching: find.byType(ChoiceChip));
    await tester.ensureVisible(generic);
    await tester.pumpAndSettle();
    await tester.tap(generic);
    await tester.pump();
    expect(form.getDevice.deviceType, DeviceTypes.generic);
    Navigator.of(tester.element(find.byType(NetworkDeviceFormPage))).pop();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(cancelled, 1);
    expect(find.text('Smart Bridge (10.0.0.2)'), findsNothing);
    scans.last.add(NetworkDevice(ipAddress: '10.0.0.2'));
    await tester.pump();
    expect(find.text('10.0.0.2'), findsOneWidget);
    expect(find.textContaining('SmartBridgeMaker'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(cancelled, 2);
  });

  testWidgets('stale name lookup results are ignored after refresh',
      (tester) async {
    final scans = <StreamController<NetworkDevice>>[];
    final reverse = Completer<String>();
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
        wifiSubmask: () async => '255.255.255.0',
        nameScans: const [],
        reverseLookup: (_) => reverse.future,
        scan: (_, __, ___, ____) {
          final controller = StreamController<NetworkDevice>();
          scans.add(controller);
          return controller.stream;
        },
      ),
    ));
    await tester.pump();
    scans.first.add(NetworkDevice(ipAddress: '10.0.0.2'));
    await tester.pump();
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(scans.length, 2);
    scans.last.add(NetworkDevice(ipAddress: '10.0.0.2', hostName: 'new'));
    await tester.pump();
    reverse.complete('stale');
    await tester.pump();
    expect(find.text('new'), findsOneWidget);
    expect(find.text('stale'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reverse DNS is bounded and queued lookups stop on dispose',
      (tester) async {
    final scan = StreamController<NetworkDevice>();
    final lookups = <Completer<String>>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
        wifiSubmask: () async => '255.255.255.0',
        nameScans: const [],
        reverseLookup: (_) {
          final lookup = Completer<String>();
          lookups.add(lookup);
          return lookup.future;
        },
        scan: (_, __, ___, ____) => scan.stream,
      ),
    ));
    await tester.pump();
    for (var i = 1; i <= 20; i++) {
      scan.add(NetworkDevice(ipAddress: '10.0.0.$i'));
    }
    await tester.pump();
    expect(lookups, hasLength(8));
    lookups.first.complete('');
    await tester.pump();
    expect(lookups, hasLength(9));
    await tester.pumpWidget(const SizedBox());
    for (final lookup in lookups.where((lookup) => !lookup.isCompleted)) {
      lookup.complete('');
    }
    await tester.pump();
    expect(lookups, hasLength(9));
  });

  testWidgets('Windows RPC lookup starts while discovery is running',
      (tester) async {
    final scan = StreamController<NetworkDevice>();
    final result = Completer<String?>();
    var started = false;
    late void Function(String, Map<int, String>) onPorts;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
        wifiSubmask: () async => '255.255.255.0',
        nameScans: const [],
        reverseLookup: (_) async => '',
        rpcLookup: (_) {
          started = true;
          return result.future;
        },
        scan: (_, __, callback, ___) {
          onPorts = callback;
          return scan.stream;
        },
      ),
    ));
    await tester.pump();
    onPorts('10.0.0.2', {135: 'open'});
    scan.add(NetworkDevice(ipAddress: '10.0.0.2'));
    await tester.pump();
    expect(started, isTrue);
    result.complete('Windows PC');
    await tester.pump();
    expect(find.text('Windows PC'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
