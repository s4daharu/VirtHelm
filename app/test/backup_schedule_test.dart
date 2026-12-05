import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/backup_schedule.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/shell.dart';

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

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;

  @override
  Future<void> store(String id, ApiCredentials credentials) async {}

  @override
  Future<void> remove(String id) async {}
}

class _UiGateway implements PveGateway, BackupScheduleGateway {
  _UiGateway(this.schedules);

  final FutureOr<(int, Object?)> Function() schedules;

  @override
  Future<String> version() async => '9.2.0';

  @override
  Future<Inventory> inventory() async => Inventory.fromResources([
    {'type': 'node', 'node': 'node-a', 'status': 'online'},
  ]);

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async => ReadCollection(values: const []);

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
    return BackupScheduleInventory.fromRows(
      payload as List,
      fetchedAt: DateTime.utc(2026, 12, 5),
    );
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

  Future<AppController> openController(
    FutureOr<(int, Object?)> Function() schedules,
  ) async {
    final repo = ProfileRepository(
      await SharedPreferences.getInstance(),
      _Vault(),
    );
    await repo.save(_profile, _credentials);
    final controller = AppController(
      repository: repo,
      gatewayFactory: (_, _) => _UiGateway(schedules),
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

  Widget shell(AppController controller) => MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: const TextScaler.linear(2)),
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
}
