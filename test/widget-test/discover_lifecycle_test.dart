import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/screens/home/discover.dart';
import 'package:simple_wake_on_lan/services/data.dart';

void main() {
  testWidgets('refresh cancels a scan and dispose cancels its replacement',
      (tester) async {
    final scans = <StreamController<NetworkDevice>>[];
    var cancellations = 0;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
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
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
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
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: DiscoverPage(
        devices: const [],
        updateDevicesList: (_, __) {},
        wifiIp: () async => '10.0.0.1',
        thoroughDiscovery: () async => enabled,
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
}
