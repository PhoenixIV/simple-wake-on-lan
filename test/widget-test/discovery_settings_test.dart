import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simple_wake_on_lan/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:simple_wake_on_lan/screens/settings/settings.dart';
import 'package:simple_wake_on_lan/services/discovery_settings.dart';

Widget settingsApp({Locale locale = const Locale('en')}) {
  return AdaptiveTheme(
    light: ThemeData.light(),
    dark: ThemeData.dark(),
    initial: AdaptiveThemeMode.light,
    builder: (light, dark) => MaterialApp(
      locale: locale,
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: light,
      darkTheme: dark,
      home: const SettingsPage(title: 'Settings'),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // adaptive_theme persists through the async preferences API
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets('Android setting defaults off and persists across page reloads',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.pumpWidget(settingsApp());
    await tester.pumpAndSettle();
    expect(await DiscoverySettings.getThoroughDiscovery(), isFalse);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse);
    expect(
        find.text(
            'Normally the app looks for devices by trying to connect to common ports. With this on, it also pings every address. That may reveal devices without open ports, but the scan will take noticeably longer.'),
        findsOneWidget);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(await DiscoverySettings.getThoroughDiscovery(), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(settingsApp());
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(await DiscoverySettings.getThoroughDiscovery(), isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS setting is translated and persists; desktop hides it',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await tester.pumpWidget(settingsApp(locale: const Locale('zh')));
    await tester.pumpAndSettle();
    expect(find.text('全面发现'), findsOneWidget);
    expect(
        find.text(
            '通常，应用会尝试连接常用端口来查找设备。开启后，还会对每个地址执行 ping。这可能会发现没有开放端口的设备，但扫描会明显更慢。'),
        findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(await DiscoverySettings.getThoroughDiscovery(), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(settingsApp(locale: const Locale('zh')));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue);

    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await tester.pumpWidget(settingsApp(locale: const Locale('zh')));
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
