import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_wake_on_lan/l10n/app_localizations.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:simple_wake_on_lan/main.dart';
import 'package:simple_wake_on_lan/services/theme_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;

  setUp(() async {
    directory =
        await Directory.systemTemp.createTemp('simplewol-system-ui-test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async => directory.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    await directory.delete(recursive: true);
  });

  testWidgets('system navigation icons contrast with the theme surface',
      (tester) async {
    final packageInfo =
        PackageInfo(appName: '', packageName: '', version: '', buildNumber: '');
    for (final dark in [false, true]) {
      await tester.pumpWidget(MaterialApp(
        theme: dark ? appDarkTheme(false) : appLightTheme(false),
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: MyHomePage(packageInfo: packageInfo),
      ));
      await tester.pump(const Duration(seconds: 1));
      final regions = tester.widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>));
      final style =
          regions.firstWhere((region) => region.child is Scaffold).value;
      expect(style.systemNavigationBarIconBrightness,
          dark ? Brightness.light : Brightness.dark);
    }

    await tester.pumpWidget(const SizedBox());
  });
}
