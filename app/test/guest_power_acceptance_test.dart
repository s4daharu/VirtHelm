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
import 'package:virthelm/ui/shell.dart';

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
      'UPID:lab-a:00000001:000000002:68E77800:$taskType:101:${_credentials.tokenId}:';
  Map<String, Object?> taskStatus({String? exit = 'OK'}) => {
    'upid': upid,
    'node': 'lab-a',
    'type': taskType,
    'id': '101',
    'user': 'fixture@pve',
    'tokenid': 'offline',
    'status': 'stopped',
    'exitstatus': ?exit,
  };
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
  bool knownPowerHistory = false;
  String currentGuestStatus = 'running';
  String inventoryGuestStatus = 'running';
  String inventoryGuestNode = 'lab-a';
  String? originalNodeStatus = 'online';
  bool inventoryGuestVisible = true;
  bool inventoryGuestIsTemplate = false;
  String? inventoryGuestKind;
  String? inventoryGuestName;
  Object? powerReceipt;
  Map<String, Object?>? powerTaskStatus;
  Object? taskStatusEnvelope;
  int taskStatusHttpCode = 200;
  final extraInventoryRows = <Map<String, Object>>[];

  final permissionReplies = <int, FutureOr<({int code, Object body})>>{};
  final statusReplies = <String, FutureOr<({int code, Object body})>>{};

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
    final aclPath = uri.queryParameters['path'];
    final permissionVmid = key == 'GET /api2/json/access/permissions'
        ? permissionReplies.keys
              .where((id) => aclPath == '/vms/$id')
              .firstOrNull
        : null;
    final expectedQuery = permissionVmid != null
        ? uri.queryParametersAll.length == 1 &&
              uri.queryParametersAll['path']!.length == 1
        : const {
            '/api2/json/nodes/lab-a/tasks',
            '/api2/json/nodes/lab-b/tasks',
            '/api2/json/nodes/lab-a /tasks',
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
    requests.add(permissionVmid == null ? key : '$key?path=$aclPath');
    Object? data;
    Object? envelope;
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
          if (originalNodeStatus != null)
            {'type': 'node', 'node': 'lab-a', 'status': originalNodeStatus},
          if (inventoryGuestNode == 'lab-b')
            {'type': 'node', 'node': 'lab-b', 'status': 'online'},
          if (inventoryGuestVisible)
            {
              'type': inventoryGuestKind ?? guest.name,
              'node': inventoryGuestNode,
              'vmid': 101,
              'name': inventoryGuestName ?? guest.label,
              'status': inventoryGuestStatus,
              if (inventoryGuestIsTemplate) 'template': 1,
            },
          ...extraInventoryRows,
        ];
      case 'GET /api2/json/nodes/lab-a/tasks' when knownPowerHistory:
        data = [guest.taskStatus()];
      case 'GET /api2/json/nodes/lab-a/storage':
      case 'GET /api2/json/nodes/lab-a/tasks':
      case 'GET /api2/json/nodes/lab-b/storage':
      case 'GET /api2/json/nodes/lab-b/tasks':
      case 'GET /api2/json/nodes/lab-a /storage':
      case 'GET /api2/json/nodes/lab-a /tasks':
        data = const [];
      case 'GET /api2/json/access/permissions' when permissionVmid != null:
        final reply = await permissionReplies[permissionVmid]!;
        status = reply.code;
        data = reply.body;
      case _ when request.method == 'GET' && statusReplies.containsKey(route):
        final reply = await statusReplies[route]!;
        status = reply.code;
        data = reply.body;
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
        data = powerReceipt ?? guest.upid;
      case _
          when allowPower &&
              holdTaskStatus &&
              key == 'GET ${guest.taskStatusPath}':
        if (!statusStarted.isCompleted) statusStarted.complete();
        await releaseStatus.future;
        status = taskStatusHttpCode;
        envelope = taskStatusEnvelope;
        data = powerTaskStatus ?? guest.taskStatus();
      default:
        unexpected.add(key);
        throw StateError('Unlisted socket-free fixture route');
    }
    return ResponseBody.fromString(
      // A raw string here simulates a response that fails Dio's JSON decoder.
      envelope is String ? envelope : jsonEncode(envelope ?? {'data': data}),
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

const _permissions = 'GET /api2/json/access/permissions?path=/vms';
const _vmStatus = '/api2/json/nodes/lab-a/qemu/101/status/current';
const _ctStatus = '/api2/json/nodes/lab-a/lxc/102/status/current';

Map<String, Object> _workload(int id, {String status = 'stopped'}) => {
  'type': 'lxc',
  'node': 'lab-a',
  'vmid': id,
  'name': 'Workload $id',
  'status': status,
};

({int code, Object body}) _grant(int id) => (
  code: 200,
  body: {
    '/vms/$id': {'VM.PowerMgmt': 0, 'VM.Audit': 1},
  },
);

Future<void> _openPowerReview(
  WidgetTester tester,
  AppController controller,
) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      ),
      home: Scaffold(body: GuestInventoryTab(controller: controller)),
    ),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Review guest power'));
  await tester.tap(find.text('Review guest power'));
  await tester.pumpAndSettle();
  for (final guest in controller.inventory!.guests) {
    await _show(tester, guest.name);
    await tester.tap(find.text(guest.name));
    await tester.pumpAndSettle();
  }
  await tester.tap(
    find.text('Review (${controller.inventory!.guests.length}/10)'),
  );
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, String label) async {
  final scroll = find
      .descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(
    find.textContaining(label).hitTestable(),
    120,
    scrollable: scroll,
  );
}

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
    'power review skips reads for placeholder, alias and invalid node names',
    () async {
      final server = _PowerServer()
        ..permissionReplies[101] = (code: 403, body: {});
      final (:controller, stop: _) = await _connect(
        await _repository(),
        server,
      );
      final before = List<String>.of(server.requests);
      for (final node in [
        'Unknown',
        'localhost',
        'LOCALHOST',
        '..',
        'a/b',
        'pve-',
      ]) {
        final snapshot = Inventory.fromResources([
          // A missing node/id becomes the display placeholder "Unknown".
          {
            'type': 'node',
            if (node != 'Unknown') 'node': node,
            'status': 'online',
          },
          {'type': 'qemu', 'node': node, 'vmid': 101, 'status': 'running'},
        ]);
        controller.inventory = snapshot;
        expect(
          await controller.inspectGuestPower(
            snapshot,
            snapshot.guests.single,
            GuestAction.shutdown,
            profileId: _profile.id,
            generation: controller.connectionGeneration,
            stillReviewing: () => true,
          ),
          GuestPowerReviewFinding.unconfirmedNode,
          reason: node,
        );
      }
      expect(server.requests, before);
    },
  );

  test(
    'power preflight rejects a conflicting or malformed status identity before any command',
    () async {
      for (final kind in _GuestFixture.values) {
        final server = _PowerServer(guest: kind)
          ..permissionReplies[101] = _grant(101);
        final (:controller, stop: _) = await _connect(
          await _repository(),
          server,
        );
        final snapshot = controller.inventory!;
        final path = '${kind.statusPath}/current';
        Future<GuestPowerReviewFinding> check(Map<String, Object?> fields) {
          server.statusReplies[path] = (
            code: 200,
            body: {'status': 'running', ...fields},
          );
          return controller.inspectGuestPower(
            snapshot,
            snapshot.guests.single,
            GuestAction.shutdown,
            profileId: _profile.id,
            generation: controller.connectionGeneration,
            stillReviewing: () => true,
          );
        }

        for (final fields in <Map<String, Object?>>[
          for (final id in [102, null, '101', 101.5, true]) {'vmid': id},
          for (final flag in [1, true, 'invalid', null]) {'template': flag},
        ]) {
          expect(
            await check(fields),
            GuestPowerReviewFinding.readUnavailable,
            reason: '$kind $fields',
          );
          await expectLater(
            _shutdown(controller),
            throwsA(
              isA<PveFailure>().having(
                (error) => error.message,
                'identity warning',
                contains(fields.containsKey('vmid') ? 'VMID' : 'template'),
              ),
            ),
          );
          expect(
            controller.isGuestActionBlocked(snapshot.guests.single),
            isFalse,
          );
        }
        for (final fields in <Map<String, Object?>>[
          {},
          {'vmid': 101, 'template': 0},
          {'vmid': 101, 'template': false},
        ]) {
          expect(
            await check(fields),
            GuestPowerReviewFinding.checkedMatch,
            reason: '$kind $fields',
          );
        }
        expect(server.posts, 0);
        expect(controller.tasks, isEmpty);
      }
    },
  );

  testWidgets(
    'explicit power check reads exact eligible guests only and never submits',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = _PowerServer()
        ..inventoryGuestStatus = 'stopped'
        ..extraInventoryRows.addAll([
          _workload(102),
          _workload(103, status: 'running'),
        ])
        ..permissionReplies[101] = _grant(101)
        ..permissionReplies[102] = _grant(102)
        ..statusReplies[_vmStatus] = (code: 200, body: {'status': 'stopped'})
        ..statusReplies[_ctStatus] = (code: 200, body: {'status': 'running'});
      final (:controller, stop: _) = (await tester.runAsync(
        () async => _connect(await _repository(), server),
      ))!;
      final before = server.requests.length;
      await _openPowerReview(tester, controller);
      expect(server.requests, hasLength(before));
      expect(find.text('Check with Proxmox'), findsOneWidget);
      await _show(tester, 'Check with Proxmox');
      await tester.tap(find.text('Check with Proxmox'));
      await tester.pumpAndSettle();
      expect(server.requests.skip(before), [
        '$_permissions/101',
        'GET $_vmStatus',
        '$_permissions/102',
        'GET $_ctStatus',
      ]);
      expect(server.posts, 0);
      expect(controller.tasks, isEmpty);
      expect(find.textContaining('2 blocked'), findsOneWidget);
      await _show(tester, 'State changed');
      await _show(tester, 'Power permission reported');
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
      await tester.pumpAndSettle();
      expect(find.textContaining('Review expired'), findsOneWidget);
      expect(find.textContaining('Power permission reported'), findsNothing);
    },
  );

  testWidgets(
    'guided power review pauses for explicit decisions and never acts or rebinds',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = _PowerServer()
        ..inventoryGuestStatus = 'stopped'
        ..extraInventoryRows.addAll([
          _workload(102, status: 'unknown'),
          _workload(103),
        ]);
      final (:controller, stop: _) = (await tester.runAsync(
        () async => _connect(await _repository(), server),
      ))!;
      final snapshot = controller.inventory!;
      final before = server.requests.length;
      await _openPowerReview(tester, controller);
      final retiredCheck = tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Check with Proxmox'),
          )
          .onPressed!;
      final retiredEdit = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Edit selection'))
          .onPressed!;
      await _show(tester, 'Start guided review');
      await tester.tap(find.text('Start guided review'));
      await tester.pumpAndSettle();

      final open = find.byKey(const Key('guided-power-open'));
      final record = find.byKey(const Key('guided-power-record'));
      final defer = find.byKey(const Key('guided-power-defer'));
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      retiredCheck();
      retiredEdit();
      await tester.pumpAndSettle();
      expect(find.text('Workload 1 of 3'), findsOneWidget);
      expect(server.requests, hasLength(before));
      await _show(tester, 'Open guest details');
      final retiredOpen = tester.widget<OutlinedButton>(open).onPressed!;
      await tap(open);
      final detail = tester.widget<GuestPage>(find.byType(GuestPage));
      expect(detail.guest, same(snapshot.guests.first));
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Workload 1 of 3'), findsOneWidget);

      await _show(tester, 'Record review');
      final retiredReview = tester.widget<FilledButton>(record).onPressed!;
      await tap(record);
      expect(find.text('Workload 2 of 3'), findsOneWidget);
      retiredOpen();
      retiredReview();
      await tester.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(tester.widget<FilledButton>(record).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(open).onPressed, isNull);
      expect(find.textContaining('guest state is unknown'), findsOneWidget);
      await _show(tester, 'Defer workload');
      await tap(defer);
      expect(find.text('Workload 3 of 3'), findsOneWidget);
      await _show(tester, 'Record review');
      await tap(record);
      expect(find.text('Review checklist finished'), findsOneWidget);
      expect(find.text('2 reviewed · 1 deferred'), findsOneWidget);
      expect(find.textContaining('was not tracked'), findsOneWidget);
      await _show(tester, 'Workload 102 · Deferred');
      expect(server.requests, hasLength(before));
      expect(server.posts, 0);
      expect(controller.tasks, isEmpty);

      await tester.runAsync(controller.refresh);
      await tester.pumpAndSettle();
      expect(controller.inventory, isNot(same(snapshot)));
      expect(find.textContaining('Review expired'), findsOneWidget);
      expect(find.text('2 reviewed · 1 deferred'), findsNothing);
      retiredOpen();
      await tester.pumpAndSettle();
      expect(find.byType(GuestPage), findsNothing);
      expect(server.posts, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  test(
    'power checks preserve unknown evidence and never probe a blocked target',
    () async {
      final server = _PowerServer()
        ..inventoryGuestStatus = 'stopped'
        ..extraInventoryRows.addAll([
          for (var id = 102; id <= 108; id++) _workload(id),
          _workload(109, status: 'running'),
        ])
        ..permissionReplies[101] = (code: 403, body: {})
        ..permissionReplies[102] = _grant(999)
        ..permissionReplies[103] = (
          code: 200,
          body: {
            '/vms/103': {'VM.Audit': 1},
          },
        )
        ..permissionReplies[104] = (
          code: 200,
          body: {
            '/vms/104': {'VM.PowerMgmt': 1, 'Bad': 2},
          },
        )
        ..permissionReplies[105] = (
          code: 200,
          body: {
            '/vms/105': {
              'VM.PowerMgmt': 1,
              for (var i = 0; i < 128; i++) 'Z.$i': 1,
            },
          },
        )
        ..permissionReplies[106] = _grant(106)
        ..permissionReplies[107] = _grant(107)
        ..permissionReplies[108] = _grant(108)
        ..statusReplies['/api2/json/nodes/lab-a/lxc/106/status/current'] = (
          code: 403,
          body: {},
        )
        ..statusReplies['/api2/json/nodes/lab-a/lxc/107/status/current'] = (
          code: 200,
          body: {},
        )
        ..statusReplies['/api2/json/nodes/lab-a/lxc/108/status/current'] = (
          code: 200,
          body: {'status': 'stopped'},
        );
      final (:controller, stop: _) = await _connect(
        await _repository(),
        server,
      );
      final snapshot = controller.inventory!;
      final before = server.requests.length;
      final findings = <int, GuestPowerReviewFinding>{};
      for (final guest in snapshot.guests) {
        findings[guest.vmid] = await controller.inspectGuestPower(
          snapshot,
          guest,
          GuestAction.start,
          profileId: _profile.id,
          generation: controller.connectionGeneration,
          stillReviewing: () => true,
        );
      }
      expect(findings, {
        101: GuestPowerReviewFinding.readDenied,
        102: GuestPowerReviewFinding.permissionIncomplete,
        103: GuestPowerReviewFinding.permissionMissing,
        104: GuestPowerReviewFinding.permissionIncomplete,
        105: GuestPowerReviewFinding.permissionIncomplete,
        106: GuestPowerReviewFinding.readDenied,
        107: GuestPowerReviewFinding.liveStateUnknown,
        108: GuestPowerReviewFinding.checkedMatch,
        109: GuestPowerReviewFinding.incompatibleState,
      });
      expect(server.requests.skip(before), [
        for (var id = 101; id <= 108; id++) ...[
          '$_permissions/$id',
          if (id >= 106) 'GET /api2/json/nodes/lab-a/lxc/$id/status/current',
        ],
      ]);
      expect(controller.isInventoryWriteSafe, isTrue);
      expect(server.posts, 0);
    },
  );

  testWidgets(
    'editing an in-flight review stops later reads and discards earlier evidence',
    (tester) async {
      final pending = Completer<({int code, Object body})>();
      final server = _PowerServer()
        ..inventoryGuestStatus = 'stopped'
        ..extraInventoryRows.addAll([_workload(102), _workload(103)])
        ..permissionReplies[101] = _grant(101)
        ..statusReplies[_vmStatus] = (code: 200, body: {'status': 'stopped'})
        ..permissionReplies[102] = pending.future;
      final (:controller, stop: _) = (await tester.runAsync(
        () async => _connect(await _repository(), server),
      ))!;
      final before = server.requests.length;
      await _openPowerReview(tester, controller);
      await _show(tester, 'Check with Proxmox');
      await tester.tap(find.text('Check with Proxmox'));
      await tester.tap(find.text('Check with Proxmox'));
      await tester.pumpAndSettle();
      expect(server.requests.skip(before), [
        '$_permissions/101',
        'GET $_vmStatus',
        '$_permissions/102',
      ]);
      await _show(tester, 'Edit selection');
      await tester.tap(find.text('Edit selection'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review (3/10)'));
      pending.complete(_grant(102));
      await tester.pumpAndSettle();
      expect(server.requests.length, before + 3);
      expect(
        find.textContaining('Permission and live status not checked'),
        findsOneWidget,
      );
      expect(find.textContaining('Power permission reported'), findsNothing);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  for (final obsolete in [false, true]) {
    test(
      'power status 401 after refresh=$obsolete only revokes a current observation',
      () async {
        final pending = Completer<({int code, Object body})>();
        final server = _PowerServer()
          ..permissionReplies[101] = _grant(101)
          ..statusReplies[_vmStatus] = pending.future;
        final (:controller, stop: _) = await _connect(
          await _repository(),
          server,
        );
        final snapshot = controller.inventory!;
        final check = controller.inspectGuestPower(
          snapshot,
          snapshot.guests.single,
          GuestAction.shutdown,
          profileId: _profile.id,
          generation: controller.connectionGeneration,
          stillReviewing: () => true,
        );
        await pumpEventQueue();
        expect(server.requests.last, 'GET $_vmStatus');
        if (obsolete) await controller.refresh();
        pending.complete((code: 401, body: {}));
        expect(await check, GuestPowerReviewFinding.expired);
        expect(controller.isInventoryWriteSafe, obsolete);
        expect(server.posts, 0);
      },
    );
  }

  for (final variant in [
    'unchanged',
    'moved',
    'missing',
    'template',
    'other kind',
    'renamed or replaced',
    'node offline',
    'node not visible',
    'duplicate node',
    'non-exact node',
    'unknown',
  ]) {
    test(
      'worker OK cannot unlock an independently unconfirmed guest: $variant',
      () async {
        final server = _PowerServer()
          ..allowPower = true
          ..holdTaskStatus = true;
        final (:controller, stop: _) = await _connect(
          await _repository(),
          server,
        );
        final original = controller.inventory!.guests.single;
        await _shutdown(controller);
        await server.statusStarted.future.timeout(const Duration(seconds: 2));
        if (variant != 'unchanged') server.inventoryGuestStatus = 'stopped';
        if (variant == 'moved') server.inventoryGuestNode = 'lab-b';
        if (variant == 'missing') server.inventoryGuestVisible = false;
        if (variant == 'template') server.inventoryGuestIsTemplate = true;
        if (variant == 'other kind') server.inventoryGuestKind = 'lxc';
        if (variant == 'renamed or replaced') {
          server.inventoryGuestName = 'New name';
        }
        if (variant == 'node offline') server.originalNodeStatus = 'offline';
        if (variant == 'node not visible') server.originalNodeStatus = null;
        if (variant == 'duplicate node' || variant == 'non-exact node') {
          final name = variant == 'duplicate node' ? 'lab-a' : 'lab-a ';
          server.extraInventoryRows.add({
            'type': 'node',
            'node': name,
            'status': 'online',
          });
          if (variant == 'non-exact node') server.originalNodeStatus = null;
        }
        if (variant == 'unknown') server.inventoryGuestStatus = 'unknown';
        server.releaseStatus.complete();
        await pumpEventQueue();
        expect(controller.tasks.single.outcome, OperationOutcome.unknown);
        expect(controller.tasks.single.detail, contains('Worker reported OK'));
        expect(controller.isGuestActionBlocked(original), isTrue);
        expect(
          controller.isProvisioningTargetBlocked('lxc', 'lab-b', 101),
          isTrue,
        );
        expect(server.posts, 1);
        expect(
          server.requests.where((r) => r == 'GET $_resources'),
          hasLength(2),
        );
      },
    );
  }

  final unverifiedReplies = <({String label, int code, Object? envelope})>[
    (label: 'missing data', code: 200, envelope: {'message': 'not a status'}),
    (label: 'not a map', code: 200, envelope: []),
    (label: 'broken JSON document', code: 200, envelope: '{not valid JSON'),
    (label: 'null data', code: 200, envelope: {'data': null}),
    (label: 'bad or missing worker', code: 400, envelope: null),
    (
      label: 'auth failure with malformed body',
      code: 401,
      envelope: '{not valid JSON',
    ),
    (label: 'denied', code: 403, envelope: null),
    (label: 'missing task', code: 404, envelope: null),
  ];
  for (final reply in unverifiedReplies) {
    test(
      'unverified power status stays held with no follow-up: ${reply.label}',
      () async {
        final server = _PowerServer()
          ..allowPower = true
          ..holdTaskStatus = true
          ..taskStatusHttpCode = reply.code
          ..taskStatusEnvelope = reply.envelope;
        final (:controller, stop: _) = await _connect(
          await _repository(),
          server,
        );
        final original = controller.inventory!.guests.single;
        final before = server.requests.length;
        await _shutdown(controller);
        await server.statusStarted.future.timeout(const Duration(seconds: 2));
        server.releaseStatus.complete();
        await pumpEventQueue();
        expect(controller.tasks.single.outcome, OperationOutcome.unknown);
        expect(controller.isGuestActionBlocked(original), isTrue);
        expect(controller.incidents, isNotEmpty);
        if (reply.code == 401) {
          expect(controller.clusterStatusSession, isNull);
          expect(controller.message, contains('Authentication failed'));
        } else {
          expect(controller.clusterStatusSession, isNotNull);
        }
        expect(server.requests.skip(before), [
          'GET ${server.guest.statusPath}/current',
          'POST ${server.guest.statusPath}/shutdown',
          'GET ${server.guest.taskStatusPath}',
        ]);
      },
    );
  }

  for (final restored in [false, true]) {
    test(
      'late power status after external authentication loss (restored=$restored) cannot reconcile',
      () async {
        final server = _PowerServer()
          ..allowPower = true
          ..holdTaskStatus = true;
        final (:controller, stop: _) = await _connect(
          await _repository(),
          server,
        );
        final original = controller.inventory!.guests.single;
        final session = controller.clusterStatusSession!;
        await _shutdown(controller);
        await server.statusStarted.future.timeout(const Duration(seconds: 2));
        server.statusReplies['/api2/json/cluster/status'] = (
          code: 401,
          body: {},
        );
        expect(await controller.inspectClusterStatus(session), isNull);
        expect(controller.clusterStatusSession, isNull);
        server.inventoryGuestStatus = 'stopped';
        if (restored) {
          await controller.refresh();
          expect(controller.clusterStatusSession, isNotNull);
          expect(controller.clusterStatusSession, isNot(session));
        }
        final before = List<String>.of(server.requests);
        server.releaseStatus.complete();
        await pumpEventQueue();
        expect(controller.tasks.single.outcome, OperationOutcome.unknown);
        expect(controller.isGuestActionBlocked(original), isTrue);
        expect(server.requests, before);
      },
    );
  }

  test(
    'late power inventory after external authentication loss stays held',
    () async {
      final server = _PowerServer()
        ..allowPower = true
        ..holdTaskStatus = true
        ..holdReconciliation = true;
      final (:controller, stop: _) = await _connect(
        await _repository(),
        server,
      );
      final original = controller.inventory!.guests.single;
      final session = controller.clusterStatusSession!;
      await _shutdown(controller);
      await server.statusStarted.future.timeout(const Duration(seconds: 2));
      server.inventoryGuestStatus = 'stopped';
      server.releaseStatus.complete();
      await server.reconciliationStarted.future.timeout(
        const Duration(seconds: 2),
      );
      server.statusReplies['/api2/json/cluster/status'] = (code: 401, body: {});
      expect(await controller.inspectClusterStatus(session), isNull);
      expect(controller.clusterStatusSession, isNull);
      final before = List<String>.of(server.requests);
      server.releaseReconciliation.complete();
      await pumpEventQueue();
      expect(controller.tasks.single.outcome, OperationOutcome.unknown);
      expect(controller.isGuestActionBlocked(original), isTrue);
      expect(server.requests, before);
      expect(controller.inventory!.guests.single.status, 'running');
    },
  );

  for (final exit in <String?>[
    'WARNINGS: 1',
    'unexpected status',
    'invalid\nstatus',
    'unable to get last line from task log',
    null,
    '',
  ]) {
    test(
      'ambiguous worker exit is unknown even with matching inventory: $exit',
      () async {
        final server = _PowerServer()
          ..allowPower = true
          ..holdTaskStatus = true
          ..powerTaskStatus = _GuestFixture.qemu.taskStatus(exit: exit);
        final (:controller, stop: _) = await _connect(
          await _repository(),
          server,
        );
        await _shutdown(controller);
        await server.statusStarted.future.timeout(const Duration(seconds: 2));
        server.inventoryGuestStatus = 'stopped';
        server.releaseStatus.complete();
        await pumpEventQueue();
        expect(controller.tasks.single.outcome, OperationOutcome.unknown);
        expect(
          controller.isGuestActionBlocked(controller.inventory!.guests.single),
          isTrue,
        );
        expect(server.posts, 1);
        expect(
          server.requests.where((r) => r == 'GET $_resources'),
          hasLength(1),
        );
      },
    );
  }

  test(
    'verified worker failure stays failed without claiming a power change',
    () async {
      final server = _PowerServer()
        ..allowPower = true
        ..holdTaskStatus = true
        ..powerTaskStatus = _GuestFixture.qemu.taskStatus(
          exit: 'QMP command failed',
        );
      final (:controller, stop: _) = await _connect(
        await _repository(),
        server,
      );
      await _shutdown(controller);
      await server.statusStarted.future.timeout(const Duration(seconds: 2));
      server.releaseStatus.complete();
      await pumpEventQueue();
      expect(controller.tasks.single.outcome, OperationOutcome.failed);
      expect(
        controller.tasks.single.detail,
        contains('Worker reported failure'),
      );
      expect(controller.inventory!.guests.single.status, 'running');
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isFalse,
      );
      expect(server.posts, 1);
    },
  );

  test(
    'an already tracked receipt cannot bind a second submitted action',
    () async {
      final server = _PowerServer()
        ..allowPower = true
        ..holdTaskStatus = true;
      final (:controller, stop: _) = await _connect(
        await _repository(),
        server,
      );
      await _shutdown(controller);
      await server.statusStarted.future.timeout(const Duration(seconds: 2));
      server.inventoryGuestStatus = 'stopped';
      server.releaseStatus.complete();
      await pumpEventQueue();
      expect(controller.tasks.single.outcome, OperationOutcome.succeeded);

      // A later operator deliberately acts again after an external restart,
      // but this fixture returns the first operation's receipt again.
      server.inventoryGuestStatus = 'running';
      await controller.refresh();
      await expectLater(
        _shutdown(controller),
        throwsA(
          isA<PveFailure>().having(
            (failure) => failure.mayHaveExecuted,
            'uncertain',
            true,
          ),
        ),
      );
      expect(controller.tasks.single.outcome, OperationOutcome.succeeded);
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isTrue,
      );
      expect(server.posts, 2);
      expect(
        server.requests.where(
          (r) => r == 'GET ${_GuestFixture.qemu.taskStatusPath}',
        ),
        hasLength(1),
      );
    },
  );

  test(
    'a receipt already in visible server history cannot bind a new action',
    () async {
      final server = _PowerServer()
        ..allowPower = true
        ..knownPowerHistory = true
        ..holdTaskStatus = true;
      final (:controller, stop: _) = await _connect(
        await _repository(),
        server,
      );
      expect(controller.serverTasks.single.upid, server.guest.upid);
      final before = server.requests.length;
      await expectLater(
        _shutdown(controller),
        throwsA(
          isA<PveFailure>().having(
            (failure) => failure.mayHaveExecuted,
            'uncertain',
            true,
          ),
        ),
      );
      expect(controller.tasks, isEmpty);
      expect(
        controller.isGuestActionBlocked(controller.inventory!.guests.single),
        isTrue,
      );
      expect(server.requests.skip(before), [
        'GET ${server.guest.statusPath}/current',
        'POST ${server.guest.statusPath}/shutdown',
      ]);
    },
  );

  test(
    'a power observation completing in the background cannot release the hold',
    () async {
      final server = _PowerServer()
        ..allowPower = true
        ..holdTaskStatus = true
        ..holdReconciliation = true;
      final (:controller, stop: _) = await _connect(
        await _repository(),
        server,
      );
      final original = controller.inventory!.guests.single;
      await _shutdown(controller);
      await server.statusStarted.future.timeout(const Duration(seconds: 2));
      server.inventoryGuestStatus = 'stopped';
      server.releaseStatus.complete();
      await server.reconciliationStarted.future.timeout(
        const Duration(seconds: 2),
      );
      controller.setForeground(false);
      server.releaseReconciliation.complete();
      await pumpEventQueue();
      expect(controller.tasks.single.outcome, OperationOutcome.unknown);
      expect(controller.isGuestActionBlocked(original), isTrue);
      expect(controller.tasks.single.detail, contains('Worker reported OK'));
      expect(server.posts, 1);
      final reads = server.requests.where((r) => r == 'GET $_resources');
      expect(reads, hasLength(2));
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
          expect(controller.tasks.single.outcome, OperationOutcome.running);
          expect(
            controller.tasks.single.detail,
            contains('Checking the guest state'),
          );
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
          expect(controller.tasks.single.outcome, OperationOutcome.succeeded);
          expect(server.posts, 1);
        },
      );

      test(
        '$label: an unbound reply keeps the VMID held without polling',
        () async {
          for (final reply in <Object>[
            'UPID:',
            guest.upid.replaceFirst('lab-a', 'lab-b'),
            guest.upid.replaceFirst(guest.taskType, 'hastop'),
            guest.upid.replaceFirst(guest.taskType, 'qmreboot'),
            guest.upid.replaceFirst(':101:', ':102:'),
            guest.upid.replaceFirst(':101:', ':0101:'),
            guest.upid.replaceFirst('00000001:', '01:'),
            guest.upid.replaceFirst(_credentials.tokenId, 'fixture@pve'),
            guest.upid.replaceFirst('!offline', '!other'),
            {'upid': guest.upid},
          ]) {
            final server = _PowerServer(guest: guest, version: version)
              ..allowPower = true
              ..powerReceipt = reply;
            final (:controller, stop: _) = await _connect(
              await _repository(),
              server,
            );
            final baseline = server.requests.length;
            await expectLater(
              _shutdown(controller),
              throwsA(
                isA<PveFailure>()
                    .having(
                      (failure) => failure.mayHaveExecuted,
                      'uncertain',
                      true,
                    )
                    .having(
                      (failure) => failure.message,
                      'safe message',
                      isNot(contains(_credentials.tokenId)),
                    ),
              ),
              reason: '$reply',
            );
            expect(controller.tasks, isEmpty, reason: '$reply');
            expect(
              controller.isGuestActionBlocked(
                controller.inventory!.guests.single,
              ),
              isTrue,
            );
            expect(server.requests.skip(baseline), [
              'GET ${guest.statusPath}/current',
              'POST ${guest.statusPath}/shutdown',
            ], reason: '$reply');

            // A refresh to a different node must not turn the same VMID into
            // a fresh writable target in this connection.
            server.inventoryGuestNode = 'lab-b';
            await controller.refresh();
            final moved = controller.inventory!.guests.single;
            expect(controller.isGuestActionBlocked(moved), isTrue);
            final beforeTap = List<String>.of(server.requests);
            await expectLater(
              _shutdown(controller),
              throwsA(
                isA<PveFailure>().having(
                  (failure) => failure.mayHaveExecuted,
                  'uncertain',
                  true,
                ),
              ),
            );
            expect(server.requests, beforeTap);
            expect(server.posts, 1);
          }
        },
      );

      test(
        '$label: anonymous or contradictory task status never proves completion',
        () async {
          for (final fields in <Map<String, Object?>>[
            {'status': 'stopped', 'exitstatus': 'OK'},
            {
              ...guest.taskStatus(),
              'upid': guest.upid.replaceFirst(':101:', ':102:'),
            },
            {...guest.taskStatus(), 'node': 'lab-b'},
            {...guest.taskStatus(), 'type': 'qmreboot'},
            {...guest.taskStatus(), 'id': 101},
            {...guest.taskStatus(), 'id': '102'},
            {...guest.taskStatus(), 'user': 'other@pve'},
            {...guest.taskStatus(), 'tokenid': 'other'},
            {...guest.taskStatus()}..remove('tokenid'),
          ]) {
            final server = _PowerServer(guest: guest, version: version)
              ..allowPower = true
              ..holdTaskStatus = true
              ..powerTaskStatus = fields;
            final (:controller, stop: _) = await _connect(
              await _repository(),
              server,
            );
            await _shutdown(controller);
            await server.statusStarted.future.timeout(
              const Duration(seconds: 2),
            );
            server.inventoryGuestStatus = 'stopped';
            server.releaseStatus.complete();
            await pumpEventQueue();
            final task = controller.tasks.single;
            expect(task.outcome, OperationOutcome.unknown, reason: '$fields');
            expect(task.detail, isNot(contains(_credentials.tokenId)));
            expect(
              controller.isGuestActionBlocked(
                controller.inventory!.guests.single,
              ),
              isTrue,
            );
            expect(server.posts, 1);
            // A mismatched worker has no terminal evidence. It must
            // not trigger an independent reconciliation request at all.
            expect(
              server.requests.where((r) => r == 'GET $_resources'),
              hasLength(1),
              reason: '$fields',
            );
            expect(
              server.requests.where(
                (path) => path == 'GET ${guest.taskStatusPath}',
              ),
              hasLength(1),
            );
          }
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
