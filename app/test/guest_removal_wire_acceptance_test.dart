import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';

const _profile = ConnectionProfile(
  id: 'fixture-removal',
  name: 'Removal lab fixture',
  endpoint: 'https://removal.invalid:8006',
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

final class _RemovalServer implements HttpClientAdapter {
  _RemovalServer(this.kind, this.version);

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
  bool renamed = false;
  bool restarted = false;
  bool taskFails = false;
  bool mismatch = false;
  final permissionPaths = <String>[];
  bool holdInventory = false;
  bool loseReply = false;
  bool _closed = false;

  String get _guest => '/api2/json/nodes/lab-a/$kind/101';
  String get status => 'GET $_guest/status/current';
  String get submit => 'DELETE $_guest';
  String get upid =>
      'UPID:lab-a:00000001:00000002:68E77800:'
      '${kind == 'qemu' ? 'qmdestroy' : 'vzdestroy'}:101:fixture@pve:';
  String get task => 'GET /api2/json/nodes/lab-a/tasks/$upid/status';

  Never reject(String request) {
    invalid.add(request);
    throw StateError('Request escaped the removal fixture contract');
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
              uri.queryParametersAll[entry.key]?.singleOrNull != entry.value,
        )) {
      reject(key);
    }
    requests.add(key);
    if (key == _permissions) permissionPaths.add(uri.queryParameters['path']!);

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
          if (!finishInventory.isCompleted || taskFails)
            {
              'type': kind,
              'node': 'lab-a',
              'vmid': 101,
              'name': renamed ? 'Different name' : 'Reviewed guest',
              'status': 'stopped',
            },
        ];
      case 'GET /api2/json/nodes/lab-a/storage':
      case 'GET /api2/json/nodes/lab-a/tasks':
        data = const [];
      case _permissions:
        data = {
          (wrongPermissionPath ? '/vms/102' : '/vms/101'): {'VM.Allocate': 1},
        };
      case _ when key == status:
        data = {'status': restarted ? 'running' : 'stopped'};
      case _ when allow && key == submit:
        if (loseReply) {
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.receiveTimeout,
          );
        }
        data = mismatch ? upid.replaceFirst(':101:', ':102:') : upid;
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

Future<AppController> _open(_RemovalServer server) async {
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
      retryWait: (_) async => fail('Removal fixture expected no retry'),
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

Future<void> _run(AppController controller) => controller.runGuestDeletion(
  controller.inventory!.guests.single,
  profileId: _profile.id,
  generation: controller.connectionGeneration,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final version in ['8.4.0', '9.2.0']) {
    for (final kind in ['qemu', 'lxc']) {
      test(
        'synthetic $version $kind removal reconciles after its terminal task',
        () async {
          final server = _RemovalServer(kind, version)
            ..allow = true
            ..holdInventory = true
            ..taskFails = kind == 'lxc' && version == '8.4.0';
          final controller = await _open(server);
          final offset = server.requests.length;
          final settled = Completer<void>();
          controller.addListener(() {
            if (!settled.isCompleted &&
                server.finishInventory.isCompleted &&
                !controller.isProvisioningTargetBlocked(kind, 'lab-a', 101)) {
              settled.complete();
            }
          });

          await _run(controller);
          await server.polling.future.timeout(const Duration(seconds: 4));
          expect(server.requests.skip(offset), [
            _inventory,
            _permissions,
            server.status,
            server.submit,
            server.task,
          ]);
          expect(server.permissionPaths, ['/vms/101']);
          expect(controller.tasks.single.outcome, OperationOutcome.running);
          expect(controller.inventory!.guests.single.vmid, 101);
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
          expect(controller.inventory!.guests.single.vmid, 101);
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-a', 101),
            isTrue,
          );
          server.finishInventory.complete();
          await settled.future.timeout(const Duration(seconds: 4));
          expect(
            controller.inventory!.guests,
            hasLength(server.taskFails ? 1 : 0),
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
    'guest removal refuses a changed name, wrong ACL and restarted guest',
    () async {
      final server = _RemovalServer('qemu', '9.2.0');
      final controller = await _open(server);
      server.renamed = true;
      var offset = server.requests.length;
      await expectLater(
        _run(controller),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.message,
            'message',
            contains('name changed'),
          ),
        ),
      );
      expect(server.requests.skip(offset), [_inventory]);

      server.renamed = false;
      server.wrongPermissionPath = true;
      offset = server.requests.length;
      await expectLater(
        _run(controller),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
      );
      expect(server.requests.skip(offset), [_inventory, _permissions]);

      server.wrongPermissionPath = false;
      server.restarted = true;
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
      'removal ${loseReply ? 'timeout' : 'unrelated task ID'} remains unknown',
      () async {
        final server = _RemovalServer('lxc', '8.4.0')
          ..allow = true
          ..loseReply = loseReply
          ..mismatch = !loseReply;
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
