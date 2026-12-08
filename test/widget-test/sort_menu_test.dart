import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'package:simple_wake_on_lan/screens/home/home.dart';

void main() {
  for (final locale in [
    const Locale('en'),
    const Locale('zh'),
    const Locale('de')
  ]) {
    testWidgets('sort choices are localized and selectable in $locale',
        (tester) async {
      SortingOrder? selected;
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomePage(
          title: 'Home',
          onSelectedMenuChange: (value) => selected = value,
          selectedMenu: SortingOrder.alphabetical,
          onSelectedDeviceTypesChange: (_) {},
          deviceTypesValues:
              List.filled(AppConstants().getChipsDeviceTypes().length, true),
          loadDevices: () async => [],
        ),
      ));
      await tester.tap(find.byType(PopupMenuButton<SortingOrder>));
      await tester.pumpAndSettle();

      final labels = {
        'en': ['Name', 'Last Modified', 'Device Type'],
        'zh': ['按名称', '最近修改', '按类型'],
        'de': ['Name', 'Zuletzt geändert', 'Gerätetyp'],
      }[locale.languageCode]!;
      for (final label in labels) {
        expect(find.text(label), findsOneWidget);
      }
      for (final icon in [
        Icons.sort_by_alpha,
        Icons.update,
        Icons.devices_other
      ]) {
        expect(find.byIcon(icon), findsOneWidget);
      }

      for (var index = 0; index < labels.length; index++) {
        if (index > 0) {
          await tester.tap(find.byType(PopupMenuButton<SortingOrder>));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text(labels[index]));
        await tester.pumpAndSettle();
        expect(selected, SortingOrder.values[index]);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
}
