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
const _guestPath = '/api2/json/nodes/lab-a/qemu/101/status';
const _resources = '/api2/json/cluster/resources';
const _upid =
    'UPID:lab-a:00000001:00000002:68E77800:qmshutdown:101:fixture@pve:';
const _taskStatus = '/api2/json/nodes/lab-a/tasks/$_upid/status';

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
  final requests = <String>[];
  final unexpected = <String>[];
  final statusStarted = Completer<void>();
  final releaseStatus = Completer<void>();
  final reconciliationStarted = Completer<void>();
  final releaseReconciliation = Completer<void>();
  bool timeoutPost = false;
  bool holdTaskStatus = false;
  bool holdReconciliation = false;
  bool closed = false;
  bool allowPower = false;
  String currentGuestStatus = 'running';
  String inventoryGuestStatus = 'running';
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
    final expectedQuery = route == '/api2/json/nodes/lab-a/tasks'
        ? uri.queryParametersAll.length == 2 &&
              listEquals(uri.queryParametersAll['limit'], const ['20']) &&
              listEquals(uri.queryParametersAll['source'], const ['all'])
        : uri.queryParameters.isEmpty;
    if (closed ||
        uri.origin != Uri.parse(_profile.endpoint).origin ||
        request.headers['Authorization'] != _credentials.header ||
        request.followRedirects ||
        request.maxRedirects != 0 ||
        request.data != null ||
        !expectedQuery) {
      unexpected.add(key);
      throw StateError('Unexpected request in socket-free fixture');
    }
    requests.add(key);
    Object? data;
    switch (key) {
      case 'GET /api2/json/version':
        data = {'version': '9.2.0'};
      case 'GET $_resources':
        if (holdReconciliation && posts != 0) {
          if (!reconciliationStarted.isCompleted) {
            reconciliationStarted.complete();
          }
          await releaseReconciliation.future;
        }
        data = [
          {'type': 'node', 'node': 'lab-a', 'status': 'online'},
          {
            'type': 'qemu',
            'node': 'lab-a',
            'vmid': 101,
            'name': 'Test VM',
            'status': inventoryGuestStatus,
          },
          ...extraInventoryRows,
        ];
      case 'GET /api2/json/nodes/lab-a/storage':
      case 'GET /api2/json/nodes/lab-a/tasks':
        data = const [];
      case 'GET $_guestPath/current' when allowPower:
        data = {'status': currentGuestStatus};
      case 'POST $_guestPath/shutdown' when allowPower:
        if (timeoutPost) {
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.receiveTimeout,
          );
        }
        data = _upid;
      case 'GET $_taskStatus' when allowPower && holdTaskStatus:
        if (!statusStarted.isCompleted) statusStarted.complete();
        await releaseStatus.future;
        data = {'status': 'stopped', 'exitstatus': 'OK'};
      default:
        unexpected.add(key);
        throw StateError('Unlisted socket-free fixture route');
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
    if (!server.releaseStatus.isCompleted) server.releaseStatus.complete();
    if (!server.releaseReconciliation.isCompleted) {
      server.releaseReconciliation.complete();
    }
    expect(server.unexpected, isEmpty);
  });
  await controller.initialize();
  expect(controller.active?.id, _profile.id);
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

  test(
    'UPID acceptance stays running until task and inventory reconcile',
    () async {
      final server = _PowerServer()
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
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isTrue,
      );
      expect(server.requests.skip(start), [
        'GET $_guestPath/current',
        'POST $_guestPath/shutdown',
        'GET $_taskStatus',
      ]);

      server.inventoryGuestStatus = 'stopped';
      server.releaseStatus.complete();
      await server.reconciliationStarted.future.timeout(
        const Duration(seconds: 2),
      );
      expect(controller.tasks.single.outcome, OperationOutcome.succeeded);
      expect(controller.inventory!.guests.single.status, 'running');
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isTrue,
      );

      server.releaseReconciliation.complete();
      await reconciled.future.timeout(const Duration(seconds: 2));
      expect(controller.inventory!.guests.single.status, 'stopped');
      expect(server.posts, 1);
    },
  );

  test(
    'an ambiguous timeout stays blocked and is never replayed on reopening',
    () async {
      final repo = await _repository();
      final server = _PowerServer()
        ..allowPower = true
        ..timeoutPost = true;
      final (:controller, :stop) = await _connect(repo, server);
      await expectLater(
        _shutdown(controller),
        throwsA(
          isA<PveFailure>().having((e) => e.mayHaveExecuted, 'ambiguous', true),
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
      final restarted = _PowerServer();
      final (controller: reopened, stop: _) = await _connect(repo, restarted);
      expect(reopened.tasks, isEmpty);
      expect(restarted.posts, 0);
      expect(restarted.requests.every((r) => r.startsWith('GET ')), isTrue);
    },
  );

  test('live status disagreement sends no power command', () async {
    final server = _PowerServer()
      ..allowPower = true
      ..currentGuestStatus = 'stopped';
    final (:controller, stop: _) = await _connect(await _repository(), server);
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
    expect(server.requests.skip(start), ['GET $_guestPath/current']);
    expect(controller.tasks, isEmpty);
    expect(server.posts, 0);
  });
}
