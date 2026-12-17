import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/incident_history.dart';
import 'package:virthelm/core/incident_center.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/incident_center_tab.dart';
import 'package:virthelm/ui/theme.dart';

class _EmptyVault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}

  @override
  Future<ApiCredentials?> retrieve(String id) async => null;

  @override
  Future<void> remove(String id) async {}
}

class _HistoryFilterController extends AppController {
  _HistoryFilterController(ProfileRepository repository)
    : super(repository: repository);

  int refreshes = 0;

  @override
  Future<void> refreshManually() async {
    refreshes++;
  }
}

void main() {
  testWidgets('mobile inbox acknowledges without hiding the incident itself', (
    tester,
  ) async {
    // This test exercises triage transitions rather than scrolling; keep
    // both the top-level view chips and card actions on screen.
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(
      repository: ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'Test',
      endpoint: 'https://example.invalid',
    );
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'offline'},
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: controller,
          builder: (context, _) =>
              Scaffold(body: IncidentCenterTab(controller: controller)),
        ),
      ),
    );
    expect(find.text('Node pve1 is offline'), findsOneWidget);
    expect(find.textContaining('Needs review (1)'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const Key('incident-triage-action-node:pve1')),
    );
    await tester.tap(find.byKey(const Key('incident-triage-action-node:pve1')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Needs review (0)'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Needs review (0)'), findsOneWidget);
    expect(controller.incidents, hasLength(1));

    await tester.tap(find.textContaining('Acknowledged (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Node pve1 is offline'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Mark as unreviewed'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Mark as unreviewed'), findsOneWidget);
    await tester.tap(find.text('Mark as unreviewed'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Acknowledged (0)'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Acknowledged (0)'), findsOneWidget);
  });
  testWidgets('search and source filters bulk review only shown signals', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(
      repository: ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'Test',
      endpoint: 'https://example.invalid',
    );
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'offline'},
      {'type': 'node', 'node': 'pve2', 'status': 'offline'},
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: IncidentCenterTab(controller: controller)),
      ),
    );
    expect(controller.incidents, hasLength(2));
    await tester.enterText(find.byKey(const Key('incident-search')), 'pve1');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Node pve1 is offline'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Node pve1 is offline'), findsOneWidget);
    expect(find.text('Node pve2 is offline'), findsNothing);
    expect(find.text('Acknowledge shown (1)'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const Key('incident-bulk-acknowledge')),
    );
    await tester.tap(find.byKey(const Key('incident-bulk-acknowledge')));
    await tester.pumpAndSettle();
    expect(find.text('Acknowledge 1 shown signals?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('incident-bulk-confirm')));
    await tester.pumpAndSettle();
    expect(controller.incidents, hasLength(2));
    expect(
      controller.currentIncidentTriage.where((record) => record.isAcknowledged),
      hasLength(1),
    );
    await tester.ensureVisible(find.byKey(const Key('incident-reset-filters')));
    await tester.tap(find.byKey(const Key('incident-reset-filters')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Node pve2 is offline'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Node pve2 is offline'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('incident-refine-filters')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('incident-refine-filters')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Tasks'));
    await tester.tap(find.text('Tasks').last);
    await tester.pumpAndSettle();
    final filterHeader = find.text('Refine results');
    await tester.ensureVisible(filterHeader);
    await tester.tap(filterHeader);
    await tester.pumpAndSettle();
    expect(find.text('All severities • Task signals'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('No matching signals'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('No matching signals'), findsOneWidget);
  });

  testWidgets(
    'bulk confirmation opened before backgrounding cannot acknowledge',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        repository: ProfileRepository(
          await SharedPreferences.getInstance(),
          _EmptyVault(),
        ),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'Fixture',
        endpoint: 'https://fixture.invalid',
      );
      controller.inventory = Inventory.fromResources([
        {'type': 'node', 'node': 'pve1', 'status': 'offline'},
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedBuilder(
            animation: controller,
            builder: (context, _) =>
                Scaffold(body: IncidentCenterTab(controller: controller)),
          ),
        ),
      );
      final open = find.byKey(const Key('incident-bulk-acknowledge'));
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      final confirm = find.byKey(const Key('incident-bulk-confirm'));
      expect(confirm, findsOneWidget);
      controller.setForeground(false);
      controller.setForeground(true);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(controller.currentIncidentTriage.single.isAcknowledged, isFalse);
      expect(find.textContaining('No signals changed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets('320dp mobile inbox supports 200% text and readable severity', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(
      repository: ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'Test',
      endpoint: 'https://example.invalid',
    );
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'offline'},
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(body: IncidentCenterTab(controller: controller)),
        ),
      ),
    );
    expect(find.textContaining('Current incidents come from'), findsNothing);
    await tester.tap(find.byKey(const Key('incident-evidence-help')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Task UPIDs and task logs'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Node pve1 is offline'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('CRITICAL'), findsOneWidget);
  });
  testWidgets(
    'saved history is read-only and does not become a live incident',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'Test',
        endpoint: 'https://example.invalid',
      );
      controller.incidentHistory = [
        IncidentHistoryEntry(
          occurrenceId: 'occ-1-node',
          fingerprint: 'node|pve-old',
          severity: CockpitIncidentSeverity.warning,
          source: CockpitIncidentSource.node,
          title: 'Saved node event',
          detail: 'Historical context only.',
          firstSeen: DateTime.utc(2026, 11, 11, 1),
          lastSeen: DateTime.utc(2026, 11, 11, 2),
          noLongerObservedAt: DateTime.utc(2026, 11, 11, 3),
          node: 'pve-old',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: IncidentCenterTab(controller: controller)),
        ),
      );

      expect(controller.incidents, isEmpty);
      expect(find.text('History (1)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('incident-history-view')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Saved node event'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Saved node event'), findsOneWidget);
      expect(find.textContaining('recovery was not verified'), findsOneWidget);
      expect(find.text('Acknowledge'), findsNothing);
    },
  );

  testWidgets(
    'History narrows by last observation without filtering live views or losing search',
    (tester) async {
      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final controller =
          _HistoryFilterController(
              ProfileRepository(
                await SharedPreferences.getInstance(),
                _EmptyVault(),
              ),
            )
            ..active = const ConnectionProfile(
              id: 'test',
              name: 'Fixture',
              endpoint: 'https://fixture.invalid',
            );
      addTearDown(controller.dispose);
      final now = DateTime.now();
      IncidentHistoryEntry record(
        String title,
        Duration age, {
        CockpitIncidentSource source = CockpitIncidentSource.task,
        CockpitIncidentSeverity severity = CockpitIncidentSeverity.critical,
      }) => IncidentHistoryEntry(
        occurrenceId: title,
        fingerprint: title,
        severity: severity,
        source: source,
        title: title,
        detail: 'Local fixture',
        firstSeen: now.subtract(const Duration(days: 31)),
        lastSeen: now.subtract(age),
        reviewedAt: now.subtract(const Duration(minutes: 2)),
      );
      final history = <IncidentHistoryEntry>[
        record('North recent', const Duration(hours: 3)),
        record('North week-only', const Duration(days: 2)),
        record('North old', const Duration(days: 12)),
        record('North future', const Duration(hours: -2)),
        record('South recent', const Duration(hours: 2)),
        record(
          'North node',
          const Duration(hours: 2),
          source: CockpitIncidentSource.node,
        ),
        record(
          'North warning',
          const Duration(hours: 2),
          severity: CockpitIncidentSeverity.warning,
        ),
      ];
      controller.incidentHistory = history;
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark, highContrast: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(body: IncidentCenterTab(controller: controller)),
        ),
      );
      final scroll = find
          .descendant(
            of: find.byKey(const Key('incident-inbox-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      const group = Key('incident-history-period');
      final historyView = find.byKey(const Key('incident-history-view'));
      final search = find.byKey(const Key('incident-search'));
      final refine = find.text('Refine results');

      Future<void> show(Finder item, {double delta = 140}) async {
        if (item.evaluate().isEmpty) {
          await tester.scrollUntilVisible(item, delta, scrollable: scroll);
        }
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
      }

      Future<void> tap(Finder item, {double delta = 140}) async {
        await show(item, delta: delta);
        expect(item.hitTestable(), findsOneWidget);
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> revealPeriods({double delta = 140}) async {
        await show(refine, delta: delta);
        if (find.byKey(group).evaluate().isEmpty) await tap(refine);
      }

      expect(find.byKey(group), findsNothing);
      await tap(historyView);
      expect(find.text('History (7)'), findsOneWidget);
      await show(search);
      await tester.enterText(search, 'north');
      await tester.pumpAndSettle();
      await tap(refine);
      await tap(find.widgetWithText(ChoiceChip, 'Critical'));
      await tap(find.widgetWithText(ChoiceChip, 'Tasks'));
      final day = find.byKey(const Key('incident-history-period-day'));
      await tap(day);
      expect(tester.getSize(day).height, greaterThanOrEqualTo(48));
      expect(find.byKey(group), findsOneWidget);
      final retiredDay = tester.widget<ChoiceChip>(day).onSelected!;
      await show(find.text('1 SHOWN'));
      expect(find.text('1 SHOWN'), findsOneWidget);
      await show(find.text('North recent'));
      expect(find.text('North week-only'), findsNothing);
      expect(find.text('North old'), findsNothing);
      expect(find.text('North future'), findsNothing);
      expect(find.text('North node'), findsNothing);
      expect(find.text('North warning'), findsNothing);
      expect(find.text('South recent'), findsNothing);

      await revealPeriods(delta: -140);
      await tap(find.byKey(const Key('incident-history-period-week')));
      await show(find.text('2 SHOWN'));
      expect(find.text('2 SHOWN'), findsOneWidget);
      await show(find.text('North week-only'));
      final current = find.widgetWithText(ChoiceChip, 'Needs review (0)');
      await tap(current, delta: -140);
      retiredDay(true);
      await tester.pumpAndSettle();
      expect(find.byKey(group), findsNothing);
      expect(find.textContaining('Last observed: Past 7 days'), findsNothing);

      await tap(historyView, delta: -140);
      await revealPeriods();
      final week = find.byKey(const Key('incident-history-period-week'));
      await show(week);
      expect(tester.widget<ChoiceChip>(week).selected, isTrue);
      final anyTime = find.byKey(const Key('incident-history-period-all'));
      await tap(anyTime);
      await show(find.text('4 SHOWN'));
      await show(search, delta: -140);
      expect(tester.widget<TextField>(search).controller!.text, 'north');
      expect(find.text('Critical • Task signals'), findsOneWidget);
      await revealPeriods();
      await tap(day);
      await show(search, delta: -140);
      await tester.enterText(search, 'week-only');
      await tester.pumpAndSettle();
      await show(find.text('No matching signals'));
      expect(find.textContaining('last-observed period'), findsOneWidget);
      await tap(find.byKey(const Key('incident-reset-filters')));
      await show(search, delta: -140);
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      await revealPeriods();
      expect(find.text('All severities • All sources'), findsOneWidget);
      await show(anyTime);
      expect(tester.widget<ChoiceChip>(anyTime).selected, isTrue);
      expect(controller.incidentHistory, same(history));
      expect(controller.incidents, isEmpty);
      expect(controller.refreshes, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'same-node cross-source context is visible but non-authoritative',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'Test',
        endpoint: 'https://example.invalid',
      );
      final observedAt = DateTime.utc(2026, 11, 19, 3);
      controller.inventory = Inventory.fromResources([
        {'type': 'node', 'node': 'pve1', 'status': 'offline'},
      ], fetchedAt: observedAt);
      controller.serverTasks = [
        RecentServerTask(
          upid: 'UPID:pve1:1:2:3:qmstart:101:user@pve:',
          node: 'pve1',
          operation: 'qmstart',
          resourceId: '101',
          status: 'stopped',
          exitStatus: 'ERROR',
          endedAt: observedAt,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: IncidentCenterTab(controller: controller)),
        ),
      );

      expect(controller.incidents, hasLength(2));
      final contexts = buildCurrentIncidentNodeContexts(controller.incidents);
      expect(contexts, hasLength(2));
      for (final incident in controller.incidents) {
        expect(contexts.containsKey(incident.key), isTrue);
        final related = find.byKey(Key('incident-related-${incident.key}'));
        await tester.scrollUntilVisible(
          related,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(related, findsOneWidget);
        expect(
          tester.widget<Text>(related).data,
          contains('Shared node is context only'),
        );
      }
      expect(controller.incidentHistory, isEmpty);
    },
  );
}
