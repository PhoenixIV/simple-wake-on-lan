import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simple_wake_on_lan/screens/home/discovery_debug.dart';

void main() {
  testWidgets('reports a missing Wi-Fi address without starting a scan',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: DiscoveryDebugPage(
        devices: const [],
        wifiIp: Future.value(null),
      ),
    ));

    await tester.tap(find.text('Run diagnostics'));
    await tester.pumpAndSettle();
    expect(find.text('Cannot run: no Wi-Fi IPv4 address.'), findsOneWidget);
    expect(find.text('Run diagnostics'), findsOneWidget);
  });
}
