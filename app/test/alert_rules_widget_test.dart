import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/alert_rules.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/alert_rules_page.dart';

class _MemoryVault implements CredentialVault {
  final Map<String, ApiCredentials> values = {};

  @override
  Future<void> remove(String id) async {
    values.remove(id);
  }

  @override
  Future<ApiCredentials?> retrieve(String id) async => values[id];

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    values[id] = credentials;
  }
}

Future<(AppController, ConnectionProfile, ProfileRepository)>
_ruleFixture() async {
  SharedPreferences.setMockInitialValues({});
  final repository = ProfileRepository(
    await SharedPreferences.getInstance(),
    _MemoryVault(),
  );
  const profile = ConnectionProfile(
    id: 'lab',
    name: 'Lab',
    endpoint: 'https://example.invalid',
  );
  await repository.save(
    profile,
    const ApiCredentials(tokenId: 'user@pve!test', secret: 'fixture'),
  );
  final controller = AppController(repository: repository)
    ..active = profile
    ..inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'online', 'cpu': 0.91},
    ]);
  addTearDown(controller.dispose);
  return (controller, profile, repository);
}

Widget _rulesApp(
  AppController controller,
  ConnectionProfile profile, {
  double scale = 1,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: ForegroundThresholdAlertRulesPage(
    controller: controller,
    profileId: profile.id,
    generation: controller.connectionGeneration,
  ),
);

void main() {
  testWidgets('editing an unseen saved target preserves exact trigger values', (
    tester,
  ) async {
    final (controller, profile, repository) = await _ruleFixture();
    final original = ForegroundThresholdAlertRule.create(
      metric: ForegroundThresholdMetric.nodeCpu,
      node: 'pve-old',
      displayName: 'Saved node',
      thresholdPercent: 7,
      severity: ForegroundAlertSeverity.warning,
      consecutiveSamples: 3,
      hysteresisPercent: 2,
      minimumDurationSeconds: 310,
    );
    await controller.saveThresholdAlertRule(
      original,
      expectedProfileId: profile.id,
    );
    controller.inventory = null;
    await tester.pumpWidget(_rulesApp(controller, profile));
    await tester.tap(find.text('Saved node'));
    await tester.pumpAndSettle();
    expect(find.text('Edit alert rule'), findsOneWidget);
    expect(find.textContaining('(saved target)'), findsOneWidget);
    final duration = find.byKey(const Key('threshold-rule-minimum-duration'));
    await tester.scrollUntilVisible(duration, 130);
    expect(find.text('5 minutes 10 seconds'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm-threshold-rule')));
    await tester.pumpAndSettle();
    final saved = repository.readThresholdAlertRules(profile.id).single;
    expect(saved.toJson(), original.toJson());
  });

  testWidgets('rule editor keeps save in view at 320dp and 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (controller, profile, _) = await _ruleFixture();
    await tester.pumpWidget(_rulesApp(controller, profile, scale: 2));
    await tester.tap(find.byKey(const Key('add-threshold-rule')));
    await tester.pumpAndSettle();
    final confirm = find.byKey(const Key('confirm-threshold-rule'));
    final position = tester.getBottomLeft(confirm);
    final explanation = find.byKey(const Key('threshold-clear-explanation'));
    await tester.scrollUntilVisible(explanation, 180);
    expect(find.textContaining('Resolves below 80%.'), findsOneWidget);
    expect(tester.getBottomLeft(confirm), position);
    expect(confirm.hitTestable(), findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(controller.thresholdAlertRules.single.thresholdPercent, 80);
    expect(controller.incidents, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('connection change redacts editor and open target picker', (
    tester,
  ) async {
    final (controller, profile, repository) = await _ruleFixture();
    await tester.pumpWidget(_rulesApp(controller, profile));
    await tester.tap(find.byKey(const Key('add-threshold-rule')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('threshold-rule-target')));
    await tester.pumpAndSettle();
    final picker = find.byKey(const Key('threshold-rule-target-search'));
    expect(picker, findsOneWidget);
    controller.active = const ConnectionProfile(
      id: 'other',
      name: 'Other connection',
      endpoint: 'https://example.invalid',
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(
      find.text('Connection changed. Close this target picker.'),
      findsOneWidget,
    );
    expect(picker, findsNothing);
    expect(find.textContaining('Node pve1'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Rule editor unavailable'), findsOneWidget);
    expect(find.byKey(const Key('confirm-threshold-rule')), findsNothing);
    expect(repository.readThresholdAlertRules(profile.id), isEmpty);
  });

  testWidgets('operator can add a foreground threshold rule', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repository = ProfileRepository(prefs, _MemoryVault());
    const profile = ConnectionProfile(
      id: 'lab',
      name: 'Lab',
      endpoint: 'https://pve.local:8006',
    );
    await repository.save(
      profile,
      const ApiCredentials(tokenId: 'user@pve!mobile', secret: 'secret'),
    );
    final controller = AppController(repository: repository);
    addTearDown(controller.dispose);
    controller.active = profile;
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'online', 'cpu': 0.91},
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: ForegroundThresholdAlertRulesPage(
          controller: controller,
          profileId: profile.id,
          generation: controller.connectionGeneration,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('add-threshold-rule')));
    await tester.pumpAndSettle();
    expect(find.text('New alert rule'), findsOneWidget);
    expect(
      find.byKey(const Key('threshold-rule-consecutive-samples')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('threshold-rule-minimum-duration')),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('threshold-rule-hysteresis-slider')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.byKey(const Key('threshold-rule-hysteresis-slider')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('confirm-threshold-rule')));
    await tester.pumpAndSettle();

    expect(controller.thresholdAlertRules, hasLength(1));
    expect(
      controller.incidents,
      isEmpty,
      reason: 'Saving rule configuration must not count as a live sample.',
    );
    expect(find.textContaining('80%'), findsOneWidget);
  });

  testWidgets('operator can edit a rule through searchable grouped targets', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repository = ProfileRepository(prefs, _MemoryVault());
    const profile = ConnectionProfile(
      id: 'lab',
      name: 'Lab',
      endpoint: 'https://pve.local:8006',
    );
    await repository.save(
      profile,
      const ApiCredentials(tokenId: 'user@pve!mobile', secret: 'secret'),
    );
    final controller = AppController(repository: repository);
    addTearDown(controller.dispose);
    controller.active = profile;
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'online', 'cpu': 0.91},
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: ForegroundThresholdAlertRulesPage(
          controller: controller,
          profileId: profile.id,
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('add-threshold-rule')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-threshold-rule')));
    await tester.pumpAndSettle();
    expect(controller.thresholdAlertRules, hasLength(1));

    await tester.tap(find.text('pve1'));
    await tester.pumpAndSettle();
    expect(find.text('Edit alert rule'), findsOneWidget);

    await tester.tap(find.byKey(const Key('threshold-rule-target')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('threshold-rule-target-search')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('threshold-rule-target-search')),
      'pve1',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('threshold-target-node:pve1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('threshold-rule-minimum-duration')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 minutes').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Critical'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Critical'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-threshold-rule')));
    await tester.pumpAndSettle();

    expect(controller.thresholdAlertRules, hasLength(1));
    expect(
      controller.thresholdAlertRules.single.severity,
      ForegroundAlertSeverity.critical,
    );
    expect(controller.thresholdAlertRules.single.minimumDurationSeconds, 300);
    expect(find.textContaining('critical'), findsOneWidget);
    expect(find.textContaining('5 min'), findsOneWidget);
  });
}
