import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/alert_rules.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/incident_node_timeline.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/incident_center_tab.dart';
import 'package:virthelm/ui/theme.dart';

const _profile = ConnectionProfile(
  id: 'fixture',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid:8006',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!audit',
  secret: 'synthetic',
);
final _at = DateTime.utc(2026, 12, 19, 10);

ForegroundThresholdAlertRule _cpuRule(String node, {int consecutive = 1}) =>
    ForegroundThresholdAlertRule(
      id: 'test-rule',
      metric: ForegroundThresholdMetric.nodeCpu,
      node: node,
      displayName: 'High node CPU',
      thresholdPercent: 85,
      severity: ForegroundAlertSeverity.warning,
      consecutiveSamples: consecutive,
    );

RecentServerTask _worker(
  String pid,
  String operation,
  int start,
  int end, {
  String node = 'pve-a',
  String exit = 'OK',
}) {
  final startedAt = _at.add(Duration(minutes: start));
  final startHex = (startedAt.millisecondsSinceEpoch ~/ 1000).toRadixString(16);
  return RecentServerTask(
    upid:
        'UPID:$node:$pid:00000002:$startHex:$operation:100:private@pve!audit:',
    node: node,
    operation: operation,
    actor: 'private@pve!audit',
    status: 'stopped',
    exitStatus: exit,
    startedAt: startedAt,
    endedAt: _at.add(Duration(minutes: end)),
  );
}

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

final class _Gateway implements PveGateway, BackupScheduleGateway {
  final calls = <String>[];
  var now = _at;
  var nodeStatus = 'unknown';
  var ambiguousRoster = false;
  ReadCollection<RecentServerTask> history = ReadCollection(
    values: [
      _worker('00000001', 'vzdump', -16, -15),
      _worker('00000002', 'hamigrate', -2, 0),
      _worker('00000003', 'qmstop', -17, -16),
      _worker('00000004', 'qmstart', -2, -1, node: 'pve-b'),
      _worker('00000005', 'qmresize', -2, 1),
      _worker('0000000a', 'qmclone', -5, -4),
      _worker('0000000A', 'qmclone', -17, -16),
    ],
    omittedRecords: 1,
  );

  @override
  Future<String> version() async {
    calls.add('version');
    return '9.2.0';
  }

  @override
  Future<Inventory> inventory() async {
    calls.add('inventory');
    return Inventory.fromResources([
      {'type': 'node', 'node': 'pve-a', 'status': nodeStatus, 'cpu': .95},
      {'type': 'node', 'node': 'pve-b', 'status': 'online', 'cpu': .96},
      if (ambiguousRoster)
        {'type': 'node', 'node': 'PVE-A', 'status': 'online'},
    ], fetchedAt: now);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls.add('storage');
    return ReadCollection(values: const []);
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls.add('tasks');
    return history;
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected action ${invocation.memberName}');
}

Future<void> _withInbox(
  WidgetTester tester,
  _Gateway gateway,
  Future<void> Function(AppController, GlobalKey<NavigatorState>) exercise, {
  bool setupCpuRule = false,
  int consecutive = 1,
}) async {
  tester.view.physicalSize = const Size(320, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(_profile, _credentials);
  if (setupCpuRule) {
    await repo.saveThresholdAlertRule(
      _profile.id,
      _cpuRule('pve-a', consecutive: consecutive),
    );
  }
  final controller = AppController(
    repository: repo,
    gatewayFactory: (_, _) => gateway,
    inventoryClock: () => gateway.now,
  );
  final navigator = GlobalKey<NavigatorState>();
  try {
    await controller.initialize();
    expect(controller.active?.id, _profile.id);
    expect(gateway.calls, contains('tasks'));
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: virthelmTheme(Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) =>
              Scaffold(body: IncidentCenterTab(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await exercise(controller, navigator);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  }
}

Future<void> _openTimeline(WidgetTester tester) async {
  final action = find.widgetWithText(TextButton, 'Review node timeline');
  await tester.scrollUntilVisible(
    action,
    220,
    maxScrolls: 30,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
  expect(find.text('Node incident timeline'), findsOneWidget);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'both interval edges are inclusive; future completions are withheld',
    () {
      final report = IncidentNodeTimeline.fromHistory(
        anchor: (
          node: 'pve-a',
          observedAt: _at,
          marker: NodeIncidentMarker.foregroundRuleTrigger,
        ),
        roster: const [Node(name: 'pve-a', status: 'online')],
        history: ReadCollection(
          values: [
            _worker('00000001', 'qmstop', -16, -15),
            _worker('00000002', 'qmstart', 15, 16),
            _worker('00000003', 'vzdump', 16, 16),
            _worker('00000004', 'qmresize', 12, 18),
          ],
        ),
        historyObservedAt: _at.add(const Duration(minutes: 17)),
      )!;
      expect(report.workers.map((worker) => worker.operationLabel), [
        'Force stop VM',
        'Start VM',
      ]);
      expect(report.withheldRows, 1);
    },
  );

  test(
    'ambiguous node identities and invalid marker times cannot form reports',
    () {
      IncidentNodeTimeline? read(DateTime marker, List<Node> roster) =>
          IncidentNodeTimeline.fromHistory(
            anchor: (
              node: 'pve-a',
              observedAt: marker,
              marker: NodeIncidentMarker.inventoryObservation,
            ),
            roster: roster,
            history: ReadCollection(values: const []),
            historyObservedAt: _at,
          );
      const node = Node(name: 'pve-a', status: 'unknown');
      expect(
        read(_at, [node, const Node(name: 'PVE-A ', status: 'online')]),
        isNull,
      );
      expect(read(_at.add(const Duration(seconds: 1)), [node]), isNull);
      expect(read(DateTime.utc(1970), [node]), isNull);
    },
  );

  test(
    'handoff separates all five worker outcomes and discloses read cutoff',
    () {
      final report = IncidentNodeTimeline.fromHistory(
        anchor: (
          node: 'pve-a',
          observedAt: _at,
          marker: NodeIncidentMarker.foregroundRuleTrigger,
        ),
        roster: const [Node(name: 'pve-a', status: 'online')],
        history: ReadCollection(
          values: [
            _worker('00000001', 'qmstart', -2, -1),
            _worker(
              '00000002',
              'privateoperation',
              -3,
              -2,
              exit: 'private error',
            ),
            _worker('00000003', 'qmclone', -4, -3, exit: 'unknown'),
            _worker('00000004', 'hamigrate', -5, -4),
            _worker('00000005', 'hamigrate', -6, -5, exit: 'ERROR'),
            _worker('00000006', 'qmresize', -2, 1),
          ],
          omittedRecords: 1,
        ),
        historyObservedAt: _at,
      )!;
      final text = report.handoffText;
      for (final phrase in [
        'Foreground node CPU rule triggered: 2026-12-19 10:00:00 UTC',
        'Requested window: 2026-12-19 09:45:00 UTC to 2026-12-19 10:15:00 UTC',
        'History read: 2026-12-19 10:00:00 UTC',
        'The requested window extends beyond the history read.',
        'OK: 1; non-OK: 1; unknown: 1.',
        'HA requests accepted: 1; unconfirmed: 1. Placement not verified.',
        'Coverage limits were reported.',
        'Same-node rows withheld across the loaded history: 1.',
        'Next check:',
      ]) {
        expect(text, contains(phrase));
      }
      for (final private in [
        'pve-a',
        'pve-b',
        'private',
        'UPID:',
        'qmstart',
        'hamigrate',
        'audit',
        'Fixture',
        '100:',
      ]) {
        expect(text, isNot(contains(private)));
      }
    },
  );

  test('empty complete bounded read is not evidence of no node activity', () {
    final report = IncidentNodeTimeline.fromHistory(
      anchor: (
        node: 'pve-a',
        observedAt: _at,
        marker: NodeIncidentMarker.inventoryObservation,
      ),
      roster: const [Node(name: 'pve-a', status: 'unknown')],
      history: ReadCollection(values: []),
      historyObservedAt: _at.add(const Duration(minutes: 16)),
    )!;
    final text = report.handoffText;
    expect(text, contains('Node state observed in inventory:'));
    expect(
      text,
      contains('No comparable completed intervals in the loaded window.'),
    );
    expect(text, contains('This bounded history does not show all activity.'));
    expect(text, isNot(contains('extends beyond')));
    expect(text, isNot(contains('Coverage limits were reported.')));
    expect(text.toLowerCase(), isNot(contains('no activity')));
  });

  testWidgets('copy uses only the exact preview, no reads or automatic copy', (
    tester,
  ) async {
    final writes = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        writes.add(call.arguments['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final gateway = _Gateway();
    await _withInbox(tester, gateway, (controller, _) async {
      gateway.calls.clear();
      await _openTimeline(tester);
      final toggle = find.byKey(const Key('incident-handoff-toggle'));
      await tester.scrollUntilVisible(toggle.hitTestable(), 180);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final text = tester
          .widget<Text>(find.byKey(const Key('incident-handoff-text')))
          .data!;
      expect(writes, isEmpty);
      final btn = find.byKey(const Key('incident-handoff-copy'));
      await tester.scrollUntilVisible(btn.hitTestable(), 260, maxScrolls: 40);
      final previous = tester.widget<FilledButton>(btn).onPressed!;
      await tester.tap(btn);
      await tester.pumpAndSettle();
      expect(writes, [text]);
      expect(find.text('Copied to clipboard.'), findsOneWidget);
      expect(gateway.calls, isEmpty);
      await controller.refreshManually();
      previous();
      await tester.pumpAndSettle();
      expect(find.text('Timeline expired'), findsOneWidget);
      expect(writes, [text]);
      expect(gateway.calls.where((c) => c == 'tasks'), hasLength(1));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'in-flight copy cannot reappear or be replayed after route cover',
    (tester) async {
      final completion = Completer<void>();
      var writes = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          writes++;
          await completion.future;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _withInbox(tester, _Gateway(), (_, nav) async {
        await _openTimeline(tester);
        final toggle = find.byKey(const Key('incident-handoff-toggle'));
        await tester.scrollUntilVisible(toggle.hitTestable(), 180);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        final btn = find.byKey(const Key('incident-handoff-copy'));
        await tester.scrollUntilVisible(btn.hitTestable(), 260, maxScrolls: 40);
        final stale = tester.widget<FilledButton>(btn).onPressed!;
        stale();
        stale();
        expect(writes, 1);
        nav.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Cover')),
          ),
        );
        stale(); // Even before rebuilding.
        nav.currentState!.pop();
        completion.complete();
        await tester.pumpAndSettle();
        expect(find.text('Timeline expired'), findsOneWidget);
        expect(find.text('Copied to clipboard.'), findsNothing);
        stale();
        expect(writes, 1);
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets(
    'a closed preview loses copy authority; platform errors stay private',
    (tester) async {
      var writes = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          writes++;
          throw PlatformException(
            code: 'denied',
            message: 'sensitive platform state',
          );
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final gateway = _Gateway();
      await _withInbox(tester, gateway, (_, _) async {
        gateway.calls.clear();
        await _openTimeline(tester);
        final toggle = find.byKey(const Key('incident-handoff-toggle'));
        final btn = find.byKey(const Key('incident-handoff-copy'));
        await tester.scrollUntilVisible(toggle.hitTestable(), 180);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        final stale = tester.widget<FilledButton>(btn).onPressed!;
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        stale();
        expect(writes, 0);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        stale();
        expect(writes, 0);
        await tester.scrollUntilVisible(btn.hitTestable(), 260, maxScrolls: 40);
        await tester.tap(btn);
        await tester.pumpAndSettle();
        expect(writes, 1);
        expect(find.text('Clipboard copy failed.'), findsOneWidget);
        expect(find.textContaining('sensitive platform state'), findsNothing);
        expect(gateway.calls, isEmpty);
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets(
    'node timeline displays only bounded corroborated worker evidence',
    (tester) async {
      final gateway = _Gateway();
      await _withInbox(tester, gateway, (controller, navigator) async {
        gateway.calls.clear();
        await _openTimeline(tester);
        expect(find.textContaining('2026-12-19 10:00:00 UTC'), findsWidgets);
        final backup = find.text('Backup guest');
        await tester.scrollUntilVisible(backup, 170);
        expect(backup, findsOneWidget);
        expect(
          find.text('Reported end: 2026-12-19 09:45:00 UTC'),
          findsOneWidget,
        );
        final ha = find.text('HA migration request');
        await tester.scrollUntilVisible(ha, 170);
        expect(ha, findsOneWidget);
        expect(find.textContaining('placement not verified'), findsOneWidget);
        expect(find.text('Force stop VM'), findsNothing);
        expect(find.text('Start VM'), findsNothing);
        expect(find.text('qmresize'), findsNothing);
        expect(find.text('qmclone'), findsNothing);
        expect(find.textContaining('private@pve'), findsNothing);
        expect(gateway.calls, isEmpty);
      });
    },
  );

  testWidgets('covering an incident timeline permanently retires it', (
    tester,
  ) async {
    var writes = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') writes++;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final gateway = _Gateway();
    await _withInbox(tester, gateway, (_, navigator) async {
      await _openTimeline(tester);
      final toggle = find.byKey(const Key('incident-handoff-toggle'));
      await tester.scrollUntilVisible(toggle.hitTestable(), 180);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final stale = tester
          .widget<FilledButton>(find.byKey(const Key('incident-handoff-copy')))
          .onPressed!;
      navigator.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Cover'))),
      );
      stale(); // A covered route cannot write, even before the next frame.
      navigator.currentState!.pop();
      stale();
      await tester.pumpAndSettle();
      stale();
      expect(writes, 0);
      expect(find.text('Timeline expired'), findsOneWidget);
      expect(find.textContaining('2026-12-19 10:00:00 UTC'), findsNothing);
    });
  });

  testWidgets(
    'refresh retires the old review and preserves the original CPU rule marker',
    (tester) async {
      final gateway = _Gateway()..nodeStatus = 'online';
      await _withInbox(tester, gateway, (controller, _) async {
        await _openTimeline(tester);
        gateway.now = _at.add(const Duration(minutes: 1));
        await controller.refreshManually();
        await tester.pumpAndSettle();
        expect(find.text('Timeline expired'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        gateway.calls.clear();
        await _openTimeline(tester);
        expect(
          find.text('Foreground node CPU rule originally triggered'),
          findsOneWidget,
        );
        expect(find.text('2026-12-19 10:00:00 UTC'), findsOneWidget);
        expect(
          find.text('History read: 2026-12-19 10:01:00 UTC'),
          findsOneWidget,
        );
        expect(gateway.calls, isEmpty);
      }, setupCpuRule: true);
    },
  );

  testWidgets(
    'retargeting an active rule cannot turn its old timestamp into a new node marker',
    (tester) async {
      final gateway = _Gateway()..nodeStatus = 'online';
      await _withInbox(tester, gateway, (controller, _) async {
        await _openTimeline(tester);
        expect(find.text('2026-12-19 10:00:00 UTC'), findsOneWidget);
        await controller.saveThresholdAlertRule(
          _cpuRule('pve-b'),
          expectedProfileId: _profile.id,
        );
        await tester.pumpAndSettle();
        expect(find.text('Timeline expired'), findsOneWidget);
        await tester.pageBack();
        gateway.now = _at.add(const Duration(minutes: 1));
        await controller.refreshManually();
        await tester.pumpAndSettle();
        final moved = controller.currentIncidentTriage.single;
        expect(moved.incident.node, 'pve-b');
        expect(moved.incident.observedAt, _at);
        expect(controller.incidentNodeTimelineScope(moved), isNull);
        expect(find.text('Review node timeline'), findsNothing);

        await controller.saveThresholdAlertRule(
          _cpuRule('pve-a'),
          expectedProfileId: _profile.id,
        );
        gateway.now = _at.add(const Duration(minutes: 2));
        await controller.refreshManually();
        await tester.pumpAndSettle();
        expect(
          controller.incidentNodeTimelineScope(
            controller.currentIncidentTriage.single,
          ),
          isNull,
        );
      }, setupCpuRule: true);
    },
  );

  testWidgets(
    'mixed pending samples from an edited rule cannot corroborate a timeline trigger',
    (tester) async {
      final gateway = _Gateway()..nodeStatus = 'online';
      await _withInbox(
        tester,
        gateway,
        (controller, _) async {
          expect(controller.currentIncidentTriage, isEmpty);
          await controller.saveThresholdAlertRule(
            _cpuRule('pve-b', consecutive: 2),
            expectedProfileId: _profile.id,
          );
          gateway.now = _at.add(const Duration(minutes: 1));
          await controller.refreshManually();
          await tester.pumpAndSettle();
          final moved = controller.currentIncidentTriage.single;
          expect(moved.incident.node, 'pve-b');
          expect(controller.incidentNodeTimelineScope(moved), isNull);
        },
        setupCpuRule: true,
        consecutive: 2,
      );
    },
  );

  testWidgets(
    'a later clean inventory cannot validate an ambiguous original trigger',
    (tester) async {
      final gateway = _Gateway()
        ..nodeStatus = 'online'
        ..ambiguousRoster = true;
      await _withInbox(tester, gateway, (controller, _) async {
        final original = controller.currentIncidentTriage.single;
        expect(original.incident.observedAt, _at);
        expect(controller.incidentNodeTimelineScope(original), isNull);
        gateway.ambiguousRoster = false;
        gateway.now = _at.add(const Duration(minutes: 1));
        await controller.refreshManually();
        await tester.pumpAndSettle();
        final retained = controller.currentIncidentTriage.single;
        expect(retained.incident.observedAt, _at);
        expect(controller.incidentNodeTimelineScope(retained), isNull);
      }, setupCpuRule: true);
    },
  );

  testWidgets(
    'ambiguous roster samples cannot corroborate later confirmation',
    (tester) async {
      final gateway = _Gateway()
        ..nodeStatus = 'online'
        ..ambiguousRoster = true;
      await _withInbox(
        tester,
        gateway,
        (controller, _) async {
          expect(controller.currentIncidentTriage, isEmpty);
          gateway.ambiguousRoster = false;
          gateway.now = _at.add(const Duration(minutes: 1));
          await controller.refreshManually();
          await tester.pumpAndSettle();
          final retained = controller.currentIncidentTriage.single;
          expect(retained.incident.observedAt, gateway.now);
          expect(controller.incidentNodeTimelineScope(retained), isNull);
        },
        setupCpuRule: true,
        consecutive: 2,
      );
    },
  );
}
