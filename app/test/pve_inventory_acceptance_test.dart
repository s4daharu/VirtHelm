import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/alert_rules.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/core/storage_content.dart';

const _version = '/version';
const _resources = '/cluster/resources';
const _mainStorage = '/nodes/lab-a/storage';
const _mainTasks = '/nodes/lab-a/tasks';
const _peerStorage = '/nodes/lab-b/storage';
const _peerTasks = '/nodes/lab-b/tasks';
const _api = '/api2/json';
const _permissions = '/access/permissions';
const _upid = 'UPID:lab-a:00000001:00000002:68E77800:qmstart:101:fixture@pve:';
const _taskSegment =
    'UPID%3Alab-a%3A00000001%3A00000002%3A68E77800%3Aqmstart%3A101%3Afixture%40pve%3A';
const _taskStatus = '$_mainTasks/$_taskSegment/status';
const _taskLog = '$_mainTasks/$_taskSegment/log';
const _startTime = 1760000000;

typedef _Reply = (int, Object?);

final class _Vault implements CredentialVault {
  final _tokens = <String, ApiCredentials>{};

  @override
  Future<ApiCredentials?> retrieve(String id) async => _tokens[id];

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    _tokens[id] = credentials;
  }

  @override
  Future<void> remove(String id) async {
    _tokens.remove(id);
  }
}

final class _FixtureRepository extends ProfileRepository {
  _FixtureRepository(
    super.prefs,
    super.vault,
    this.authCacheCleared,
    this.authCacheClearStarted,
    this.releaseAuthCacheClear,
  );

  final Completer<void>? authCacheCleared;
  final Completer<void>? authCacheClearStarted;
  final Completer<void>? releaseAuthCacheClear;

  @override
  Future<void> clearOfflineCaches(
    String profileId, {
    required Object scope,
  }) async {
    if (authCacheClearStarted?.isCompleted == false) {
      authCacheClearStarted!.complete();
    }
    await releaseAuthCacheClear?.future;
    await super.clearOfflineCaches(profileId, scope: scope);
    if (authCacheCleared?.isCompleted == false) authCacheCleared!.complete();
  }
}

/// A socket-free allowlist at the wire boundary, after Dio assembles requests.
final class _Site implements HttpClientAdapter {
  _Site(this.family, {required this.restricted, this.detailRestricted = false});

  final String family;
  final bool restricted;
  final bool detailRestricted;
  String get contentPath => '$_mainStorage/fixture-$family/content';
  Completer<void>? taskStatusStarted;
  Completer<void>? releaseTaskStatus;
  late final profile = ConnectionProfile(
    id: family,
    name: 'Synthetic $family',
    endpoint: 'https://lab-${family.replaceAll('.', '-')}.invalid:8006',
  );
  late final credentials = ApiCredentials(
    tokenId: 'fixture@pve!pve-$family',
    secret: 'not-a-real-token-$family',
  );
  final requests = <String>[];
  final unexpected = <String>[];
  bool revoked = false;
  int inventoryResponseStatus = 200;
  int storageResponseStatus = 200;
  double? guestCpu = 0.25;
  int storageUsed = 256;
  bool storageAuthRejected = false;
  bool priorTaskFailed = false;
  bool omitTasks = false;
  bool closed = false;
  Completer<void>? storageStarted;
  Completer<void>? tasksStarted;
  Completer<void>? releaseStorage;
  Completer<void>? releaseTasks;

  List<Object?> get resources => [
    if (restricted) {'type': 'node', 'node': 'lab-b', 'status': 'online'},
    {'type': 'node', 'node': 'lab-a', 'status': 'online'},
    {
      'type': 'lxc',
      'node': 'lab-a',
      'vmid': 102,
      'status': 'stopped',
      'template': 0,
    },
    {
      'type': 'qemu',
      'node': 'lab-a',
      'vmid': 101,
      'name': 'VM fixture $family',
      'status': 'running',
      'cpu': ?guestCpu,
      'mem': 536870912,
      'maxmem': 1073741824,
      'uptime': 90,
    },
  ];

  List<Object?> get storage => [
    {
      'storage': 'fixture-$family',
      'type': 'dir',
      'active': 1,
      'enabled': 1,
      'content': 'images,rootdir,iso',
      'used': storageUsed,
      'total': 1024,
      'avail': 1024 - storageUsed,
    },
    if (restricted) {'type': 'dir'},
  ];

  List<Object?> get tasks => [
    {
      'upid': _upid,
      'type': 'qmstart',
      'id': '101',
      'user': 'fixture@pve',
      'status': restricted
          ? 'stopped'
          : priorTaskFailed
          ? 'ERROR'
          : 'OK',
      if (restricted) 'exitstatus': priorTaskFailed ? 'ERROR' : 'OK',
      'starttime': _startTime,
      'endtime': _startTime + (restricted ? 2 : 1),
    },
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = request.uri;
    final rawPath = uri.path;
    final path = rawPath.startsWith(_api) ? rawPath.substring(_api.length) : '';
    final query = uri.queryParametersAll;
    final expectedQuery = switch (path) {
      _mainTasks || _peerTasks =>
        query.length == 2 &&
            _singleValue(query['limit'], '20') &&
            _singleValue(query['source'], 'all'),
      _permissions =>
        query.length == 1 &&
            (_singleValue(query['path'], '/vms/101') ||
                _singleValue(query['path'], '/vms/102')),
      _taskLog =>
        query.length == 2 &&
            _singleValue(query['start'], '100') &&
            _singleValue(query['limit'], '100'),
      _ when path == contentPath =>
        query.length == 1 && _singleValue(query['content'], 'iso'),
      _ => query.isEmpty,
    };
    if (closed ||
        request.method != 'GET' ||
        uri.origin != Uri.parse(profile.endpoint).origin ||
        path.isEmpty ||
        request.headers['Authorization'] != credentials.header ||
        request.headers.containsKey('cookie') ||
        request.headers.containsKey('csrfpreventiontoken') ||
        request.followRedirects ||
        request.maxRedirects != 0 ||
        request.data != null ||
        !expectedQuery) {
      unexpected.add('Rejected synthetic request for $path');
      throw StateError(unexpected.last);
    }
    requests.add(
      path == _permissions ? '$path:${query['path']!.single}' : path,
    );
    final _Reply reply;
    switch (path) {
      case _version:
        reply = (200, {'version': '$family.0'});
      case _resources:
        reply = revoked
            ? (401, null)
            : inventoryResponseStatus != 200
            ? (inventoryResponseStatus, null)
            : (200, resources);
      case _mainStorage:
        storageStarted?.complete();
        // Deliberately late completion even if the old client was closed.
        await releaseStorage?.future;
        reply = storageAuthRejected
            ? (401, null)
            : storageResponseStatus != 200
            ? (storageResponseStatus, null)
            : (200, storage);
      case _mainTasks:
        tasksStarted?.complete();
        await releaseTasks?.future;
        reply = (200, omitTasks ? const [] : tasks);
      case _permissions:
        reply = (
          200,
          {
            '/vms/101': {'VM.Audit': 0},
            if (!detailRestricted) '/vms/102': {'VM.Audit': 1},
          },
        );
      case _ when path == contentPath:
        reply = detailRestricted
            ? (403, null)
            : (
                200,
                [
                  {
                    'volid': 'fixture-$family:iso/lab.iso',
                    'content': 'iso',
                    'size': 4096,
                  },
                  {
                    'volid': 'some-other-pool:iso/lab.iso',
                    'content': 'iso',
                    'size': 99,
                  },
                ],
              );
      case _taskStatus:
        taskStatusStarted?.complete();
        await releaseTaskStatus?.future;
        reply = (200, {'status': 'stopped', 'exitstatus': 'OK'});
      case _taskLog:
        reply = detailRestricted
            ? (403, null)
            : (
                200,
                [
                  {'n': 101, 't': 'Synthetic line $family'},
                  {'n': 1, 't': 'Wrong page'},
                ],
              );
      case _peerStorage || _peerTasks when restricted:
        reply = (403, null);
      default:
        unexpected.add('Unlisted synthetic route $path');
        throw StateError(unexpected.last);
    }
    return ResponseBody.fromString(
      jsonEncode({'data': reply.$2}),
      reply.$1,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  static bool _singleValue(List<String>? values, String expected) =>
      values != null && values.length == 1 && values.single == expected;

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

Future<AppController> _controller(
  List<_Site> sites, {
  bool seedOfflineOnRefresh = false,
  bool seedThresholdRules = false,
  Completer<void>? authCacheCleared,
  Completer<void>? authCacheClearStarted,
  Completer<void>? releaseAuthCacheClear,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repository = _FixtureRepository(
    prefs,
    _Vault(),
    authCacheCleared,
    authCacheClearStarted,
    releaseAuthCacheClear,
  );
  for (final site in sites) {
    await repository.save(site.profile, site.credentials);
    if (seedThresholdRules) {
      await repository.saveThresholdAlertRule(
        site.profile.id,
        const ForegroundThresholdAlertRule(
          id: 'fixture-cpu',
          metric: ForegroundThresholdMetric.guestCpu,
          node: 'lab-a',
          guestKind: 'qemu',
          guestVmid: 101,
          displayName: 'Fixture guest',
          thresholdPercent: 80,
          severity: ForegroundAlertSeverity.warning,
        ),
      );
      await repository.saveThresholdAlertRule(
        site.profile.id,
        ForegroundThresholdAlertRule(
          id: 'fixture-storage',
          metric: ForegroundThresholdMetric.storageUsage,
          node: 'lab-a',
          storageId: 'fixture-${site.family}',
          displayName: 'Fixture storage',
          thresholdPercent: 80,
          severity: ForegroundAlertSeverity.warning,
        ),
      );
    }
    if (seedOfflineOnRefresh) {
      await repository.setOfflineOverviewEnabled(site.profile.id, true);
      await repository.setOfflineInventoryEnabled(site.profile.id, true);
    }
  }
  final controller = AppController(
    repository: repository,
    gatewayFactory: (profile, credentials) {
      final site = sites.singleWhere((site) => site.profile.id == profile.id);
      return DioPveGateway(
        profile,
        credentials,
        http: Dio()..httpClientAdapter = site,
        retryWait: (_) async {},
      );
    },
  );
  addTearDown(() {
    controller.dispose();
    for (final site in sites) {
      expect(site.unexpected, isEmpty);
    }
  });
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final family in ['8.4', '9.2']) {
    for (final restricted in [false, true]) {
      final visibility = restricted ? 'restricted' : 'visible';
      test(
        'synthetic $family $visibility inventory preserves identity, units and ACL state',
        () async {
          final site = _Site(family, restricted: restricted);
          final controller = await _controller([site]);
          final before = DateTime.now();
          await controller.activate(site.profile);
          final inventory = controller.inventory!;
          expect(controller.active?.lastServerVersion, '$family.0');
          expect(controller.isInventoryFresh, isTrue);
          expect(inventory.fetchedAt.isBefore(before), isFalse);
          expect(inventory.fetchedAt.isAfter(DateTime.now()), isFalse);
          expect(inventory.malformedGuestRecords, 0);
          expect(inventory.guests.map((g) => (g.kind, g.node, g.vmid)), [
            ('qemu', 'lab-a', 101),
            ('lxc', 'lab-a', 102),
          ]);
          final vm = inventory.guests.first;
          expect(
            (vm.cpu, vm.mem, vm.maxMem, vm.uptime),
            (0.25, 536870912, 1073741824, 90),
          );
          final ct = inventory.guests.last;
          expect((ct.status, ct.mem, ct.cpu), ('stopped', null, null));
          final pool = controller.storages.single;
          expect(
            (pool.id, pool.used, pool.available, pool.usageFraction),
            ('fixture-$family', 256, 768, 0.25),
          );
          final task = controller.serverTasks.single;
          expect(task.stateLabel, 'succeeded');
          expect(
            task.startedAt?.toUtc(),
            DateTime.fromMillisecondsSinceEpoch(_startTime * 1000, isUtc: true),
          );
          if (site.restricted) {
            expect(
              controller.storageMessage,
              contains('1 node(s) denied access'),
            );
            expect(
              controller.storageMessage,
              contains('1 malformed record(s) ignored'),
            );
            expect(
              controller.serverTaskMessage,
              contains('1 node(s) denied access'),
            );
          } else {
            expect(controller.storageMessage, isNull);
            expect(controller.serverTaskMessage, isNull);
          }
          expect(controller.message, isNull);
          expect(
            site.requests,
            unorderedEquals([
              _version,
              _resources,
              _mainStorage,
              _mainTasks,
              if (site.restricted) ...[_peerStorage, _peerTasks],
            ]),
          );
        },
      );
    }
  }

  for (final family in ['8.4', '9.2']) {
    test(
      'synthetic $family AC-10 clears only with fresh valid readings',
      () async {
        final site = _Site(family, restricted: false)
          ..guestCpu = 0.95
          ..storageUsed = 950;
        final controller = await _controller([site], seedThresholdRules: true);
        await controller.activate(site.profile);
        Set<String> activeRules() => controller.incidents
            .map((incident) => incident.key)
            .where((key) => key.startsWith('rule:'))
            .toSet();
        Set<String> openRuleHistory() => controller.incidentHistory
            .where((entry) => entry.isOpen && entry.ruleId != null)
            .map((entry) => entry.ruleId!)
            .toSet();

        const both = {'rule:fixture-cpu', 'rule:fixture-storage'};
        expect(activeRules(), both);
        expect(openRuleHistory(), {'fixture-cpu', 'fixture-storage'});

        site
          ..requests.clear()
          ..inventoryResponseStatus = 503
          ..guestCpu = 0.25
          ..storageUsed = 256;
        await controller.refresh();
        expect(site.requests, [_resources, _resources, _resources]);
        expect(controller.isInventoryFresh, isFalse);
        expect(activeRules(), both);
        expect(openRuleHistory(), {'fixture-cpu', 'fixture-storage'});

        site
          ..requests.clear()
          ..inventoryResponseStatus = 200
          ..guestCpu = null
          ..storageUsed = 1200;
        await controller.refresh();
        expect(controller.isInventoryFresh, isTrue);
        expect(activeRules(), both);
        expect(openRuleHistory(), {'fixture-cpu', 'fixture-storage'});
        expect(
          site.requests,
          unorderedEquals([_resources, _mainStorage, _mainTasks]),
        );

        site
          ..requests.clear()
          ..guestCpu = 0.25
          ..storageResponseStatus = 403;
        await controller.refresh();
        expect(
          site.requests,
          unorderedEquals([_resources, _mainStorage, _mainTasks]),
        );
        expect(controller.storageMessage, contains('denied access'));
        expect(activeRules(), {'rule:fixture-storage'});
        expect(openRuleHistory(), {'fixture-cpu', 'fixture-storage'});

        site
          ..requests.clear()
          ..storageResponseStatus = 200
          ..storageUsed = 256;
        await controller.refresh();
        expect(
          site.requests,
          unorderedEquals([_resources, _mainStorage, _mainTasks]),
        );
        expect(controller.storageMessage, isNull);
        expect(activeRules(), isEmpty);
        expect(openRuleHistory(), isEmpty);
        final rules = controller.incidentHistory.where(
          (entry) => entry.ruleId != null,
        );
        expect(
          rules.map((entry) => entry.ruleId),
          unorderedEquals(['fixture-cpu', 'fixture-storage']),
        );
        expect(
          rules.every((entry) => entry.noLongerObservedAt != null),
          isTrue,
        );
      },
    );
  }

  for (final family in ['8.4', '9.2']) {
    for (final limited in [false, true]) {
      test('synthetic $family mixed-detail ACL (limited: $limited)', () async {
        final site = _Site(
          family,
          restricted: false,
          detailRestricted: limited,
        );
        final controller = await _controller([site]);
        await controller.activate(site.profile);
        final generation = controller.connectionGeneration;
        final bootRequests = site.requests.length;
        for (final guest in controller.inventory!.guests) {
          final scope = controller.guestPermissionsScope(
            profileId: site.profile.id,
            generation: generation,
            guest: guest,
          )!;
          final report = (await controller.inspectGuestPermissions(scope))!;
          final reported = guest.vmid == 101 || !limited;
          expect(report.exactPathReported, reported);
          expect(report.privileges, reported ? {'VM.Audit'} : <String>{});
        }

        final pool = controller.storages.single;
        final scope = controller.storageContentScope(
          pool.node,
          pool.id,
          installer: true,
        )!;
        final content = controller.inspectStorageContent(
          scope,
          StorageContentKind.iso,
        );
        if (limited) {
          await expectLater(
            content,
            throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
          );
        } else {
          final report = (await content)!;
          expect(report.entries, [(name: 'lab.iso', sizeBytes: 4096)]);
          expect(report.partial, isTrue);
        }

        final task = controller.serverTasks.single;
        final inspection = (await controller.inspectTask(
          profileId: site.profile.id,
          generation: generation,
          node: task.node,
          upid: task.upid,
          logStart: 100,
        ))!;
        expect(inspection.status?.exitStatus, 'OK');
        expect(inspection.statusError, isNull);
        if (limited) {
          expect(inspection.log, isNull);
          expect(inspection.logError, contains('Permission denied'));
        } else {
          expect(inspection.logError, isNull);
          expect(inspection.log!.malformedRecords, 1);
          expect(
            inspection.log!.entries.map((line) => (line.number, line.text)),
            [(101, 'Synthetic line $family')],
          );
        }
        expect(controller.isInventoryFresh, isTrue);
        expect(site.requests.skip(bootRequests), [
          '$_permissions:/vms/101',
          '$_permissions:/vms/102',
          site.contentPath,
          _taskStatus,
          _taskLog,
        ]);
      });
    }
  }

  test(
    'a delayed task status cannot read logs after switching to an identical UPID',
    () async {
      final first = _Site('8.4', restricted: false)
        ..taskStatusStarted = Completer<void>()
        ..releaseTaskStatus = Completer<void>();
      final second = _Site('9.2', restricted: false);
      final controller = await _controller([first, second]);
      await controller.activate(first.profile);
      final task = controller.serverTasks.single;
      final delayed = controller.inspectTask(
        profileId: first.profile.id,
        generation: controller.connectionGeneration,
        node: task.node,
        upid: task.upid,
        logStart: 100,
      );
      try {
        await Future.any([
          first.taskStatusStarted!.future,
          delayed.then(
            (_) => fail('Inspection returned before requesting status'),
          ),
        ]);
        await controller.activate(second.profile);
        expect(controller.serverTasks.single.upid, task.upid);
      } finally {
        first.releaseTaskStatus!.complete();
      }
      expect(await delayed, isNull);
      expect(first.requests, isNot(contains(_taskLog)));
      expect(second.requests, isNot(contains(_taskLog)));
      final current = await controller.inspectTask(
        profileId: second.profile.id,
        generation: controller.connectionGeneration,
        node: task.node,
        upid: task.upid,
        logStart: 100,
      );
      expect(current?.log?.entries.single.text, 'Synthetic line 9.2');
      expect(second.requests.where((path) => path == _taskLog), [_taskLog]);
    },
  );

  test(
    'a delayed 8.4 response cannot overwrite a 9.2 session with the same node and VMID',
    () async {
      final first = _Site('8.4', restricted: false)
        ..storageStarted = Completer<void>()
        ..tasksStarted = Completer<void>()
        ..releaseStorage = Completer<void>();
      final second = _Site('9.2', restricted: true);
      final controller = await _controller([first, second]);
      final oldActivation = controller.activate(first.profile);
      try {
        await Future.wait([
          first.storageStarted!.future,
          first.tasksStarted!.future,
        ]).timeout(const Duration(seconds: 5));
        expect(controller.inventory!.guests.first.name, 'VM fixture 8.4');
        final switchProfile = controller.activate(second.profile);
        expect(controller.inventory, isNull);
        expect(controller.storages, isEmpty);
        expect(controller.serverTasks, isEmpty);
        await switchProfile;
        final current = controller.inventory;
        expect(current!.guests.first.name, 'VM fixture 9.2');
        expect(first.closed, isTrue);
        first.releaseStorage!.complete();
        await oldActivation;
        expect(controller.inventory, same(current));
        expect(controller.active?.id, second.profile.id);
        expect(controller.storages.single.id, 'fixture-9.2');
        expect(
          controller.serverTasks.single.endedAt?.millisecondsSinceEpoch,
          (_startTime + 2) * 1000,
        );
        expect(controller.message, isNull);
        expect(
          first.requests,
          unorderedEquals([_version, _resources, _mainStorage, _mainTasks]),
        );
        expect(
          second.requests,
          unorderedEquals([
            _version,
            _resources,
            _mainStorage,
            _mainTasks,
            _peerStorage,
            _peerTasks,
          ]),
        );
      } finally {
        if (!first.releaseStorage!.isCompleted) {
          first.releaseStorage!.complete();
        }
        await oldActivation;
      }
    },
  );

  test(
    '401 cannot pass as fresh inventory or trigger supplemental reads or retries',
    () async {
      final other = _Site('8.4', restricted: false);
      final site = _Site('9.2', restricted: true);
      final controller = await _controller([
        other,
        site,
      ], seedOfflineOnRefresh: true);
      await controller.activate(other.profile);
      await controller.activate(site.profile);
      final repository = controller.repository;
      expect(repository.readOfflineOverview(site.profile.id), isNotNull);
      expect(repository.readOfflineInventory(site.profile.id), isNotNull);
      expect(repository.readOfflineOverview(other.profile.id), isNotNull);
      expect(repository.readOfflineInventory(other.profile.id), isNotNull);
      expect(controller.isInventoryFresh, isTrue);
      final previous = controller.inventory;
      site.requests.clear();
      site.revoked = true;

      await controller.refreshManually();

      expect(site.requests, [_resources]);
      expect(controller.message, isNotNull);
      expect(controller.isInventoryFresh, isFalse);
      expect(controller.inventory, same(previous));
      expect(controller.cachedInventory, isNull);
      expect(controller.cachedOverview, isNull);
      expect(repository.readOfflineOverview(site.profile.id), isNull);
      expect(repository.readOfflineInventory(site.profile.id), isNull);
      expect(repository.readOfflineOverview(other.profile.id), isNotNull);
      expect(repository.readOfflineInventory(other.profile.id), isNotNull);

      site.revoked = false;
      site.requests.clear();
      await controller.refreshManually();
      expect(controller.isInventoryFresh, isTrue);
      expect(controller.inventory, isNot(same(previous)));
      expect(repository.readOfflineOverview(site.profile.id), isNotNull);
      expect(repository.readOfflineInventory(site.profile.id), isNotNull);
      expect(controller.message, isNull);
      expect(
        site.requests,
        unorderedEquals([
          _resources,
          _mainStorage,
          _mainTasks,
          _peerStorage,
          _peerTasks,
        ]),
      );
    },
  );

  test(
    'a 401 notifies listeners before offline cache erasure finishes',
    () async {
      final site = _Site('9.2', restricted: false);
      final cleanupStarted = Completer<void>();
      final releaseCleanup = Completer<void>();
      final controller = await _controller(
        [site],
        seedOfflineOnRefresh: true,
        authCacheClearStarted: cleanupStarted,
        releaseAuthCacheClear: releaseCleanup,
      );
      await controller.activate(site.profile);
      final profileId = site.profile.id;
      expect(controller.isInventoryFresh, isTrue);
      expect(controller.repository.readOfflineInventory(profileId), isNotNull);
      var observedRejection = false;
      controller.addListener(() {
        if (controller.message?.contains('Authentication failed') == true) {
          expect(controller.isInventoryFresh, isFalse);
          expect(controller.isInventoryWriteSafe, isFalse);
          expect(controller.cachedInventory, isNull);
          expect(controller.cachedOverview, isNull);
          observedRejection = true;
        }
      });

      site.revoked = true;
      final refresh = controller.refreshManually();
      try {
        await cleanupStarted.future.timeout(const Duration(seconds: 5));
        expect(observedRejection, isTrue);
        expect(
          controller.repository.readOfflineInventory(profileId),
          isNotNull,
        );
      } finally {
        releaseCleanup.complete();
        await refresh;
      }
      expect(controller.repository.readOfflineInventory(profileId), isNull);
      expect(controller.repository.readOfflineOverview(profileId), isNull);
    },
  );

  for (final authRejected in [false, true]) {
    final interruption = authRejected
        ? 'storage auth rejection'
        : 'network loss';
    test('late recent task rows are not applied after $interruption', () async {
      final authCacheCleared = Completer<void>();
      final site = _Site('9.2', restricted: false)..priorTaskFailed = true;
      final controller = await _controller([
        site,
      ], authCacheCleared: authRejected ? authCacheCleared : null);
      await controller.activate(site.profile);
      final lastObserved = controller.serverTasks;
      final incidentKey = controller.incidents.single.key;
      expect(lastObserved.single.stateLabel, 'failed');
      expect(controller.serverTaskMessage, isNull);

      final late = Completer<void>();
      final started = Completer<void>();
      site
        ..tasksStarted = started
        ..releaseTasks = late
        ..omitTasks = true
        ..storageAuthRejected = authRejected;
      final refresh = controller.refreshManually();
      try {
        await started.future.timeout(const Duration(seconds: 5));
        if (authRejected) {
          await authCacheCleared.future.timeout(const Duration(seconds: 5));
        } else {
          controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
        }
        expect(controller.serverTaskMessage, contains('not current'));
        expect(controller.isInventoryFresh, isFalse);
      } finally {
        late.complete();
        await refresh;
      }
      expect(controller.serverTasks, same(lastObserved));
      expect(controller.incidents.map((i) => i.key), contains(incidentKey));
      expect(controller.serverTaskMessage, contains('not current'));

      site
        ..storageAuthRejected = false
        ..tasksStarted = null
        ..releaseTasks = null;
      if (!authRejected) {
        // A network hint alone does not mark the old task rows current.
        controller.setDeviceNetworkState(DeviceNetworkState.unknown);
        expect(controller.serverTaskMessage, contains('not current'));
      }
      await controller.refreshManually();
      expect(controller.isInventoryFresh, isTrue);
      expect(controller.serverTaskMessage, isNull);
      expect(controller.serverTasks, isEmpty);
      expect(
        controller.incidents.map((i) => i.key),
        isNot(contains(incidentKey)),
      );
    });
  }
}
