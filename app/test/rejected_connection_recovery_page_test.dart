import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/rejected_connection_recovery.dart';
import 'package:virthelm/ui/rejected_connection_recovery_page.dart';

Future<
  ({
    GlobalKey<NavigatorState> nav,
    Completer<void> gate,
    RejectedConnectionRecovery recovery,
    List<String> events,
  })
>
_open(WidgetTester tester, {bool insecure = false}) async {
  final nav = GlobalKey<NavigatorState>();
  final gate = Completer<void>();
  final events = <String>[];
  final scope = (
    profileId: 'a',
    endpoint: 'https://pve.invalid:8006',
    allowInvalidCertificates: insecure,
    securityConfiguration: Object(),
    generation: 1,
    networkEpoch: 1,
    authEpoch: 2,
    foregroundEpoch: 3,
  );
  final recovery = RejectedConnectionRecovery(
    scope: scope,
    currentScope: () => scope,
    open: (_, _) => (
      version: () async {
        events.add('version');
        return '9.2.0';
      },
      inventory: () async {
        events.add('inventory');
        await gate.future;
      },
      close: () => events.add('close'),
    ),
    store: (target, credentials, permit) async {
      if (!permit.consume(target, credentials)) {
        return CredentialReplacementStoreOutcome.notDispatched;
      }
      events.add('store');
      return CredentialReplacementStoreOutcome.saved;
    },
  );
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: nav,
      home: const Scaffold(body: Text('Home')),
    ),
  );
  unawaited(
    nav.currentState!.push(
      RejectedConnectionRecoveryRoute(recovery: recovery, profileName: 'Lab'),
    ),
  );
  await tester.pumpAndSettle();
  return (nav: nav, gate: gate, recovery: recovery, events: events);
}

const _id = Key('replacement-token-id');
const _secret = Key('replacement-token-secret');
const _submit = Key('verify-and-replace-token');

Future<void> _enter(WidgetTester tester) async {
  for (final field in [(_id, 'reader@pve!replacement'), (_secret, 'fixture')]) {
    final finder = find.byKey(field.$1);
    await tester.ensureVisible(finder);
    await tester.enterText(finder, field.$2);
  }
  await tester.pump();
}

Future<void> _submitReview(WidgetTester tester) async {
  final button = find.byKey(_submit);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump();
}

void main() {
  testWidgets(
    'Review names the fixed HTTPS origin and clears entry on verification',
    (tester) async {
      final result = await _open(tester);
      expect(find.text('https://pve.invalid:8006'), findsOneWidget);
      await _enter(tester);
      expect(result.events, isEmpty);
      await _submitReview(tester);
      expect(
        tester.widget<TextField>(find.byKey(_id)).controller!.text,
        isEmpty,
      );
      expect(
        tester.widget<TextField>(find.byKey(_secret)).controller!.text,
        isEmpty,
      );
      expect(result.events, ['version', 'inventory']);
      result.gate.complete();
      await tester.pumpAndSettle();
      expect(result.events, ['version', 'inventory', 'close', 'store']);
      expect(find.text('Replacement token saved.'), findsOneWidget);
    },
  );

  testWidgets('Covering and immediately uncovering retires verification', (
    tester,
  ) async {
    final result = await _open(tester);
    await _enter(tester);
    await _submitReview(tester);
    unawaited(
      result.nav.currentState!.push(
        PageRouteBuilder<void>(
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => const Scaffold(body: Text('Other route')),
        ),
      ),
    );
    result.nav.currentState!.pop();
    result.gate.complete();
    await tester.pumpAndSettle();
    expect(result.events, ['version', 'inventory', 'close']);
    expect(
      find.text('Reopen connection recovery to try again.'),
      findsOneWidget,
    );
    expect(find.text('Replacement token saved.'), findsNothing);
  });

  testWidgets(
    'Unverified saved origin requires explicit acknowledgement at 320dp and 200% text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final result = await _open(tester, insecure: true);
      await _enter(tester);
      await _submitReview(tester);
      expect(result.events, isEmpty);
      final check = find.byKey(const Key('replacement-confirm-insecure'));
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pump();
      await _submitReview(tester);
      result.gate.complete();
      await tester.pumpAndSettle();
      expect(result.events, ['version', 'inventory', 'close', 'store']);
      expect(tester.takeException(), isNull);
    },
  );
}
