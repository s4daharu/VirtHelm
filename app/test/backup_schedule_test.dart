import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/core/backup_destination.dart';
import 'package:virthelm/core/backup_schedule.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/backup_schedules_page.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/theme.dart';

const _profile = ConnectionProfile(
  id: 'backup-lab',
  name: 'Backup lab',
  endpoint: 'https://backup.example:8006',
);

const _credentials = ApiCredentials(
  tokenId: 'audit@pve!read',
  secret: 'synthetic',
);

final _job = <String, Object>{
  'id': 'nightly-job',
  'type': 'vzdump',
  'schedule': 'mon..fri 01:30',
  'storage': 'cluster-backup',
  'node': 'node-a',
  'vmid': '101,201',
  'next-run': 1796607000,
  'prune-backups': {'keep-last': 2, 'keep-daily': 7},
  'comment': 'do not surface',
  'dumpdir': '/test/private-path',
  'notification-target': 'private-notification',
};

final _coverageRows = <Object?>[
  {
    'id': 101,
    'type': 'qemu',
    'name': 'synthetic-guest-not-shown',
    'children': [
      {'id': '101:scsi0', 'included': 1, 'name': 'hidden-volume'},
      {'id': '101:scsi1', 'included': 0},
      {'id': '101:ide2', 'included': 'ambiguous'},
    ],
  },
  {'id': 202, 'type': 'lxc', 'children': []},
  {'id': 303, 'type': 'unknown'},
];

class _AgendaLock extends Fake implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => true;
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      AppLockProof.verified;
}

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;

  @override
  Future<void> store(String id, ApiCredentials credentials) async {}

  @override
  Future<void> remove(String id) async {}
}

class _UiGateway implements PveGateway, BackupScheduleGateway {
  _UiGateway(
    this.schedules, {
    this.coverage,
    this.gaps,
    this.storage,
    this.guests,
    this.archives,
  });

  final FutureOr<(int, Object?)> Function() schedules;
  final FutureOr<BackupScheduleCoverage> Function(BackupSchedule job)? coverage;
  final FutureOr<BackupJobGapReport> Function()? gaps;
  final FutureOr<ReadCollection<StoragePool>> Function()? storage;
  final List<Map<String, Object>> Function()? guests;
  final void Function(Guest, String)? archives;

  @override
  Future<String> version() async => '9.2.0';

  @override
  Future<Inventory> inventory() async => Inventory.fromResources([
    {'type': 'node', 'node': 'node-a', 'status': 'online'},
    ...?guests?.call(),
  ]);

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    final read = storage;
    return read == null ? ReadCollection(values: const []) : read();
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async => ReadCollection(values: const []);

  @override
  Future<BackupScheduleInventory> backupSchedules() async {
    final (status, payload) = await schedules();
    if (status != 200) {
      throw PveFailure('Schedule read failed.', status: status);
    }
    if (payload is BackupScheduleInventory) return payload;
    return BackupScheduleInventory.fromRows(
      payload as List,
      fetchedAt: DateTime.utc(2026, 12, 5),
    );
  }

  @override
  Future<BackupScheduleCoverage> backupScheduleCoverage(
    BackupSchedule job,
  ) async => coverage!(job);

  @override
  Future<BackupJobGapReport> backupJobGaps() async => gaps!();

  @override
  Future<GuestBackupArchiveInventory> guestBackupArchives(
    Guest guest,
    String storage,
  ) async {
    archives!(guest, storage);
    return GuestBackupArchiveInventory(storage: storage, archives: const []);
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Dio _dio(FutureOr<(int, Object?)> Function(RequestOptions options) route) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) async {
        final (status, data) = await route(request);
        final response = Response<dynamic>(
          requestOptions: request,
          statusCode: status,
          data: {'data': data},
        );
        if (status >= 400) {
          handler.reject(
            DioException.badResponse(
              statusCode: status,
              requestOptions: request,
              response: response,
            ),
          );
        } else {
          handler.resolve(response);
        }
      },
    ),
  );
  return dio;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'allowlists schedules and separates explicit from unknown retention',
    () {
      final result = BackupScheduleInventory.fromRows([
        _job,
        {
          'id': 'paused',
          'enabled': 0,
          'all': 1,
          'exclude': '101',
          'next-run': 1796607000,
          'prune-backups': {'keep-all': true},
        },
        {
          'id': 'unclear',
          'all': 1,
          'vmid': 'not-readable',
          'schedule': 'mon\nbad',
          'node': 'a/b',
          'prune-backups': {'keep-all': true, 'keep-last': 7},
        },
        {'id': 'pool-job', 'pool': 'sample'},
        {'id': 'legacy', 'maxfiles': 4},
      ], fetchedAt: DateTime.utc(2026, 12, 5));
      final [job, paused, unclear, pool, legacy] = result.rows;
      expect(job.enabled, isTrue);
      expect(job.schedule, 'mon..fri 01:30');
      expect(job.nextRun!.isUtc, isTrue);
      expect(job.targets, BackupScheduleTargets.selected);
      expect(job.retention, {'keep-last': 2, 'keep-daily': 7});
      expect(paused.enabled, isFalse);
      expect(paused.nextRun, isNull);
      expect(paused.targets, BackupScheduleTargets.allExcept);
      expect(unclear.schedule, isNull);
      expect(unclear.node, isNull);
      expect(unclear.targets, BackupScheduleTargets.unknown);
      expect(unclear.retentionKind, BackupRetentionKind.unreadable);
      expect(pool.targets, BackupScheduleTargets.pool);
      expect(pool.retentionKind, BackupRetentionKind.notReported);
      expect(legacy.retentionKind, BackupRetentionKind.unreadable);
    },
  );

  test('omits ambiguous IDs and bounds large responses', () {
    final result = BackupScheduleInventory.fromRows([
      {'id': 'same'},
      {'id': 'same'},
      {'id': 'same'},
      {'id': '../bad-path'},
      ...List.generate(200, (index) => {'id': 'job-$index'}),
    ], fetchedAt: DateTime.utc(2026, 12, 5));
    expect(result.truncated, isTrue);
    expect(result.skipped, 4);
    expect(result.rows.length, BackupScheduleInventory.maxRows - 4);
    expect(result.rows.first.id, 'job-0');
  });

  test(
    'cluster backup list is an authenticated GET with no write fallback',
    () async {
      final requests = <RequestOptions>[];
      var status = 200;
      Object? payload = [_job];
      final gateway = DioPveGateway(
        _profile,
        _credentials,
        http: _dio((request) {
          requests.add(request);
          return (status, payload);
        }),
      );
      addTearDown(gateway.close);
      expect((await gateway.backupSchedules()).rows.single.id, 'nightly-job');
      payload = {};
      await expectLater(gateway.backupSchedules(), throwsA(isA<PveFailure>()));
      status = 403;
      await expectLater(
        gateway.backupSchedules(),
        throwsA(
          isA<PveFailure>().having((failure) => failure.status, 'status', 403),
        ),
      );
      expect(requests.length, 3);
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/cluster/backup');
        expect(request.uri.query, isEmpty);
        expect(request.followRedirects, isFalse);
      }
    },
  );

  test(
    'coverage counts only unambiguous flags and bounds both array levels',
    () {
      final report = BackupScheduleCoverage.fromRows([
        ..._coverageRows,
        {
          'id': 401,
          'type': 'qemu',
          'children': [
            {'id': '401:scsi0', 'included': 0},
            {'id': 'scsi0', 'included': 1},
            {'id': '401:scsi1', 'included': false},
            {'id': '402:scsi2', 'included': true},
            ...List.generate(100, (n) => {'id': 'virtio$n', 'included': true}),
          ],
        },
        {'id': 500, 'type': 'lxc'},
        {'id': 500, 'type': 'qemu'},
        {'id': -101, 'type': 'qemu'},
        ...List.generate(250, (n) => {'id': 1000 + n, 'type': 'qemu'}),
      ]);
      final a = report.guests.first.volumes!;
      expect(a, (included: 1, excluded: 1, unreadable: 1, truncated: false));
      expect(report.guests[1].volumes!.included, 0);
      expect(report.guests[2].volumes, isNull);
      final bounded = report.guests[3].volumes!;
      expect(bounded, (
        included: 60,
        excluded: 1,
        unreadable: 3,
        truncated: true,
      ));
      expect(report.skipped, 3);
      expect(report.truncated, isTrue);
      expect(report.guests.length, BackupScheduleCoverage.maxGuests - 3);
    },
  );

  test(
    'coverage reads only the exact selected job with an authenticated GET',
    () async {
      final requests = <RequestOptions>[];
      var malformed = false;
      final gateway = DioPveGateway(
        _profile,
        _credentials,
        http: _dio((request) {
          requests.add(request);
          return (
            200,
            malformed ? {'children': {}} : {'children': _coverageRows},
          );
        }),
      );
      addTearDown(gateway.close);
      final job = BackupScheduleInventory.fromRows([
        _job,
      ], fetchedAt: DateTime.now()).rows.single;
      final result = await gateway.backupScheduleCoverage(job);
      expect(result.guests.map((guest) => guest.vmid), [101, 202, 303]);
      malformed = true;
      await expectLater(
        gateway.backupScheduleCoverage(job),
        throwsA(isA<PveFailure>()),
      );
      expect(requests.length, 2);
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(
          request.uri.path,
          '/api2/json/cluster/backup/nightly-job/included_volumes',
        );
        expect(request.uri.query, isEmpty);
        expect(request.followRedirects, isFalse);
      }
    },
  );

  test('job gaps are exact QEMU/LXC IDs with bounded unambiguous rows', () {
    final report = BackupJobGapReport.fromRows([
      {'vmid': 403, 'type': 'lxc', 'name': 'not retained'},
      {'vmid': 105, 'type': 'qemu'},
      {'vmid': 200, 'type': 'lxc'},
      {'vmid': 200, 'type': 'qemu'},
      {'vmid': 200, 'type': 'lxc'},
      {'vmid': 'invalid', 'type': 'qemu'},
      {'vmid': 401, 'type': 'template'},
      ...List.generate(550, (n) => {'vmid': 1000 + n, 'type': 'lxc'}),
    ]);
    expect(report.guests.take(3).map((guest) => guest.vmid), [105, 403, 1000]);
    expect(report.skipped, 5);
    expect(report.truncated, isTrue);
    expect(report.guests.length, BackupJobGapReport.maxGuests - 5);
  });

  test('backup reports check tail identities without showing tail rows', () {
    final now = DateTime.utc(2026, 12, 8);
    for (final oversize in [false, true]) {
      final schedules = BackupScheduleInventory.fromRows([
        {'id': 'contested', 'type': 'vzdump'},
        _job,
        ...List.filled(2045, null),
        {'id': 'contested', 'type': 'unexpected'},
        if (oversize) null,
      ], fetchedAt: now);
      expect(
        schedules.rows.map((job) => job.id),
        oversize ? [] : ['nightly-job'],
      );
      expect(
        schedules.skipped,
        oversize ? 0 : BackupScheduleInventory.maxRows - 1,
      );
      expect(schedules.scanLimited, oversize);
      expect(schedules.truncated, isTrue);
      expect(schedules.fetchedAt, now);

      final coverage = BackupScheduleCoverage.fromRows([
        {'id': 101, 'type': 'qemu'},
        {'id': 202, 'type': 'lxc'},
        ...List.filled(2045, null),
        {'id': '101', 'type': 'unexpected'},
        if (oversize) null,
      ]);
      final gaps = BackupJobGapReport.fromRows([
        {'vmid': 101, 'type': 'qemu'},
        {'vmid': 202, 'type': 'lxc'},
        ...List.filled(2045, null),
        {'vmid': '101', 'type': 'unexpected'},
        if (oversize) null,
      ]);
      expect(coverage.guests.map((guest) => guest.vmid), oversize ? [] : [202]);
      expect(gaps.guests.map((guest) => guest.vmid), oversize ? [] : [202]);
      expect(coverage.scanLimited, oversize);
      expect(gaps.scanLimited, oversize);
      expect(coverage.truncated, isTrue);
      expect(gaps.truncated, isTrue);
    }
  });

  test('late volume aliases dispute counts without hiding the guest', () {
    for (final oversize in [false, true]) {
      final coverage = BackupScheduleCoverage.fromRows([
        {
          'id': 101,
          'type': 'qemu',
          'children': [
            {'id': '101:scsi0', 'included': 1},
            {'id': 'scsi1', 'included': 0},
            ...List.filled(253, null),
            {'id': 'scsi0', 'included': 'unexpected'},
            if (oversize) null,
          ],
        },
      ]);
      final guest = coverage.guests.single;
      expect(guest.vmid, 101);
      expect(guest.volumeScanLimited, oversize);
      expect(
        guest.volumes,
        oversize
            ? null
            : (included: 0, excluded: 1, unreadable: 63, truncated: true),
      );
      expect(coverage.scanLimited, isFalse);
      expect(coverage.truncated, isFalse);
    }
  });

  test('malformed backup duplicates invalidate every copy in either order', () {
    List<Map<String, Object>> rows(
      Map<String, Object> good,
      Map<String, Object> bad,
      Map<String, Object> neighbor,
      bool reverse,
    ) => [if (reverse) bad, good, neighbor, if (!reverse) bad];

    for (final reverse in [false, true]) {
      final schedules = BackupScheduleInventory.fromRows(
        rows(
          {'id': 'conflicting', 'type': 'vzdump', 'enabled': 1},
          {'id': 'conflicting', 'type': 'unexpected'},
          {'id': 'neighbor', 'type': 'vzdump'},
          reverse,
        ),
        fetchedAt: DateTime.utc(2026, 12, 6),
      );
      expect(schedules.rows.single.id, 'neighbor');
      expect(schedules.skipped, 2);
      expect(schedules.truncated, isFalse);

      final coverage = BackupScheduleCoverage.fromRows(
        rows({'id': 101, 'type': 'qemu'}, {'id': '101', 'type': 'unexpected'}, {
          'id': 202,
          'type': 'lxc',
        }, reverse),
      );
      expect(coverage.guests.single.vmid, 202);
      expect(coverage.skipped, 2);
      expect(coverage.truncated, isFalse);

      final gaps = BackupJobGapReport.fromRows(
        rows(
          {'vmid': 101, 'type': 'qemu'},
          {'vmid': '101', 'type': 'unexpected'},
          {'vmid': 202, 'type': 'lxc'},
          reverse,
        ),
      );
      expect(gaps.guests.single.vmid, 202);
      expect(gaps.skipped, 2);
      expect(gaps.truncated, isFalse);
    }
  });

  test(
    'job gaps use a parameter-free GET and preserve denial separately',
    () async {
      final requests = <RequestOptions>[];
      var status = 200;
      Object? payload = [
        {'vmid': 301, 'type': 'qemu'},
      ];
      final gateway = DioPveGateway(
        _profile,
        _credentials,
        http: _dio((request) {
          requests.add(request);
          return (status, payload);
        }),
      );
      addTearDown(gateway.close);
      expect((await gateway.backupJobGaps()).guests.single.vmid, 301);
      payload = {};
      await expectLater(gateway.backupJobGaps(), throwsA(isA<PveFailure>()));
      status = 403;
      await expectLater(
        gateway.backupJobGaps(),
        throwsA(
          isA<PveFailure>().having((failure) => failure.status, 'status', 403),
        ),
      );
      expect(requests.length, 3);
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(
          request.uri.path,
          '/api2/json/cluster/backup-info/not-backed-up',
        );
        expect(request.uri.query, isEmpty);
        expect(request.followRedirects, isFalse);
      }
    },
  );

  BackupSchedule jobAt(Map<String, Object> response) =>
      BackupScheduleInventory.fromRows([
        response,
      ], fetchedAt: DateTime.now()).rows.single;

  const reportedDestination = StoragePool(
    node: 'node-a',
    id: 'cluster-backup',
    type: 'dir',
    enabled: true,
    active: true,
    contentTypes: ['backup'],
  );
  const otherNode = StoragePool(
    node: 'node-b',
    id: 'cluster-backup',
    type: 'pbs',
    enabled: false,
    active: null,
    contentTypes: [],
  );

  test(
    'destination review is exact-node and never treats missing data as disabled',
    () {
      final observed = BackupDestinationReport.evaluate(
        jobAt(_job),
        currentStorage: [reportedDestination, otherNode],
        observationIncomplete: false,
      );
      expect(observed.rows.single.node, 'node-a');
      expect(observed.rows.single.backupContent, isTrue);
      final anyNode = Map<String, Object>.from(_job)..remove('node');
      final cluster = BackupDestinationReport.evaluate(
        jobAt(anyNode),
        currentStorage: [reportedDestination, otherNode, reportedDestination],
        observationIncomplete: false,
      );
      expect(cluster.rows.single.node, 'node-b');
      expect(cluster.rows.single.enabled, isFalse);
      expect(cluster.rows.single.active, isNull);
      expect(cluster.rows.single.backupContent, isNull);
      expect(cluster.omitted, 2);
      expect(cluster.incomplete, isTrue);
      final unreadable = BackupDestinationReport.evaluate(
        jobAt({..._job, 'node': 'node/b'}),
        currentStorage: [reportedDestination, otherNode],
        observationIncomplete: false,
      );
      expect(
        unreadable.state,
        BackupDestinationState.nodeRestrictionUnreadable,
      );
      expect(unreadable.rows, isEmpty);
      final absent = BackupDestinationReport.evaluate(
        jobAt(_job),
        currentStorage: [otherNode],
        observationIncomplete: true,
      );
      expect(absent.state, BackupDestinationState.observed);
      expect(absent.rows, isEmpty);
      expect(absent.incomplete, isTrue);
    },
  );

  Future<AppController> openController(
    FutureOr<(int, Object?)> Function() schedules, {
    FutureOr<BackupScheduleCoverage> Function(BackupSchedule job)? coverage,
    FutureOr<BackupJobGapReport> Function()? gaps,
    FutureOr<ReadCollection<StoragePool>> Function()? storage,
    List<Map<String, Object>> Function()? guests,
    void Function(Guest, String)? archives,
  }) async {
    final repo = ProfileRepository(
      await SharedPreferences.getInstance(),
      _Vault(),
    );
    await repo.save(_profile, _credentials);
    final controller = AppController(
      repository: repo,
      gatewayFactory: (_, _) => _UiGateway(
        schedules,
        coverage: coverage,
        gaps: gaps,
        storage: storage,
        guests: guests,
        archives: archives,
      ),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    return controller;
  }

  test(
    'schedule authentication rejection invalidates the connection scope',
    () async {
      final controller = await openController(() => (401, null));
      final session = controller.backupScheduleSession!;
      expect(await controller.inspectBackupSchedules(session), isNull);
      expect(controller.backupScheduleSession, isNull);
      expect(controller.isInventoryWriteSafe, isFalse);
    },
  );

  test('a late schedule denial cannot invalidate a resumed session', () async {
    final late = Completer<(int, Object?)>();
    var calls = 0;
    final controller = await openController(() {
      calls++;
      return calls == 1 ? late.future : (200, [_job]);
    });
    final old = controller.backupScheduleSession!;
    final pending = controller.inspectBackupSchedules(old);
    expect(calls, 1);
    controller.setForeground(false);
    expect(controller.backupScheduleSession, isNull);
    expect(await controller.inspectBackupSchedules(old), isNull);
    controller.setForeground(true);
    final resumed = controller.backupScheduleSession;
    expect(resumed, isNotNull);
    expect(resumed, isNot(old));
    expect(calls, 1);

    late.complete((401, null));
    expect(await pending, isNull);
    expect(controller.backupScheduleSession, resumed);
    expect(await controller.inspectBackupSchedules(old), isNull);
    expect(calls, 1);
    expect(
      (await controller.inspectBackupSchedules(resumed!))?.rows.single.id,
      'nightly-job',
    );
    expect(calls, 2);
    controller.setForeground(false);
  });

  test(
    'an old storage reply cannot become a current destination observation',
    () async {
      final held = Completer<ReadCollection<StoragePool>>();
      var reads = 0;
      final controller = await openController(
        () => (200, [_job]),
        storage: () => ++reads == 1
            ? ReadCollection(values: [reportedDestination])
            : held.future,
      );
      final scope = controller.backupScheduleSession!;
      expect(controller.hasCurrentCapacityStorage, isTrue);
      final job = jobAt(_job);
      expect(controller.inspectBackupDestination(scope, job)?.rows.length, 1);
      final refreshing = controller.refreshManually();
      await Future<void>.delayed(Duration.zero);
      expect(reads, 2);
      expect(controller.hasCurrentCapacityStorage, isFalse);
      expect(
        controller.inspectBackupDestination(scope, job)?.state,
        BackupDestinationState.observationUnavailable,
      );
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      held.complete(ReadCollection(values: [otherNode]));
      await refreshing;
      expect(controller.inspectBackupDestination(scope, job), isNull);
      expect(controller.hasCurrentCapacityStorage, isFalse);
      expect(controller.storages.single.node, 'node-a');
    },
  );

  Widget shell(
    AppController controller, {
    ThemeData? theme,
    double textScale = 2,
  }) => MaterialApp(
    theme: theme,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: AnimatedBuilder(
      animation: controller,
      builder: (context, _) => ShellPage(controller: controller),
    ),
  );

  Future<void> tapLauncher(WidgetTester tester) async {
    final launcher = find.byKey(const Key('open-backup-schedules'));
    await tester.scrollUntilVisible(
      launcher.hitTestable(),
      100,
      scrollable: find.descendant(
        of: find.byKey(const Key('home-overview-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(launcher);
  }

  Future<void> scrollReport(
    WidgetTester tester,
    String listKey,
    Finder target, {
    double delta = 140,
  }) async {
    await tester.scrollUntilVisible(
      target.hitTestable(),
      delta,
      scrollable: find.descendant(
        of: find.byKey(Key(listKey)),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      ),
    );
  }

  testWidgets(
    'Home schedules agenda uses exactly one read and shows a local UTC plan at 320dp/200%',
    (tester) async {
      tester.view.physicalSize = const Size(320, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.timestamp();
      final start = DateTime.utc(now.year, now.month, now.day + 1);
      String input(DateTime t) =>
          t.toIso8601String().substring(0, 16).replaceFirst('T', ' ');
      var reads = 0;
      final c = await openController(() {
        reads++;
        return (
          200,
          BackupScheduleInventory.fromRows([
            {
              'id': 'night-shift',
              'next-run': start.millisecondsSinceEpoch ~/ 1000,
            },
          ], fetchedAt: DateTime.timestamp()),
        );
      });
      await tester.pumpWidget(shell(c));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      Future<void> tap(Key key) async {
        final target = find.byKey(key);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(const Key('backup-maintenance-open'));
      Future<void> enter(String key, String text) async {
        final f = find.byKey(Key(key));
        await tester.ensureVisible(f);
        await tester.enterText(f, text);
        await tester.pump();
      }

      await enter('maintenance-start', input(start));
      await enter(
        'maintenance-end',
        input(start.add(const Duration(hours: 1))),
      );
      await tap(const Key('maintenance-assess'));
      expect(find.text('Inside window: 1'), findsOneWidget);
      expect(find.textContaining('night-shift · '), findsOneWidget);
      final stale = tester
          .widget<OutlinedButton>(find.byKey(const Key('maintenance-assess')))
          .onPressed!;
      await tester.tap(find.byTooltip('Reload backup schedules'));
      stale();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('maintenance-start')), findsNothing);
      expect(find.text('Inside window: 1'), findsNothing);
      expect(reads, 2);
      expect(tester.takeException(), isNull);
      c.setForeground(false);
    },
  );

  testWidgets(
    'coverage, foreground loss and elapsed age permanently discard a maintenance draft',
    (tester) async {
      var reads = 0;
      final c = await openController(
        () => (
          200,
          BackupScheduleInventory.fromRows([
            {'id': 'job-${++reads}'},
          ], fetchedAt: DateTime.timestamp()),
        ),
      );
      await tester.pumpWidget(shell(c, textScale: 1));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      final entry = find.byKey(const Key('backup-maintenance-open'));
      final old = tester.widget<OutlinedButton>(entry).onPressed!;
      old();
      await tester.pump();
      final nav = Navigator.of(
        tester.element(find.byKey(const Key('maintenance-assess'))),
      );
      nav.push<void>(MaterialPageRoute(builder: (_) => const SizedBox()));
      nav.pop();
      old();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('maintenance-start')), findsNothing);
      expect(tester.widget<OutlinedButton>(entry).onPressed, isNull);
      await tester.tap(find.byTooltip('Reload backup schedules'));
      await tester.pumpAndSettle();
      final reopen = tester.widget<OutlinedButton>(entry).onPressed!;
      reopen();
      await tester.pump();
      await tester.pump(const Duration(minutes: 6));
      reopen();
      await tester.pump();
      expect(find.byKey(const Key('maintenance-start')), findsNothing);
      expect(tester.widget<OutlinedButton>(entry).onPressed, isNull);
      await tester.tap(find.byTooltip('Reload backup schedules'));
      await tester.pumpAndSettle();
      tester.widget<OutlinedButton>(entry).onPressed!();
      await tester.pump();
      c.setForeground(false);
      c.setForeground(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('maintenance-start')), findsNothing);
      expect(reads, 3);
      c.setForeground(false);
    },
  );

  testWidgets(
    'a schedule read spanning lock loss or a cover cannot become a maintenance source',
    (tester) async {
      final lock = AppLockController(_AgendaLock());
      addTearDown(lock.dispose);
      await lock.load();
      await lock.authenticate(AppLockAction.open);
      expect(lock.accessible, isTrue);
      final first = Completer<(int, Object?)>(),
          next = Completer<(int, Object?)>();
      final read = BackupScheduleInventory.fromRows([
        {'id': 'one'},
      ], fetchedAt: DateTime.timestamp());
      var calls = 0;
      final c = await openController(() {
        calls++;
        if (calls == 1) return first.future;
        if (calls == 2) return next.future;
        return (200, read);
      });
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => AppLockScope(lock: lock, child: child!),
          onGenerateRoute: (_) => BackupSchedulesRoute(
            builder: (_) => BackupSchedulesPage(
              controller: c,
              session: c.backupScheduleSession!,
            ),
          ),
        ),
      );
      await tester.pump();
      lock.profileChanged();
      await lock.authenticate(AppLockAction.open);
      expect(lock.accessible, isTrue);
      first.complete((200, read));
      await tester.pumpAndSettle();
      final open = find.byKey(const Key('backup-maintenance-open'));
      expect(tester.widget<OutlinedButton>(open).onPressed, isNull);
      await tester.tap(find.byTooltip('Reload backup schedules'));
      await tester.pump();
      final nav = Navigator.of(
        tester.element(find.byType(BackupSchedulesPage)),
      );
      nav.push<void>(MaterialPageRoute(builder: (_) => const SizedBox()));
      nav.pop();
      next.complete((200, read));
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(open).onPressed, isNull);
      await tester.tap(find.byTooltip('Reload backup schedules'));
      await tester.pumpAndSettle();
      final before = tester.widget<OutlinedButton>(open).onPressed!;
      before();
      await tester.pump();
      expect(find.byKey(const Key('maintenance-start')), findsOneWidget);
      lock.profileChanged();
      await lock.authenticate(AppLockAction.open);
      before();
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(open).onPressed, isNull);
      expect(find.byKey(const Key('maintenance-start')), findsNothing);
      expect(calls, 3);
      c.setForeground(false);
    },
  );

  testWidgets(
    'Schedule actions are reachable in the first ordinary phone viewport',
    (tester) async {
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var reads = 0;
      final controller = await openController(() {
        reads++;
        return (200, [_job]);
      });
      await tester.pumpWidget(
        shell(controller, textScale: 1, theme: virthelmTheme(Brightness.light)),
      );
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      for (final key in ['open-backup-job-gaps', 'open-backup-task-followup']) {
        expect(find.byKey(Key(key)).hitTestable(), findsOneWidget);
      }
      expect(
        find.byTooltip('Reload backup schedules').hitTestable(),
        findsOneWidget,
      );
      expect(reads, 1);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('Watch Brief schedules in ${brightness.name} at 320dp/200%', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var reads = 0;
      final controller = await openController(() {
        reads++;
        return (200, [_job]);
      });
      await tester.pumpWidget(
        shell(controller, theme: virthelmTheme(brightness)),
      );
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      expect(find.text('SCHEDULES / READ ONLY'), findsOneWidget);
      final job = find.text('nightly-job');
      await scrollReport(tester, 'backup-schedule-list', job);
      expect(find.ancestor(of: job, matching: find.byType(Card)), findsNothing);
      expect(find.text('Enabled'), findsOneWidget);
      expect(reads, 1);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    });
  }

  testWidgets('two backup jobs need separately chosen reads at 320dp/200%', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calls = <String>[];
    final c = await openController(
      () => (
        200,
        [
          _job,
          {..._job, 'id': 'weekend'},
        ],
      ),
      coverage: (job) {
        calls.add(job.id);
        return BackupScheduleCoverage.fromRows([
          {'id': 101, 'type': 'qemu'},
          if (job.id == 'nightly-job')
            {'id': 102, 'type': 'lxc'}
          else
            {'id': 103, 'type': 'qemu'},
        ]);
      },
    );
    await tester.pumpWidget(shell(c));
    await tapLauncher(tester);
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      final f = find.text(label);
      await scrollReport(tester, 'backup-schedule-list', f);
      await tester.tap(f.hitTestable());
      await tester.pumpAndSettle();
    }

    final launch = find.text('Compare guest lists');
    expect(launch, findsOneWidget);
    await press('Compare guest lists');
    expect(calls, isEmpty);
    await press('Read A: nightly-job');
    expect(calls, ['nightly-job']);
    expect(find.text('Read B: nightly-job'), findsNothing);
    await press('Read B: weekend');
    expect(calls, ['nightly-job', 'weekend']);
    expect(find.text('VM 101 · Both lists'), findsOneWidget);
    expect(find.text('CT 102 · List A only'), findsOneWidget);
    expect(find.text('VM 103 · List B only'), findsOneWidget);
    expect(find.textContaining('UTC'), findsAtLeastNWidgets(2));
    expect(tester.takeException(), isNull);
    c.setForeground(false);
    await tester.pumpAndSettle();
    expect(find.text('VM 101 · Both lists'), findsNothing);
  });

  testWidgets(
    'cover, reload and retry cannot reuse an earlier pair or late guest read',
    (tester) async {
      final calls = <String>[];
      final hold = Completer<BackupScheduleCoverage>();
      final ok = BackupScheduleCoverage.fromRows([
        {'id': 102, 'type': 'qemu'},
      ]);
      final roster = BackupScheduleInventory.fromRows([
        {'id': 'a'},
        {'id': 'b'},
      ], fetchedAt: DateTime.utc(2026));
      final c = await openController(
        () => (200, roster),
        coverage: (job) {
          calls.add(job.id);
          if (calls.length == 2) return hold.future;
          if (calls.length == 4) {
            throw const PveFailure('private failure', status: 403);
          }
          return ok;
        },
      );
      await tester.pumpWidget(shell(c, textScale: 1));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      Future<VoidCallback> button(String label) async {
        final f = find.widgetWithText(OutlinedButton, label);
        await tester.ensureVisible(f);
        return tester.widget<OutlinedButton>(f).onPressed!;
      }

      Future<void> press(String label) async {
        (await button(label))();
        await tester.pumpAndSettle();
      }

      await press('Compare guest lists');
      final staleA = await button('Read A: a');
      await press('Read A: a');
      final staleB = await button('Read B: b');
      staleB();
      staleB();
      await tester.pump();
      expect(calls, ['a', 'b']);
      final nav = Navigator.of(
        tester.element(find.text('Close guest comparison')),
      );
      unawaited(
        nav.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Covered')),
          ),
        ),
      );
      nav.pop();
      staleA();
      staleB();
      hold.complete(ok);
      await tester.pumpAndSettle();
      expect(find.text('VM 102 · Both lists'), findsNothing);
      expect(find.text('Close guest comparison'), findsNothing);
      await scrollReport(
        tester,
        'backup-schedule-list',
        find.text('Compare guest lists'),
        delta: -140,
      );
      await press('Compare guest lists');
      await press('Read A: a');
      await press('Read B: b');
      expect(find.textContaining('Read both jobs again'), findsOneWidget);
      expect(find.textContaining('private failure'), findsNothing);
      expect(find.text('VM 102 · Both lists'), findsNothing);
      expect(find.text('Read A: a'), findsOneWidget);
      final retry = await button('Read A: a');
      await tester.tap(find.byTooltip('Reload backup schedules'));
      retry();
      staleA();
      staleB();
      await tester.pumpAndSettle();
      expect(calls, ['a', 'b', 'a', 'b']);
      expect(find.text('Read A: a'), findsNothing);
      c.setForeground(false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'replacing a schedules owner cannot combine observations or issue another read',
    (tester) async {
      final list = BackupScheduleInventory.fromRows([
        {'id': 'a'},
        {'id': 'b'},
      ], fetchedAt: DateTime.utc(2026));
      final held = Completer<BackupScheduleCoverage>();
      final calls = <String>[];
      Future<AppController> owner(String tag) => openController(
        () => (200, list),
        coverage: (job) {
          calls.add('$tag:${job.id}');
          return held.future;
        },
      );
      final a = await owner('one');
      SharedPreferences.setMockInitialValues({});
      final b = await owner('two');
      final selected = ValueNotifier(a);
      addTearDown(selected.dispose);
      await tester.pumpWidget(
        MaterialApp(
          onGenerateRoute: (_) => BackupSchedulesRoute(
            builder: (_) => ValueListenableBuilder<AppController>(
              valueListenable: selected,
              builder: (_, c, _) => BackupSchedulesPage(
                controller: c,
                session: c.backupScheduleSession!,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      VoidCallback press(String label) => tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label))
          .onPressed!;
      press('Compare guest lists')();
      await tester.pumpAndSettle();
      final old = press('Read A: a');
      old();
      await tester.pump();
      selected.value = b;
      await tester.pump();
      old();
      held.complete(BackupScheduleCoverage.fromRows([]));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('connection is no longer available'),
        findsOneWidget,
      );
      expect(find.text('Read B: b'), findsNothing);
      expect(calls, ['one:a']);
      a.setForeground(false);
      b.setForeground(false);
    },
  );

  testWidgets(
    'paging jobs and comparison rows never reads and stale page buttons cannot select',
    (tester) async {
      final calls = <String>[];
      final c = await openController(
        () => (
          200,
          [
            for (var i = 0; i < 10; i++) {'id': 'job-$i'},
          ],
        ),
        coverage: (job) {
          calls.add(job.id);
          return BackupScheduleCoverage.fromRows([
            for (var i = 0; i < 10; i++) {'id': 100 + i, 'type': 'qemu'},
          ]);
        },
      );
      await tester.pumpWidget(shell(c, textScale: 1));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      VoidCallback outlined(String label) => tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label))
          .onPressed!;
      Future<void> press(String label) async {
        outlined(label)();
        await tester.pumpAndSettle();
      }

      Future<void> nextPage() async {
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Next page'))
            .onPressed!();
        await tester.pumpAndSettle();
      }

      await press('Compare guest lists');
      final previous = outlined('Read A: job-0');
      await nextPage();
      previous();
      expect(calls, isEmpty);
      await press('Read A: job-9');
      await press('Read B: job-0');
      expect(find.text('VM 108 · Both lists'), findsNothing);
      expect(
        find.text('Both lists: 10 · A only: 0 · B only: 0'),
        findsOneWidget,
      );
      await nextPage();
      expect(find.text('VM 108 · Both lists'), findsOneWidget);
      expect(calls, ['job-9', 'job-0']);
      c.setForeground(false);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('compare destination policies locally at 320dp and large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var calls = 0;
    // A cached adapter may return the same immutable object on two reads.
    final identicalResponse = BackupScheduleInventory.fromRows([
      {
        ..._job,
        'id': 'second',
        'prune-backups': {'keep-daily': 4},
      },
      _job,
      {..._job, 'id': 'paused', 'enabled': false},
      {..._job, 'id': 'opaque', 'enabled': 'unknown'},
      null,
    ], fetchedAt: DateTime.utc(2026, 12, 5));
    final controller = await openController(() {
      calls++;
      return (200, identicalResponse);
    });
    await tester.pumpWidget(shell(controller));
    await tapLauncher(tester);
    await tester.pumpAndSettle();
    final open = find.text('Compare destination policies');
    expect(open, findsOneWidget);
    await scrollReport(tester, 'backup-schedule-list', open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    final selected = find.byKey(
      const ValueKey('policy-storage-cluster-backup'),
    );
    await scrollReport(tester, 'backup-schedule-list', selected);
    final previous = tester.widget<OutlinedButton>(selected).onPressed!;
    await tester.tap(selected);
    await tester.pumpAndSettle();
    final summary = find.text(
      '2 different explicit overrides among enabled jobs',
    );
    await scrollReport(tester, 'backup-schedule-list', summary);
    expect(summary.hitTestable(), findsOneWidget);
    expect(
      find.textContaining('Only accepted rows are compared'),
      findsOneWidget,
    );
    expect(find.text('2 last · 7 daily: nightly-job'), findsOneWidget);
    expect(find.textContaining('nightly-job, second'), findsOneWidget);
    expect(find.textContaining('do not surface'), findsNothing);
    expect(calls, 1);
    await tester.tap(find.byTooltip('Reload backup schedules'));
    previous();
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(summary, findsNothing);
    await scrollReport(tester, 'backup-schedule-list', open, delta: -140);
    expect(open.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    controller.setForeground(false);
  });

  testWidgets('a same-frame cover retires policy details and old callbacks', (
    tester,
  ) async {
    var calls = 0;
    final controller = await openController(() {
      calls++;
      return (200, [_job]);
    });
    await tester.pumpWidget(shell(controller));
    await tapLauncher(tester);
    await tester.pumpAndSettle();
    final openText = find.text('Compare destination policies');
    await scrollReport(tester, 'backup-schedule-list', openText);
    final openButton = find.ancestor(
      of: openText,
      matching: find.byType(OutlinedButton),
    );
    final oldOpen = tester.widget<OutlinedButton>(openButton).onPressed!;
    await tester.tap(openButton);
    await tester.pumpAndSettle();
    final select = find.byKey(const ValueKey('policy-storage-cluster-backup'));
    await scrollReport(tester, 'backup-schedule-list', select);
    final oldSelect = tester.widget<OutlinedButton>(select).onPressed!;
    await tester.tap(select);
    await tester.pumpAndSettle();
    expect(
      find.text('1 explicit override pattern among enabled jobs'),
      findsOneWidget,
    );
    final nav = Navigator.of(tester.element(select));
    unawaited(
      nav.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Temporary page')),
        ),
      ),
    );
    nav.pop();
    oldSelect();
    oldOpen();
    await tester.pumpAndSettle();
    expect(
      find.text('1 explicit override pattern among enabled jobs'),
      findsNothing,
    );
    expect(find.text('Close policy comparison'), findsNothing);
    await scrollReport(tester, 'backup-schedule-list', openText, delta: -140);
    expect(openText.hitTestable(), findsOneWidget);
    oldSelect();
    oldOpen();
    await tester.pump();
    expect(select, findsNothing);
    expect(calls, 1);
    controller.setForeground(false);
    await tester.pumpAndSettle();
    expect(openText, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('oversized backup jobs do not look empty at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await openController(
      () => (200, [_job, ...List.filled(2048, null)]),
    );
    await tester.pumpWidget(shell(controller));
    await tapLauncher(tester);
    await tester.pumpAndSettle();
    final warning = find.text(
      'Backup job list is too large to verify. No jobs are shown.',
    );
    await scrollReport(tester, 'backup-schedule-list', warning);
    expect(warning, findsOneWidget);
    expect(find.text('nightly-job'), findsNothing);
    expect(find.text('Proxmox returned no configured jobs.'), findsNothing);
    expect(tester.takeException(), isNull);
    controller.setForeground(false);
  });

  testWidgets(
    'Home opens schedules on demand and redacts them after network loss',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var calls = 0;
      final controller = await openController(() {
        calls++;
        return (200, [_job]);
      });
      await tester.pumpWidget(shell(controller));
      expect(calls, 0);
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      expect(calls, 1);
      await scrollReport(
        tester,
        'backup-schedule-list',
        find.text('nightly-job'),
      );
      expect(find.text('nightly-job'), findsOneWidget);
      expect(find.text('Schedule: mon..fri 01:30'), findsOneWidget);
      expect(find.text('Retention override: 2 last · 7 daily'), findsOneWidget);
      expect(find.textContaining('/test/private-path'), findsNothing);
      expect(tester.takeException(), isNull);

      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      expect(find.text('nightly-job'), findsNothing);
      expect(
        find.textContaining('then reopen backup schedules'),
        findsOneWidget,
      );
      expect(calls, 1);
      controller.setForeground(false);
    },
  );

  testWidgets('loaded schedules stay hidden after resume until reopened', (
    tester,
  ) async {
    var calls = 0;
    final controller = await openController(() {
      calls++;
      return (200, [_job]);
    });
    await tester.pumpWidget(shell(controller));
    await tapLauncher(tester);
    await tester.pumpAndSettle();
    await scrollReport(
      tester,
      'backup-schedule-list',
      find.text('nightly-job'),
    );
    expect(find.text('nightly-job'), findsOneWidget);
    final reload = tester
        .widget<IconButton>(
          find.byWidgetPredicate(
            (widget) =>
                widget is IconButton &&
                widget.tooltip == 'Reload backup schedules',
          ),
        )
        .onPressed!;
    controller.setForeground(false);
    await tester.pumpAndSettle();
    expect(find.text('nightly-job'), findsNothing);
    controller.setForeground(true);
    await tester.pumpAndSettle();
    reload();
    await tester.pumpAndSettle();
    expect(find.text('nightly-job'), findsNothing);
    expect(calls, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapLauncher(tester);
    await tester.pumpAndSettle();
    expect(calls, 2);
    await scrollReport(
      tester,
      'backup-schedule-list',
      find.text('nightly-job'),
    );
    expect(find.text('nightly-job'), findsOneWidget);
    controller.setForeground(false);
  });

  testWidgets(
    'schedule denial is not an empty list, and late results stay hidden',
    (tester) async {
      final late = Completer<(int, Object?)>();
      var calls = 0;
      final controller = await openController(() {
        calls++;
        return calls == 1 ? (403, null) : late.future;
      });
      await tester.pumpWidget(shell(controller));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('requires Sys.Audit on /'), findsOneWidget);
      expect(find.textContaining('no configured jobs'), findsNothing);
      await tester.tap(find.byTooltip('Reload backup schedules'));
      await tester.pump();
      expect(calls, 2);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      late.complete((200, [_job]));
      await tester.pumpAndSettle();
      expect(find.text('nightly-job'), findsNothing);
      expect(
        find.textContaining('then reopen backup schedules'),
        findsOneWidget,
      );
      controller.setForeground(false);
    },
  );
  testWidgets(
    'inspect only the selected job, then drop late coverage after reconnect',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requestedIds = <String>[];
      final late = Completer<BackupScheduleCoverage>();
      final initial = BackupScheduleCoverage.fromRows(_coverageRows);
      final controller = await openController(
        () => (
          200,
          [
            _job,
            {..._job, 'id': 'other-job'},
          ],
        ),
        coverage: (job) {
          requestedIds.add(job.id);
          return requestedIds.length == 1 ? initial : late.future;
        },
      );
      await tester.pumpWidget(shell(controller));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      expect(requestedIds, isEmpty);
      final inspect = find.byKey(
        const ValueKey('inspect-backup-inclusion-nightly-job'),
      );
      await tester.scrollUntilVisible(
        inspect.hitTestable(),
        150,
        scrollable: find.descendant(
          of: find.byKey(const Key('backup-schedule-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(inspect);
      await tester.pumpAndSettle();
      expect(find.text('INCLUSION / READ ONLY'), findsOneWidget);
      expect(requestedIds, ['nightly-job']);
      await scrollReport(tester, 'backup-coverage-list', find.text('VM 101'));
      expect(find.text('VM 101'), findsOneWidget);
      expect(find.text('Volumes: 1 included, 1 excluded'), findsOneWidget);
      expect(find.text('synthetic-guest-not-shown'), findsNothing);
      expect(find.text('hidden-volume'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Reload backup inclusion'));
      await tester.pump();
      expect(requestedIds, ['nightly-job', 'nightly-job']);
      await controller.activate(_profile);
      late.complete(initial);
      await tester.pumpAndSettle();
      expect(find.text('VM 101'), findsNothing);
      expect(find.textContaining('Reopen the job'), findsOneWidget);
      controller.setForeground(false);
    },
  );
  for (final brightness in Brightness.values) {
    testWidgets(
      'compares two selected inclusion reads at 320dp/200% in ${brightness.name}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var reads = 0;
        final controller = await openController(
          () => (200, [_job]),
          coverage: (_) => BackupScheduleCoverage.fromRows(
            ++reads == 1
                ? [
                    {
                      'id': 101,
                      'type': 'qemu',
                      'children': [
                        {'id': 'private-volume', 'included': 1},
                      ],
                    },
                    {'id': 102, 'type': 'lxc'},
                  ]
                : [
                    {
                      'id': 101,
                      'type': 'qemu',
                      'children': [
                        {'id': 'private-volume', 'included': 0},
                      ],
                    },
                    {'id': 103, 'type': 'lxc'},
                  ],
          ),
        );
        await tester.pumpWidget(
          shell(controller, theme: virthelmTheme(brightness)),
        );
        await tapLauncher(tester);
        await tester.pumpAndSettle();
        final inspect = find.byKey(
          const ValueKey('inspect-backup-inclusion-nightly-job'),
        );
        await scrollReport(tester, 'backup-schedule-list', inspect);
        await tester.tap(inspect);
        await tester.pumpAndSettle();
        expect(reads, 1);

        final mark = find.text('Mark this read');
        await scrollReport(tester, 'backup-coverage-list', mark);
        await tester.tap(mark);
        await tester.pumpAndSettle();
        expect(find.textContaining('Reload to compare'), findsOneWidget);
        expect(reads, 1);

        await tester.tap(find.byTooltip('Reload backup inclusion'));
        await tester.pumpAndSettle();
        expect(reads, 2);
        final compare = find.text('Compare inclusion reads');
        await scrollReport(tester, 'backup-coverage-list', compare);
        await tester.tap(compare);
        await tester.pumpAndSettle();
        expect(find.text('Inclusion comparison'), findsOneWidget);
        await scrollReport(
          tester,
          'backup-inclusion-comparison',
          find.text('VM 101'),
        );
        expect(find.text('Before: 1 included, 0 excluded'), findsOneWidget);
        expect(find.text('After: 0 included, 1 excluded'), findsOneWidget);
        await scrollReport(
          tester,
          'backup-inclusion-comparison',
          find.text('Container 103'),
        );
        expect(find.text('Newly reported'), findsOneWidget);
        await scrollReport(
          tester,
          'backup-inclusion-comparison',
          find.text('Container 102'),
          delta: -120,
        );
        expect(find.text('Not reported again'), findsOneWidget);
        expect(find.text('private-volume'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(reads, 2);
        await scrollReport(tester, 'backup-coverage-list', compare);
        final oldTap = tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Compare inclusion reads'),
            )
            .onPressed!;
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.push<void>(
          PageRouteBuilder(
            pageBuilder: (_, _, _) => const SizedBox(),
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
          ),
        );
        navigator.pop();
        oldTap();
        await tester.pumpAndSettle();
        expect(find.text('Inclusion comparison'), findsNothing);
        expect(compare, findsNothing);
        expect(reads, 2);
        expect(tester.takeException(), isNull);
        controller.setForeground(false);
      },
    );
  }

  testWidgets('an ambiguous read or denial consumes the marked baseline', (
    tester,
  ) async {
    var reads = 0;
    final controller = await openController(
      () => (200, [_job]),
      coverage: (_) => switch (++reads) {
        2 => BackupScheduleCoverage.fromRows([
          {'id': 101, 'type': 'qemu'},
          {'id': 101, 'type': 'lxc'},
        ]),
        4 => throw const PveFailure('denied', status: 403),
        _ => BackupScheduleCoverage.fromRows([
          {'id': 101, 'type': 'qemu'},
        ]),
      },
    );
    await tester.pumpWidget(shell(controller, textScale: 1));
    await tapLauncher(tester);
    await tester.pumpAndSettle();
    final inspect = find.byKey(
      const ValueKey('inspect-backup-inclusion-nightly-job'),
    );
    await scrollReport(tester, 'backup-schedule-list', inspect);
    await tester.tap(inspect);
    await tester.pumpAndSettle();
    final mark = find.text('Mark this read');
    final compare = find.text('Compare inclusion reads');
    final reload = find.byTooltip('Reload backup inclusion');
    Future<void> markRead() async {
      await scrollReport(tester, 'backup-coverage-list', mark);
      await tester.tap(mark);
      await tester.pumpAndSettle();
    }

    Future<void> reloadRead() async {
      await tester.tap(reload);
      await tester.pumpAndSettle();
    }

    await markRead();
    await reloadRead();
    expect(
      find.textContaining('The new guest list was incomplete'),
      findsOneWidget,
    );
    expect(compare, findsNothing);
    await reloadRead();
    expect(compare, findsNothing);
    await markRead();
    await reloadRead();
    expect(find.textContaining('cannot read inclusion'), findsOneWidget);
    expect(compare, findsNothing);
    await reloadRead();
    expect(compare, findsNothing);
    expect(mark, findsOneWidget);
    expect(reads, 5);
    expect(tester.takeException(), isNull);
    controller.setForeground(false);
  });

  testWidgets(
    'job inclusion links only complete current rows to on-demand archives',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final reads = <(String, String, int, String)>[];
      final delayed = Completer<BackupScheduleCoverage>();
      final complete = BackupScheduleCoverage.fromRows([
        {'id': 101, 'type': 'qemu'},
        {'id': 102, 'type': 'lxc'},
      ]);
      var reportReads = 0;
      final controller = await openController(
        () => (200, [_job]),
        coverage: (_) => switch (++reportReads) {
          1 || 2 => complete,
          3 => BackupScheduleCoverage.fromRows([
            {'id': 101, 'type': 'qemu'},
            {'id': 'unreadable', 'type': 'qemu'},
          ]),
          _ => delayed.future,
        },
        guests: () => [
          {'type': 'qemu', 'node': 'node-a', 'vmid': 101, 'status': 'running'},
          {'type': 'qemu', 'node': 'node-a', 'vmid': 102, 'status': 'running'},
        ],
        storage: () => ReadCollection(
          values: const [
            StoragePool(
              node: 'node-a',
              id: 'archive',
              type: 'dir',
              enabled: true,
              active: true,
              contentTypes: ['backup'],
            ),
          ],
        ),
        archives: (guest, pool) =>
            reads.add((guest.node, guest.kind, guest.vmid, pool)),
      );
      await tester.pumpWidget(shell(controller));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      final inspect = find.byKey(
        const ValueKey('inspect-backup-inclusion-nightly-job'),
      );
      await scrollReport(tester, 'backup-schedule-list', inspect);
      await tester.tap(inspect);
      await tester.pumpAndSettle();
      final action = find.widgetWithText(TextButton, 'Check visible backups');
      await scrollReport(tester, 'backup-coverage-list', action);
      expect(action, findsOneWidget);
      expect(reads, isEmpty);
      final expiredTap = tester.widget<TextButton>(action).onPressed!;

      final reload = find.byTooltip('Reload backup inclusion');
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expiredTap();
      await tester.pumpAndSettle();
      expect(reads, isEmpty);
      await scrollReport(tester, 'backup-coverage-list', action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('VM 101 on node-a'), findsOneWidget);
      expect(reads, [('node-a', 'qemu', 101, 'archive')]);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expect(find.textContaining('unreadable guest entries'), findsOneWidget);
      expect(action, findsNothing);

      await tester.tap(reload);
      await tester.pump();
      await controller.refresh();
      delayed.complete(complete);
      await tester.pumpAndSettle();
      await scrollReport(tester, 'backup-coverage-list', find.text('VM 101'));
      expect(find.text('VM 101'), findsOneWidget);
      expect(action, findsNothing);
      expect(reads, hasLength(1));
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );
  testWidgets(
    'job gaps load on demand, filter by VMID, and redact after reconnect',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var reads = 0;
      final late = Completer<BackupJobGapReport>();
      final initial = BackupJobGapReport.fromRows([
        {'vmid': 301, 'type': 'qemu', 'name': 'must not be displayed'},
        {'vmid': 120, 'type': 'lxc'},
      ]);
      final controller = await openController(
        () => (200, [_job]),
        gaps: () {
          reads++;
          if (reads == 1) throw const PveFailure('Denied.', status: 403);
          return reads == 2 ? initial : late.future;
        },
      );
      await tester.pumpWidget(shell(controller));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      expect(reads, 0);
      final gaps = find.byKey(const Key('open-backup-job-gaps'));
      await scrollReport(tester, 'backup-schedule-list', gaps);
      await tester.tap(gaps);
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(
        find.text('This token cannot read backup job membership.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('No visible guests were reported'),
        findsNothing,
      );
      await tester.tap(find.byTooltip('Reload job gaps'));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('MEMBERSHIP / READ ONLY'), findsOneWidget);
      expect(find.textContaining('Disabled jobs count'), findsOneWidget);
      await scrollReport(
        tester,
        'backup-job-gap-list',
        find.text('Container 120'),
      );
      expect(find.text('Container 120'), findsOneWidget);
      await scrollReport(tester, 'backup-job-gap-list', find.text('VM 301'));
      expect(find.text('VM 301').hitTestable(), findsOneWidget);
      expect(find.text('must not be displayed'), findsNothing);
      final filter = find.byKey(const Key('filter-backup-gap-vmid'));
      await scrollReport(tester, 'backup-job-gap-list', filter, delta: -120);
      await tester.enterText(filter, '301');
      await tester.pumpAndSettle();
      expect(find.text('Showing 1 of 2 reported guests'), findsOneWidget);
      await scrollReport(tester, 'backup-job-gap-list', find.text('VM 301'));
      expect(find.text('VM 301'), findsOneWidget);
      expect(find.text('Container 120'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Reload job gaps'));
      await tester.pump();
      expect(reads, 3);
      await controller.activate(_profile);
      late.complete(initial);
      await tester.pumpAndSettle();
      expect(find.text('VM 301'), findsNothing);
      expect(find.textContaining('Reopen this report'), findsOneWidget);
      controller.setForeground(false);
    },
  );
  testWidgets(
    'job gaps open backup evidence only for the exact current guest',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final reads = <(String, String, int, String)>[];
      var inventoryHasDuplicate = false;
      var reportReads = 0;
      const storage = StoragePool(
        node: 'node-a',
        id: 'archive',
        type: 'dir',
        enabled: true,
        active: true,
        contentTypes: ['backup'],
      );
      final report = BackupJobGapReport.fromRows([
        {'type': 'qemu', 'vmid': 101},
        {'type': 'lxc', 'vmid': 102},
      ]);
      final controller = await openController(
        () => (200, [_job]),
        gaps: () {
          reportReads++;
          return report;
        },
        guests: () => [
          {'type': 'qemu', 'node': 'node-a', 'vmid': 101, 'status': 'running'},
          {'type': 'qemu', 'node': 'node-a', 'vmid': 102, 'status': 'running'},
          if (inventoryHasDuplicate)
            {'type': 'lxc', 'node': 'node-b', 'vmid': 101, 'status': 'stopped'},
        ],
        storage: () => ReadCollection(values: const [storage]),
        archives: (guest, pool) =>
            reads.add((guest.node, guest.kind, guest.vmid, pool)),
      );
      await tester.pumpWidget(shell(controller));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      final gaps = find.byKey(const Key('open-backup-job-gaps'));
      await scrollReport(tester, 'backup-schedule-list', gaps);
      await tester.tap(gaps);
      await tester.pumpAndSettle();
      final button = find.text('Check visible backups');
      await scrollReport(tester, 'backup-job-gap-list', button);
      expect(button, findsOneWidget);
      expect(reads, isEmpty);
      final oldTap = tester
          .widget<ListTile>(
            find.ancestor(of: button, matching: find.byType(ListTile)),
          )
          .onTap!;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('VM 101 on node-a'), findsOneWidget);
      expect(reads, [('node-a', 'qemu', 101, 'archive')]);

      await tester.pageBack();
      await tester.pumpAndSettle();
      inventoryHasDuplicate = true;
      await controller.refresh();
      await tester.pumpAndSettle();
      oldTap();
      await tester.pumpAndSettle();
      expect(button, findsNothing);
      expect(find.text('Job gaps'), findsOneWidget);
      expect(reads, hasLength(1));

      await tester.tap(find.byTooltip('Reload job gaps'));
      await tester.pumpAndSettle();
      expect(reportReads, 2);
      expect(button, findsNothing);
      expect(reads, hasLength(1));
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'destination view uses fresh exact storage and drops carried rows after a failed read',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var reads = 0;
      final controller = await openController(
        () => (200, [_job]),
        storage: () {
          reads++;
          if (reads == 2) {
            throw const PveFailure('Storage read failed.', status: 503);
          }
          return ReadCollection(values: [reportedDestination, otherNode]);
        },
      );
      await tester.pumpWidget(shell(controller));
      await tapLauncher(tester);
      await tester.pumpAndSettle();
      final destination = find.byKey(
        const ValueKey('inspect-backup-destination-nightly-job'),
      );
      await scrollReport(tester, 'backup-schedule-list', destination);
      await tester.tap(destination);
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(find.text('DESTINATION / READ ONLY'), findsOneWidget);
      expect(controller.hasCurrentCapacityStorage, isTrue);
      await scrollReport(
        tester,
        'backup-destination-list',
        find.text('Backup content listed'),
      );
      expect(find.text('Storage active'), findsOneWidget);
      expect(find.text('Storage disabled'), findsNothing);
      expect(find.text('node-b'), findsNothing);
      expect(tester.takeException(), isNull);

      final staleRefresh = tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton &&
                  widget.tooltip == 'Refresh storage inventory',
            ),
          )
          .onPressed!;
      await tester.tap(find.byTooltip('Refresh storage inventory'));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(controller.isInventoryFresh, isTrue);
      expect(controller.hasCurrentCapacityStorage, isFalse);
      expect(find.text('Storage active'), findsNothing);
      await scrollReport(
        tester,
        'backup-destination-list',
        find.textContaining('No current storage observation'),
      );
      expect(
        find.textContaining('No current storage observation'),
        findsOneWidget,
      );
      expect(controller.storages.length, 2);

      controller.setForeground(false);
      await tester.pumpAndSettle();
      staleRefresh();
      expect(reads, 2);
      controller.setForeground(true);
      await tester.pumpAndSettle();
      final readsAfterResume = reads;
      staleRefresh();
      await tester.pumpAndSettle();
      expect(reads, readsAfterResume);
      expect(find.text('nightly-job'), findsNothing);
      expect(find.textContaining('Reopen this job'), findsOneWidget);
      expect(find.text('Storage active'), findsNothing);
      controller.setForeground(false);
    },
  );
}
