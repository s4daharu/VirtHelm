import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/alert_rules.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/background_checks.dart';
import 'package:virthelm/core/foreground_notifications.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/background_checks_page.dart';

const _active = ConnectionProfile(
  id: 'active',
  name: 'Active lab',
  endpoint: 'https://active.example.invalid',
);
const _selected = ConnectionProfile(
  id: 'selected',
  name: 'Selected lab',
  endpoint: 'https://selected.example.invalid',
);

class _Vault implements CredentialVault {
  final values = <String, ApiCredentials>{};
  @override
  Future<void> store(String id, ApiCredentials credentials) async =>
      values[id] = credentials;
  @override
  Future<ApiCredentials?> retrieve(String id) async => values[id];
  @override
  Future<void> remove(String id) async => values.remove(id);
}

class _Notifier implements ForegroundIncidentNotifier {
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<bool> setLockScreenPrivacy(
    IncidentNotificationLockScreenPrivacy privacy,
  ) async => true;
  @override
  Future<bool> showIncidentSummary({
    required bool critical,
    required String profileId,
    required int cooldownMinutes,
    String? incidentKey,
  }) async => false;
}

class _Scheduler
    implements
        BackgroundCheckScheduler,
        ThresholdAwareBackgroundCheckScheduler {
  _Scheduler(this.snapshot);
  BackgroundCheckStatus snapshot;
  Completer<BackgroundCheckStatus>? pending;
  bool fail = false;
  final reads = <String>[];
  final writes = <({String profile, String token, List<String> nodes})>[];

  @override
  Future<BackgroundCheckStatus> status(String profileId) async {
    reads.add(profileId);
    if (fail) {
      throw const BackgroundCheckException('Could not read saved evidence.');
    }
    return pending?.future ?? snapshot;
  }

  @override
  Future<void> configure(
    ConnectionProfile profile,
    ApiCredentials credentials,
    BackgroundCheckPolicy policy,
  ) async => throw StateError('Expected scoped rule configuration');

  @override
  Future<void> configureWithThresholdRules(
    ConnectionProfile profile,
    ApiCredentials credentials,
    BackgroundCheckPolicy policy,
    Iterable<ForegroundThresholdAlertRule> rules,
  ) async {
    writes.add((
      profile: profile.id,
      token: credentials.tokenId,
      nodes: rules.map((r) => r.node).toList(),
    ));
    snapshot = BackgroundCheckStatus(policy: policy);
  }

  @override
  Future<void> syncThresholdRules(
    String profileId,
    Iterable<ForegroundThresholdAlertRule> rules,
  ) async {}

  @override
  Future<void> disable(String profileId, {bool clearPolicy = false}) async {
    snapshot = const BackgroundCheckStatus();
  }
}

ForegroundThresholdAlertRule _rule(String node) =>
    ForegroundThresholdAlertRule.create(
      metric: ForegroundThresholdMetric.nodeCpu,
      node: node,
      displayName: node,
      thresholdPercent: 85,
      severity: ForegroundAlertSeverity.warning,
    );

Future<AppController> _controller() async {
  SharedPreferences.setMockInitialValues({});
  final repository = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repository.save(
    _active,
    const ApiCredentials(tokenId: 'reader@pve!active', secret: 'fixture'),
  );
  await repository.save(
    _selected,
    const ApiCredentials(tokenId: 'reader@pve!selected', secret: 'fixture'),
  );
  await repository.saveThresholdAlertRule(_active.id, _rule('active-node-1'));
  await repository.saveThresholdAlertRule(_active.id, _rule('active-node-2'));
  await repository.saveThresholdAlertRule(_selected.id, _rule('selected-node'));
  final controller = AppController(repository: repository)
    ..active = _active
    ..profiles = const [_active, _selected]
    ..thresholdAlertRules = repository.readThresholdAlertRules(_active.id);
  addTearDown(controller.dispose);
  return controller;
}

Widget _page(
  AppController controller,
  _Scheduler scheduler, {
  double scale = 1,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: BackgroundChecksPage(
    controller: controller,
    profile: _selected,
    scheduler: scheduler,
    notifier: _Notifier(),
  ),
);

Finder get _scrollable => find.descendant(
  of: find.byKey(const Key('scheduled-checks-list')),
  matching: find.byType(Scrollable),
);

Future<void> _see(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 125, scrollable: _scrollable);
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.45);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'scheduled checks use the selected inactive profile rules and token',
    (tester) async {
      final controller = await _controller();
      final scheduler = _Scheduler(const BackgroundCheckStatus());
      await tester.pumpWidget(_page(controller, scheduler));
      await tester.pumpAndSettle();
      final enable = find.byKey(const Key('periodic-incident-checks'));
      await _see(tester, enable);
      await tester.tap(enable);
      await tester.pumpAndSettle();
      final write = scheduler.writes.single;
      expect(write.profile, 'selected');
      expect(write.token, 'reader@pve!selected');
      expect(write.nodes, ['selected-node']);
      final nodeRule = find.byKey(
        const Key('periodic-node-cpu-threshold-checks'),
      );
      await _see(tester, nodeRule);
      expect(find.textContaining('1 enabled node CPU'), findsOneWidget);
      expect(find.textContaining('2 enabled node CPU'), findsNothing);
      expect(scheduler.reads, everyElement('selected'));
    },
  );

  testWidgets(
    'schedule explains delay before opt-in and persists a requested interval',
    (tester) async {
      final controller = await _controller();
      final scheduler = _Scheduler(const BackgroundCheckStatus());
      await tester.pumpWidget(_page(controller, scheduler));
      await tester.pumpAndSettle();
      final enable = find.byKey(const Key('periodic-incident-checks'));
      final interval = find.byKey(const Key('periodic-check-interval'));
      final timing = find.text(
        'Not exact. Battery settings, network and VPN can delay checks.',
      );
      await _see(tester, enable);
      expect(timing.hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(timing).dy,
        lessThan(tester.getTopLeft(enable).dy),
      );
      expect(interval, findsNothing);
      expect(scheduler.writes, isEmpty);

      await tester.tap(enable);
      await tester.pumpAndSettle();
      await _see(tester, interval);
      expect(find.text('Requested interval').hitTestable(), findsOneWidget);
      expect(
        find.textContaining('A missing run is missing evidence').hitTestable(),
        findsOneWidget,
      );
      await tester.tap(interval);
      await tester.pumpAndSettle();
      final minimum = find.text('15 minutes').hitTestable();
      expect(minimum, findsOneWidget);
      await tester.tap(minimum);
      await tester.pumpAndSettle();
      expect(scheduler.snapshot.policy.enabled, isTrue);
      expect(scheduler.snapshot.policy.intervalMinutes, 15);
      expect(scheduler.writes, hasLength(2));
      expect(
        scheduler.writes.map((write) => write.profile),
        everyElement('selected'),
      );
    },
  );

  testWidgets(
    'large text separates last attempt, last complete run, and configuration',
    (tester) async {
      tester.view.physicalSize = const Size(320, 750);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      final scheduler = _Scheduler(
        BackgroundCheckStatus(
          policy: const BackgroundCheckPolicy(
            enabled: true,
            intervalMinutes: 45,
          ),
          lastAttemptAt: DateTime(2026, 12, 5, 10),
          lastSuccessfulAt: DateTime(2026, 12, 4, 9),
          lastOutcome: 'task_authorization_denied',
        ),
      );
      await tester.pumpWidget(_page(controller, scheduler, scale: 2));
      await tester.pumpAndSettle();
      expect(find.text('Selected lab'), findsOneWidget);
      expect(find.text('Latest scheduled run').hitTestable(), findsOneWidget);
      expect(
        find.textContaining('Incomplete: recent task authorization denied'),
        findsOneWidget,
      );
      expect(find.textContaining('Last complete check:'), findsOneWidget);
      expect(find.text('Last scheduled notification: Never'), findsOneWidget);
      final interval = find.byKey(const Key('periodic-check-interval'));
      await _see(tester, interval);
      expect(find.text('45 minutes').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(scheduler.writes, isEmpty);
    },
  );

  testWidgets(
    'unknown and failed status cannot masquerade as a ready schedule',
    (tester) async {
      final controller = await _controller();
      final gate = Completer<BackgroundCheckStatus>();
      final scheduler = _Scheduler(const BackgroundCheckStatus())
        ..pending = gate;
      await tester.pumpWidget(_page(controller, scheduler));
      await tester.pumpAndSettle();
      final reload = find.byKey(const Key('periodic-check-refresh-status'));
      final enable = find.byKey(const Key('periodic-incident-checks'));
      expect(find.text('Checking status…'), findsOneWidget);
      expect(enable, findsNothing);
      expect(tester.widget<OutlinedButton>(reload).onPressed, isNull);

      gate.complete(
        const BackgroundCheckStatus(
          policy: BackgroundCheckPolicy(enabled: true),
        ),
      );
      scheduler.pending = null;
      await tester.pumpAndSettle();
      scheduler.fail = true;
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expect(find.text('Showing previously loaded evidence.'), findsOneWidget);
      await _see(tester, enable);
      expect(tester.widget<SwitchListTile>(enable).onChanged, isNull);
      expect(scheduler.writes, isEmpty);
      controller.profiles = const [_active];
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Connection changed or was removed'),
        findsOneWidget,
      );
      expect(find.text('Selected lab'), findsNothing);
    },
  );

  testWidgets('same-endpoint token replacement expires a loaded schedule', (
    tester,
  ) async {
    final controller = await _controller();
    final scheduler = _Scheduler(
      const BackgroundCheckStatus(
        policy: BackgroundCheckPolicy(enabled: true),
        lastOutcome: 'healthy',
      ),
    );
    await tester.pumpWidget(_page(controller, scheduler));
    await tester.pumpAndSettle();
    final enable = find.byKey(const Key('periodic-incident-checks'));
    await _see(tester, enable);
    final oldEnable = tester.widget<SwitchListTile>(enable).onChanged!;
    expect(tester.widget<SwitchListTile>(enable).value, isTrue);

    controller.connecting = true;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(enable).onChanged, isNull);
    oldEnable(true);
    await tester.pumpAndSettle();
    expect(scheduler.writes, isEmpty);
    controller.connecting = false;

    await controller.repository.update(
      _selected,
      const ApiCredentials(
        tokenId: 'reader@pve!replacement',
        secret: 'fixture',
      ),
    );
    controller.profiles = controller.repository.readProfiles();
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Connection changed or was removed'),
      findsOneWidget,
    );
    expect(enable, findsNothing);
    expect(
      find.byKey(const Key('periodic-check-latest-outcome')),
      findsNothing,
    );
    oldEnable(true);
    await tester.pumpAndSettle();
    expect(scheduler.writes, isEmpty);
  });

  testWidgets('an obsolete status reply cannot refill the schedule page', (
    tester,
  ) async {
    final controller = await _controller();
    final late = Completer<BackgroundCheckStatus>();
    final scheduler = _Scheduler(const BackgroundCheckStatus())..pending = late;
    await tester.pumpWidget(_page(controller, scheduler));
    await tester.pumpAndSettle();
    expect(find.text('Checking status…'), findsOneWidget);

    await controller.repository.update(
      _selected,
      const ApiCredentials(
        tokenId: 'reader@pve!replacement',
        secret: 'fixture',
      ),
    );
    controller.profiles = controller.repository.readProfiles();
    controller.notifyListeners();
    late.complete(
      const BackgroundCheckStatus(policy: BackgroundCheckPolicy(enabled: true)),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Connection changed or was removed'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('periodic-incident-checks')), findsNothing);
    expect(scheduler.reads, [_selected.id]);
    expect(scheduler.writes, isEmpty);
  });
}
