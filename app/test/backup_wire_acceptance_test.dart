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
  id: 'fixture-backup',
  name: 'Backup lab fixture',
  endpoint: 'https://backup.invalid:8006',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!offline',
  secret: 'not-a-real-token',
);
const _inventory = 'GET /api2/json/cluster/resources';
const _permissions = 'GET /api2/json/access/permissions';

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async =>
      id == _profile.id ? _credentials : null;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<void> remove(String id) async {}
}

final class _BackupServer implements HttpClientAdapter {
  _BackupServer(this.kind, this.version);

  final String kind;
  final String version;
  final requests = <String>[];
  final invalid = <String>[];
  final permissionPaths = <String>[];
  final polling = Completer<void>();
  final finishTask = Completer<void>();
  final reconciling = Completer<void>();
  final finishInventory = Completer<void>();
  bool allow = false;
  bool wrongGuestPath = false;
  bool wrongStoragePath = false;
  bool disputedStorage = false;
  bool badUpid = false;
  bool taskFails = false;
  bool statusChanged = false;
  bool holdInventory = false;
  bool loseReply = false;
  bool _closed = false;

  String get _guest => '/api2/json/nodes/lab-a/$kind/101';
  String get storage => 'GET /api2/json/nodes/lab-a/storage';
  String get guestState => kind == 'qemu' ? 'running' : 'stopped';
  String get status => 'GET $_guest/status/current';
  String get submit => 'POST /api2/json/nodes/lab-a/vzdump';
  String get upid =>
      'UPID:lab-a:00000001:00000002:68E77800:'
      'vzdump:101:fixture@pve:';
  String get task => 'GET /api2/json/nodes/lab-a/tasks/$upid/status';

  Never reject(String request) {
    invalid.add(request);
    throw StateError('Request escaped the backup fixture contract');
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = request.uri;
    final key = '${request.method} /${uri.pathSegments.join('/')}';
    final permissionPath = uri.queryParameters['path'];
    final query = switch (key) {
      _permissions when permissionPath == '/vms/101' => const {
        'path': '/vms/101',
      },
      _permissions when permissionPath == '/storage/vault' => const {
        'path': '/storage/vault',
      },
      _permissions => reject(key),
      'GET /api2/json/nodes/lab-a/tasks' => const {
        'limit': '20',
        'source': 'all',
      },
      _ => const <String, String>{},
    };
    final body = <String, Object>{
      'vmid': 101,
      'storage': 'vault',
      'mode': 'snapshot',
    };
    bool payloadMatches() => key == submit
        ? request.data is Map && mapEquals(request.data as Map, body)
        : request.data == null;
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
        !payloadMatches() ||
        uri.queryParametersAll.length != query.length ||
        query.entries.any(
          (entry) =>
              !listEquals(uri.queryParametersAll[entry.key], [entry.value]),
        )) {
      reject(key);
    }
    requests.add(key);
    if (key == _permissions) permissionPaths.add(permissionPath!);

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
          {
            'type': kind,
            'node': 'lab-a',
            'vmid': 101,
            'name': 'Synthetic guest',
            'status': guestState,
          },
        ];
      case _ when key == storage:
        data = [
          {
            'storage': 'vault',
            'type': 'dir',
            'active': 1,
            'enabled': 1,
            'content': 'backup',
          },
          if (disputedStorage)
            {
              'storage': 'vault',
              'node': 'lab-b',
              'type': 'dir',
              'active': 1,
              'enabled': 1,
              'content': 'backup',
            },
        ];
      case 'GET /api2/json/nodes/lab-a/tasks':
        data = const [];
      case _permissions:
        data = permissionPath == '/vms/101'
            ? {
                (wrongGuestPath ? '/vms/102' : '/vms/101'): {'VM.Backup': 1},
              }
            : {
                (wrongStoragePath ? '/storage/other' : '/storage/vault'): {
                  'Datastore.AllocateSpace': 1,
                },
              };
      case _ when key == status:
        data = {'status': statusChanged ? 'paused' : guestState};
      case _ when allow && key == submit:
        if (loseReply) {
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.receiveTimeout,
          );
        }
        data = badUpid ? upid.replaceFirst(':101:', ':102:') : upid;
      case _ when allow && key == task:
        if (!polling.isCompleted) polling.complete();
        await finishTask.future;
        data = {
          'status': 'stopped',
          'exitstatus': taskFails ? 'fixture failure' : 'OK',
        };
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
    if (!finishTask.isCompleted) finishTask.complete();
    if (!finishInventory.isCompleted) finishInventory.complete();
  }
}

Future<AppController> _open(_BackupServer server) async {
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
      retryWait: (_) async => fail('Backup fixture expected no retry'),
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

Future<void> _run(AppController controller) => controller.runGuestBackup(
  controller.inventory!.guests.single,
  const GuestBackupRequest(storage: 'vault'),
  profileId: _profile.id,
  generation: controller.connectionGeneration,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final version in ['8.4.0', '9.2.0']) {
    for (final kind in ['qemu', 'lxc']) {
      test(
        'synthetic $version $kind backup locks until terminal task and inventory',
        () async {
          final server = _BackupServer(kind, version)
            ..allow = true
            ..holdInventory = true
            ..taskFails = kind == 'lxc' && version == '8.4.0';
          final controller = await _open(server);
          final offset = server.requests.length;
          final settled = Completer<void>();
          controller.addListener(() {
            final guest = controller.inventory?.guests.singleOrNull;
            if (!settled.isCompleted &&
                server.finishInventory.isCompleted &&
                guest != null &&
                !controller.isGuestActionBlocked(guest)) {
              settled.complete();
            }
          });

          await _run(controller);
          await server.polling.future.timeout(const Duration(seconds: 4));
          expect(server.requests.skip(offset), [
            _inventory,
            _permissions,
            server.storage,
            _permissions,
            server.status,
            server.submit,
            server.task,
          ]);
          expect(server.permissionPaths, ['/vms/101', '/storage/vault']);
          expect(controller.tasks.single.outcome, OperationOutcome.running);
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-a', 101),
            isTrue,
          );
          await expectLater(_run(controller), throwsA(isA<PveFailure>()));

          server.finishTask.complete();
          await server.reconciling.future.timeout(const Duration(seconds: 4));
          expect(
            controller.tasks.single.outcome,
            server.taskFails
                ? OperationOutcome.failed
                : OperationOutcome.succeeded,
          );
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-a', 101),
            isTrue,
          );
          server.finishInventory.complete();
          await settled.future.timeout(const Duration(seconds: 4));
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-a', 101),
            isFalse,
          );
          expect(
            server.requests.where((key) => key == server.submit),
            hasLength(1),
          );
        },
      );
    }
  }

  test(
    'backup preflight denies disputed pools, wrong ACL paths and stale status',
    () async {
      final server = _BackupServer('qemu', '9.2.0')..wrongGuestPath = true;
      final controller = await _open(server);
      final denied = isA<PveFailure>().having((e) => e.status, 'status', 403);
      var offset = server.requests.length;
      await expectLater(_run(controller), throwsA(denied));
      expect(server.requests.skip(offset), [_inventory, _permissions]);

      server.wrongGuestPath = false;
      server.disputedStorage = true;
      offset = server.requests.length;
      await expectLater(
        _run(controller),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.message,
            'message',
            contains('not active and backup-capable'),
          ),
        ),
      );
      expect(server.requests.skip(offset), [
        _inventory,
        _permissions,
        server.storage,
      ]);

      server.disputedStorage = false;
      server.wrongStoragePath = true;
      offset = server.requests.length;
      await expectLater(_run(controller), throwsA(denied));
      expect(server.requests.skip(offset), [
        _inventory,
        _permissions,
        server.storage,
        _permissions,
      ]);

      server.wrongStoragePath = false;
      server.statusChanged = true;
      offset = server.requests.length;
      await expectLater(
        _run(controller),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.message,
            'message',
            contains('state changed'),
          ),
        ),
      );
      expect(server.requests.skip(offset), [
        _inventory,
        _permissions,
        server.storage,
        _permissions,
        server.status,
      ]);
      expect(controller.tasks, isEmpty);
      expect(
        controller.isProvisioningTargetBlocked('qemu', 'lab-a', 101),
        isFalse,
      );
    },
  );

  for (final loseReply in [true, false]) {
    test(
      'ambiguous backup ${loseReply ? 'timeout' : 'wrong UPID'} is not replayed',
      () async {
        final server = _BackupServer('lxc', '8.4.0')
          ..allow = true
          ..loseReply = loseReply
          ..badUpid = !loseReply;
        final controller = await _open(server);
        final unknown = isA<PveFailure>().having(
          (e) => e.mayHaveExecuted,
          'mayHaveExecuted',
          isTrue,
        );
        await expectLater(_run(controller), throwsA(unknown));
        expect(controller.tasks, isEmpty);
        expect(
          controller.isProvisioningTargetBlocked('lxc', 'lab-a', 101),
          isTrue,
        );
        await controller.refresh();
        final offset = server.requests.length;
        await expectLater(_run(controller), throwsA(unknown));
        expect(server.requests.length, offset);
        expect(
          server.requests.where((key) => key == server.submit),
          hasLength(1),
        );
      },
    );
  }
}
