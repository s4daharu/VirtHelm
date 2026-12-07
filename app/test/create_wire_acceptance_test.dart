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
  id: 'fixture-create',
  name: 'Provisioning lab fixture',
  endpoint: 'https://provisioning.invalid:8006',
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

final class _CreateServer implements HttpClientAdapter {
  _CreateServer(this.kind, this.version);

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
  bool wrongTemplatePath = false;
  bool disputedPool = false;
  bool badTask = false;
  final permissionPaths = <String>[];
  bool holdInventory = false;
  bool loseReply = false;
  bool _closed = false;

  String get storage => 'GET /api2/json/nodes/lab-a/storage';
  String get templates => 'GET /api2/json/nodes/lab-a/storage/images/content';
  String get nextId => 'GET /api2/json/cluster/nextid';
  String get submit => 'POST /api2/json/nodes/lab-a/$kind';
  String get upid =>
      'UPID:lab-a:00000001:00000002:68E77800:'
      '${kind == 'qemu' ? 'qmcreate' : 'vzcreate'}:901:fixture@pve:';
  String get task => 'GET /api2/json/nodes/lab-a/tasks/$upid/status';

  Never reject(String request) {
    invalid.add(request);
    throw StateError('Request escaped the provisioning fixture contract');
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
      _permissions when path == '/vms/901' => const {'path': '/vms/901'},
      _permissions when kind == 'lxc' && path == '/storage/rootpool' => const {
        'path': '/storage/rootpool',
      },
      _permissions when kind == 'lxc' && path == '/storage/images' => const {
        'path': '/storage/images',
      },
      _permissions => reject(key),
      _ when kind == 'lxc' && key == templates => const {'content': 'vztmpl'},
      _ when key == nextId => const {'vmid': '901'},
      'GET /api2/json/nodes/lab-a/tasks' => const {
        'limit': '20',
        'source': 'all',
      },
      _ => const <String, String>{},
    };
    final body = <String, Object>{
      'vmid': 901,
      'cores': 2,
      'memory': 512,
      'onboot': 0,
      (kind == 'qemu' ? 'name' : 'hostname'): 'fixture-new',
      if (kind == 'lxc') ...{
        'ostemplate': 'images:vztmpl/debian-13.tar.zst',
        'storage': 'rootpool',
        'unprivileged': 1,
      },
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
          if (finishInventory.isCompleted && requests.contains(submit))
            {
              'type': kind,
              'node': 'lab-a',
              'vmid': 901,
              'name': 'fixture-new',
              'status': 'stopped',
            },
        ];
      case _ when key == storage:
        data = [
          {
            'storage': 'rootpool',
            'type': 'dir',
            'active': 1,
            'enabled': 1,
            'content': 'rootdir',
          },
          {
            'storage': 'images',
            'type': 'dir',
            'active': 1,
            'enabled': 1,
            'content': 'vztmpl',
          },
          if (disputedPool)
            {
              'storage': 'rootpool',
              'node': 'other-lab',
              'type': 'dir',
              'active': 1,
              'enabled': 1,
              'content': 'rootdir',
            },
        ];
      case _ when kind == 'lxc' && key == templates:
        data = [
          {'volid': 'images:vztmpl/debian-13.tar.zst', 'content': 'vztmpl'},
        ];
      case 'GET /api2/json/nodes/lab-a/tasks':
        data = const [];
      case _permissions:
        data = switch (path) {
          '/storage/rootpool' => {
            '/storage/rootpool': {'Datastore.AllocateSpace': 1},
          },
          '/storage/images' => {
            (wrongTemplatePath ? '/storage/other' : '/storage/images'): {
              'Datastore.Audit': 1,
            },
          },
          _ => {
            (wrongPermissionPath ? '/vms/902' : '/vms/901'): {
              'VM.Allocate': 1,
              'VM.Config.CPU': 1,
              'VM.Config.Memory': 1,
              'VM.Config.Options': 1,
              if (kind == 'lxc') 'VM.Config.Network': 1,
            },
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
        data = badTask ? upid.replaceFirst(':901:', ':902:') : upid;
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

Future<AppController> _open(_CreateServer server) async {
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
      retryWait: (_) async => fail('Provisioning fixture expected no retry'),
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

Future<void> _run(AppController controller, String kind) {
  final generation = controller.connectionGeneration;
  return kind == 'qemu'
      ? controller.runQemuCreate(
          const QemuCreateRequest(
            node: 'lab-a',
            vmid: 901,
            name: 'fixture-new',
            cores: 2,
            memoryMiB: 512,
          ),
          profileId: _profile.id,
          generation: generation,
        )
      : controller.runLxcCreate(
          const LxcCreateRequest(
            node: 'lab-a',
            vmid: 901,
            hostname: 'fixture-new',
            cores: 2,
            memoryMiB: 512,
            rootfsStorage: 'rootpool',
            templateVolid: 'images:vztmpl/debian-13.tar.zst',
          ),
          profileId: _profile.id,
          generation: generation,
        );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final version in ['8.4.0', '9.2.0']) {
    for (final kind in ['qemu', 'lxc']) {
      test(
        'synthetic $version $kind create confirms the new guest after task',
        () async {
          final server = _CreateServer(kind, version)
            ..allow = true
            ..holdInventory = true;
          final controller = await _open(server);
          final offset = server.requests.length;
          final settled = Completer<void>();
          controller.addListener(() {
            if (!settled.isCompleted &&
                controller.inventory?.guests.singleOrNull?.vmid == 901 &&
                !controller.isProvisioningTargetBlocked(kind, 'lab-a', 901)) {
              settled.complete();
            }
          });
          await _run(controller, kind);
          await server.polling.future.timeout(const Duration(seconds: 4));
          expect(server.requests.skip(offset), [
            _inventory,
            if (kind == 'lxc') ...[server.storage, server.templates],
            _permissions,
            if (kind == 'lxc') ...[_permissions, _permissions],
            server.nextId,
            server.submit,
            server.task,
          ]);
          expect(server.permissionPaths, [
            '/vms/901',
            if (kind == 'lxc') ...['/storage/rootpool', '/storage/images'],
          ]);
          expect(controller.tasks.single.outcome, OperationOutcome.running);
          expect(controller.inventory!.guests, isEmpty);
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-a', 901),
            isTrue,
          );
          server.finishTask.complete();
          await server.reconciling.future.timeout(const Duration(seconds: 4));
          expect(controller.tasks.single.outcome, OperationOutcome.succeeded);
          expect(controller.inventory!.guests, isEmpty);
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-a', 901),
            isTrue,
          );
          server.finishInventory.complete();
          await settled.future.timeout(const Duration(seconds: 4));
          expect(controller.inventory!.guests.single.kind, kind);
          expect(
            server.requests.where((key) => key == server.submit),
            hasLength(1),
          );
        },
      );
    }
  }

  test(
    'QEMU create refuses the wrong destination ACL and unconfirmed VMID',
    () async {
      final server = _CreateServer('qemu', '9.2.0')..wrongPermissionPath = true;
      final controller = await _open(server);
      var offset = server.requests.length;
      await expectLater(
        _run(controller, 'qemu'),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
      );
      expect(server.requests.skip(offset), [_inventory, _permissions]);
      server.wrongPermissionPath = false;
      server.occupied = true;
      offset = server.requests.length;
      await expectLater(
        _run(controller, 'qemu'),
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
        server.nextId,
      ]);
      expect(controller.tasks, isEmpty);
      expect(
        controller.isProvisioningTargetBlocked('qemu', 'lab-a', 901),
        isFalse,
      );
    },
  );

  test(
    'LXC create refuses disputed storage and a different template ACL path',
    () async {
      final server = _CreateServer('lxc', '8.4.0')..disputedPool = true;
      final controller = await _open(server);
      var offset = server.requests.length;
      await expectLater(
        _run(controller, 'lxc'),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.message,
            'message',
            contains('could not be cleanly revalidated'),
          ),
        ),
      );
      expect(server.requests.skip(offset), [
        _inventory,
        server.storage,
        server.templates,
      ]);
      server.disputedPool = false;
      server.wrongTemplatePath = true;
      offset = server.requests.length;
      await expectLater(
        _run(controller, 'lxc'),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
      );
      expect(server.requests.skip(offset), [
        _inventory,
        server.storage,
        server.templates,
        _permissions,
        _permissions,
        _permissions,
      ]);
      expect(controller.tasks, isEmpty);
      expect(
        controller.isProvisioningTargetBlocked('lxc', 'lab-a', 901),
        isFalse,
      );
    },
  );

  for (final kind in ['qemu', 'lxc']) {
    test(
      '$kind create preserves the reservation after an unknown outcome',
      () async {
        final server = _CreateServer(kind, '9.2.0')
          ..allow = true
          ..loseReply = kind == 'qemu'
          ..badTask = kind == 'lxc';
        final controller = await _open(server);
        final unknown = isA<PveFailure>().having(
          (e) => e.mayHaveExecuted,
          'mayHaveExecuted',
          isTrue,
        );
        await expectLater(_run(controller, kind), throwsA(unknown));
        expect(controller.tasks, isEmpty);
        expect(
          controller.isProvisioningTargetBlocked(kind, 'lab-a', 901),
          isTrue,
        );
        await controller.refresh();
        final offset = server.requests.length;
        await expectLater(_run(controller, kind), throwsA(unknown));
        expect(server.requests.length, offset);
        expect(
          server.requests.where((key) => key == server.submit),
          hasLength(1),
        );
      },
    );
  }
}
