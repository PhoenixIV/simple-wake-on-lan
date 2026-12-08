import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/screens/home/bottom_sheet_form.dart';
import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/widgets/universal_ui_components.dart';

void main() {
  Future<void> openForm(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showCustomBottomSheet(
              context: context,
              formPage: NetworkDeviceFormPage(
                title: 'Add device',
                device: NetworkDevice(),
                devices: const [],
                onSubmitDeviceCallback: (_, __) {},
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('dragging below and far from the pill dismisses the sheet',
      (tester) async {
    await openForm(tester);
    final handle = find.byKey(const ValueKey('device-form-drag-handle'));
    final bounds = tester.getRect(handle);
    await tester.dragFrom(
      Offset(bounds.left + 20, bounds.bottom - 5),
      const Offset(0, 400),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NetworkDeviceFormPage), findsNothing);
  });

  testWidgets('Apply remains tappable below the handle', (tester) async {
    await openForm(tester);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Save Anyways'), findsOneWidget);
    expect(find.byType(NetworkDeviceFormPage), findsOneWidget);
  });
}
