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
  bool partialSource = false;
  bool partialDestination = false;
  bool sourceRenamed = false;
  bool ambiguousNode = false;
  int? permissionStatus;
  final sourceRead = Completer<void>();
  Completer<void>? holdSourcePermission;
  final suggestionRead = Completer<void>();
  Completer<void>? holdSuggestion;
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
      _ when key == nextId && uri.queryParameters.isEmpty =>
        const <String, String>{},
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
          if (ambiguousNode)
            {'type': 'node', 'node': 'lab-a ', 'status': 'online'},
          {
            'type': kind,
            'node': 'lab-a',
            'vmid': 101,
            'name': sourceRenamed ? 'Renamed template' : 'Synthetic guest',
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
        if (path == '/vms/101') {
          if (!sourceRead.isCompleted) sourceRead.complete();
          await holdSourcePermission?.future;
        }
        if (permissionStatus case final status?) {
          return ResponseBody.fromString('fixture-raw-error', status);
        }
        data = path == '/vms/101'
            ? {
                '/vms/101': {
                  'VM.Clone': 1,
                  if (partialSource) 'VM.Audit': 'malformed',
                },
              }
            : {
                (wrongPermissionPath ? '/vms/902' : '/vms/901'): {
                  'VM.Allocate': 1,
                  if (partialDestination) 'VM.Audit': 'malformed',
                },
              };
      case _ when key == nextId:
        if (holdSuggestion case final gate? when uri.queryParameters.isEmpty) {
          if (!suggestionRead.isCompleted) suggestionRead.complete();
          await gate.future;
        }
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
    if (holdSourcePermission case final gate? when !gate.isCompleted) {
      gate.complete();
    }
    if (holdSuggestion case final gate? when !gate.isCompleted) {
      gate.complete();
    }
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

GuestCloneReviewScope? _scope(AppController controller, {int? generation}) =>
    controller.guestCloneReviewScope(
      profileId: _profile.id,
      generation: generation ?? controller.connectionGeneration,
      source: controller.inventory!.guests.single,
      request: const GuestCloneRequest(newVmid: 901, name: 'clone-copy'),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('clone VMID suggestion cannot survive a configuration edit', () async {
    final server = _CloneServer('qemu', '8.4.0')
      ..holdSuggestion = Completer<void>();
    final controller = await _open(server);
    final start = server.requests.length;
    final suggestion = controller.suggestTemplateCloneVmid(
      profileId: _profile.id,
      generation: controller.connectionGeneration,
      source: controller.inventory!.guests.single,
    );
    await server.suggestionRead.future.timeout(const Duration(seconds: 4));
    await controller.repository.update(_profile, _credentials);
    server.holdSuggestion!.complete();
    expect(await suggestion, isNull);
    expect(server.requests.skip(start), [server.nextId]);
  });

  for (final (kind, version) in [('qemu', '8.4.0'), ('lxc', '9.2.0')]) {
    test(
      '$kind clone readiness checks both ACL paths and VMID without reserving either guest',
      () async {
        final server = _CloneServer(kind, version);
        final controller = await _open(server);
        final start = server.requests.length;
        expect(_scope(controller, generation: -1), isNull);
        final evidence = await controller.inspectGuestCloneReadiness(
          _scope(controller)!,
        );
        expect(evidence?.ready, isTrue);
        expect(server.requests.skip(start), [
          _permissions,
          _permissions,
          server.nextId,
        ]);
        expect(server.permissionPaths, ['/vms/101', '/vms/901']);
        expect(
          controller.isProvisioningTargetBlocked(kind, 'lab-a', 101),
          isFalse,
        );
        expect(
          controller.isProvisioningTargetBlocked(kind, 'lab-a', 901),
          isFalse,
        );
        expect(controller.tasks, isEmpty);
        server.occupied = true;
        await expectLater(_run(controller), throwsA(isA<PveFailure>()));
        expect(server.requests, isNot(contains(server.submit)));
      },
    );
  }

  for (final issue in [
    'source ACL',
    'destination ACL',
    'destination path',
    'VMID',
  ]) {
    test(
      'clone readiness blocks $issue before approval or reservation',
      () async {
        final server = _CloneServer('qemu', '9.2.0')
          ..partialSource = issue == 'source ACL'
          ..partialDestination = issue == 'destination ACL'
          ..wrongPermissionPath = issue == 'destination path'
          ..occupied = issue == 'VMID';
        final controller = await _open(server);
        final start = server.requests.length;
        final result = await controller.inspectGuestCloneReadiness(
          _scope(controller)!,
        );
        expect(result?.ready, isFalse);
        expect(
          result?.blocker,
          contains(switch (issue) {
            'source ACL' => 'VM.Clone',
            'VMID' => 'VMID',
            _ => 'VM.Allocate',
          }),
        );
        expect(server.requests.skip(start), [
          _permissions,
          if (issue != 'source ACL') _permissions,
          if (issue == 'VMID') server.nextId,
        ]);
        expect(controller.tasks, isEmpty);
      },
    );
  }

  for (final issue in [
    'renamed template',
    'ambiguous node',
    'source ACL',
    'destination ACL',
  ]) {
    test(
      'clone final check rejects changed $issue after a passing review',
      () async {
        final server = _CloneServer('lxc', '9.2.0');
        final controller = await _open(server);
        final evidence = await controller.inspectGuestCloneReadiness(
          _scope(controller)!,
        );
        expect(evidence?.ready, isTrue);
        server
          ..sourceRenamed = issue == 'renamed template'
          ..ambiguousNode = issue == 'ambiguous node'
          ..partialSource = issue == 'source ACL'
          ..partialDestination = issue == 'destination ACL';
        final start = server.requests.length;
        await expectLater(_run(controller), throwsA(isA<PveFailure>()));
        expect(server.requests.skip(start), [
          _inventory,
          if (issue.endsWith('ACL')) _permissions,
          if (issue == 'destination ACL') _permissions,
        ]);
        expect(
          controller.isProvisioningTargetBlocked('lxc', 'lab-a', 901),
          isFalse,
        );
        expect(controller.tasks, isEmpty);
      },
    );
  }

  for (final change in [
    'closed',
    'background',
    'authentication',
    'configuration edit',
  ]) {
    test(
      'clone preview discards delayed source permissions after $change',
      () async {
        final server = _CloneServer('qemu', '9.2.0')
          ..holdSourcePermission = Completer<void>();
        final controller = await _open(server);
        final start = server.requests.length;
        var open = true;
        final result = controller.inspectGuestCloneReadiness(
          _scope(controller)!,
          isOpen: () => open,
        );
        await server.sourceRead.future.timeout(const Duration(seconds: 4));
        switch (change) {
          case 'closed':
            open = false;
          case 'background':
            controller.setForeground(false);
          case 'authentication':
            server.permissionStatus = 401;
          case 'configuration edit':
            await controller.repository.update(_profile, _credentials);
        }
        server.holdSourcePermission!.complete();
        expect(await result, isNull);
        expect(server.requests.skip(start), [_permissions]);
        if (change == 'authentication') {
          expect(controller.isInventoryWriteSafe, isFalse);
        }
      },
    );
  }

  test('clone final check stops after the confirmed page is covered', () async {
    final server = _CloneServer('qemu', '9.2.0')
      ..holdSourcePermission = Completer<void>();
    final controller = await _open(server);
    final start = server.requests.length;
    var open = true;
    final result = controller.runTemplateClone(
      controller.inventory!.guests.single,
      const GuestCloneRequest(newVmid: 901, name: 'clone-copy'),
      profileId: _profile.id,
      isOpen: () => open,
    );
    await server.sourceRead.future.timeout(const Duration(seconds: 4));
    open = false;
    server.holdSourcePermission!.complete();
    await expectLater(result, throwsA(isA<PveFailure>()));
    expect(server.requests.skip(start), [_inventory, _permissions]);
    expect(
      controller.isProvisioningTargetBlocked('qemu', 'lab-a', 901),
      isFalse,
    );
  });

  test(
    'clone final check stops after a configuration edit during source ACL',
    () async {
      final server = _CloneServer('lxc', '8.4.0')
        ..holdSourcePermission = Completer<void>();
      final controller = await _open(server);
      final start = server.requests.length;
      final result = _run(controller);
      await server.sourceRead.future.timeout(const Duration(seconds: 4));
      await controller.repository.update(_profile, _credentials);
      server.holdSourcePermission!.complete();
      await expectLater(result, throwsA(isA<PveFailure>()));
      expect(server.requests.skip(start), [_inventory, _permissions]);
      expect(
        controller.isProvisioningTargetBlocked('lxc', 'lab-a', 901),
        isFalse,
      );
    },
  );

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
