import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'package:simple_wake_on_lan/screens/home/home.dart';
import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/services/network.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('simplewol-dialog-test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async => directory.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    await directory.delete(recursive: true);
  });

  testWidgets('rebuilding the wake dialog retains its original stream',
      (tester) async {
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
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    await tester.pumpAndSettle();

    final dynamic home = tester.state(find.byType(HomePage));
    home.showWakeUpDialog(StorageDevice(
      id: 'test',
      hostName: 'Test',
      ipAddress: 'invalid',
      macAddress: 'invalid',
      modified: DateTime(2023),
      wolPort: 9,
    ));
    await tester.pumpAndSettle();

    final streamFinder = find.byType(StreamBuilder<List<Message>>);
    final original =
        tester.widget<StreamBuilder<List<Message>>>(streamFinder).stream;
    Element? dialogBuilder;
    tester.element(streamFinder).visitAncestorElements((element) {
      if (element.widget is Builder) {
        dialogBuilder = element;
        return false;
      }
      return true;
    });
    expect(dialogBuilder, isNotNull);
    dialogBuilder!.markNeedsBuild();
    await tester.pump();

    expect(tester.widget<StreamBuilder<List<Message>>>(streamFinder).stream,
        same(original));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('wake accepts legacy hyphenated and compact MAC addresses',
      (tester) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(builder: (currentContext) {
        context = currentContext;
        return const SizedBox();
      }),
    ));

    for (final mac in ['00-11-22-33-44-55', '001122334455']) {
      final messages = await sendWolPackage(
        context: context,
        device: NetworkDevice(
          ipAddress: 'invalid',
          macAddress: mac,
          wolPort: 9,
        ),
      ).toList();
      expect(messages.any((message) => message.text.contains('MAC address')),
          isFalse);
      expect(messages.any((message) => message.text.contains('IPv4 address')),
          isTrue);
    }
  });
}
