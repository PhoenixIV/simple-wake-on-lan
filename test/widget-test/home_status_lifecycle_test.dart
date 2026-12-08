import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'package:simple_wake_on_lan/screens/home/home.dart';
import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/widgets/layout_elements.dart';

void main() {
  StorageDevice device() => StorageDevice(
        id: 'one',
        hostName: 'Device',
        ipAddress: '10.0.0.1',
        macAddress: '00:11:22:33:44:55',
        modified: DateTime(2023),
      );

  Widget app(StorageDevice saved, Future<bool?> Function(String) probe) =>
      MaterialApp(
        navigatorObservers: [homeRouteObserver],
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomePage(
          title: 'Home',
          onSelectedMenuChange: (_) {},
          selectedMenu: SortingOrder.alphabetical,
          onSelectedDeviceTypesChange: (_) {},
          deviceTypesValues:
              List.filled(AppConstants().getChipsDeviceTypes().length, true),
          loadDevices: () async => [saved],
          statusProbe: probe,
        ),
      );

  bool? shownStatus(WidgetTester tester) =>
      tester.widget<DeviceCard>(find.byType(DeviceCard)).isOnline;

  testWidgets('returning to home clears stale status and ignores old checks',
      (tester) async {
    final saved = device();
    final checks = <Completer<bool?>>[];
    await tester.pumpWidget(app(saved, (_) {
      final check = Completer<bool?>();
      checks.add(check);
      return check.future;
    }));
    await tester.pump();
    expect(checks, hasLength(1));
    checks[0].complete(false);
    await tester.pump();
    expect(shownStatus(tester), isFalse);

    await tester.pump(const Duration(seconds: AppConstants.homeStatusInterval));
    expect(checks, hasLength(2));
    final navigator = Navigator.of(tester.element(find.byType(HomePage)));
    navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Other'))));
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(checks, hasLength(3));
    expect(shownStatus(tester), isNull);

    checks[1].complete(false);
    await tester.pump();
    expect(shownStatus(tester), isNull);
    checks[2].complete(true);
    await tester.pump();
    // The completion schedules a frame after the first pump flushes microtasks.
    await tester.pump();
    expect(shownStatus(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('resume refreshes and superseded periodic results are ignored',
      (tester) async {
    final saved = device();
    final checks = <Completer<bool?>>[];
    await tester.pumpWidget(app(saved, (_) {
      final check = Completer<bool?>();
      checks.add(check);
      return check.future;
    }));
    await tester.pump();
    checks[0].complete(true);
    await tester.pump();
    expect(shownStatus(tester), isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: AppConstants.homeStatusInterval));
    expect(checks, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(shownStatus(tester), isNull);
    expect(checks, hasLength(2));

    await tester.pump(const Duration(seconds: AppConstants.homeStatusInterval));
    expect(checks, hasLength(3));
    checks[2].complete(true);
    await tester.pump();
    checks[1].complete(false);
    await tester.pump();
    expect(shownStatus(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'failed checks remain unknown and late results after dispose are ignored',
      (tester) async {
    final saved = device();
    final checks = <Completer<bool?>>[];
    await tester.pumpWidget(app(saved, (_) {
      final check = Completer<bool?>();
      checks.add(check);
      return check.future;
    }));
    await tester.pump();
    checks[0].complete(true);
    await tester.pump();
    expect(shownStatus(tester), isTrue);

    await tester.pump(const Duration(seconds: AppConstants.homeStatusInterval));
    expect(checks, hasLength(2));
    checks[1].completeError(StateError('probe failed'));
    await tester.pump();
    await tester.pump();
    expect(shownStatus(tester), isNull);

    await tester.pump(const Duration(seconds: AppConstants.homeStatusInterval));
    expect(checks, hasLength(3));
    await tester.pumpWidget(const SizedBox());
    checks[2].complete(true);
    await tester.pump();
    expect(saved.isOnline, isNull);
    expect(tester.takeException(), isNull);
  });
}
