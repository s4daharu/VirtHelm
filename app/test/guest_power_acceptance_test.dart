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
  id: 'synthetic-guest-power',
  name: 'Synthetic guest power',
  endpoint: 'https://fixture.invalid:8006',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!offline',
  secret: 'not-a-real-token',
);
const _resources = '/api2/json/cluster/resources';

enum _GuestFixture {
  qemu('qmshutdown', 'Test VM'),
  lxc('vzshutdown', 'Test container');

  const _GuestFixture(this.taskType, this.label);
  final String taskType;
  final String label;

  String get statusPath => '/api2/json/nodes/lab-a/$name/101/status';
  String get upid =>
      'UPID:lab-a:00000001:00000002:68E77800:$taskType:101:fixture@pve:';
  String get taskStatusPath => '/api2/json/nodes/lab-a/tasks/$upid/status';
}

const _fixtureVersions = ['8.4.0', '9.2.0'];

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async =>
      id == _profile.id ? _credentials : null;

  @override
  Future<void> remove(String id) async {}

  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
}

final class _PowerServer implements HttpClientAdapter {
  _PowerServer({this.guest = _GuestFixture.qemu, this.version = '9.2.0'});

  final _GuestFixture guest;
  final String version;
  final requests = <String>[];
  final unexpected = <String>[];
  final preflightStarted = Completer<void>();
  final releasePreflight = Completer<void>();
  final statusStarted = Completer<void>();
  final releaseStatus = Completer<void>();
  final reconciliationStarted = Completer<void>();
  final releaseReconciliation = Completer<void>();
  bool timeoutPost = false;
  bool denyPreflight = false;
  bool holdPreflight = false;
  bool holdTaskStatus = false;
  bool holdReconciliation = false;
  bool closed = false;
  bool allowPower = false;
  String currentGuestStatus = 'running';
  String inventoryGuestStatus = 'running';
  String inventoryGuestNode = 'lab-a';
  final extraInventoryRows = <Map<String, Object>>[];

  int get posts => requests.where((r) => r.startsWith('POST ')).length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = request.uri;
    final route = '/${uri.pathSegments.join('/')}';
    final key = '${request.method} $route';
    final expectedQuery =
        const {
          '/api2/json/nodes/lab-a/tasks',
          '/api2/json/nodes/lab-b/tasks',
        }.contains(route)
        ? uri.queryParametersAll.length == 2 &&
              listEquals(uri.queryParametersAll['limit'], const ['20']) &&
              listEquals(uri.queryParametersAll['source'], const ['all'])
        : uri.queryParameters.isEmpty;
    if (closed ||
        uri.origin != Uri.parse(_profile.endpoint).origin ||
        request.headers['Authorization'] != _credentials.header ||
        request.headers.keys.any(
          (header) => const {
            'cookie',
            'csrfpreventiontoken',
          }.contains(header.toLowerCase()),
        ) ||
        request.followRedirects ||
        request.maxRedirects != 0 ||
        request.data != null ||
        !expectedQuery) {
      unexpected.add(key);
      throw StateError('Unexpected request in socket-free fixture');
    }
    requests.add(key);
    Object? data;
    var status = 200;
    switch (key) {
      case 'GET /api2/json/version':
        data = {'version': version};
      case 'GET $_resources':
        if (holdReconciliation && posts != 0) {
          if (!reconciliationStarted.isCompleted) {
            reconciliationStarted.complete();
          }
          await releaseReconciliation.future;
        }
        data = [
          {'type': 'node', 'node': 'lab-a', 'status': 'online'},
          if (inventoryGuestNode == 'lab-b')
            {'type': 'node', 'node': 'lab-b', 'status': 'online'},
          {
            'type': guest.name,
            'node': inventoryGuestNode,
            'vmid': 101,
            'name': guest.label,
            'status': inventoryGuestStatus,
          },
          ...extraInventoryRows,
        ];
      case 'GET /api2/json/nodes/lab-a/storage':
      case 'GET /api2/json/nodes/lab-a/tasks':
      case 'GET /api2/json/nodes/lab-b/storage':
      case 'GET /api2/json/nodes/lab-b/tasks':
        data = const [];
      case _ when allowPower && key == 'GET ${guest.statusPath}/current':
        if (holdPreflight) {
          if (!preflightStarted.isCompleted) preflightStarted.complete();
          await releasePreflight.future;
        }
        if (denyPreflight) {
          status = 403;
        } else {
          data = {'status': currentGuestStatus};
        }
      case _ when allowPower && key == 'POST ${guest.statusPath}/shutdown':
        if (timeoutPost) {
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.receiveTimeout,
          );
        }
        data = guest.upid;
      case _
          when allowPower &&
              holdTaskStatus &&
              key == 'GET ${guest.taskStatusPath}':
        if (!statusStarted.isCompleted) statusStarted.complete();
        await releaseStatus.future;
        data = {'status': 'stopped', 'exitstatus': 'OK'};
      default:
        unexpected.add(key);
        throw StateError('Unlisted socket-free fixture route');
    }
    return ResponseBody.fromString(
      jsonEncode({'data': data}),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) => closed = true;
}

Future<ProfileRepository> _repository() async {
  SharedPreferences.setMockInitialValues({});
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(_profile, _credentials);
  await repo.setActive(_profile.id);
  return repo;
}

Future<({AppController controller, void Function() stop})> _connect(
  ProfileRepository repo,
  _PowerServer server,
) async {
  final controller = AppController(
    repository: repo,
    gatewayFactory: (profile, credentials) => DioPveGateway(
      profile,
      credentials,
      http: Dio()..httpClientAdapter = server,
      retryWait: (_) async => fail('Fixture expected no transport retry'),
    ),
  );
  var stopped = false;
  void stop() {
    if (stopped) return;
    stopped = true;
    controller.dispose();
  }

  addTearDown(() {
    stop();
    if (!server.releasePreflight.isCompleted) {
      server.releasePreflight.complete();
    }
    if (!server.releaseStatus.isCompleted) server.releaseStatus.complete();
    if (!server.releaseReconciliation.isCompleted) {
      server.releaseReconciliation.complete();
    }
    expect(server.unexpected, isEmpty);
  });
  await controller.initialize();
  expect(controller.active?.id, _profile.id);
  expect(controller.active?.lastServerVersion, server.version);
  expect(controller.inventory!.guests.first.kind, server.guest.name);
  expect(controller.isInventoryWriteSafe, isTrue);
  return (controller: controller, stop: stop);
}

Future<void> _shutdown(AppController controller) => controller.runAction(
  controller.inventory!.guests.single,
  GuestAction.shutdown,
  profileId: _profile.id,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'mixed local power review emits no requests and expires old evidence',
    () async {
      Map<String, Object> row(String kind, int vmid, String status) => {
        'type': kind,
        'node': 'lab-a',
        'vmid': vmid,
        'name': 'Fixture $kind $vmid',
        'status': status,
      };
      final server = _PowerServer()
        ..extraInventoryRows.addAll([
          row('lxc', 102, 'unknown'),
          row('qemu', 103, 'stopped'),
          row('qemu', 104, 'stopped'),
        ]);
      final (:controller, stop: _) = await _connect(
        await _repository(),
        server,
      );
      final generation = controller.connectionGeneration;
      final snapshot = controller.powerReviewInventory(
        profileId: _profile.id,
        generation: generation,
      )!;
      GuestPowerReviewFinding finding(
        Guest guest, {
        String id = 'synthetic-guest-power',
      }) => controller.guestPowerReviewFinding(
        snapshot,
        guest,
        GuestAction.shutdown,
        profileId: id,
        generation: generation,
      );

      final initial = List<String>.of(server.requests);
      expect(
        {
          for (final guest in snapshot.guests)
            (guest.kind, guest.vmid): finding(guest),
        },
        {
          ('qemu', 101): GuestPowerReviewFinding.reportedMatch,
          ('lxc', 102): GuestPowerReviewFinding.unknownState,
          ('qemu', 103): GuestPowerReviewFinding.incompatibleState,
          ('qemu', 104): GuestPowerReviewFinding.incompatibleState,
        },
      );
      expect(
        finding(snapshot.guests.first, id: 'other'),
        GuestPowerReviewFinding.expired,
      );
      expect(server.requests, initial);

      // An identical-looking refresh still invalidates the original selection.
      await controller.refresh();
      final afterRefresh = List<String>.of(server.requests);
      expect(finding(snapshot.guests.first), GuestPowerReviewFinding.expired);
      expect(server.requests, afterRefresh);
      server.extraInventoryRows.add(row('lxc', 103, 'stopped'));
      await controller.refresh();
      expect(controller.inventory!.malformedGuestRecords, greaterThan(0));
      final afterDuplicate = List<String>.of(server.requests);
      expect(
        controller.powerReviewInventory(
          profileId: _profile.id,
          generation: generation,
        ),
        isNull,
      );
      expect(finding(snapshot.guests.first), GuestPowerReviewFinding.expired);
      expect(server.requests, afterDuplicate);
      expect(server.posts, 0);
    },
  );

  for (final version in _fixtureVersions) {
    for (final guest in _GuestFixture.values) {
      final label = 'Synthetic $version ${guest.name.toUpperCase()}';
      test(
        '$label: UPID acceptance stays running until inventory reconciliation',
        () async {
          final server = _PowerServer(guest: guest, version: version)
            ..allowPower = true
            ..holdTaskStatus = true
            ..holdReconciliation = true;
          final (:controller, stop: _) = await _connect(
            await _repository(),
            server,
          );
          final start = server.requests.length;
          final reconciled = Completer<void>();
          controller.addListener(() {
            final guests = controller.inventory?.guests;
            if (!reconciled.isCompleted &&
                guests?.single.status == 'stopped' &&
                !controller.isGuestActionBlocked(guests!.single)) {
              reconciled.complete();
            }
          });

          await _shutdown(controller);
          await server.statusStarted.future.timeout(const Duration(seconds: 2));
          expect(controller.tasks.single.outcome, OperationOutcome.running);
          expect(controller.tasks.single.upid, guest.upid);
          expect(
            controller.isGuestActionBlocked(
              controller.inventory!.guests.single,
            ),
            isTrue,
          );
          expect(server.requests.skip(start), [
            'GET ${guest.statusPath}/current',
            'POST ${guest.statusPath}/shutdown',
            'GET ${guest.taskStatusPath}',
          ]);

          server.inventoryGuestStatus = 'stopped';
          server.releaseStatus.complete();
          await server.reconciliationStarted.future.timeout(
            const Duration(seconds: 2),
          );
          expect(controller.tasks.single.outcome, OperationOutcome.succeeded);
          expect(controller.inventory!.guests.single.status, 'running');
          expect(
            controller.isGuestActionBlocked(
              controller.inventory!.guests.single,
            ),
            isTrue,
          );

          server.releaseReconciliation.complete();
          await reconciled.future.timeout(const Duration(seconds: 2));
          expect(controller.inventory!.guests.single.status, 'stopped');
          expect(server.posts, 1);
        },
      );

      test(
        '$label: ambiguous timeout stays blocked without replay after reopening',
        () async {
          final repo = await _repository();
          final server = _PowerServer(guest: guest, version: version)
            ..allowPower = true
            ..timeoutPost = true;
          final (:controller, :stop) = await _connect(repo, server);
          await expectLater(
            _shutdown(controller),
            throwsA(
              isA<PveFailure>().having(
                (e) => e.mayHaveExecuted,
                'ambiguous',
                true,
              ),
            ),
          );
          expect(controller.tasks, isEmpty);
          final afterTimeout = List<String>.of(server.requests);
          await expectLater(
            _shutdown(controller),
            throwsA(
              isA<PveFailure>().having(
                (e) => e.message,
                'warning',
                contains('unknown outcome'),
              ),
            ),
          );
          expect(server.requests, afterTimeout);
          expect(server.posts, 1);

          stop();
          expect(server.closed, isTrue);
          final restarted = _PowerServer(guest: guest, version: version);
          final (controller: reopened, stop: _) = await _connect(
            repo,
            restarted,
          );
          expect(reopened.tasks, isEmpty);
          expect(restarted.posts, 0);
          expect(restarted.requests.every((r) => r.startsWith('GET ')), isTrue);
        },
      );

      test('$label: live status disagreement sends no power command', () async {
        final server = _PowerServer(guest: guest, version: version)
          ..allowPower = true
          ..currentGuestStatus = 'stopped';
        final (:controller, stop: _) = await _connect(
          await _repository(),
          server,
        );
        final start = server.requests.length;
        await expectLater(
          _shutdown(controller),
          throwsA(
            isA<PveFailure>().having(
              (e) => e.message,
              'warning',
              contains('Guest state changed'),
            ),
          ),
        );
        expect(server.requests.skip(start), [
          'GET ${guest.statusPath}/current',
        ]);
        expect(controller.tasks, isEmpty);
        expect(server.posts, 0);
      });

      test(
        '$label: a node move invalidates the old target before and during verification',
        () async {
          final server = _PowerServer(guest: guest, version: version)
            ..allowPower = true
            ..holdPreflight = true;
          final (:controller, stop: _) = await _connect(
            await _repository(),
            server,
          );
          final old = controller.inventory!.guests.single;
          final pending = expectLater(
            controller.runAction(
              old,
              GuestAction.shutdown,
              profileId: _profile.id,
            ),
            throwsA(
              isA<PveFailure>().having(
                (error) => error.message,
                'warning',
                contains('Inventory changed during verification'),
              ),
            ),
          );
          await server.preflightStarted.future.timeout(
            const Duration(seconds: 2),
          );
          server.inventoryGuestNode = 'lab-b';
          await controller.refresh();
          final moved = controller.inventory!.guests.single;
          expect(controller.isInventoryWriteSafe, isTrue);
          expect(moved.vmid, old.vmid);
          expect(moved.kind, old.kind);
          expect(moved.status, old.status);
          expect(moved.node, 'lab-b');
          server.releasePreflight.complete();
          await pending;

          final afterMove = List<String>.of(server.requests);
          await expectLater(
            controller.runAction(
              old,
              GuestAction.shutdown,
              profileId: _profile.id,
            ),
            throwsA(
              isA<PveFailure>().having(
                (error) => error.message,
                'warning',
                contains('Guest inventory changed'),
              ),
            ),
          );
          expect(server.requests, afterMove);
          expect(server.requests.where((r) => r.endsWith('/status/current')), [
            'GET ${guest.statusPath}/current',
          ]);
          expect(server.posts, 0);
          expect(controller.tasks, isEmpty);
          expect(controller.isGuestActionBlocked(moved), isFalse);
        },
      );

      test(
        '$label: a denied live preflight does not submit shutdown',
        () async {
          final server = _PowerServer(guest: guest, version: version)
            ..allowPower = true
            ..denyPreflight = true;
          final (:controller, stop: _) = await _connect(
            await _repository(),
            server,
          );
          final start = server.requests.length;
          await expectLater(
            _shutdown(controller),
            throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
          );
          expect(server.requests.skip(start), [
            'GET ${guest.statusPath}/current',
          ]);
          expect(controller.tasks, isEmpty);
          expect(server.posts, 0);
        },
      );
    }
  }
}
