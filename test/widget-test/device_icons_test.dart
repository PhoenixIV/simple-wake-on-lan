import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'package:simple_wake_on_lan/screens/home/bottom_sheet_form.dart';
import 'package:simple_wake_on_lan/services/data.dart';
import 'package:simple_wake_on_lan/services/device_types.dart';
import 'package:simple_wake_on_lan/widgets/layout_elements.dart';

void main() {
  testWidgets('a new device starts selected and cannot deselect its icon',
      (tester) async {
    final form = NetworkDeviceFormPage(
      device: NetworkDevice(),
      devices: const [],
      title: 'Add device',
      onSubmitDeviceCallback: (_, __) {},
    );
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: form),
    ));

    final generic = find.ancestor(
        of: find.text('Generic'), matching: find.byType(ChoiceChip));
    final laptop = find.ancestor(
        of: find.text('Laptop'), matching: find.byType(ChoiceChip));
    expect(
        AppConstants().getChipsDeviceTypes().first.value, DeviceTypes.generic);
    expect(find.text('Other'), findsNothing);
    await tester.ensureVisible(generic);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(generic).selected, isTrue);
    await tester.tap(generic);
    await tester.pump();
    expect(tester.widget<ChoiceChip>(generic).selected, isTrue);
    expect(form.getDevice.deviceType, DeviceTypes.defaultType);

    await tester.tap(laptop);
    await tester.pump();
    expect(tester.widget<ChoiceChip>(laptop).selected, isTrue);
    await tester.tap(laptop);
    await tester.pump();
    expect(tester.widget<ChoiceChip>(laptop).selected, isTrue);
    expect(form.getDevice.deviceType, DeviceTypes.laptop);

    form.controllerIcon.clear();
    expect(form.getDevice.deviceType, DeviceTypes.defaultType);
  });

  testWidgets('editing a legacy device starts with the fallback selected',
      (tester) async {
    final device = StorageDevice.fromJson({
      'id': '1',
      'hostName': 'Computer',
      'ipAddress': '192.168.1.1',
      'macAddress': '00:11:22:33:44:55',
      'wolPort': 9,
      'modified': '2024-01-01T00:00:00Z',
    });
    final form = EditDeviceFormPage(
      device: device,
      devices: [device],
      title: 'Edit device',
      onSubmitDeviceCallback: (_, __) {},
    );
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: form),
    ));
    final generic = find.ancestor(
        of: find.text('Generic'), matching: find.byType(ChoiceChip));
    await tester.ensureVisible(generic);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(generic).selected, isTrue);
    expect(form.getDevice.deviceType, DeviceTypes.defaultType);
  });

  for (final status in <bool?>[null, true, false]) {
    testWidgets('fallback icon retains the $status status indicator',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: [
            DeviceCard(deviceType: 'unknown', isOnline: status),
            DeviceCard(isOnline: status),
          ]),
        ),
      ));
      expect(find.byIcon(Icons.device_hub), findsNWidgets(2));
      final indicators =
          tester.widgetList<Icon>(find.byIcon(Icons.brightness_1));
      expect(
        indicators.map((icon) => icon.color),
        everyElement(status == null
            ? Colors.grey
            : status
                ? AppConstants.successMessageColor
                : AppConstants.errorMessageColor),
      );
    });
  }
}
