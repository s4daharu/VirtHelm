import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/backup_schedule.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/backup_schedules_page.dart';

const _profile = ConnectionProfile(
  id: 'fixture',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid:8006',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!audit',
  secret: 'synthetic',
);
final _now = DateTime.utc(2026, 12, 17, 10);
final _upid =
    'UPID:pve-a:00000001:00000002:'
    '${(_now.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch ~/ 1000).toRadixString(16)}'
    ':vzdump:101:fixture@pve!private:';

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
  Future<ReadCollection<RecentServerTask>> Function()? readTasks;
  Completer<void>? tasksStarted;
  Completer<ServerTaskStatus>? pendingStatus;
  Completer<TaskLogResult>? pendingLog;
  DateTime now = _now;
  bool exactNodeOnline = true;
  final extraNodes = <Map<String, Object?>>[];
  ReadCollection<RecentServerTask> get report => ReadCollection(
    values: [
      RecentServerTask(
        upid: _upid,
        node: 'pve-a',
        operation: 'vzdump',
        resourceId: '101',
        status: 'stopped',
        exitStatus: 'ERROR: hidden failure diagnostic',
        startedAt: _now.subtract(const Duration(minutes: 10)),
        endedAt: _now.subtract(const Duration(minutes: 9)),
      ),
    ],
    permissionDeniedNodes: 1,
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
      {
        'type': 'node',
        'node': 'pve-a',
        'status': exactNodeOnline ? 'online' : 'offline',
      },
      ...extraNodes,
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
    if (tasksStarted case final gate? when !gate.isCompleted) gate.complete();
    final read = readTasks;
    return read == null ? report : read();
  }

  @override
  Future<BackupScheduleInventory> backupSchedules() async {
    calls.add('schedules');
    return BackupScheduleInventory.fromRows(const [], fetchedAt: now);
  }

  @override
  Future<ServerTaskStatus> taskStatus(TrackedTask task) async {
    expect(task.upid, _upid);
    expect(task.node, 'pve-a');
    calls.add('task status');
    if (pendingStatus case final pending?) return pending.future;
    return const ServerTaskStatus(status: 'stopped', exitStatus: 'ERROR');
  }

  @override
  Future<TaskLogResult> taskLog(
    String node,
    String upid, {
    int start = 0,
    int limit = 100,
  }) async {
    expect((node, upid), ('pve-a', _upid));
    calls.add('task log');
    if (pendingLog case final pending?) return pending.future;
    return const TaskLogResult(entries: [], malformedRecords: 0);
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected action ${invocation.memberName}');
}

Future<AppController> _open(_Gateway gateway, {bool autoDispose = true}) async {
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(_profile, _credentials);
  final current = AppController(
    repository: repo,
    gatewayFactory: (_, _) => gateway,
    inventoryClock: () => gateway.now,
  );
  if (autoDispose) addTearDown(current.dispose);
  await current.initialize();
  return current;
}

// Deliberately use the wire parser, including its tolerant legacy display
// rules: evidence must be narrower than generic history and follow-up.
RecentServerTask _investigationRow([
  Map<String, Object?> overrides = const {},
]) => RecentServerTask.fromApi({
  'upid': _upid,
  'node': 'pve-a',
  'type': 'vzdump',
  'id': '101',
  'user': 'fixture@pve',
  'tokenid': 'private',
  'status': 'stopped',
  'exitstatus': 'ERROR: private synthetic diagnostic',
  'starttime': _now.millisecondsSinceEpoch ~/ 1000 - 600,
  'endtime': _now.millisecondsSinceEpoch ~/ 1000 - 540,
  ...overrides,
}, node: 'pve-a');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'investigation admits only the selected worker; the two dated reads remain separate',
    () async {
      final gateway = _Gateway();
      gateway.extraNodes.add({
        'type': 'node',
        'node': 'pve-b',
        'status': 'online',
      });
      final row = _investigationRow();
      gateway.readTasks = () async {
        gateway.now = _now.add(const Duration(seconds: 3));
        return ReadCollection(values: [row], permissionDeniedNodes: 1);
      };
      final controller = await _open(gateway);
      gateway.calls.clear();
      final scope = controller.backupTaskFollowupScope(
        controller.backupScheduleSession!,
      )!;
      final worker = scope.report.groups.single.latestNonOk!;
      final other = controller.backupTaskFollowupScope(
        controller.backupScheduleSession!,
      )!;
      expect(controller.beginBackupInvestigation(other, worker), isNull);
      final review = controller.beginBackupInvestigation(scope, worker)!;
      final evidence = review.current!;
      expect(review.isCurrentFor(scope, worker), isTrue);
      expect(review.isCurrentFor(other, worker), isFalse);
      expect(
        review.isCurrentFor(scope, other.report.groups.single.latestNonOk!),
        isFalse,
      );
      expect(review.stage, BackupInvestigationStage.workerSelected);
      expect(evidence.inventoryObservedAt, _now);
      expect(evidence.historyObservedAt, _now.add(const Duration(seconds: 3)));
      expect(evidence.workerStartedAt, row.startedAt);
      expect(evidence.workerEndedAt, row.endedAt);
      expect(evidence.deniedNodes, 1);
      expect(evidence.unavailableNodes, 0);
      expect(gateway.calls, isEmpty);
      review.retire();
      expect(review.stage, BackupInvestigationStage.retired);
      expect(review.isCurrentFor(scope, worker), isFalse);
      expect(review.current, isNull);
      expect(
        controller.currentBackupFollowupTask(scope, worker),
        worker.reference,
      );
    },
  );

  test(
    'investigation retires at refresh start and never rebinds to equal replacement data',
    () async {
      final gateway = _Gateway()
        ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
      final controller = await _open(gateway);
      final session = controller.backupScheduleSession!;
      final scope = controller.backupTaskFollowupScope(session)!;
      final worker = scope.report.groups.single.latestNonOk!;
      final review = controller.beginBackupInvestigation(scope, worker)!;
      final started = gateway.tasksStarted = Completer<void>();
      final delayed = Completer<ReadCollection<RecentServerTask>>();
      gateway.readTasks = () => delayed.future;
      final refresh = controller.refresh();
      await started.future;
      expect(review.current, isNull);
      delayed.complete(ReadCollection(values: [_investigationRow()]));
      await refresh;
      expect(review.current, isNull);
      expect(controller.beginBackupInvestigation(scope, worker), isNull);
    },
  );

  for (final failure in <(String, Map<String, Object?>)>[
    ('warning', {'exitstatus': 'WARNINGS: 1'}),
    ('warning with whitespace', {'exitstatus': 'WARNINGS : 3'}),
    (
      'log sentinel',
      {'exitstatus': 'unable to get last line from task log: fixture'},
    ),
    ('unexpected status', {'exitstatus': 'unexpected status'}),
    ('unconfirmed parsed exit', {'exitstatus': ' error '}),
    ('mismatched actor', {'user': 'another@pve'}),
    ('missing actor', {'user': null}),
    ('wrong ID wire type', {'id': 101.0}),
    ('invisible exit', {'exitstatus': 'unexpected\u200b status'}),
  ]) {
    test(
      'legacy result still visible, but investigation rejects ${failure.$1}',
      () async {
        final gateway = _Gateway()
          ..readTasks = () async =>
              ReadCollection(values: [_investigationRow(failure.$2)]);
        final controller = await _open(gateway);
        final scope = controller.backupTaskFollowupScope(
          controller.backupScheduleSession!,
        )!;
        final worker = scope.report.groups.single.latestNonOk!;
        expect(controller.currentBackupFollowupTask(scope, worker), isNotNull);
        expect(controller.beginBackupInvestigation(scope, worker), isNull);
      },
    );
  }

  for (final problem in [
    'process collision',
    'short process claim',
    'unobserved node',
    'impossible coverage',
    'omitted row',
    'malformed row',
    'roster alias',
    'wire roster ID',
  ]) {
    test('investigation withholds ambiguous observation: $problem', () async {
      final gateway = _Gateway();
      if (problem == 'impossible coverage') {
        gateway.extraNodes.add({
          'type': 'node',
          'node': 'pve-b',
          'status': 'online',
        });
      }
      if (problem == 'roster alias') {
        gateway.extraNodes.add({
          'type': 'node',
          'node': 'PVE-A',
          'status': 'online',
        });
      }
      if (problem == 'wire roster ID') {
        gateway.extraNodes.add({
          'type': 'node',
          'node': 'pve-b',
          'id': 'node/other',
          'status': 'online',
        });
      }
      gateway.readTasks = () async => ReadCollection(
        values: [
          _investigationRow(),
          if (problem == 'impossible coverage' || problem == 'unobserved node')
            _investigationRow({
              'upid': _upid
                  .replaceFirst('pve-a', 'pve-b')
                  .replaceFirst(':vzdump:', ':qmstart:'),
              'node': 'pve-b',
              'type': 'qmstart',
            }),
          if (problem == 'short process claim')
            _investigationRow({
              'upid': _upid
                  .replaceFirst('00000001', '1')
                  .replaceFirst(':vzdump:', ':qmstart:'),
              'type': 'qmstart',
            }),
          if (problem == 'process collision')
            _investigationRow({
              'upid': _upid
                  .replaceFirst('00000002', '000000002')
                  .replaceFirst(':vzdump:', ':qmstart:'),
              'type': 'qmstart',
            }),
        ],
        permissionDeniedNodes: problem == 'impossible coverage' ? 1 : 0,
        omittedRecords: problem == 'omitted row' ? 1 : 0,
        malformedRecords: problem == 'malformed row' ? 1 : 0,
      );
      final controller = await _open(gateway);
      final scope = controller.backupTaskFollowupScope(
        controller.backupScheduleSession!,
      )!;
      final worker = scope.report.groups.single.latestNonOk!;
      expect(controller.beginBackupInvestigation(scope, worker), isNull);
    });
  }
  test(
    'only an accepted current task observation can support the route and exact detail link',
    () async {
      final gateway = _Gateway();
      final controller = await _open(gateway);
      final schedules = controller.backupScheduleSession!;
      gateway.calls.clear();
      final scope = controller.backupTaskFollowupScope(schedules)!;
      expect(scope.report.permissionDeniedNodes, 1);
      expect(scope.report.omittedRecords, 1);
      final worker = scope.report.groups.single.latestNonOk!;
      expect(controller.isBackupTaskFollowupCurrent(scope), isTrue);
      expect(controller.currentBackupFollowupTask(scope, worker)?.upid, _upid);
      expect(gateway.calls, isEmpty);

      final tasksReady = gateway.tasksStarted = Completer<void>();
      final delayed = Completer<ReadCollection<RecentServerTask>>();
      gateway.readTasks = () => delayed.future;
      final refresh = controller.refresh();
      await tasksReady.future;
      expect(controller.backupTaskFollowupScope(schedules), isNull);
      expect(controller.isBackupTaskFollowupCurrent(scope), isFalse);
      expect(controller.currentBackupFollowupTask(scope, worker), isNull);
      delayed.complete(gateway.report);
      await refresh;
      final newScope = controller.backupTaskFollowupScope(schedules)!;
      expect(controller.isBackupTaskFollowupCurrent(newScope), isTrue);
      expect(controller.isBackupTaskFollowupCurrent(scope), isFalse);
      expect(controller.currentBackupFollowupTask(newScope, worker), isNull);
    },
  );

  test(
    'failed task refresh never reuses retained rows as a current observation',
    () async {
      final gateway = _Gateway();
      final controller = await _open(gateway);
      final schedules = controller.backupScheduleSession!;
      final first = controller.backupTaskFollowupScope(schedules)!;
      gateway.readTasks = () async => throw const PveFailure('unavailable');
      await controller.refresh();
      expect(
        controller.serverTasks,
        hasLength(1),
      ); // Generic history retains it.
      expect(controller.backupTaskFollowupScope(schedules), isNull);
      expect(controller.isBackupTaskFollowupCurrent(first), isFalse);
    },
  );

  test(
    'background task completion and a reversed clock cannot revive a review',
    () async {
      final gateway = _Gateway();
      final controller = await _open(gateway);
      final schedules = controller.backupScheduleSession!;
      final first = controller.backupTaskFollowupScope(schedules)!;
      gateway.now = _now.subtract(const Duration(seconds: 1));
      expect(controller.isBackupTaskFollowupCurrent(first), isFalse);
      gateway.now = _now;
      expect(controller.isBackupTaskFollowupCurrent(first), isFalse);
      expect(controller.backupTaskFollowupScope(schedules), isNull);

      final started = gateway.tasksStarted = Completer<void>();
      final delayed = Completer<ReadCollection<RecentServerTask>>();
      gateway.readTasks = () => delayed.future;
      final read = controller.refresh();
      await started.future;
      controller.setForeground(false);
      delayed.complete(gateway.report);
      await read;
      expect(controller.backupTaskFollowupScope(schedules), isNull);
      expect(controller.isBackupTaskFollowupCurrent(first), isFalse);
      expect(
        controller.currentBackupFollowupTask(
          first,
          first.report.groups.single.latestNonOk!,
        ),
        isNull,
      );
    },
  );

  test(
    'offline node details are withheld without hiding an observed worker result',
    () async {
      final gateway = _Gateway()..exactNodeOnline = false;
      final controller = await _open(gateway);
      final scope = controller.backupTaskFollowupScope(
        controller.backupScheduleSession!,
      )!;
      final worker = scope.report.groups.single.latestNonOk!;
      expect(controller.currentBackupFollowupTask(scope, worker), isNull);
    },
  );

  test(
    'an observed expiry permanently retires the window after clock correction',
    () async {
      final gateway = _Gateway();
      final controller = await _open(gateway);
      final schedules = controller.backupScheduleSession!;
      final first = controller.backupTaskFollowupScope(schedules)!;
      gateway.now = _now.add(const Duration(minutes: 2));
      expect(controller.isBackupTaskFollowupCurrent(first), isFalse);
      gateway.now = _now.add(const Duration(seconds: 30));
      expect(controller.isBackupTaskFollowupCurrent(first), isFalse);
      expect(controller.backupTaskFollowupScope(schedules), isNull);
    },
  );

  testWidgets('a superseded backup status cannot read or render its log', (
    tester,
  ) async {
    final gateway = _Gateway();
    final controller = await _open(gateway, autoDispose: false);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: BackupSchedulesPage(
            controller: controller,
            session: controller.backupScheduleSession!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-backup-task-followup')));
      await tester.pumpAndSettle();
      final status = gateway.pendingStatus = Completer<ServerTaskStatus>();
      final link = find.byKey(const ValueKey('backup-followup-open-0'));
      await tester.ensureVisible(link);
      gateway.calls.clear();
      await tester.tap(link);
      await tester.pump();
      expect(gateway.calls, ['task status']);
      await controller.refresh(); // New window; the fake returns the same UPID.
      status.complete(
        const ServerTaskStatus(
          status: 'stopped',
          exitStatus: 'LATE PRIVATE STATUS',
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.calls, isNot(contains('task log')));
      expect(find.text('Task details expired.'), findsOneWidget);
      expect(find.textContaining('LATE PRIVATE STATUS'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets(
    'task scan cannot mint a new window after inventory ages under frozen clock',
    (tester) async {
      final gateway = _Gateway();
      final controller = await _open(gateway, autoDispose: false);
      try {
        final schedules = controller.backupScheduleSession!;
        final current = controller.backupTaskFollowupScope(schedules)!;
        final tasksReady = gateway.tasksStarted = Completer<void>();
        final delayed = Completer<ReadCollection<RecentServerTask>>();
        gateway.calls.clear();
        gateway.readTasks = () => delayed.future;
        final pending = controller.refresh();
        await tasksReady.future;
        await tester.pump(const Duration(minutes: 2, seconds: 1));
        delayed.complete(gateway.report);
        await pending;
        expect(controller.isBackupTaskFollowupCurrent(current), isFalse);
        expect(controller.backupTaskFollowupScope(schedules), isNull);
        expect(controller.serverTasks, hasLength(1));
        expect(gateway.calls.where((entry) => entry == 'tasks'), hasLength(1));
      } finally {
        controller.dispose();
      }
    },
  );

  testWidgets('frozen wall clock cannot keep the linked task inspector alive', (
    tester,
  ) async {
    final gateway = _Gateway();
    final controller = await _open(gateway, autoDispose: false);
    try {
      final tasksReady = gateway.tasksStarted = Completer<void>();
      final delayed = Completer<ReadCollection<RecentServerTask>>();
      gateway.readTasks = () => delayed.future;
      final pending = controller.refresh();
      await tasksReady.future;
      await tester.pump(const Duration(minutes: 1));
      delayed.complete(gateway.report);
      await pending;

      await tester.pumpWidget(
        MaterialApp(
          home: BackupSchedulesPage(
            controller: controller,
            session: controller.backupScheduleSession!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-backup-task-followup')));
      await tester.pumpAndSettle();
      final log = gateway.pendingLog = Completer<TaskLogResult>();
      final link = find.byKey(const ValueKey('backup-followup-open-0'));
      await tester.ensureVisible(link);
      gateway.calls.clear();
      await tester.tap(link);
      await tester.pump();
      expect(gateway.calls, ['task status', 'task log']);

      // Platform elapsed time advances; the injected device wall time
      // remains fixed. No task refresh or foreground transition occurs.
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(find.text('Task details expired.'), findsOneWidget);
      log.complete(
        const TaskLogResult(
          entries: [TaskLogEntry(number: 1, text: 'LATE PRIVATE LOG')],
          malformedRecords: 0,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('LATE PRIVATE LOG'), findsNothing);
      expect(gateway.calls, ['task status', 'task log']);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets(
    'backup schedule entry loads no tasks until exact task details are tapped',
    (tester) async {
      final gateway = _Gateway();
      final controller = await _open(gateway, autoDispose: false);
      try {
        final schedules = controller.backupScheduleSession!;
        await tester.pumpWidget(
          MaterialApp(
            home: BackupSchedulesPage(
              controller: controller,
              session: schedules,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(gateway.calls.last, 'schedules');
        gateway.calls.clear();
        final entry = find.byKey(const Key('open-backup-task-followup'));
        expect(entry, findsOneWidget);
        await tester.tap(entry);
        await tester.pumpAndSettle();
        expect(find.text('Backup task follow-up'), findsOneWidget);
        expect(find.textContaining('hidden failure diagnostic'), findsNothing);
        expect(gateway.calls, isEmpty);
        final link = find.byKey(const ValueKey('backup-followup-open-0'));
        await tester.ensureVisible(link);
        await tester.tap(link);
        await tester.pumpAndSettle();
        expect(gateway.calls, ['task status', 'task log']);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }
    },
  );
}
