import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/guest_page.dart';

const _profile = ConnectionProfile(
  id: 'fixture-migration',
  name: 'Migration lab fixture',
  endpoint: 'https://migration.invalid:8006',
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

final class _MigrationServer implements HttpClientAdapter {
  _MigrationServer(this.kind, this.version);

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
  bool incompletePermissions = false;
  bool truncatePermissions = false;
  String? sourceChange;
  bool hasDependents = false;
  int? preflightFailure;
  String? holdRead;
  final reading = Completer<void>();
  final finishRead = Completer<void>();
  bool blockedDestination = false;
  bool statusChanged = false;
  bool holdInventory = false;
  bool loseReply = false;
  bool _closed = false;

  String get _guest => '/api2/json/nodes/lab-a/$kind/101';
  String get preflight => 'GET $_guest/migrate';
  String get status => 'GET $_guest/status/current';
  String get submit => 'POST $_guest/migrate';
  String get upid =>
      'UPID:lab-a:00000001:00000002:68E77800:'
      '${kind == 'qemu' ? 'qmigrate' : 'vzmigrate'}:101:fixture@pve:';
  String get task => 'GET /api2/json/nodes/lab-a/tasks/$upid/status';

  Never reject(String request) {
    invalid.add(request);
    throw StateError('Request escaped the migration fixture contract');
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
      _ when key == preflight => const {'target': 'lab-b'},
      'GET /api2/json/nodes/lab-a/tasks' ||
      'GET /api2/json/nodes/lab-b/tasks' => const {
        'limit': '20',
        'source': 'all',
      },
      _ => const <String, String>{},
    };
    final body = <String, Object>{
      'target': 'lab-b',
      if (kind == 'qemu') 'online': 1 else 'restart': 1,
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
    if (key == holdRead) {
      if (!reading.isCompleted) reading.complete();
      await finishRead.future;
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
          if (sourceChange != 'missing')
            {
              'type': 'node',
              'node': 'lab-a',
              'status': sourceChange == 'offline' ? 'offline' : 'online',
            },
          if (sourceChange == 'duplicate node')
            {'type': 'node', 'node': 'lab-a', 'status': 'online'},
          {'type': 'node', 'node': 'lab-b', 'status': 'online'},
          {
            'type': kind,
            'node': finishInventory.isCompleted ? 'lab-b' : 'lab-a',
            'vmid': 101,
            'name': sourceChange == 'renamed'
                ? 'Replacement'
                : 'Synthetic guest',
            'status': 'running',
          },
          if (sourceChange == 'duplicate VMID')
            {
              'type': 'lxc',
              'node': 'lab-b',
              'vmid': 101,
              'name': 'Other',
              'status': 'running',
            },
        ];
      case 'GET /api2/json/nodes/lab-a/storage':
      case 'GET /api2/json/nodes/lab-b/storage':
      case 'GET /api2/json/nodes/lab-a/tasks':
      case 'GET /api2/json/nodes/lab-b/tasks':
        data = const [];
      case _permissions:
        data = {
          (wrongPermissionPath ? '/vms/102' : '/vms/101'): {
            'VM.Migrate': 1,
            if (incompletePermissions) 'VM.Audit': 'malformed',
            if (truncatePermissions)
              for (var i = 0; i < 128; i++) 'Z.extra$i': 1,
          },
        };
      case _ when key == preflight:
        if (preflightFailure case final status?) {
          return ResponseBody.fromString('rejected', status);
        }
        data = {
          'running': 1,
          (kind == 'qemu' ? 'allowed_nodes' : 'allowed-nodes'):
              blockedDestination ? ['other-lab'] : ['lab-b'],
          if (kind == 'qemu') 'local_disks': [],
          if (kind == 'qemu') 'local_resources': [],
          if (hasDependents) 'dependent-ha-resources': ['vm:202'],
        };
      case _ when key == status:
        data = {'status': statusChanged ? 'stopped' : 'running'};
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
    if (!finishRead.isCompleted) finishRead.complete();
    if (!finishTask.isCompleted) finishTask.complete();
    if (!finishInventory.isCompleted) finishInventory.complete();
  }
}

Future<AppController> _open(
  _MigrationServer server, {
  _MigrationServer? reconnect,
}) async {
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
      http: Dio()
        ..httpClientAdapter = server._closed && reconnect != null
            ? reconnect
            : server,
      retryWait: (_) async => fail('Migration fixture expected no retry'),
    ),
  );
  addTearDown(() {
    controller.dispose();
    server.release();
    reconnect?.release();
    expect(reconnect?.invalid ?? const [], isEmpty);
    expect(server.invalid, isEmpty);
  });
  await controller.initialize();
  expect(controller.active?.lastServerVersion, server.version);
  expect(controller.isInventoryWriteSafe, isTrue);
  return controller;
}

Future<void> _run(AppController controller) => controller.runGuestMigration(
  controller.inventory!.guests.single,
  const GuestMigrationRequest(targetNode: 'lab-b'),
  profileId: _profile.id,
  generation: controller.connectionGeneration,
);

GuestMigrationScope? _scope(
  AppController controller, {
  String target = 'lab-b',
  String? profile,
  int? generation,
  Guest? source,
}) => controller.guestMigrationScope(
  guest: source ?? controller.inventory!.guests.single,
  targetNode: target,
  profileId: profile ?? _profile.id,
  generation: generation ?? controller.connectionGeneration,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'migration from the guest page cannot send after destination refusal',
    (tester) async {
      final server = _MigrationServer('qemu', '8.4.22')
        ..blockedDestination = true;
      final controller = (await tester.runAsync(() => _open(server)))!;
      final offset = server.requests.length;
      await tester.pumpWidget(
        MaterialApp(
          home: GuestPage(
            controller: controller,
            guest: controller.inventory!.guests.single,
            profileId: _profile.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guest-migrate')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guest-migration-target-lab-b')));
      await tester.pumpAndSettle();
      expect(find.text('Migration blocked'), findsOneWidget);
      expect(
        find.textContaining('did not allow this destination'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('guest-migration-confirmation')),
        findsNothing,
      );
      expect(find.byKey(const Key('guest-migration-submit')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(server.requests.skip(offset), [_permissions, server.preflight]);
      expect(controller.tasks, isEmpty);
    },
  );

  for (final issue in ['malformed', 'truncated']) {
    test(
      'migration does not accept $issue permissions at either check',
      () async {
        final server = _MigrationServer('qemu', '9.2.0')
          ..incompletePermissions = issue == 'malformed'
          ..truncatePermissions = issue == 'truncated';
        final controller = await _open(server);
        final start = server.requests.length;
        final unavailable = throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 403),
        );
        await expectLater(
          controller.inspectGuestMigration(_scope(controller)!),
          unavailable,
        );
        await expectLater(_run(controller), unavailable);
        expect(server.requests.skip(start), [
          _permissions,
          _inventory,
          _permissions,
        ]);
        expect(controller.tasks, isEmpty);
      },
    );
  }

  for (final change in [
    'renamed',
    'offline',
    'missing',
    'duplicate node',
    'duplicate VMID',
  ]) {
    test(
      'migration final inventory refuses $change source before POST',
      () async {
        final server = _MigrationServer('qemu', '9.2.0');
        final controller = await _open(server);
        final scope = _scope(controller)!;
        expect(await controller.inspectGuestMigration(scope), isNotNull);
        final start = server.requests.length;
        server.sourceChange = change;
        await expectLater(_run(controller), throwsA(isA<PveFailure>()));
        expect(server.requests.skip(start), [_inventory]);
        expect(controller.isGuestActionBlocked(scope.source.guest), isFalse);
        expect(controller.tasks, isEmpty);
      },
    );
  }

  test(
    'migration refuses a profile edit while final live status is pending',
    () async {
      final server = _MigrationServer('lxc', '9.2.0');
      final controller = await _open(server);
      server.holdRead = server.status;
      final result = _run(controller);
      await server.reading.future.timeout(const Duration(seconds: 4));
      await controller.repository.update(_profile, _credentials);
      server.finishRead.complete();
      await expectLater(result, throwsA(isA<PveFailure>()));
      expect(server.requests, isNot(contains(server.submit)));
      expect(controller.tasks, isEmpty);
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isFalse,
      );
    },
  );

  for (final kind in ['qemu', 'lxc']) {
    test(
      '$kind migration preview is GET-only, fresh checks still veto a changed request',
      () async {
        final server = _MigrationServer(kind, '9.2.0');
        final controller = await _open(server);
        final start = server.requests.length;
        final scope = _scope(controller)!;
        final result = await controller.inspectGuestMigration(scope);
        expect(result!.blocker(scope.source.guest, scope.targetNode), isNull);
        expect(server.requests.skip(start), [_permissions, server.preflight]);
        expect(controller.isGuestActionBlocked(scope.source.guest), isFalse);
        expect(controller.tasks, isEmpty);

        server.hasDependents = true;
        await expectLater(
          _run(controller),
          throwsA(
            isA<PveFailure>().having(
              (e) => e.message,
              'message',
              contains('other HA resources'),
            ),
          ),
        );
        expect(server.requests.skip(start), [
          _permissions,
          server.preflight,
          _inventory,
          _permissions,
          server.preflight,
        ]);
        expect(controller.isGuestActionBlocked(scope.source.guest), isFalse);
      },
    );
  }

  test(
    'migration preview requires an exact current source, target and permission',
    () async {
      final server = _MigrationServer('qemu', '9.2.0')
        ..wrongPermissionPath = true;
      final controller = await _open(server);
      final start = server.requests.length;
      expect(_scope(controller, generation: -1), isNull);
      expect(_scope(controller, profile: 'other'), isNull);
      expect(
        _scope(
          controller,
          source: const Guest(
            kind: 'qemu',
            node: 'lab-a',
            vmid: 101,
            name: 'Synthetic guest',
            status: 'running',
          ),
        ),
        isNull,
      );
      for (final target in ['lab-a', 'lab-c', 'lab-b ', 'a?b']) {
        expect(_scope(controller, target: target), isNull);
      }
      final scope = _scope(controller)!;
      await expectLater(
        controller.inspectGuestMigration(scope),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
      );
      expect(server.requests.skip(start), [_permissions]);
      expect(controller.isGuestActionBlocked(scope.source.guest), isFalse);
    },
  );

  for (final change in ['background', 'canceled', 'inventory', 'generation']) {
    test('late migration preview is discarded after $change', () async {
      final server = _MigrationServer('qemu', '9.2.0');
      final controller = await _open(
        server,
        reconnect: _MigrationServer('qemu', '9.2.0'),
      );
      final scope = _scope(controller)!;
      final start = server.requests.length;
      final first = change == 'background' || change == 'canceled';
      server.holdRead = first ? _permissions : server.preflight;
      var open = true;
      final read = controller.inspectGuestMigration(scope, isOpen: () => open);
      await server.reading.future.timeout(const Duration(seconds: 4));
      switch (change) {
        case 'background':
          controller.setForeground(false);
        case 'canceled':
          open = false;
        case 'inventory':
          final old = controller.inventory!;
          controller.inventory = Inventory(
            nodes: old.nodes,
            guests: old.guests,
            fetchedAt: old.fetchedAt,
          );
        case 'generation':
          await controller.activate(_profile);
          expect(
            controller.connectionGeneration,
            isNot(scope.source.session.generation),
          );
      }
      server.finishRead.complete();
      expect(await read, isNull);
      expect(server.requests.skip(start), [
        _permissions,
        if (!first) server.preflight,
      ]);
    });
  }

  test(
    'migration preflight authentication loss invalidates the review',
    () async {
      final server = _MigrationServer('lxc', '9.2.0')..preflightFailure = 401;
      final controller = await _open(server);
      final start = server.requests.length;
      expect(
        await controller.inspectGuestMigration(_scope(controller)!),
        isNull,
      );
      expect(_scope(controller), isNull);
      expect(server.requests.skip(start), [_permissions, server.preflight]);
      expect(controller.tasks, isEmpty);
    },
  );

  for (final (kind, version) in [
    ('lxc', '8.4.0'),
    ('lxc', '9.1'),
    ('qemu', '10.0'),
  ]) {
    test('unsupported $kind $version migration makes no request', () async {
      final server = _MigrationServer(kind, version);
      final controller = await _open(server);
      final start = server.requests.length;
      expect(_scope(controller), isNull);
      await expectLater(
        _run(controller),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('migration checks'),
          ),
        ),
      );
      expect(server.requests.skip(start), isEmpty);
      expect(controller.tasks, isEmpty);
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isFalse,
      );
    });
  }

  for (final version in ['8.4.0', '9.2.0']) {
    for (final kind in ['qemu', if (version == '9.2.0') 'lxc']) {
      test(
        'synthetic $version $kind migration tracks task through reconciliation',
        () async {
          final server = _MigrationServer(kind, version)
            ..allow = true
            ..holdInventory = true;
          final controller = await _open(server);
          final offset = server.requests.length;
          final settled = Completer<void>();
          controller.addListener(() {
            final guest = controller.inventory?.guests.singleOrNull;
            if (!settled.isCompleted &&
                guest?.node == 'lab-b' &&
                !controller.isGuestActionBlocked(guest!)) {
              settled.complete();
            }
          });

          await _run(controller);
          await server.polling.future.timeout(const Duration(seconds: 4));
          expect(server.requests.skip(offset), [
            _inventory,
            _permissions,
            server.preflight,
            server.status,
            server.submit,
            server.task,
          ]);
          expect(controller.tasks.single.outcome, OperationOutcome.running);
          expect(controller.inventory!.guests.single.node, 'lab-a');
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-b', 101),
            isTrue,
          );

          server.finishTask.complete();
          await server.reconciling.future.timeout(const Duration(seconds: 4));
          expect(controller.tasks.single.outcome, OperationOutcome.succeeded);
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-b', 101),
            isTrue,
          );
          server.finishInventory.complete();
          await settled.future.timeout(const Duration(seconds: 4));
          expect(
            controller.isProvisioningTargetBlocked(kind, 'lab-b', 101),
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
    'wrong ACL path, destination refusal and state drift stop before migration',
    () async {
      final server = _MigrationServer('qemu', '9.2.0')
        ..wrongPermissionPath = true;
      final controller = await _open(server);
      var offset = server.requests.length;
      await expectLater(
        _run(controller),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
      );
      expect(server.requests.skip(offset), [_inventory, _permissions]);

      server.wrongPermissionPath = false;
      server.blockedDestination = true;
      offset = server.requests.length;
      await expectLater(
        _run(controller),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.message,
            'message',
            contains('destination'),
          ),
        ),
      );
      expect(server.requests.skip(offset), [
        _inventory,
        _permissions,
        server.preflight,
      ]);

      server.blockedDestination = false;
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
        server.preflight,
        server.status,
      ]);
      expect(controller.tasks, isEmpty);
    },
  );

  test(
    'lost migration reply locks its target without replaying the request',
    () async {
      final server = _MigrationServer('lxc', '9.2.0')
        ..allow = true
        ..loseReply = true;
      final controller = await _open(server);
      final ambiguous = isA<PveFailure>().having(
        (e) => e.mayHaveExecuted,
        'ambiguous outcome',
        isTrue,
      );
      await expectLater(_run(controller), throwsA(ambiguous));
      expect(controller.tasks, isEmpty);
      expect(
        controller.isProvisioningTargetBlocked('lxc', 'lab-b', 101),
        isTrue,
      );
      await controller.refresh();
      final offset = server.requests.length;
      await expectLater(_run(controller), throwsA(ambiguous));
      expect(server.requests.length, offset);
      expect(
        server.requests.where((key) => key == server.submit),
        hasLength(1),
      );
    },
  );
}
