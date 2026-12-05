import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/local_security.dart';
import 'package:virthelm/ui/local_security_card.dart';
import 'package:virthelm/ui/theme.dart';

class _Platform implements LocalSecurityPlatform {
  bool enabled = false;
  bool available = true;
  bool fail = false;
  final writes = <bool>[];
  final results = <Completer<DeviceUnlockTest>>[];

  @override
  Future<bool> probeAvailable() async => available;

  @override
  Future<bool> screenProtected() async {
    if (fail) throw const FormatException('Test unavailability');
    return enabled;
  }

  @override
  Future<bool> setScreenProtected(bool value) async {
    writes.add(value);
    if (fail) throw const FormatException('Test failure');
    return enabled = value;
  }

  @override
  Future<DeviceUnlockTest> testDeviceUnlock() {
    final reply = Completer<DeviceUnlockTest>();
    results.add(reply);
    return reply.future;
  }
}

Widget _host(_Platform platform, {double scale = 1}) => MaterialApp(
  theme: virthelmTheme(Brightness.dark, highContrast: true),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(
    body: ListView(children: [LocalSecurityCard(platform: platform)]),
  ),
);

void main() {
  testWidgets(
    'screen protection reflects only the state acknowledged by Android',
    (tester) async {
      final platform = _Platform();
      await tester.pumpWidget(_host(platform));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('local-screen-protection'));
      expect(tester.widget<SwitchListTile>(toggle).value, false);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, true);
      platform.fail = true;
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, true);
      expect(platform.writes, [true, false]);
      expect(find.text('Could not change screen protection.'), findsOneWidget);
      expect(platform.results, isEmpty);
    },
  );

  testWidgets('unavailable screen and unlock support never enable controls', (
    tester,
  ) async {
    final platform = _Platform()
      ..available = false
      ..fail = true;
    await tester.pumpWidget(_host(platform));
    await tester.pumpAndSettle();
    final tile = tester.widget<SwitchListTile>(
      find.byKey(const Key('local-screen-protection')),
    );
    expect(tile.onChanged, isNull);
    expect(find.byKey(const Key('test-device-unlock')), findsNothing);
  });

  testWidgets(
    'device authentication test is explicit and never changes app lock or privacy',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final platform = _Platform();
      await tester.pumpWidget(_host(platform, scale: 2));
      await tester.pumpAndSettle();
      expect(platform.results, isEmpty);
      final button = find.byKey(const Key('test-device-unlock'));
      await tester.tap(button);
      await tester.pump();
      expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
      platform.results.last.complete(DeviceUnlockTest.cancelled);
      await tester.pumpAndSettle();
      expect(find.text('Device unlock test cancelled.'), findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      platform.results.last.complete(DeviceUnlockTest.verified);
      await tester.pumpAndSettle();
      expect(
        find.text('Device unlock test passed. App lock is not enabled.'),
        findsOneWidget,
      );
      expect(platform.writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('malformed or missing native proof is not accepted', (
    tester,
  ) async {
    const channel = MethodChannel('com.s4daharu.virthelm/local_security');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async => 'unknown');
    const platform = AndroidLocalSecurity();
    expect(await platform.testDeviceUnlock(), DeviceUnlockTest.unavailable);
    messenger.setMockMethodCallHandler(channel, (call) async => 'verified');
    expect(await platform.testDeviceUnlock(), DeviceUnlockTest.verified);
  });
}
