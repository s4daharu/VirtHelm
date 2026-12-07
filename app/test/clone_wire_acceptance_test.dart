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
  id: 'fixture-clone',
  name: 'Clone lab fixture',
  endpoint: 'https://clone.invalid:8006',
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

final class _CloneServer implements HttpClientAdapter {
  _CloneServer(this.kind, this.version);

  final String kind;
  final String version;
  final requests = <String>[];
  final invalid = <String>[];
  final polling = Completer<void>();
  final finishTask = Completer<void>();
  final reconciling = Completer<void>();
  final finishInventory = Completer<void>();
  bool allow = false;
  bool wrongPermissionPath = false;
  bool occupied = false;
  String? mismatch;
  final permissionPaths = <String>[];
  bool holdInventory = false;
  bool loseReply = false;
  bool _closed = false;

  String get _guest => '/api2/json/nodes/lab-a/$kind/101';
  String get nextId => 'GET /api2/json/cluster/nextid';
  String get submit => 'POST $_guest/clone';
  String get upid =>
      'UPID:lab-a:00000001:00000002:68E77800:'
      '${kind == 'qemu' ? 'qmclone' : 'vzclone'}:101:fixture@pve:';
  String get task => 'GET /api2/json/nodes/lab-a/tasks/$upid/status';

  Never reject(String request) {
    invalid.add(request);
    throw StateError('Request escaped the clone fixture contract');
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = request.uri;
    final key = '${request.method} /${uri.pathSegments.join('/')}';
    final path = uri.queryParameters['path'];
    final query = switch (key) {
      _permissions when path == '/vms/101' => const {'path': '/vms/101'},
      _permissions when path == '/vms/901' => const {'path': '/vms/901'},
      _permissions => reject(key),
      _ when key == nextId => const {'vmid': '901'},
      'GET /api2/json/nodes/lab-a/tasks' => const {
        'limit': '20',
        'source': 'all',
      },
      _ => const <String, String>{},
    };
    final body = <String, Object>{
      'newid': 901,
      'full': 1,
      (kind == 'qemu' ? 'name' : 'hostname'): 'clone-copy',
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
    if (key == _permissions) permissionPaths.add(path!);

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
            'status': 'stopped',
            'template': 1,
          },
          if (finishInventory.isCompleted && requests.contains(submit))
            {
              'type': kind,
              'node': 'lab-a',
              'vmid': 901,
              'name': 'clone-copy',
              'status': 'stopped',
            },
        ];
      case 'GET /api2/json/nodes/lab-a/storage':
      case 'GET /api2/json/nodes/lab-a/tasks':
        data = const [];
      case _permissions:
        data = path == '/vms/101'
            ? {
                '/vms/101': {'VM.Clone': 1},
              }
            : {
                (wrongPermissionPath ? '/vms/902' : '/vms/901'): {
                  'VM.Allocate': 1,
                },
              };
      case _ when key == nextId:
        data = occupied ? 902 : 901;
      case _ when allow && key == submit:
        if (loseReply) {
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.receiveTimeout,
          );
        }
        data = switch (mismatch) {
          'destination ID' => upid.replaceFirst(':101:', ':901:'),
          'wrong node' => upid.replaceFirst(':lab-a:', ':other-lab:'),
          'wrong worker' => upid.replaceFirst(':vzclone:', ':qmclone:'),
          'malformed task' => 'UPID:lab-a:invalid',
          _ => upid,
        };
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
    if (!finishTask.isCompleted) finishTask.complete();
    if (!finishInventory.isCompleted) finishInventory.complete();
  }
}

Future<AppController> _open(_CloneServer server) async {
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
      retryWait: (_) async => fail('Clone fixture expected no retry'),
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

Future<void> _run(AppController controller) => controller.runTemplateClone(
  controller.inventory!.guests.firstWhere((guest) => guest.vmid == 101),
  const GuestCloneRequest(newVmid: 901, name: 'clone-copy'),
  profileId: _profile.id,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final version in ['8.4.0', '9.2.0']) {
    for (final kind in ['qemu', 'lxc']) {
      test(
        'synthetic $version $kind tracks only the source clone task',
        () async {
          final server = _CloneServer(kind, version)
            ..allow = true
            ..holdInventory = true;
          final controller = await _open(server);
          final offset = server.requests.length;
          final settled = Completer<void>();
          controller.addListener(() {
            if (!settled.isCompleted &&
                controller.inventory?.guests.any(
                      (guest) => guest.vmid == 901,
                    ) ==
                    true &&
                !controller.isProvisioningTargetBlocked(kind, 'lab-a', 901)) {
              settled.complete();
            }
          });
          await _run(controller);
          await server.polling.future.timeout(const Duration(seconds: 4));
          expect(server.requests.skip(offset), [
            _inventory,
            _permissions,
            _permissions,
            server.nextId,
            server.submit,
            server.task,
          ]);
          expect(server.permissionPaths, ['/vms/101', '/vms/901']);
          expect(controller.tasks.single.upid, server.upid);
          expect(controller.tasks.single.outcome, OperationOutcome.running);
          expect(
            controller.isGuestActionBlocked(
              controller.inventory!.guests.single,
            ),
            isTrue,
          );
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-a', 901),
            isTrue,
          );
          server.finishTask.complete();
          await server.reconciling.future.timeout(const Duration(seconds: 4));
          expect(controller.tasks.single.outcome, OperationOutcome.succeeded);
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-a', 901),
            isTrue,
          );
          server.finishInventory.complete();
          await settled.future.timeout(const Duration(seconds: 4));
          expect(
            controller.isGuestActionBlocked(
              controller.inventory!.guests.firstWhere(
                (guest) => guest.vmid == 101,
              ),
            ),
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
    'wrong destination ACL and unconfirmed VMID stop clone before submission',
    () async {
      final server = _CloneServer('qemu', '9.2.0')..wrongPermissionPath = true;
      final controller = await _open(server);
      var offset = server.requests.length;
      await expectLater(
        _run(controller),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
      );
      expect(server.requests.skip(offset), [
        _inventory,
        _permissions,
        _permissions,
      ]);
      server.wrongPermissionPath = false;
      server.occupied = true;
      offset = server.requests.length;
      await expectLater(
        _run(controller),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.message,
            'message',
            contains('could not be confirmed'),
          ),
        ),
      );
      expect(server.requests.skip(offset), [
        _inventory,
        _permissions,
        _permissions,
        server.nextId,
      ]);
      expect(controller.tasks, isEmpty);
      expect(
        controller.isProvisioningTargetBlocked('qemu', 'lab-a', 901),
        isFalse,
      );
    },
  );

  for (final failure in [
    'destination ID',
    'wrong node',
    'wrong worker',
    'malformed task',
    'timeout',
  ]) {
    test('clone $failure remains unknown', () async {
      final server = _CloneServer('lxc', '8.4.0')
        ..allow = true
        ..loseReply = failure == 'timeout'
        ..mismatch = failure;
      final controller = await _open(server);
      final unknown = isA<PveFailure>().having(
        (e) => e.mayHaveExecuted,
        'mayHaveExecuted',
        isTrue,
      );
      await expectLater(_run(controller), throwsA(unknown));
      expect(controller.tasks, isEmpty);
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isTrue,
      );
      expect(
        controller.isProvisioningTargetBlocked('lxc', 'lab-a', 901),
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
    });
  }
}
