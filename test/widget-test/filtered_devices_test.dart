import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'package:simple_wake_on_lan/screens/home/bottom_sheet_form.dart';
import 'package:simple_wake_on_lan/screens/home/home.dart';
import 'package:simple_wake_on_lan/services/data.dart';

Future<void> pumpUntilVisible(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('simplewol-filter-test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async => directory.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    await directory.delete(recursive: true);
  });

  testWidgets('editing or deleting a visible device preserves hidden devices',
      (tester) async {
    StorageDevice device(String id, String type) => StorageDevice(
          id: id,
          hostName: id,
          ipAddress: '127.0.0.1',
          macAddress: '00:11:22:33:44:55',
          wolPort: 9,
          deviceType: type,
          modified: DateTime(2023),
        );
    final file = File('${directory.path}/devices.json');
    await tester.runAsync(() => file.writeAsString(jsonEncode([
          device('Visible', 'desktop').toJson(),
          device('Hidden', 'printer').toJson(),
        ])));
    final types = AppConstants().getChipsDeviceTypes();
    final selected = List<bool>.filled(types.length, true);
    selected[types.indexWhere((type) => type.value == 'printer')] = false;

    await tester.pumpWidget(MaterialApp(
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
        deviceTypesValues: selected,
      ),
    ));
    await pumpUntilVisible(tester, find.text('Visible'));
    expect(find.text('Visible'), findsOneWidget);
    expect(find.text('Hidden'), findsNothing);

    await tester.tap(find.text('Visible'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
        find.ancestor(
          of: find.text('Wake Up'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        ),
        findsOneWidget);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final form =
        tester.widget<EditDeviceFormPage>(find.byType(EditDeviceFormPage));

    await tester.runAsync(() async {
      await form.dataOperationOnSave();
      var saved = jsonDecode(await file.readAsString()) as List<dynamic>;
      expect(saved.map((item) => item['id']), contains('Hidden'));

      await form.dataOperationOnDelete();
      saved = jsonDecode(await file.readAsString()) as List<dynamic>;
      expect(saved.map((item) => item['id']), ['Hidden']);
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unreadable saved devices cannot be overwritten from home',
      (tester) async {
    final file = File('${directory.path}/devices.json');
    await tester.runAsync(() => file.writeAsString('{invalid'));
    await tester.pumpWidget(MaterialApp(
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
      ),
    ));
    await pumpUntilVisible(tester, find.text('Retry'));

    expect(find.text('Add Devices'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    expect(await tester.runAsync(file.readAsString), '{invalid');

    await tester.runAsync(() => file.writeAsString('[]'));
    await tester.tap(find.text('Retry'));
    await pumpUntilVisible(tester, find.text('Add Devices'));
    expect(find.text('Add Devices'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
