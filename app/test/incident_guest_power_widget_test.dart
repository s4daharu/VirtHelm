import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/alert_rules.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/ui/foreground_route_observer.dart';
import 'package:virthelm/ui/incident_center_tab.dart';
import 'package:virthelm/ui/theme.dart';

import 'guest_power_timeline_widget_test.dart'
    show Vault, TestLock, profile, credential;

const rule = ForegroundThresholdAlertRule(
  id: 'guestcpu',
  metric: ForegroundThresholdMetric.guestCpu,
  node: 'alpha',
  displayName: 'Guest CPU',
  thresholdPercent: 80,
  hysteresisPercent: 10,
  severity: ForegroundAlertSeverity.warning,
  guestKind: 'qemu',
  guestVmid: 101,
);

final class _Gateway extends Fake implements PveGateway, BackupScheduleGateway {
  int calls = 0, discarded = 0, denied = 0, repeat = 0;
  DateTime now = DateTime.utc(2026, 12, 19, 12);
  double? cpu = .93;
  String kind = 'qemu', node = 'alpha';
  bool template = false, duplicate = false, conflictingId = false;
  @override
  Future<String> version() async {
    calls++;
    return '9.2';
  }

  @override
  Future<Inventory> inventory() async {
    calls++;
    return Inventory.fromResources([
      {'type': 'node', 'node': 'alpha', 'status': 'online', 'cpu': .93},
      {'type': 'node', 'node': 'beta', 'status': 'online'},
      {
        'type': kind,
        'node': node,
        'status': 'running',
        'vmid': 101,
        'name': 'fixture',
        'cpu': cpu,
        if (template) 'template': 1,
        if (conflictingId) 'id': '$kind/102',
      },
      if (duplicate)
        {'type': 'lxc', 'node': 'beta', 'status': 'running', 'vmid': 101},
    ], fetchedAt: now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls++;
    return ReadCollection(values: []);
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls++;
    final rows = <RecentServerTask>[];
    void row(String op, int age, {String id = '101', String node = 'alpha'}) {
      final sec = now.millisecondsSinceEpoch ~/ 1000 - age;
      final pid = (rows.length + 1).toRadixString(16).padLeft(8, '0');
      rows.add(
        RecentServerTask.fromApi({
          'upid':
              'UPID:$node:$pid:00000002:${sec.toRadixString(16)}:$op:$id:private@pve:',
          'type': op,
          'node': node,
          'id': id,
          'user': 'private@pve',
          'status': 'OK',
          'starttime': sec,
          'endtime': sec,
        }, node: node),
      );
    }

    row('qmstart', 900);
    row('qmstop', 901);
    row('qmreboot', 10, node: 'beta');
    row('vzstart', 10);
    row('qmshutdown', 9, id: '102');
    row('hastart', 8);
    for (var i = 0; i < repeat; i++) {
      row('vzstart', 3);
    }
    return ReadCollection(
      values: rows,
      omittedRecords: discarded,
      permissionDeniedNodes: denied,
    );
  }

  @override
  void close() {}
}

final _testControllers = <AppController>[];
WidgetTesterCallback _withCleanup(WidgetTesterCallback body) => (t) async {
  try {
    await body(t);
  } finally {
    await t.pumpWidget(const SizedBox.shrink());
    for (final c in _testControllers) {
      c.dispose();
    }
    _testControllers.clear();
  }
};

Future<AppController> _controller(_Gateway gw) async {
  SharedPreferences.setMockInitialValues({});
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    Vault(),
  );
  await repo.save(profile, credential);
  await repo.saveThresholdAlertRule(profile.id, rule);
  final app = AppController(
    repository: repo,
    gatewayFactory: (_, _) => gw,
    inventoryClock: () => gw.now,
  );
  _testControllers.add(app);
  await app.activate(profile);
  return app;
}

void main() {
  final entry = find.byKey(const Key('incident-guest-power-rule:guestcpu'));
  final report = find.byKey(const Key('guest-power-timeline-report'));
  final expired = find.text('Timeline expired');
  late AppController app;
  late _Gateway g;
  late GlobalKey<NavigatorState> nav;
  Future<void> init(
    WidgetTester t, {
    AppLockController? lock,
    ValueNotifier<AppController>? owner,
    bool narrow = false,
  }) async {
    g = _Gateway();
    app = await _controller(g);
    nav = GlobalKey<NavigatorState>();
    if (narrow) {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 760);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
    }
    final held = owner ?? ValueNotifier(app);
    if (owner != null) held.value = app;
    await t.pumpWidget(
      MaterialApp(
        theme: virthelmTheme(Brightness.dark),
        navigatorKey: nav,
        navigatorObservers: [ForegroundRouteObserver()],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
          child: lock == null
              ? child!
              : AppLockScope(lock: lock, child: child!),
        ),
        home: ValueListenableBuilder(
          valueListenable: held,
          builder: (_, current, _) => AnimatedBuilder(
            animation: current,
            builder: (_, _) =>
                Scaffold(body: IncidentCenterTab(controller: current)),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    if (owner == null) addTearDown(held.dispose);
  }

  Future<void> see(WidgetTester t, Finder f, {double delta = 230}) async {
    await t.scrollUntilVisible(
      f,
      delta,
      maxScrolls: 60,
      scrollable: find.byType(Scrollable).first,
    );
    await t.ensureVisible(f);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    await see(t, entry);
    await t.tap(entry);
    await t.pumpAndSettle();
    expect(report, findsOneWidget);
  }

  testWidgets(
    'Needs review and Acknowledged: latest actual sample and typed overlapping workers, no new requests',
    _withCleanup((t) async {
      await init(t, narrow: true);
      final trigger = g.now;
      g.now = trigger.add(const Duration(minutes: 42));
      g.cpu = .75;
      await app.refresh();
      await t.pumpAndSettle();
      final reads = g.calls;
      expect(app.currentIncidentTriage.single.incident.observedAt, trigger);
      await open(t);
      expect(
        find.text('Guest CPU sample: 75.0% at 2026-12-19 12:42:00 UTC'),
        findsOneWidget,
      );
      expect(
        find.textContaining('12:27:00 UTC to 2026-12-19 12:57:00 UTC'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Later activity was not observed'),
        findsOneWidget,
      );
      await see(t, find.text('Start VM'));
      expect(find.text('Worker result: OK'), findsOneWidget);
      expect(find.text('Stop VM'), findsNothing);
      expect(find.textContaining('UPID:'), findsNothing);
      expect(find.textContaining('private@pve'), findsNothing);
      expect(find.textContaining('Copy'), findsNothing);
      expect(g.calls, reads);
      expect(t.takeException(), isNull);
      nav.currentState!.pop();
      await t.pumpAndSettle();
      final rec = app.currentIncidentTriage.single;
      expect(
        app.setIncidentAcknowledged(
          rec,
          true,
          expectedSession: app.incidentReviewSession!,
        ),
        isTrue,
      );
      await t.pumpAndSettle();
      final ack = find.text('Acknowledged (1)');
      await see(t, ack, delta: -220);
      await t.tap(ack);
      await t.pumpAndSettle();
      await open(t);
      expect(g.calls, reads);
    }),
  );

  for (final reason in [
    'refresh',
    'missing',
    'duplicate',
    'kind',
    'node',
    'template',
    'bad ID',
    'too many rows',
    'rule edit',
    'rule recreation',
    'recur',
    'cover',
    'parent route',
    'offline',
    'background',
    'expiry',
    'clock rollback',
    'acknowledge',
  ]) {
    testWidgets(
      'comparison cannot rebind after $reason',
      _withCleanup((t) async {
        await init(t);
        final record = app.currentIncidentTriage.single;
        final ticket = app.incidentGuestPowerScope(record)!;
        final origin = ModalRoute.of(
          t.element(find.byType(IncidentCenterTab)),
        )!;
        await open(t);
        switch (reason) {
          case 'refresh':
            await app.refresh(); // Same rule, VMID and wall time.
          case 'missing':
            g.cpu = null;
            await app.refresh();
          case 'duplicate':
            g.duplicate = true;
            await app.refresh();
          case 'kind':
            g.kind = 'lxc';
            await app.refresh();
          case 'node':
            g.node = 'beta';
            await app.refresh();
          case 'template':
            g.template = true;
            await app.refresh();
          case 'bad ID':
            g.conflictingId = true;
            await app.refresh();
          case 'too many rows':
            g.repeat = 61;
            await app.refresh();
          case 'rule edit':
            await app.saveThresholdAlertRule(
              rule.copyWith(hysteresisPercent: 2),
              expectedProfileId: profile.id,
            );
            await app.saveThresholdAlertRule(
              rule,
              expectedProfileId: profile.id,
            );
          case 'rule recreation':
            await app.deleteThresholdAlertRule(
              rule.id,
              expectedProfileId: profile.id,
            );
            await app.saveThresholdAlertRule(
              rule,
              expectedProfileId: profile.id,
            );
            await app.refresh();
          case 'recur':
            g.cpu = .23;
            await app.refresh();
            g.cpu = .93;
            await app.refresh();
          case 'cover':
            nav.currentState!.push(
              MaterialPageRoute<void>(builder: (_) => const Scaffold()),
            );
            nav.currentState!.pop();
          case 'parent route':
            nav.currentState!.removeRoute(origin);
          case 'offline':
            app.setDeviceNetworkState(DeviceNetworkState.unavailable);
          case 'background':
            app.setForeground(false);
            app.setForeground(true);
          case 'expiry':
            await t.pump(const Duration(minutes: 2, seconds: 1));
          case 'clock rollback':
            final old = g.now;
            g.now = g.now.subtract(const Duration(seconds: 1));
            expect(app.readIncidentGuestPower(ticket), isNull);
            g.now = old;
          case 'acknowledge':
            app.setIncidentAcknowledged(
              record,
              true,
              expectedSession: app.incidentReviewSession!,
            );
        }
        await t.pumpAndSettle();
        expect(expired, findsOneWidget);
        expect(report, findsNothing);
        if (reason != 'cover' && reason != 'parent route') {
          expect(app.readIncidentGuestPower(ticket), isNull);
        }
        if ([
          'missing',
          'duplicate',
          'kind',
          'node',
          'template',
          'bad ID',
          'too many rows',
          'rule edit',
        ].contains(reason)) {
          for (final r in app.currentIncidentTriage) {
            expect(app.incidentGuestPowerScope(r), isNull);
          }
        }
      }),
    );
  }

  testWidgets(
    'stale button cannot adopt same-stamp replacement, covered route or changed filter',
    _withCleanup((t) async {
      await init(t);
      await see(t, entry);
      VoidCallback old() => t.widget<TextButton>(entry).onPressed!;
      Future<void> reject(VoidCallback action) async {
        action();
        await t.pumpAndSettle();
        expect(report, findsNothing);
      }

      final oldCard = old(), selected = app.currentIncidentTriage.single;
      final ticket = app.incidentGuestPowerScope(selected)!;
      final reviewSession = app.incidentReviewSession!;
      expect(
        app.setIncidentAcknowledged(
          selected,
          true,
          expectedSession: reviewSession,
        ),
        isTrue,
      );
      expect(
        app.setIncidentAcknowledged(
          app.currentIncidentTriage.single,
          false,
          expectedSession: reviewSession,
        ),
        isTrue,
      );
      expect(app.incidentGuestPowerScope(selected), isNull);
      expect(app.readIncidentGuestPower(ticket), isNull);
      await reject(oldCard);
      await open(t);
      nav.currentState!.pop();
      await t.pumpAndSettle();
      final before = old();
      await app.refresh();
      await reject(before);
      final covered = old();
      nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      );
      nav.currentState!.pop();
      await reject(covered);
      final prior = old();
      final filters = find.text('Acknowledged (0)');
      await see(t, filters, delta: -250);
      await t.tap(filters);
      await reject(prior);
    }),
  );

  testWidgets(
    'LXC selects only its direct worker family; another CPU rule is not guest evidence',
    _withCleanup((t) async {
      await init(t);
      await app.deleteThresholdAlertRule(
        rule.id,
        expectedProfileId: profile.id,
      );
      const ct = ForegroundThresholdAlertRule(
        id: 'guestcpu',
        metric: ForegroundThresholdMetric.guestCpu,
        node: 'alpha',
        displayName: 'Container CPU',
        thresholdPercent: 80,
        guestKind: 'lxc',
        guestVmid: 101,
        severity: ForegroundAlertSeverity.warning,
      );
      await app.saveThresholdAlertRule(ct, expectedProfileId: profile.id);
      g.kind = 'lxc';
      await app.refresh();
      await t.pumpAndSettle();
      final captured = app.incidentGuestPowerScope(
        app.currentIncidentTriage.single,
      )!;
      final reads = g.calls;
      final r = app.readIncidentGuestPower(captured)!;
      expect(r.workers, hasLength(1));
      expect(r.workers.single.operationLabel, 'Start container');
      expect(g.calls, reads);
      await app.deleteThresholdAlertRule(ct.id, expectedProfileId: profile.id);
      await app.saveThresholdAlertRule(
        const ForegroundThresholdAlertRule(
          id: 'guestcpu',
          metric: ForegroundThresholdMetric.nodeCpu,
          node: 'alpha',
          displayName: 'Node CPU',
          thresholdPercent: 80,
          severity: ForegroundAlertSeverity.warning,
        ),
        expectedProfileId: profile.id,
      );
      await app.refresh();
      expect(app.readIncidentGuestPower(captured), isNull);
      expect(
        app.incidentGuestPowerScope(app.currentIncidentTriage.single),
        isNull,
      );
    }),
  );

  testWidgets(
    'discarded collection withholds rows, partial history labels only corroborated intervals',
    _withCleanup((t) async {
      await init(t);
      g.discarded = 1;
      await app.refresh();
      await t.pumpAndSettle();
      await open(t);
      expect(find.textContaining('Worker details withheld:'), findsOneWidget);
      expect(find.text('Start VM'), findsNothing);
      expect(
        find.textContaining('No matching completed workers'),
        findsNothing,
      );
      nav.currentState!.pop();
      await t.pumpAndSettle();
      g.discarded = 0;
      g.denied = 1;
      await app.refresh();
      await t.pumpAndSettle();
      await open(t);
      expect(find.textContaining('Coverage is limited'), findsOneWidget);
      expect(find.text('Start VM'), findsOneWidget);
    }),
  );

  testWidgets(
    'covered Incident Center replacement retires the page while the first controller remains live',
    _withCleanup((t) async {
      final second = await _controller(_Gateway());
      final owner = ValueNotifier(second);
      await init(t, owner: owner);
      await open(t);
      owner.value = second;
      await t.pumpAndSettle();
      expect(expired, findsOneWidget);
      expect(app.incidentDetailSession, isNotNull);
      addTearDown(owner.dispose);
    }),
  );

  testWidgets(
    'loss and reacquisition of lock retires the report even in one frame',
    _withCleanup((t) async {
      final lock = AppLockController(TestLock());
      await lock.load();
      await lock.authenticate(AppLockAction.open);
      await init(t, lock: lock);
      await open(t);
      lock.profileChanged();
      await lock.authenticate(AppLockAction.open);
      await t.pumpAndSettle();
      expect(expired, findsOneWidget);
      addTearDown(lock.dispose);
    }),
  );
}
