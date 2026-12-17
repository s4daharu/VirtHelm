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
  bool unrelatedTemplatePool = false;
  bool incompletePermission = false;
  bool incompleteStoragePermission = false;
  bool missingTemplate = false;
  int? permissionStatus;
  final permissionRead = Completer<void>();
  Completer<void>? holdPermissions;
  final storageRead = Completer<void>();
  Completer<void>? holdStorage;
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
    if (key == _permissions) {
      permissionPaths.add(path!);
      if (!permissionRead.isCompleted) permissionRead.complete();
      await holdPermissions?.future;
      if (permissionStatus case final status?) {
        return ResponseBody.fromString('ignored fixture error', status);
      }
    }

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
        if (holdStorage case final gate?) {
          if (!storageRead.isCompleted) storageRead.complete();
          await gate.future;
        }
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
          if (unrelatedTemplatePool)
            {
              'storage': 'decoy',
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
          if (!missingTemplate)
            {'volid': 'images:vztmpl/debian-13.tar.zst', 'content': 'vztmpl'},
        ];
      case 'GET /api2/json/nodes/lab-a/tasks':
        data = const [];
      case _permissions:
        data = switch (path) {
          '/storage/rootpool' => {
            '/storage/rootpool': {
              'Datastore.AllocateSpace': 1,
              if (incompleteStoragePermission) 'Datastore.Audit': 'malformed',
            },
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
              if (incompletePermission) 'VM.Audit': 'malformed',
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
    if (holdStorage case final gate? when !gate.isCompleted) {
      gate.complete();
    }
    if (holdPermissions case final gate? when !gate.isCompleted) {
      gate.complete();
    }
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

GuestCreateRequest _request(String kind) => kind == 'qemu'
    ? const QemuCreateRequest(
        node: 'lab-a',
        vmid: 901,
        name: 'fixture-new',
        cores: 2,
        memoryMiB: 512,
      )
    : const LxcCreateRequest(
        node: 'lab-a',
        vmid: 901,
        hostname: 'fixture-new',
        cores: 2,
        memoryMiB: 512,
        rootfsStorage: 'rootpool',
        templateVolid: 'images:vztmpl/debian-13.tar.zst',
      );

GuestCreateReviewScope? _scope(
  AppController controller,
  String kind, {
  int? generation,
}) => controller.guestCreateReviewScope(
  profileId: _profile.id,
  generation: generation ?? controller.connectionGeneration,
  request: _request(kind),
);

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

  for (final kind in ['qemu', 'lxc']) {
    test(
      '$kind create readiness reads only the exact reviewed selection without reserving the VMID',
      () async {
        final server = _CreateServer(kind, '9.2.0')
          ..unrelatedTemplatePool = true;
        final controller = await _open(server);
        final start = server.requests.length;
        expect(_scope(controller, kind, generation: -1), isNull);
        final result = await controller.inspectGuestCreateReadiness(
          _scope(controller, kind)!,
        );
        expect(result?.ready, isTrue);
        expect(server.requests.skip(start), [
          _permissions,
          if (kind == 'lxc') ...[
            server.storage,
            server.templates,
            _permissions,
            _permissions,
          ],
          server.nextId,
        ]);
        expect(server.permissionPaths, [
          '/vms/901',
          if (kind == 'lxc') ...['/storage/rootpool', '/storage/images'],
        ]);
        expect(
          controller.isProvisioningTargetBlocked(kind, 'lab-a', 901),
          isFalse,
        );
        expect(controller.tasks, isEmpty);
        server.unrelatedTemplatePool = false;
        server.occupied = true;
        await expectLater(_run(controller, kind), throwsA(isA<PveFailure>()));
        expect(server.requests, isNot(contains(server.submit)));
      },
    );
  }

  for (final issue in [
    'wrong path',
    'incomplete ACL',
    'VMID',
    'template',
    'storage ACL',
  ]) {
    test('create preview presents a read-only blocker for $issue', () async {
      final kind = issue == 'template' || issue == 'storage ACL'
          ? 'lxc'
          : 'qemu';
      final server = _CreateServer(kind, '8.4.0')
        ..wrongPermissionPath = issue == 'wrong path'
        ..incompletePermission = issue == 'incomplete ACL'
        ..occupied = issue == 'VMID'
        ..missingTemplate = issue == 'template'
        ..wrongTemplatePath = issue == 'storage ACL';
      final controller = await _open(server);
      final result = (await controller.inspectGuestCreateReadiness(
        _scope(controller, kind)!,
      ))!;
      expect(result.ready, isFalse);
      expect(
        result.blocker,
        contains(switch (issue) {
          'VMID' => 'VMID',
          'template' => 'template',
          'storage ACL' => 'template storage',
          _ => 'permissions',
        }),
      );
      expect(server.requests, isNot(contains(server.submit)));
      expect(
        controller.isProvisioningTargetBlocked(kind, 'lab-a', 901),
        isFalse,
      );
    });
  }

  for (final (kind, storageAcl) in [
    ('qemu', false),
    ('lxc', false),
    ('lxc', true),
  ]) {
    test(
      '$kind final create rejects permissions that became partial after readiness: storage=$storageAcl',
      () async {
        final server = _CreateServer(kind, '9.2.0');
        final controller = await _open(server);
        expect(
          (await controller.inspectGuestCreateReadiness(
            _scope(controller, kind)!,
          ))?.ready,
          isTrue,
        );
        server
          ..incompletePermission = !storageAcl
          ..incompleteStoragePermission = storageAcl;
        final start = server.requests.length;
        await expectLater(
          _run(controller, kind),
          throwsA(
            isA<PveFailure>().having((error) => error.status, 'status', 403),
          ),
        );
        expect(server.requests.skip(start), isNot(contains(server.nextId)));
        expect(server.requests, isNot(contains(server.submit)));
        expect(
          controller.isProvisioningTargetBlocked(kind, 'lab-a', 901),
          isFalse,
        );
      },
    );
  }

  test(
    'canceled LXC readiness does not follow the node GET with a template GET',
    () async {
      final server = _CreateServer('lxc', '8.4.0');
      final controller = await _open(server);
      final start = server.requests.length;
      server.holdStorage = Completer<void>();
      var visible = true;
      final read = controller.inspectGuestCreateReadiness(
        _scope(controller, 'lxc')!,
        isOpen: () => visible,
      );
      await server.storageRead.future.timeout(const Duration(seconds: 4));
      visible = false;
      server.holdStorage!.complete();
      expect(await read, isNull);
      expect(server.requests.skip(start), [_permissions, server.storage]);
    },
  );

  for (final change in [
    'background',
    'canceled',
    'inventory',
    'authentication',
  ]) {
    test('create readiness stops before further GETs after $change', () async {
      final server = _CreateServer('lxc', '9.2.0')
        ..holdPermissions = Completer<void>();
      final controller = await _open(server);
      final start = server.requests.length;
      var open = true;
      final read = controller.inspectGuestCreateReadiness(
        _scope(controller, 'lxc')!,
        isOpen: () => open,
      );
      await server.permissionRead.future.timeout(const Duration(seconds: 4));
      switch (change) {
        case 'background':
          controller.setForeground(false);
        case 'canceled':
          open = false;
        case 'inventory':
          await controller.refresh();
        case 'authentication':
          server.permissionStatus = 401;
      }
      server.holdPermissions!.complete();
      expect(await read, isNull);
      expect(
        server.requests.skip(start).where((path) => path == _permissions),
        hasLength(1),
      );
      expect(server.requests, isNot(contains(server.templates)));
      expect(server.requests, isNot(contains(server.submit)));
      if (change == 'authentication') {
        expect(controller.isInventoryWriteSafe, isFalse);
      }
    });
  }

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
