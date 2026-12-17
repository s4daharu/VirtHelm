import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';

const _profile = ConnectionProfile(
  id: 'fixture-snapshots',
  name: 'Snapshot lab fixture',
  endpoint: 'https://snapshots.invalid:8006',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!offline',
  secret: 'not-a-real-token',
);
const _inventory = 'GET /api2/json/cluster/resources';
const _permissions = 'GET /api2/json/access/permissions';
const _snapshot = GuestSnapshot(name: 'before_change');
const _snapshotRow = {'name': 'before_change'};

enum _Operation {
  delete('DELETE', '', 'delsnapshot', 'VM.Snapshot'),
  rollback('POST', '/rollback', 'rollback', 'VM.Snapshot.Rollback');

  const _Operation(this.method, this.suffix, this.task, this.privilege);
  final String method;
  final String suffix;
  final String task;
  final String privilege;
}

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async =>
      id == _profile.id ? _credentials : null;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

final class _SnapshotServer implements HttpClientAdapter {
  _SnapshotServer(this.kind, this.version, this.operation);

  final String kind;
  final String version;
  final _Operation operation;
  final requests = <String>[];
  final invalid = <String>[];
  final polling = Completer<void>();
  final finishTask = Completer<void>();
  final reconciling = Completer<void>();
  final finishInventory = Completer<void>();
  bool allow = false;
  bool wrongPermissionPath = false;
  bool partialPermissions = false;
  bool pendingSnapshot = false;
  bool invalidSnapshotState = false;
  bool guestRenamed = false;
  bool duplicateNodeAlias = false;
  int? permissionStatus;
  int? snapshotStatus;
  final permissionRead = Completer<void>();
  Completer<void>? holdPermission;
  bool duplicate = false;
  bool statusChanged = false;
  bool holdInventory = false;
  bool loseReply = false;
  bool _closed = false;

  String get _guest => '/api2/json/nodes/lab-a/$kind/101';
  String get snapshots => 'GET $_guest/snapshot';
  String get status => 'GET $_guest/status/current';
  String get submit =>
      '${operation.method} $_guest/snapshot/${_snapshot.name}${operation.suffix}';
  String get upid =>
      'UPID:lab-a:00000001:00000002:68E77800:'
      '${kind == 'qemu' ? 'qm' : 'vz'}${operation.task}:101:fixture@pve:';
  String get task => 'GET /api2/json/nodes/lab-a/tasks/$upid/status';

  Never reject(String request) {
    invalid.add(request);
    throw StateError('Request escaped the snapshot fixture contract');
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = request.uri;
    final key = '${request.method} /${uri.pathSegments.join('/')}';
    final query = switch (key) {
      _permissions => const {'path': '/vms/101'},
      'GET /api2/json/nodes/lab-a/tasks' => const {
        'limit': '20',
        'source': 'all',
      },
      _ => const <String, String>{},
    };
    if (_closed ||
        uri.origin != Uri.parse(_profile.endpoint).origin ||
        request.headers['Authorization'] != _credentials.header ||
        request.headers.keys.any(
          (name) => const {
            'cookie',
            'csrfpreventiontoken',
          }.contains(name.toLowerCase()),
        ) ||
        request.followRedirects ||
        request.maxRedirects != 0 ||
        request.data != null ||
        uri.queryParametersAll.length != query.length ||
        query.entries.any(
          (entry) =>
              !listEquals(uri.queryParametersAll[entry.key], [entry.value]),
        )) {
      reject(key);
    }
    requests.add(key);

    Object? data;
    switch (key) {
      case 'GET /api2/json/version':
        data = {'version': version};
      case _inventory:
        if (holdInventory && requests.contains(submit)) {
          if (!reconciling.isCompleted) reconciling.complete();
          await finishInventory.future;
        }
        data = [
          {'type': 'node', 'node': 'lab-a', 'status': 'online'},
          if (duplicateNodeAlias)
            {'type': 'node', 'node': 'lab-a ', 'status': 'online'},
          {
            'type': kind,
            'node': 'lab-a',
            'vmid': 101,
            'name': guestRenamed ? 'Renamed' : 'Synthetic guest',
            'status': 'stopped',
          },
        ];
      case 'GET /api2/json/nodes/lab-a/storage':
      case 'GET /api2/json/nodes/lab-a/tasks':
        data = const [];
      case _permissions:
        if (!permissionRead.isCompleted) permissionRead.complete();
        await holdPermission?.future;
        if (permissionStatus case final code?) {
          return ResponseBody.fromString('fixture', code);
        }
        data = {
          (wrongPermissionPath ? '/vms/102' : '/vms/101'): {
            operation.privilege: 1,
            if (partialPermissions) 'VM.Audit': 'malformed',
          },
        };
      case _ when key == snapshots:
        if (snapshotStatus case final code?) {
          return ResponseBody.fromString('private-raw-error', code);
        }
        data = [
          {
            ..._snapshotRow,
            if (pendingSnapshot) 'snapstate': 'prepare',
            if (invalidSnapshotState) 'snapstate': false,
          },
          if (duplicate) _snapshotRow,
        ];
      case _ when key == status:
        data = {'status': statusChanged ? 'running' : 'stopped'};
      case _ when allow && key == submit:
        if (loseReply) {
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.receiveTimeout,
          );
        }
        data = upid;
      case _ when allow && key == task:
        if (!polling.isCompleted) polling.complete();
        await finishTask.future;
        data = {'status': 'stopped', 'exitstatus': 'OK'};
      default:
        reject(key);
    }
    return ResponseBody.fromString(
      jsonEncode({'data': data}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) => _closed = true;

  void release() {
    if (holdPermission case final gate? when !gate.isCompleted) {
      gate.complete();
    }
    if (!finishTask.isCompleted) finishTask.complete();
    if (!finishInventory.isCompleted) finishInventory.complete();
  }
}

Future<AppController> _open(_SnapshotServer server) async {
  SharedPreferences.setMockInitialValues({});
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(_profile, _credentials);
  await repo.setActive(_profile.id);
  final controller = AppController(
    repository: repo,
    gatewayFactory: (profile, credentials) => DioPveGateway(
      profile,
      credentials,
      http: Dio()..httpClientAdapter = server,
      retryWait: (_) async => fail('Snapshot fixture expected no retry'),
    ),
  );
  addTearDown(() {
    controller.dispose();
    server.release();
    expect(server.invalid, isEmpty);
  });
  await controller.initialize();
  expect(controller.active?.lastServerVersion, server.version);
  expect(controller.isInventoryWriteSafe, isTrue);
  return controller;
}

Future<void> _run(AppController controller, _Operation operation) {
  final call = switch (operation) {
    _Operation.delete => controller.runGuestSnapshotDelete,
    _Operation.rollback => controller.runGuestSnapshotRollback,
  };
  return call(
    controller.inventory!.guests.single,
    _snapshot,
    profileId: _profile.id,
    generation: controller.connectionGeneration,
  );
}

GuestSnapshotScope _reviewScope(AppController controller) =>
    controller.guestSnapshotScope(
      profileId: _profile.id,
      generation: controller.connectionGeneration,
      guest: controller.inventory!.guests.single,
    )!;

Future<void> _create(AppController controller, String name) =>
    controller.runGuestSnapshotCreate(
      controller.inventory!.guests.single,
      GuestSnapshotCreateRequest(name: name),
      profileId: _profile.id,
      generation: controller.connectionGeneration,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'snapshot skips final reads if its reservation listener backgrounds the app',
    () async {
      final server = _SnapshotServer('qemu', '9.2.0', _Operation.delete);
      final controller = await _open(server);
      final guest = controller.inventory!.guests.single;
      final readiness = await controller.inspectGuestSnapshotCreateReadiness(
        _reviewScope(controller),
      );
      expect(readiness?.blocker, isNull);
      final start = server.requests.length;
      var backgrounded = false;
      controller.addListener(() {
        if (!backgrounded && controller.isGuestActionBlocked(guest)) {
          backgrounded = true;
          controller.setForeground(false);
        }
      });

      await expectLater(
        _create(controller, 'approved_snapshot'),
        throwsA(isA<PveFailure>()),
      );
      expect(backgrounded, isTrue);
      expect(server.requests.skip(start), isEmpty);
      expect(controller.tasks, isEmpty);
      expect(controller.isGuestActionBlocked(guest), isFalse);
    },
  );

  test('snapshot stops staged reads after leaving the guest page', () async {
    final server = _SnapshotServer('qemu', '9.2.0', _Operation.delete)
      ..holdPermission = Completer<void>();
    final controller = await _open(server);
    final guest = controller.inventory!.guests.single;
    final start = server.requests.length;
    var isOpen = true;

    final result = controller.runGuestSnapshotCreate(
      guest,
      const GuestSnapshotCreateRequest(name: 'before_change'),
      profileId: _profile.id,
      generation: controller.connectionGeneration,
      isOpen: () => isOpen,
    );
    await server.permissionRead.future.timeout(const Duration(seconds: 4));
    isOpen = false;
    server.holdPermission!.complete();
    await expectLater(result, throwsA(isA<PveFailure>()));
    expect(server.requests.skip(start), [_inventory, _permissions]);
    expect(controller.tasks, isEmpty);
    expect(controller.isGuestActionBlocked(guest), isFalse);
  });

  test(
    'snapshot list denial distinguishes VM.Audit from VM.Snapshot',
    () async {
      final server = _SnapshotServer('lxc', '9.2.0', _Operation.delete)
        ..snapshotStatus = 403;
      final controller = await _open(server);
      final start = server.requests.length;
      final report = await controller.inspectGuestSnapshotCreateReadiness(
        _reviewScope(controller),
      );
      expect(report?.blocker, contains('VM.Audit'));
      expect(report?.blocker, isNot(contains('private-raw-error')));
      expect(report?.blocker, isNot(contains('VM.Snapshot')));
      expect(server.requests.skip(start), [_permissions, server.snapshots]);
      expect(controller.tasks, isEmpty);
    },
  );

  test(
    'snapshot approval does not follow a renamed guest after the preview',
    () async {
      final server = _SnapshotServer('qemu', '9.2.0', _Operation.delete);
      final controller = await _open(server);
      final report = await controller.inspectGuestSnapshotCreateReadiness(
        _reviewScope(controller),
      );
      expect(report?.blocker, isNull);
      final start = server.requests.length;
      server.guestRenamed = true;
      await expectLater(
        _create(controller, 'fresh_name'),
        throwsA(isA<PveFailure>()),
      );
      expect(server.requests.skip(start), [_inventory]);
      expect(controller.tasks, isEmpty);
    },
  );

  test(
    'snapshot readiness treats localhost and padded duplicate nodes as unverified addresses',
    () async {
      final server = _SnapshotServer('qemu', '9.2.0', _Operation.delete);
      final controller = await _open(server);
      final original = controller.inventory!;
      final start = server.requests.length;
      controller.inventory = Inventory.fromResources([
        {'type': 'node', 'node': 'localhost', 'status': 'online'},
        {
          'type': 'qemu',
          'node': 'localhost',
          'vmid': 101,
          'name': 'Synthetic guest',
          'status': 'stopped',
        },
      ]);
      final denied = await controller.inspectGuestSnapshotCreateReadiness(
        _reviewScope(controller),
      );
      expect(denied?.blocker, contains('node'));
      await expectLater(
        _create(controller, 'fresh_name'),
        throwsA(isA<PveFailure>()),
      );
      expect(server.requests.skip(start), isEmpty);

      controller.inventory = original;
      final ready = await controller.inspectGuestSnapshotCreateReadiness(
        _reviewScope(controller),
      );
      expect(ready?.blocker, isNull);
      server.duplicateNodeAlias = true;
      final postReview = server.requests.length;
      await expectLater(
        _create(controller, 'fresh_name'),
        throwsA(isA<PveFailure>()),
      );
      expect(server.requests.skip(postReview), [_inventory]);
      expect(controller.tasks, isEmpty);
    },
  );

  for (final (version, kind) in [('8.4.0', 'qemu'), ('9.2.0', 'lxc')]) {
    test(
      '$kind snapshot readiness checks names locally after two exact GETs',
      () async {
        final server = _SnapshotServer(kind, version, _Operation.delete);
        final controller = await _open(server);
        final start = server.requests.length;
        final report = (await controller.inspectGuestSnapshotCreateReadiness(
          _reviewScope(controller),
        ))!;
        expect(report.blocker, isNull);
        expect(report.nameConflict('before_change'), isNotNull);
        expect(report.nameConflict('Before_change'), isNull);
        expect(report.nameConflict('fresh_name'), isNull);
        expect(server.requests.skip(start), [_permissions, server.snapshots]);
        expect(
          controller.isGuestActionBlocked(controller.inventory!.guests.single),
          isFalse,
        );
        expect(controller.tasks, isEmpty);
      },
    );
  }

  for (final issue in [
    'wrong path',
    'partial permissions',
    'duplicate',
    'pending',
    'unreadable state',
  ]) {
    test('snapshot creation blocks $issue before and after approval', () async {
      final server = _SnapshotServer('qemu', '9.2.0', _Operation.delete)
        ..wrongPermissionPath = issue == 'wrong path'
        ..partialPermissions = issue == 'partial permissions'
        ..duplicate = issue == 'duplicate'
        ..pendingSnapshot = issue == 'pending'
        ..invalidSnapshotState = issue == 'unreadable state';
      final controller = await _open(server);
      final start = server.requests.length;
      final access = issue == 'wrong path' || issue == 'partial permissions';
      final report = (await controller.inspectGuestSnapshotCreateReadiness(
        _reviewScope(controller),
      ))!;
      expect(
        report.blocker,
        contains(
          access
              ? 'VM.Snapshot'
              : issue == 'pending' || issue == 'unreadable state'
              ? 'pending'
              : 'incomplete',
        ),
      );
      expect(server.requests.skip(start), [
        _permissions,
        if (!access) server.snapshots,
      ]);
      await expectLater(
        _create(controller, 'fresh_name'),
        throwsA(isA<PveFailure>()),
      );
      expect(server.requests.skip(start), [
        _permissions,
        if (!access) server.snapshots,
        _inventory,
        _permissions,
        if (!access) server.snapshots,
      ]);
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isFalse,
      );
      expect(controller.tasks, isEmpty);
    });
  }

  for (final change in ['canceled', 'background', 'authentication']) {
    test('snapshot readiness drops pending evidence after $change', () async {
      final server = _SnapshotServer('qemu', '8.4.0', _Operation.delete)
        ..holdPermission = Completer<void>();
      final controller = await _open(server);
      final start = server.requests.length;
      var open = true;
      final result = controller.inspectGuestSnapshotCreateReadiness(
        _reviewScope(controller),
        isOpen: () => open,
      );
      await server.permissionRead.future.timeout(const Duration(seconds: 4));
      switch (change) {
        case 'canceled':
          open = false;
        case 'background':
          controller.setForeground(false);
        case 'authentication':
          server.permissionStatus = 401;
      }
      server.holdPermission!.complete();
      expect(await result, isNull);
      expect(server.requests.skip(start), [_permissions]);
      if (change == 'authentication') {
        expect(controller.isInventoryWriteSafe, isFalse);
      }
    });
  }

  test(
    'reserved and unsupported snapshot names do not begin final reads',
    () async {
      for (final (kind, name) in [
        ('qemu', 'PENDING'),
        ('lxc', 'vzdump'),
        ('qemu', 'a'),
        ('lxc', '7change'),
        ('qemu', 'A' * 41),
      ]) {
        final server = _SnapshotServer(kind, '9.2.0', _Operation.delete);
        final controller = await _open(server);
        final start = server.requests.length;
        await expectLater(
          _create(controller, name),
          throwsA(isA<PveFailure>()),
        );
        expect(server.requests.skip(start), isEmpty);
      }
    },
  );

  for (final (version, kind) in [
    ('8.4.0', 'qemu'),
    ('9.2.0', 'lxc'),
    ('9.2.0', 'qemu'),
    ('8.4.0', 'lxc'),
  ]) {
    for (final operation in _Operation.values) {
      test(
        'synthetic $version $kind ${operation.name} checks exact target and task',
        () async {
          final server = _SnapshotServer(kind, version, operation)
            ..allow = true
            ..holdInventory = true;
          final controller = await _open(server);
          final offset = server.requests.length;
          final settled = Completer<void>();
          controller.addListener(() {
            if (server.finishInventory.isCompleted &&
                !settled.isCompleted &&
                !controller.isGuestActionBlocked(
                  controller.inventory!.guests.single,
                )) {
              settled.complete();
            }
          });

          await _run(controller, operation);
          await server.polling.future.timeout(const Duration(seconds: 4));
          expect(server.requests.skip(offset), [
            _inventory,
            _permissions,
            server.snapshots,
            server.status,
            server.submit,
            server.task,
          ]);
          expect(controller.tasks.single.upid, server.upid);
          expect(controller.tasks.single.outcome, OperationOutcome.running);
          expect(
            controller.isGuestActionBlocked(
              controller.inventory!.guests.single,
            ),
            isTrue,
          );

          server.finishTask.complete();
          await server.reconciling.future.timeout(const Duration(seconds: 4));
          expect(controller.tasks.single.outcome, OperationOutcome.succeeded);
          expect(
            controller.isGuestActionBlocked(
              controller.inventory!.guests.single,
            ),
            isTrue,
          );
          server.finishInventory.complete();
          await settled.future.timeout(const Duration(seconds: 4));
          expect(
            server.requests.where((request) => request == server.submit),
            hasLength(1),
          );
        },
      );
    }
  }

  test(
    'snapshot guard stops at mismatched ACL, duplicate snapshot, or stale live state',
    () async {
      final server = _SnapshotServer('qemu', '9.2.0', _Operation.rollback)
        ..wrongPermissionPath = true;
      final controller = await _open(server);
      final denied = server.requests.length;
      await expectLater(
        _run(controller, server.operation),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
      );
      expect(server.requests.skip(denied), [_inventory, _permissions]);

      server.wrongPermissionPath = false;
      server.duplicate = true;
      final duplicate = server.requests.length;
      await expectLater(
        _run(controller, server.operation),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.message,
            'message',
            contains('incomplete'),
          ),
        ),
      );
      expect(server.requests.skip(duplicate), [
        _inventory,
        _permissions,
        server.snapshots,
      ]);

      server.duplicate = false;
      server.statusChanged = true;
      final stale = server.requests.length;
      await expectLater(
        _run(controller, server.operation),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.message,
            'message',
            contains('state changed'),
          ),
        ),
      );
      expect(server.requests.skip(stale), [
        _inventory,
        _permissions,
        server.snapshots,
        server.status,
      ]);
      expect(controller.tasks, isEmpty);
    },
  );

  test(
    'lost deletion response does not replay after inventory refresh',
    () async {
      final server = _SnapshotServer('lxc', '8.4.0', _Operation.delete)
        ..allow = true
        ..loseReply = true;
      final controller = await _open(server);
      final ambiguous = isA<PveFailure>().having(
        (e) => e.mayHaveExecuted,
        'ambiguous outcome',
        isTrue,
      );
      await expectLater(_run(controller, server.operation), throwsA(ambiguous));
      expect(controller.tasks, isEmpty);
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isTrue,
      );
      await controller.refresh();
      final offset = server.requests.length;
      await expectLater(_run(controller, server.operation), throwsA(ambiguous));
      expect(server.requests.length, offset);
      expect(
        server.requests.where((request) => request == server.submit),
        hasLength(1),
      );
    },
  );
}
