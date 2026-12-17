import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/recovery_handoff.dart';
import 'package:virthelm/core/restore_test_record.dart';
import 'package:virthelm/ui/restore_handoff_page.dart';

import 'support/recovery_handoff_fixtures.dart';

class _Scope extends ValueNotifier<bool> {
  _Scope() : super(true);

  void pulse() => notifyListeners();
}

RecoveryHandoff _handoff() => RecoveryHandoff.fromPreflight(
  plan: handoffPlan(),
  observedAt: handoffObservation,
  now: handoffObservation,
  reportedTest: (day: '2026-07-02', outcome: RestoreTestOutcome.appPassed),
)!;

Future<void> _open(
  WidgetTester tester,
  ValueNotifier<bool> scope, {
  DateTime Function()? clock,
  GlobalKey<NavigatorState>? navigator,
  bool large = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      builder: large
          ? (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: 2,
              maxScaleFactor: 2,
              child: child!,
            )
          : null,
      home: RestoreHandoffPage(
        handoff: _handoff(),
        changes: scope,
        isScopeCurrent: () => scope.value,
        clock: clock ?? () => handoffObservation,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'a large-text runbook keeps operator review separate from results',
    (tester) async {
      tester.view.physicalSize = const Size(320, 690);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scope = _Scope();
      addTearDown(scope.dispose);
      await _open(tester, scope, large: true);
      expect(find.text('Source VMID 101 → Target VMID 901'), findsOneWidget);
      final scroll = find.byType(Scrollable);
      for (final boundary in [
        'No restore request was submitted',
        'Not a reservation or restore authorization',
      ]) {
        final notice = find.textContaining(boundary);
        await tester.scrollUntilVisible(
          notice.hitTestable(),
          100,
          scrollable: scroll,
        );
        expect(notice, findsOneWidget);
      }
      expect(find.textContaining('private-'), findsNothing);

      final report = find.textContaining('Restore and app checks passed');
      await tester.scrollUntilVisible(report, 110, scrollable: scroll);
      expect(
        find.textContaining('User-reported • 2026-07-02 UTC'),
        findsOneWidget,
      );
      expect(
        find.textContaining('not a result for this destination'),
        findsOneWidget,
      );
      expect(find.textContaining('private-'), findsNothing);

      final integrity = find.widgetWithText(
        CheckboxListTile,
        'Review backup integrity separately',
      );
      await tester.scrollUntilVisible(
        integrity.hitTestable(),
        110,
        scrollable: scroll,
      );
      expect(tester.getSize(integrity).height, greaterThanOrEqualTo(48));
      expect(tester.widget<CheckboxListTile>(integrity).value, isFalse);
      await tester.tap(integrity.hitTestable());
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(integrity).value, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('losing scope redacts and cannot be reversed by revalidation', (
    tester,
  ) async {
    final scope = _Scope();
    addTearDown(scope.dispose);
    await _open(tester, scope);
    expect(find.text('Source VMID 101 → Target VMID 901'), findsOneWidget);

    for (final current in [false, true]) {
      scope.value = current;
      await tester.pumpAndSettle();
      expect(find.text('Handoff expired'), findsOneWidget);
      expect(find.textContaining('VMID 901'), findsNothing);
      expect(find.textContaining('2026-07-02'), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
    }
  });

  testWidgets('covering the view permanently redacts the prior handoff', (
    tester,
  ) async {
    final scope = _Scope();
    addTearDown(scope.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await _open(tester, scope, navigator: navigator);
    unawaited(
      navigator.currentState!.push<void>(
        PageRouteBuilder<void>(
          opaque: false,
          pageBuilder: (_, _, _) => const Center(child: Text('Covering page')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Covering page'), findsOneWidget);
    expect(find.textContaining('VMID 901', skipOffstage: false), findsNothing);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Handoff expired'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
  });

  testWidgets('elapsed time expires even without a scope notification', (
    tester,
  ) async {
    final scope = _Scope();
    addTearDown(scope.dispose);
    var now = handoffObservation;
    await _open(tester, scope, clock: () => now);
    now = now.add(const Duration(minutes: 5));
    await tester.pump(const Duration(minutes: 5));
    expect(find.text('Handoff expired'), findsOneWidget);
    expect(find.textContaining('VMID 901'), findsNothing);
  });

  testWidgets('an observed clock reversal fails closed', (tester) async {
    final scope = _Scope();
    addTearDown(scope.dispose);
    var now = handoffObservation.add(const Duration(seconds: 30));
    await _open(tester, scope, clock: () => now);
    now = now.subtract(const Duration(seconds: 10));
    scope.pulse();
    await tester.pumpAndSettle();
    expect(find.text('Handoff expired'), findsOneWidget);
    expect(find.textContaining('VMID 901'), findsNothing);
  });
}
