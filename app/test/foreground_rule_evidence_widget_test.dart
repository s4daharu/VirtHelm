import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/alert_rules.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/incident_center_tab.dart';
import 'package:virthelm/ui/alert_rules_page.dart';
import 'package:virthelm/ui/theme.dart';

const _profile = ConnectionProfile(
  id: 'fixture',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid:8006',
);
const _creds = ApiCredentials(
  tokenId: 'fixture@pve!audit',
  secret: 'synthetic',
);

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => _creds;
  @override
  Future<void> store(String id, ApiCredentials value) async {}
  @override
  Future<void> remove(String id) async {}
}

final class _Gateway implements PveGateway {
  int calls = 0;
  Completer<void>? storageGate;
  DateTime now = DateTime.utc(2026, 12, 19, 9);
  @override
  Future<String> version() async {
    calls++;
    return '9.2';
  }

  @override
  Future<Inventory> inventory() async {
    calls++;
    return Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'online', 'cpu': .81},
    ], fetchedAt: now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls++;
    await storageGate?.future;
    return ReadCollection(values: const []);
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls++;
    return ReadCollection(values: const []);
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw StateError('Unexpected ${i.memberName}');
}

void main() {
  testWidgets(
    'Incidents → threshold rules explains only a current observation without more reads, and retires on cover or reload',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final repo = ProfileRepository(
        await SharedPreferences.getInstance(),
        _Vault(),
      );
      await repo.save(_profile, _creds);
      await repo.saveThresholdAlertRule(
        _profile.id,
        const ForegroundThresholdAlertRule(
          id: 'test',
          metric: ForegroundThresholdMetric.nodeCpu,
          node: 'pve1',
          displayName: 'Node load',
          thresholdPercent: 80,
          severity: ForegroundAlertSeverity.warning,
          consecutiveSamples: 2,
        ),
      );
      final gw = _Gateway();
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (_, _) => gw,
        inventoryClock: () => gw.now,
      );
      final nav = GlobalKey<NavigatorState>();
      try {
        await ctl.initialize();
        expect(ctl.thresholdAlertRules, hasLength(1));
        expect(
          ctl.foregroundRuleEvidence(
            ctl.thresholdAlertRules.single,
            profileId: _profile.id,
            generation: ctl.connectionGeneration,
          ),
          isNotNull,
          reason:
              'calls=${gw.calls} session=${ctl.incidentDetailSession != null} fresh=${ctl.isInventoryFresh} message=${ctl.message}',
        );
        final rule = ctl.thresholdAlertRules.single;
        expect(
          ctl.foregroundRuleEvidence(
            rule,
            profileId: 'different',
            generation: ctl.connectionGeneration,
          ),
          isNull,
        );
        expect(
          ctl.foregroundRuleEvidence(
            rule,
            profileId: _profile.id,
            generation: ctl.connectionGeneration + 1,
          ),
          isNull,
        );
        final reads = gw.calls;
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            theme: virthelmTheme(Brightness.dark),
            builder: (c, w) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: w!,
            ),
            home: Scaffold(body: IncidentCenterTab(controller: ctl)),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('manage-threshold-rules')));
        await tester.pumpAndSettle();
        final action = find.text('Explain this foreground rule');
        await tester.scrollUntilVisible(
          action,
          220,
          maxScrolls: 18,
          scrollable: find.byType(Scrollable).first,
        );
        expect(action, findsOneWidget);
        Future<void> open() async {
          for (
            var i = 0;
            i < 15 && action.hitTestable().evaluate().isEmpty;
            i++
          ) {
            await tester.drag(
              find.byType(ListView).last,
              const Offset(0, -200),
            );
            await tester.pumpAndSettle();
          }
          await tester.tap(action.hitTestable());
          await tester.pumpAndSettle();
        }

        await open();
        expect(find.text('Waiting for confirmation'), findsOneWidget);
        final observation = find.text(
          'Inventory observed (UTC): 2026-12-19T09:00:00.000Z',
        );
        await tester.scrollUntilVisible(
          observation,
          190,
          maxScrolls: 16,
          scrollable: find.byType(Scrollable).first,
        );
        expect(observation, findsOneWidget);
        expect(gw.calls, reads);
        expect(ctl.incidents, isEmpty);
        nav.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold()),
        );
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.text('Observation unavailable'), findsOneWidget);
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        await open();
        gw.now = gw.now.add(const Duration(seconds: 10));
        await ctl.refresh();
        await tester.pumpAndSettle();
        expect(find.text('Observation unavailable'), findsOneWidget);
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        await open();
        expect(find.text('Threshold confirmed'), findsOneWidget);
        final observed = gw.now;
        gw.now = observed.add(const Duration(days: 1));
        expect(
          ctl.foregroundRuleEvidence(
            rule,
            profileId: _profile.id,
            generation: ctl.connectionGeneration,
          ),
          isNull,
        );
        gw.now = observed;
        expect(
          ctl.foregroundRuleEvidence(
            rule,
            profileId: _profile.id,
            generation: ctl.connectionGeneration,
          ),
          isNull,
          reason: 'a backward clock cannot resurrect an expired evaluation',
        );
        await tester.pumpAndSettle();
        expect(find.text('Observation unavailable'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        ctl.dispose();
      }
    },
  );

  testWidgets(
    'frozen wall clock retires at elapsed expiry measured from inventory adoption, not delayed supplemental reads',
    (tester) async {
      final g = _Gateway()..storageGate = Completer<void>();
      final c = await _fixture(g);
      final nav = GlobalKey<NavigatorState>();
      try {
        final connecting = c.initialize();
        for (var i = 0; i < 30 && c.inventory == null; i++) {
          await tester.pump();
        }
        expect(c.inventory, isNotNull);
        await tester.pump(const Duration(seconds: 90));
        g.storageGate!.complete();
        await connecting;
        final reads = g.calls;
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            home: Scaffold(body: IncidentCenterTab(controller: c)),
          ),
        );
        await _openRules(tester);
        await _openEvidence(tester);
        expect(find.text('Waiting for confirmation'), findsOneWidget);
        await tester.pump(const Duration(seconds: 31));
        await tester.pumpAndSettle();
        expect(find.text('Observation unavailable'), findsOneWidget);
        expect(find.text('Waiting for confirmation'), findsNothing);
        expect(g.calls, reads);
        expect(
          c.isInventoryFresh,
          isTrue,
          reason: 'the separate wall clock is still frozen',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );

  testWidgets(
    'covered rules-page removal retires the report while its controller is still live',
    (tester) async {
      final c = await _fixture(_Gateway());
      await c.initialize();
      final nav = GlobalKey<NavigatorState>();
      try {
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            home: Scaffold(body: IncidentCenterTab(controller: c)),
          ),
        );
        await _openRules(tester);
        final source = ModalRoute.of(
          tester.element(find.byType(ForegroundThresholdAlertRulesPage)),
        )!;
        await _openEvidence(tester);
        expect(find.text('Waiting for confirmation'), findsOneWidget);
        nav.currentState!.removeRoute(source);
        await tester.pumpAndSettle();
        expect(c.isInventoryFresh, isTrue);
        expect(find.text('Observation unavailable'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );

  testWidgets(
    'replacing the covered Incident Center controller cannot retain its previous report, even with the same profile and generation',
    (tester) async {
      final a = await _fixture(_Gateway());
      await a.initialize();
      final b = await _fixture(_Gateway());
      await b.initialize();
      final owner = ValueNotifier(a);
      try {
        expect(a.active?.id, b.active?.id);
        expect(a.connectionGeneration, b.connectionGeneration);
        await tester.pumpWidget(
          MaterialApp(
            home: ValueListenableBuilder(
              valueListenable: owner,
              builder: (_, controller, _) =>
                  Scaffold(body: IncidentCenterTab(controller: controller)),
            ),
          ),
        );
        await _openRules(tester);
        await _openEvidence(tester);
        expect(find.text('Waiting for confirmation'), findsOneWidget);
        owner.value = b;
        await tester.pumpAndSettle();
        expect(a.isInventoryFresh, isTrue);
        expect(find.text('Observation unavailable'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        owner.dispose();
        a.dispose();
        b.dispose();
      }
    },
  );
}

Future<AppController> _fixture(_Gateway gateway) async {
  SharedPreferences.setMockInitialValues({});
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(_profile, _creds);
  await repo.saveThresholdAlertRule(
    _profile.id,
    const ForegroundThresholdAlertRule(
      id: 'test-clock',
      metric: ForegroundThresholdMetric.nodeCpu,
      node: 'pve1',
      displayName: 'Node load',
      thresholdPercent: 80,
      severity: ForegroundAlertSeverity.warning,
      consecutiveSamples: 2,
    ),
  );
  return AppController(
    repository: repo,
    gatewayFactory: (_, _) => gateway,
    inventoryClock: () => gateway.now,
  );
}

Future<void> _openRules(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('manage-threshold-rules')));
  await tester.pumpAndSettle();
}

Future<void> _openEvidence(WidgetTester tester) async {
  final action = find.text('Explain this foreground rule');
  await tester.scrollUntilVisible(
    action,
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(action.hitTestable());
  await tester.pumpAndSettle();
}
