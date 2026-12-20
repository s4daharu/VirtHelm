import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/backup_schedule.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/ui/backup_schedules_page.dart';
import 'package:virthelm/ui/foreground_route_observer.dart';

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
  final logReadRetryPolicies = <bool>[];
  Future<ReadCollection<RecentServerTask>> Function()? readTasks;
  Completer<void>? tasksStarted;
  Completer<ServerTaskStatus>? pendingStatus;
  ServerTaskStatus completedStatus = const ServerTaskStatus(
    status: 'stopped',
    exitStatus: 'ERROR',
  );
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
    if (task.requiresBackupInvestigationReceipt &&
        completedStatus.exitStatus == 'ERROR') {
      return const ServerTaskStatus(status: 'stopped', exitStatus: 'failed');
    }
    return completedStatus;
  }

  @override
  Future<TaskLogResult> taskLog(
    String node,
    String upid, {
    int start = 0,
    bool retryRead = true,
    int limit = 100,
  }) async {
    expect((node, upid), ('pve-a', _upid));
    expect((start, limit), (0, 100));
    calls.add('task log');
    logReadRetryPolicies.add(retryRead);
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

class _EnabledLockPlatform implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => true;

  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      AppLockProof.verified;

  @override
  Future<void> commitPolicy(AppLockAction action) async {}
}

const _review = ValueKey('backup-followup-investigate-0');
const _read = Key('backup-investigation-read');
const _receipt = Key('backup-investigation-receipt');
const _preview = Key('backup-investigation-preview');
const _handoffText = Key('backup-investigation-handoff-text');
const _copy = Key('backup-investigation-copy');

Future<void> _reach(WidgetTester tester, Key key, {double step = 140}) async {
  final target = find.byKey(key);
  await tester.scrollUntilVisible(target, step);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

List<String> _recordClipboard(WidgetTester tester) {
  final writes = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      final args = call.arguments as Map<Object?, Object?>;
      writes.add(args['text']! as String);
    } else if (call.method.startsWith('Clipboard.')) {
      fail('Unexpected clipboard call: ${call.method}');
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

Future<void> _openFollowup(
  WidgetTester tester,
  AppController controller,
  GlobalKey<NavigatorState> navigator, {
  AppLockController? lock,
  double textScale = 1,
}) async {
  final app = MaterialApp(
    navigatorKey: navigator,
    navigatorObservers: [ForegroundRouteObserver()],
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: BackupSchedulesPage(
      controller: controller,
      session: controller.backupScheduleSession!,
    ),
  );
  await tester.pumpWidget(
    lock == null ? app : AppLockScope(lock: lock, child: app),
  );
  await tester.pumpAndSettle();
  final followup = find.byKey(const Key('open-backup-task-followup'));
  await tester.scrollUntilVisible(followup, 200);
  await tester.ensureVisible(followup);
  await tester.pumpAndSettle();
  await tester.tap(followup);
  await tester.pumpAndSettle();
}

Future<void> _openInvestigation(WidgetTester tester) async {
  final button = find.byKey(_review);
  await tester.scrollUntilVisible(button, 200);
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void _coverAndUncover(GlobalKey<NavigatorState> navigator) {
  unawaited(
    navigator.currentState!.push<void>(
      RawDialogRoute<void>(pageBuilder: (_, _, _) => const SizedBox.shrink()),
    ),
  );
  navigator.currentState!.pop();
}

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
        expect(find.byKey(_review), findsNothing); // Legacy route stays usable.
        final link = find.byKey(const ValueKey('backup-followup-open-0'));
        await tester.ensureVisible(link);
        await tester.tap(link);
        await tester.pumpAndSettle();
        expect(gateway.calls, ['task status', 'task log']);
        expect(gateway.logReadRetryPolicies, [true]);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }
    },
  );

  testWidgets('investigation loads no data on entry and presents only redacted '
      'same-task read evidence at 320dp/200%', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gateway = _Gateway()
      ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
    final controller = await _open(gateway, autoDispose: false);
    final navigator = GlobalKey<NavigatorState>();
    try {
      await _openFollowup(tester, controller, navigator, textScale: 2);
      gateway.calls.clear();
      await _openInvestigation(tester);
      expect(gateway.calls, isEmpty);
      expect(find.byKey(_receipt), findsNothing);
      final read = find.byKey(_read);
      await tester.scrollUntilVisible(read, 180);
      await tester.ensureVisible(read);
      await tester.pumpAndSettle();
      final callback = tester.widget<FilledButton>(read).onPressed!;
      gateway.completedStatus = const ServerTaskStatus(
        status: 'stopped',
        exitStatus: 'OK',
      );
      final log = gateway.pendingLog = Completer<TaskLogResult>();
      await tester.tap(read);
      callback();
      await tester.pump();
      expect(gateway.calls, ['task status', 'task log']);
      expect(gateway.logReadRetryPolicies, [false]);
      log.complete(
        const TaskLogResult(
          entries: [TaskLogEntry(number: 1, text: 'PRIVATE LOG LINE')],
          malformedRecords: 0,
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.calls, ['task status', 'task log']);
      await tester.scrollUntilVisible(find.byKey(_receipt), 160);
      expect(find.byKey(_receipt), findsOneWidget);
      expect(find.textContaining('Later status reported OK'), findsOneWidget);
      expect(find.textContaining('earlier non-OK'), findsOneWidget);
      for (final private in [
        _upid,
        'fixture@pve',
        'private synthetic diagnostic',
        'PRIVATE LOG LINE',
      ]) {
        expect(find.textContaining(private, skipOffstage: true), findsNothing);
      }
      callback();
      expect(gateway.calls, ['task status', 'task log']);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets('same-frame cover revokes an already painted review entry', (
    tester,
  ) async {
    final gateway = _Gateway()
      ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
    final controller = await _open(gateway, autoDispose: false);
    final navigator = GlobalKey<NavigatorState>();
    try {
      await _openFollowup(tester, controller, navigator);
      final callback = tester
          .widget<OutlinedButton>(find.byKey(_review))
          .onPressed!;
      gateway.calls.clear();
      _coverAndUncover(navigator);
      callback();
      await tester.pumpAndSettle();
      expect(find.byKey(_read), findsNothing);
      expect(gateway.calls, isEmpty);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets('a cover-painted case entry cannot become actionable on return', (
    tester,
  ) async {
    final gateway = _Gateway()
      ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
    final controller = await _open(gateway, autoDispose: false);
    final navigator = GlobalKey<NavigatorState>();
    try {
      await _openFollowup(tester, controller, navigator);
      gateway.calls.clear();
      unawaited(
        navigator.currentState!.push<void>(
          RawDialogRoute<void>(
            pageBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final covered = find.byKey(_review, skipOffstage: false);
      final stale = covered.evaluate().isEmpty
          ? null
          : tester.widget<OutlinedButton>(covered).onPressed;
      navigator.currentState!.pop();
      stale?.call();
      await tester.pumpAndSettle();
      expect(find.byKey(_read), findsNothing);
      expect(gateway.calls, isEmpty);
      await _openInvestigation(tester);
      expect(gateway.calls, isEmpty);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets('unconfirmed status supplies no log read or receipt', (
    tester,
  ) async {
    final gateway = _Gateway()
      ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
    final controller = await _open(gateway, autoDispose: false);
    final navigator = GlobalKey<NavigatorState>();
    try {
      await _openFollowup(tester, controller, navigator);
      await _openInvestigation(tester);
      final status = gateway.pendingStatus = Completer<ServerTaskStatus>();
      gateway.calls.clear();
      final read = find.byKey(_read);
      await tester.ensureVisible(read);
      await tester.tap(read);
      await tester.pump();
      status.completeError(const PveFailure('PRIVATE UNCONFIRMED STATUS'));
      await tester.pumpAndSettle();
      expect(gateway.calls, ['task status']);
      expect(find.byKey(_receipt), findsNothing);
      expect(find.textContaining('PRIVATE UNCONFIRMED STATUS'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  for (final loss in [
    'same-frame cover',
    'lock',
    'background',
    'refresh',
    'source removal',
  ]) {
    testWidgets('late status cannot read a log after investigation $loss', (
      tester,
    ) async {
      final gateway = _Gateway()
        ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
      final controller = await _open(gateway, autoDispose: false);
      final lock = AppLockController(_EnabledLockPlatform());
      await lock.load();
      await lock.authenticate(AppLockAction.open);
      final navigator = GlobalKey<NavigatorState>();
      try {
        await _openFollowup(tester, controller, navigator, lock: lock);
        final source = ModalRoute.of(tester.element(find.byKey(_review)))!;
        await _openInvestigation(tester);
        gateway.calls.clear();
        final status = gateway.pendingStatus = Completer<ServerTaskStatus>();
        final read = find.byKey(_read);
        await tester.ensureVisible(read);
        final callback = tester.widget<FilledButton>(read).onPressed!;
        callback();
        expect(gateway.calls, ['task status']);
        switch (loss) {
          case 'same-frame cover':
            _coverAndUncover(navigator);
          case 'lock':
            lock.profileChanged();
            await lock.authenticate(AppLockAction.open);
          case 'background':
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          case 'refresh':
            await controller.refresh();
          case 'source removal':
            navigator.currentState!.removeRoute(source);
          default:
            fail('Unconfigured scope loss: $loss');
        }
        status.complete(
          const ServerTaskStatus(
            status: 'stopped',
            exitStatus: 'PRIVATE LATE STATUS',
          ),
        );
        await tester.pumpAndSettle();
        callback();
        expect(gateway.calls.where((call) => call.startsWith('task ')), [
          'task status',
        ]);
        expect(find.byKey(_receipt), findsNothing);
        expect(find.byKey(_read), findsNothing);
        expect(find.textContaining('PRIVATE LATE STATUS'), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        lock.dispose();
      }
    });
  }

  testWidgets('late log is discarded if the case was covered during the read', (
    tester,
  ) async {
    final gateway = _Gateway()
      ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
    final controller = await _open(gateway, autoDispose: false);
    final navigator = GlobalKey<NavigatorState>();
    try {
      await _openFollowup(tester, controller, navigator);
      await _openInvestigation(tester);
      gateway.calls.clear();
      final log = gateway.pendingLog = Completer<TaskLogResult>();
      final read = find.byKey(_read);
      await tester.ensureVisible(read);
      await tester.tap(read);
      await tester.pump();
      expect(gateway.calls, ['task status', 'task log']);
      _coverAndUncover(navigator);
      log.complete(
        const TaskLogResult(
          entries: [TaskLogEntry(number: 1, text: 'PRIVATE LATE LOG')],
          malformedRecords: 0,
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.calls, ['task status', 'task log']);
      expect(find.byKey(_receipt), findsNothing);
      expect(find.byKey(_read), findsNothing);
      expect(find.textContaining('PRIVATE LATE LOG'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  testWidgets(
    'a 403 log read is unavailable, not an empty log; errors are redacted',
    (tester) async {
      final gateway = _Gateway()
        ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
      final controller = await _open(gateway, autoDispose: false);
      final navigator = GlobalKey<NavigatorState>();
      try {
        await _openFollowup(tester, controller, navigator);
        await _openInvestigation(tester);
        final log = gateway.pendingLog = Completer<TaskLogResult>();
        final read = find.byKey(_read);
        await tester.ensureVisible(read);
        await tester.tap(read);
        await tester.pump();
        log.completeError(const PveFailure('PRIVATE DENIAL', status: 403));
        await tester.pumpAndSettle();
        expect(find.byKey(_receipt), findsOneWidget);
        expect(
          find.textContaining('First log page unavailable'),
          findsOneWidget,
        );
        expect(find.textContaining('PRIVATE DENIAL'), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }
    },
  );

  testWidgets(
    'handoff previews and copies exactly the current evidence at 320dp/200%',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final writes = _recordClipboard(tester);
      final gateway = _Gateway()
        ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
      final controller = await _open(gateway, autoDispose: false);
      final navigator = GlobalKey<NavigatorState>();
      try {
        await _openFollowup(tester, controller, navigator, textScale: 2);
        gateway.calls.clear();
        await _openInvestigation(tester);
        await _reach(tester, _preview);
        expect(writes, isEmpty);
        expect(find.byKey(_copy), findsNothing);
        final preview = tester
            .widget<OutlinedButton>(find.byKey(_preview))
            .onPressed!;
        await tester.tap(find.byKey(_preview));
        await tester.pumpAndSettle();
        final history = tester.widget<Text>(find.byKey(_handoffText)).data!;
        expect(
          history,
          contains('Task log: no confirmed inspection evidence.'),
        );
        expect(
          history,
          contains(
            'Selected backup worker: reported stopped with a non-OK result.',
          ),
        );
        expect(
          history,
          contains('Task history observed: 2026-12-17T10:00:00.000Z'),
        );
        expect(writes, isEmpty);
        expect(gateway.calls, isEmpty);
        await _reach(tester, _copy);
        final copy = tester.widget<FilledButton>(find.byKey(_copy)).onPressed!;
        await tester.tap(find.byKey(_copy));
        await tester.pumpAndSettle();
        expect(writes, [history]);
        expect(find.text('Copied to clipboard.'), findsOneWidget);

        await _reach(tester, _read, step: -140);
        final log = gateway.pendingLog = Completer<TaskLogResult>();
        gateway.completedStatus = const ServerTaskStatus(
          status: 'stopped',
          exitStatus: 'OK',
        );
        await tester.tap(find.byKey(_read));
        // These previously painted closures must be blocked without a rebuild.
        copy();
        preview();
        await tester.pumpAndSettle();
        expect(find.byKey(_copy), findsNothing);
        expect(find.byKey(_handoffText), findsNothing);
        expect(writes, [history]);
        expect(gateway.calls, ['task status', 'task log']);
        log.complete(
          const TaskLogResult(
            entries: [
              TaskLogEntry(
                number: 1,
                text: 'ERROR: private path: Permission denied',
              ),
            ],
            malformedRecords: 0,
          ),
        );
        await tester.pumpAndSettle();
        copy();
        preview();
        await tester.pumpAndSettle();
        expect(find.byKey(_copy), findsNothing);
        expect(writes, [history]);
        await _reach(tester, _preview);
        await tester.tap(find.byKey(_preview));
        await tester.pumpAndSettle();
        final after = tester.widget<Text>(find.byKey(_handoffText)).data!;
        expect(after, isNot(history));
        expect(
          after,
          contains(
            'Selected backup worker: reported stopped with a non-OK result.',
          ),
        );
        expect(
          after,
          contains(
            'Later task check: worker reported stopped with an OK result.',
          ),
        );
        expect(after, contains('First log page: numbered entries returned.'));
        expect(after, contains('No log clue included.'));
        for (final item in [
          _upid,
          'pve-a',
          'fixture@pve',
          'private path',
          'Permission denied',
        ]) {
          expect(after, isNot(contains(item)));
        }
        expect(writes, [history]);
        await _reach(tester, _copy);
        copy();
        expect(writes, [history]);
        await tester.tap(find.byKey(_copy));
        await tester.pumpAndSettle();
        expect(writes, [history, after]);
        expect(gateway.calls, ['task status', 'task log']);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }
    },
  );

  testWidgets(
    'an unconfirmed read cannot revive same-looking pre-read evidence',
    (tester) async {
      final writes = _recordClipboard(tester);
      final gateway = _Gateway()
        ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
      final controller = await _open(gateway, autoDispose: false);
      final navigator = GlobalKey<NavigatorState>();
      try {
        await _openFollowup(tester, controller, navigator);
        await _openInvestigation(tester);
        gateway.calls.clear();
        await _reach(tester, _preview);
        final oldPreview = tester
            .widget<OutlinedButton>(find.byKey(_preview))
            .onPressed!;
        oldPreview();
        await tester.pumpAndSettle();
        final first = tester.widget<Text>(find.byKey(_handoffText)).data!;
        await _reach(tester, _copy);
        final oldCopy = tester
            .widget<FilledButton>(find.byKey(_copy))
            .onPressed!;
        await _reach(tester, _read, step: -140);
        final pending = gateway.pendingStatus = Completer<ServerTaskStatus>();
        // Invoke the exact painted read first; the old copy is now invalid even
        // before Flutter paints a progress indicator.
        tester.widget<FilledButton>(find.byKey(_read)).onPressed!();
        oldCopy();
        pending.completeError(const PveFailure('PRIVATE READ FAILURE'));
        await tester.pumpAndSettle();
        oldPreview();
        oldCopy();
        await tester.pumpAndSettle();
        expect(writes, isEmpty);
        expect(find.byKey(_copy), findsNothing);
        expect(gateway.calls, ['task status']);
        await _reach(tester, _preview);
        await tester.tap(find.byKey(_preview));
        await tester.pumpAndSettle();
        final next = tester.widget<Text>(find.byKey(_handoffText)).data!;
        expect(next, first);
        expect(next, contains('no confirmed inspection evidence'));
        expect(next, isNot(contains('PRIVATE')));
        await _reach(tester, _copy);
        oldCopy();
        expect(writes, isEmpty);
        await tester.tap(find.byKey(_copy));
        await tester.pumpAndSettle();
        expect(writes, [next]);
        expect(gateway.calls, ['task status']);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }
    },
  );

  for (final loss in [
    'same-frame popup',
    'lock',
    'background',
    'refresh',
    'source removal',
    'expiry',
    'clock rollback',
  ]) {
    testWidgets('a painted handoff cannot copy after $loss', (tester) async {
      final writes = _recordClipboard(tester);
      final gateway = _Gateway()
        ..readTasks = () async => ReadCollection(values: [_investigationRow()]);
      final controller = await _open(gateway, autoDispose: false);
      final lock = AppLockController(_EnabledLockPlatform());
      await lock.load();
      await lock.authenticate(AppLockAction.open);
      final navigator = GlobalKey<NavigatorState>();
      try {
        await _openFollowup(tester, controller, navigator, lock: lock);
        final source = ModalRoute.of(tester.element(find.byKey(_review)))!;
        await _openInvestigation(tester);
        await _reach(tester, _preview);
        final oldPreview = tester
            .widget<OutlinedButton>(find.byKey(_preview))
            .onPressed!;
        gateway.now = _now.add(const Duration(seconds: 2));
        oldPreview();
        await tester.pumpAndSettle();
        await _reach(tester, _copy);
        final oldCopy = tester
            .widget<FilledButton>(find.byKey(_copy))
            .onPressed!;
        switch (loss) {
          case 'same-frame popup':
            _coverAndUncover(navigator);
          case 'lock':
            lock.profileChanged();
            await lock.authenticate(AppLockAction.open);
          case 'background':
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          case 'refresh':
            await controller.refresh();
          case 'source removal':
            navigator.currentState!.removeRoute(source);
          case 'expiry':
            await tester.pump(const Duration(minutes: 2));
          case 'clock rollback':
            gateway.now = _now.add(const Duration(seconds: 1));
        }
        oldCopy();
        oldPreview();
        await tester.pumpAndSettle();
        oldCopy();
        expect(writes, isEmpty);
        expect(find.byKey(_handoffText), findsNothing);
        expect(find.byKey(_copy), findsNothing);
        if (loss == 'clock rollback') {
          gateway.now = _now.add(const Duration(seconds: 2));
          oldCopy();
          oldPreview();
          await tester.pumpAndSettle();
          expect(writes, isEmpty);
          expect(find.byKey(_copy), findsNothing);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        lock.dispose();
      }
    });
  }
}
