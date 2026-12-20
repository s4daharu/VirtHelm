import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/task_details_page.dart';

const _profile = ConnectionProfile(
  id: 'fixture',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid:8006',
);
const _replacementProfile = ConnectionProfile(
  id: 'fixture2',
  name: 'Replacement',
  endpoint: 'https://replacement.invalid:8006',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!audit',
  secret: 'synthetic',
);
final _now = DateTime.utc(2026, 12, 17, 10);

RecentServerTask _worker(
  String pid,
  String operation,
  int start,
  int end, {
  String? exit = 'OK',
  String status = 'stopped',
}) {
  final startedAt = _now.add(Duration(minutes: start));
  final hex = (startedAt.millisecondsSinceEpoch ~/ 1000).toRadixString(16);
  return RecentServerTask(
    upid: 'UPID:pve-a:$pid:00000002:$hex:$operation:101:private@pve!secret:',
    node: 'pve-a',
    operation: operation,
    actor: 'private@pve!secret',
    status: status,
    exitStatus: exit,
    startedAt: startedAt,
    endedAt: _now.add(Duration(minutes: end)),
  );
}

final _anchor = _worker('00000001', 'vzdump', -9, -7);
final _peer = _worker('00000003', 'hamigrate', -8, -6);
final _unusable = _worker('00000004', 'qmstart', -8, -7, status: 'running');

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

// Matches the app's existing task-window capability. Any accidental schedule
// request falls through to the unexpected-action trap below.
final class _Gateway implements PveGateway, BackupScheduleGateway {
  final calls = <String>[];
  DateTime now = _now;
  bool duplicateNode = false;
  bool caseAliasNode = false;
  ReadCollection<RecentServerTask> history = ReadCollection(
    values: [_anchor, _peer, _unusable],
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
      {'type': 'node', 'node': 'pve-a', 'status': 'online'},
      if (duplicateNode) {'type': 'node', 'node': 'pve-a ', 'status': 'online'},
      if (caseAliasNode) {'type': 'node', 'node': 'PVE-A', 'status': 'online'},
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
  Future<ServerTaskStatus> taskStatus(TrackedTask task) async {
    expect((task.node, task.upid), ('pve-a', _anchor.upid));
    calls.add('task status');
    return const ServerTaskStatus(status: 'stopped', exitStatus: 'OK');
  }

  @override
  Future<TaskLogResult> taskLog(
    String node,
    String upid, {
    int start = 0,
    bool retryRead = true,
    int limit = 100,
  }) async {
    expect((node, upid), ('pve-a', _anchor.upid));
    calls.add('task log');
    return const TaskLogResult(entries: [], malformedRecords: 0);
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected action ${invocation.memberName}');
}

Future<void> _withDetails(
  WidgetTester tester,
  _Gateway gateway,
  Future<void> Function(AppController controller) exercise, {
  GlobalKey<NavigatorState>? navigator,
  double textScale = 1,
}) async {
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(_replacementProfile, _credentials);
  await repo.save(_profile, _credentials);
  final controller = AppController(
    repository: repo,
    gatewayFactory: (_, _) => gateway,
    inventoryClock: () => gateway.now,
  );
  try {
    await controller.initialize();
    expect(controller.active?.id, _profile.id);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: TaskDetailsPage(
          controller: controller,
          entrySession: controller.taskInspectionSession!,
          node: 'pve-a',
          upid: _anchor.upid,
          title: 'Backup task',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(gateway.calls.where((entry) => entry.startsWith('task ')), [
      'task status',
      'task log',
    ]);
    final audit = find.byKey(const Key('task-audit-evidence'));
    await tester.scrollUntilVisible(
      audit.hitTestable(),
      120,
      scrollable: find.descendant(
        of: find.byKey(const Key('task-detail-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(audit.hitTestable());
    await tester.pumpAndSettle();
    await exercise(controller);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  }
}

final _entry = find.byKey(const Key('open-task-worker-overlap'));

Future<void> _openCompare(WidgetTester tester) async {
  expect(_entry, findsOneWidget);
  await tester.ensureVisible(_entry);
  await tester.pumpAndSettle();
  await tester.tap(_entry.hitTestable());
  await tester.pumpAndSettle();
  expect(find.text('Same-node worker overlap'), findsOneWidget);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('compare same-operation recorded durations without more reads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previous = _worker('00000005', 'vzdump', -20, -16);
    final sameSecond = _worker('00000006', 'vzdump', -14, -14);
    final gateway = _Gateway()
      ..history = ReadCollection(
        values: [_anchor, _peer, previous, sameSecond],
        permissionDeniedNodes: 1,
      );
    await _withDetails(tester, gateway, (_) async {
      gateway.calls.clear();
      await _openCompare(tester);
      Future<void> tapText(String label) async {
        final target = find.text(label);
        if (target.evaluate().isEmpty) {
          await tester.scrollUntilVisible(target.hitTestable(), 120);
        } else {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
        }
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await tapText('Compare reported durations');
      expect(find.textContaining('09:44:00 UTC'), findsOneWidget);
      await tapText('Ended 2026-12-17 09:44:00 UTC');
      expect(find.text('Selected worker: 120 seconds'), findsOneWidget);
      expect(find.text('Comparison worker: 240 seconds'), findsOneWidget);
      expect(
        find.text('Difference (selected minus comparison): −120 seconds'),
        findsOneWidget,
      );
      await tapText('Ended 2026-12-17 09:46:00 UTC');
      expect(find.text('Comparison worker: 0 seconds'), findsOneWidget);
      expect(
        find.text('Difference (selected minus comparison): +120 seconds'),
        findsOneWidget,
      );
      expect(find.textContaining('private@pve'), findsNothing);
      expect(gateway.calls, isEmpty);
      expect(tester.takeException(), isNull);
    }, textScale: 2);
  });

  testWidgets(
    'duration callbacks and chosen evidence retire after a same-frame route cover',
    (tester) async {
      final gateway = _Gateway()
        ..history = ReadCollection(
          values: [_anchor, _worker('00000007', 'vzdump', -20, -16)],
        );
      final nav = GlobalKey<NavigatorState>();
      await _withDetails(tester, gateway, (_) async {
        gateway.calls.clear();
        await _openCompare(tester);
        final toggle = find.text('Compare reported durations');
        await tester.scrollUntilVisible(toggle.hitTestable(), 120);
        await tester.tap(toggle.hitTestable());
        await tester.pumpAndSettle();
        final choose = find.byKey(const ValueKey('task-duration-peer-0'));
        final activate = tester.widget<TextButton>(choose).onPressed!;
        await tester.ensureVisible(choose);
        await tester.tap(choose.hitTestable());
        await tester.pumpAndSettle();
        expect(find.text('Comparison worker: 240 seconds'), findsOneWidget);
        nav.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => const SizedBox()),
        );
        nav.currentState!.pop();
        activate();
        await tester.pumpAndSettle();
        expect(find.text('Worker comparison expired.'), findsOneWidget);
        expect(find.text('Comparison worker: 240 seconds'), findsNothing);
        expect(gateway.calls, isEmpty);
      }, navigator: nav);
    },
  );

  testWidgets(
    'case alias in observed inventory withholds durations, not the existing overlap',
    (tester) async {
      final gateway = _Gateway()
        ..caseAliasNode = true
        ..history = ReadCollection(
          values: [_anchor, _worker('00000007', 'vzdump', -20, -16), _peer],
        );
      await _withDetails(tester, gateway, (_) async {
        await _openCompare(tester);
        expect(find.text('Compare reported durations'), findsNothing);
        expect(
          find.textContaining('comparable rows overlapped.'),
          findsOneWidget,
        );
      });
    },
  );

  testWidgets(
    'an omitted task row withholds duration choices but leaves overlap available',
    (tester) async {
      final gateway = _Gateway()
        ..history = ReadCollection(
          values: [_anchor, _worker('00000007', 'vzdump', -20, -16), _peer],
          omittedRecords: 1,
        );
      await _withDetails(tester, gateway, (_) async {
        await _openCompare(tester);
        expect(find.text('Compare reported durations'), findsNothing);
        expect(find.text('Recent task history is partial.'), findsOneWidget);
        expect(
          find.textContaining('comparable rows overlapped.'),
          findsOneWidget,
        );
      });
    },
  );

  testWidgets('Task evidence compares bounded worker times without requests', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = _Gateway();
    final navigator = GlobalKey<NavigatorState>();
    await _withDetails(
      tester,
      gateway,
      (_) async {
        gateway.calls.clear();
        await _openCompare(tester);
        expect(find.text('Recent task history is partial.'), findsOneWidget);
        expect(find.textContaining('2026-12-17 09:51:00 UTC'), findsOneWidget);
        expect(
          find.textContaining('1 row could not be compared'),
          findsOneWidget,
        );
        final migrated = find.text('HA migration request');
        await tester.scrollUntilVisible(migrated, 160);
        expect(migrated, findsOneWidget);
        expect(
          find.text('Request accepted; placement not verified'),
          findsOneWidget,
        );
        expect(find.textContaining('private@pve'), findsNothing);
        expect(gateway.calls, isEmpty);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.text('Task details'), findsOneWidget);
        expect(gateway.calls, isEmpty);
        expect(tester.takeException(), isNull);
      },
      navigator: navigator,
      textScale: 2,
    );
  });

  testWidgets('no comparable time evidence and disjoint times stay distinct', (
    tester,
  ) async {
    final gateway = _Gateway()
      ..history = ReadCollection(values: [_anchor, _unusable]);
    final navigator = GlobalKey<NavigatorState>();
    await _withDetails(tester, gateway, (controller) async {
      await _openCompare(tester);
      expect(find.text('No comparable worker intervals.'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      gateway.history = ReadCollection(
        values: [_anchor, _worker('00000003', 'qmstart', -5, -2)],
      );
      await controller.refresh();
      await tester.pumpAndSettle();
      await _openCompare(tester);
      expect(
        find.text('No overlap among the comparable rows.'),
        findsOneWidget,
      );
    }, navigator: navigator);
  });

  testWidgets('synchronous stale action cannot open a replacement window', (
    tester,
  ) async {
    final gateway = _Gateway();
    await _withDetails(tester, gateway, (controller) async {
      final open = tester.widget<OutlinedButton>(_entry).onPressed!;
      await controller
          .refresh(); // Same profile, same exact UPID, new observation.
      gateway.calls.clear();
      open(); // No rendered frame has replaced the callback.
      await tester.pumpAndSettle();
      expect(find.text('Same-node worker overlap'), findsNothing);
      expect(gateway.calls, isEmpty);
    });
  });

  for (final invalidate in [
    'expiry',
    'inventory',
    'profile',
    'foreground',
    'cover',
  ]) {
    testWidgets('an open comparison retires after $invalidate', (tester) async {
      final gateway = _Gateway();
      final navigator = GlobalKey<NavigatorState>();
      await _withDetails(tester, gateway, (controller) async {
        await _openCompare(tester);
        gateway.calls.clear();
        switch (invalidate) {
          case 'expiry':
            // Do not advance the fake wall clock, only the route's elapsed lifetime.
            await tester.pump(const Duration(minutes: 2, seconds: 1));
          case 'inventory':
            await controller.refresh();
          case 'profile':
            await controller.activate(_replacementProfile);
          case 'foreground':
            controller.setForeground(false);
          case 'cover':
            navigator.currentState!.push<void>(
              MaterialPageRoute<void>(builder: (_) => const SizedBox()),
            );
            navigator.currentState!.pop();
        }
        await tester.pumpAndSettle();
        expect(find.text('Worker comparison expired.'), findsOneWidget);
        expect(find.textContaining('2026-12-17 09:51:00 UTC'), findsNothing);
        expect(
          gateway.calls.where((entry) => entry.startsWith('task ')),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      }, navigator: navigator);
    });
  }

  testWidgets('an ambiguous visible node cannot open worker comparison', (
    tester,
  ) async {
    final gateway = _Gateway()..duplicateNode = true;
    await _withDetails(tester, gateway, (_) async {
      expect(_entry, findsNothing);
    });
  });
}
