import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:simple_wake_on_lan/screens/home/bottom_sheet_form.dart';
import 'package:simple_wake_on_lan/services/data.dart';

class FormOperations {
  late Completer<(List<StorageDevice>, StorageDevice)> save;
  late Completer<List<StorageDevice>> delete;
  int saveCalls = 0;
  int deleteCalls = 0;
}

class TestDeviceForm extends EditDeviceFormPage {
  TestDeviceForm({
    super.key,
    required StorageDevice device,
    required this.operations,
    required super.onSubmitDeviceCallback,
  }) : super(device: device, devices: [device], title: 'Edit device');

  final FormOperations operations;

  @override
  Future<(List<StorageDevice>, StorageDevice)> dataOperationOnSave() {
    operations.saveCalls++;
    operations.save = Completer();
    return operations.save.future;
  }

  @override
  Future<List<StorageDevice>> dataOperationOnDelete() {
    operations.deleteCalls++;
    operations.delete = Completer();
    return operations.delete.future;
  }
}

void main() {
  final device = StorageDevice(
    id: '1',
    hostName: 'Computer',
    ipAddress: '192.168.1.1',
    macAddress: '00:11:22:33:44:55',
    wolPort: 9,
    deviceType: 'desktop',
    modified: DateTime.utc(2024),
  );
  late FormOperations operations;
  late List<(List<StorageDevice>, String?)> updates;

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
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => TestDeviceForm(
                device: device,
                operations: operations,
                onSubmitDeviceCallback: (devices, id) =>
                    updates.add((devices, id)),
              ),
            ),
            child: const Text('Open form'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
  }

  setUp(() {
    operations = FormOperations();
    updates = [];
  });

  testWidgets('typing a hostname is accepted and saved without formatting',
      (tester) async {
    await openForm(tester);
    final form = tester.widget<TestDeviceForm>(find.byType(TestDeviceForm));
    final field = find.byWidgetPredicate((widget) =>
        widget is TextFormField && widget.controller == form.controllerIp);
    await tester.tap(field);
    await tester.enterText(field, '');
    for (final character in 'My-PC2.local.'.split('')) {
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: form.controllerIp.text + character,
        selection:
            TextSelection.collapsed(offset: form.controllerIp.text.length + 1),
      ));
      await tester.pump();
    }
    expect(form.controllerIp.text, 'My-PC2.local.');
    expect(form.getDevice.ipAddress, 'My-PC2.local.');
    await tester.tap(find.text('Apply'));
    await tester.pump();
    expect(operations.saveCalls, 1);
    expect(find.text('Save Anyways'), findsNothing);
    operations.save.complete(([device], device));
    await tester.pumpAndSettle();
  });

  testWidgets('malformed address offers save anyway', (tester) async {
    await openForm(tester);
    final form = tester.widget<TestDeviceForm>(find.byType(TestDeviceForm));
    final field = find.byWidgetPredicate((widget) =>
        widget is TextFormField && widget.controller == form.controllerIp);
    await tester.enterText(field, '999.168.1.1');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(operations.saveCalls, 0);
    expect(find.text('Save Anyways'), findsOneWidget);
    await tester.tap(find.text('Save Anyways'));
    await tester.pump();
    expect(operations.saveCalls, 1);
    expect(form.getDevice.ipAddress, '999.168.1.1');
    operations.save.complete(([device], device));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'save failure keeps the form open and retry updates after success',
      (tester) async {
    await openForm(tester);
    await tester.tap(find.text('Apply'));
    await tester.pump();
    expect(operations.saveCalls, 1);
    expect(updates, isEmpty);
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNull);

    operations.save.completeError(StateError('write failed'));
    await tester.pumpAndSettle();
    expect(find.byType(TestDeviceForm), findsOneWidget);
    expect(find.text('Could not save the data. Please try again.'),
        findsOneWidget);
    expect(updates, isEmpty);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pump();
    operations.save.complete(([device], device));
    await tester.pumpAndSettle();
    expect(operations.saveCalls, 2);
    expect(updates.single.$2, device.id);
    expect(find.byType(TestDeviceForm), findsNothing);
  });

  testWidgets('delete failure keeps form open and successful retry closes it',
      (tester) async {
    await openForm(tester);
    await tester.ensureVisible(find.text('Delete Device'));
    await tester.tap(find.text('Delete Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump();
    expect(operations.deleteCalls, 1);
    expect(updates, isEmpty);

    operations.delete.completeError(StateError('write failed'));
    await tester.pumpAndSettle();
    expect(find.byType(TestDeviceForm), findsOneWidget);
    expect(find.text('Could not save the data. Please try again.'),
        findsOneWidget);
    expect(updates, isEmpty);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete Device'));
    await tester.tap(find.text('Delete Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump();
    operations.delete.complete([]);
    await tester.pumpAndSettle();
    expect(operations.deleteCalls, 2);
    expect(updates.single.$2, isNull);
    expect(find.byType(TestDeviceForm), findsNothing);
  });

  testWidgets('save anyway also reports errors without dismissing the form',
      (tester) async {
    await openForm(tester);
    final form = tester.widget<TestDeviceForm>(find.byType(TestDeviceForm));
    form.controllerName.clear();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Anyways'));
    await tester.pump();
    operations.save.completeError(StateError('write failed'));
    await tester.pumpAndSettle();
    expect(find.byType(TestDeviceForm), findsOneWidget);
    expect(find.text('Could not save the data. Please try again.'),
        findsOneWidget);
    expect(updates, isEmpty);
  });

  testWidgets('save updates the parent after the pending form is dismissed',
      (tester) async {
    await openForm(tester);
    await tester.tap(find.text('Apply'));
    await tester.pump();
    Navigator.of(tester.element(find.byType(TestDeviceForm))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(TestDeviceForm), findsNothing);
    expect(updates, isEmpty);

    operations.save.complete(([device], device));
    await tester.pumpAndSettle();
    expect(updates.single.$2, device.id);
  });

  testWidgets('delete updates the parent after the pending form is dismissed',
      (tester) async {
    await openForm(tester);
    await tester.ensureVisible(find.text('Delete Device'));
    await tester.tap(find.text('Delete Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump();
    Navigator.of(tester.element(find.byType(TestDeviceForm))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(TestDeviceForm), findsNothing);
    expect(updates, isEmpty);

    operations.delete.complete([]);
    await tester.pumpAndSettle();
    expect(updates.single.$2, isNull);
  });

  for (final operation in ['save', 'delete']) {
    testWidgets('$operation failure after dismissal shows a snackbar',
        (tester) async {
      await openForm(tester);
      if (operation == 'save') {
        await tester.tap(find.text('Apply'));
      } else {
        await tester.ensureVisible(find.text('Delete Device'));
        await tester.tap(find.text('Delete Device'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
      }
      await tester.pump();
      Navigator.of(tester.element(find.byType(TestDeviceForm))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(TestDeviceForm), findsNothing);

      if (operation == 'save') {
        operations.save.completeError(StateError('write failed'));
      } else {
        operations.delete.completeError(StateError('write failed'));
      }
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('Could not save the data. Please try again.'),
          findsOneWidget);
      expect(updates, isEmpty);
    });
  }

  testWidgets('completion during dismissal does not pop the underlying page',
      (tester) async {
    await openForm(tester);
    Navigator.of(tester.element(find.byType(TestDeviceForm))).pop();
    await tester.pumpAndSettle();

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (_) => TestDeviceForm(
              device: device,
              operations: operations,
              onSubmitDeviceCallback: (devices, id) =>
                  updates.add((devices, id)),
            ),
          ),
          child: const Text('Open nested form'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open nested form'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pump();

    Navigator.of(tester.element(find.byType(TestDeviceForm))).pop();
    operations.save.complete(([device], device));
    await tester.pumpAndSettle();
    expect(updates.single.$2, device.id);
    expect(find.text('Open nested form'), findsOneWidget);
  });
}
