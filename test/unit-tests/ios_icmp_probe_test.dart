import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_wake_on_lan/services/network.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('simple_wake_on_lan/icmp');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('reports native responses and errors', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'probe');
      expect(call.arguments['address'], '127.0.0.1');
      return true;
    });
    expect(await probeIosIcmpHost('127.0.0.1').single, isTrue);

    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'socket', message: 'socket failed');
    });
    await expectLater(
        probeIosIcmpHost('127.0.0.1'), emitsError(isA<PlatformException>()));
  });

  test('cancellation stops the corresponding native probe', () async {
    final pending = Completer<bool>();
    int? probeId;
    int? cancelledId;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'probe') {
        probeId = call.arguments['id'] as int;
        return pending.future;
      }
      expect(call.method, 'cancel');
      cancelledId = call.arguments['id'] as int;
      pending.complete(false);
      return true;
    });
    final events = <bool>[];
    final subscription = probeIosIcmpHost('127.0.0.1').listen(events.add);
    await Future<void>.delayed(Duration.zero);
    await subscription.cancel();
    expect(probeId, isNotNull);
    expect(cancelledId, probeId);
    expect(events, isEmpty);
  });
}
