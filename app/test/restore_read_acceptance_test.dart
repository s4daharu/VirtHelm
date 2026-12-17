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
import 'package:virthelm/core/restore_archive_config.dart';

const _profile = ConnectionProfile(
  id: 'synthetic-restore-read',
  name: 'Synthetic restore read',
  endpoint: 'https://fixture.invalid:8006',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!readonly',
  secret: 'not-a-real-token',
);

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async =>
      id == _profile.id ? _credentials : null;
  @override
  Future<void> remove(String id) async {}
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
}

enum _Evidence {
  complete,
  vmDenied,
  wrongStorageMap,
  vmidUnconfirmed,
  incompatibleStorage,
  malformedArchiveList,
  replacedArchive,
  missingArchiveTime,
  revisedArchiveSize,
  sharedStorage,
  duplicateSourceStorage,
  sourceVmDenied,
  sourceStorageMissing,
  sourceWrongPath,
  sourceCapped,
  sourceReadFailed,
  revoked,
  sourceRevoked,
}

final class _RestoreFixture implements HttpClientAdapter {
  _RestoreFixture(this.version, this.kind);

  final String version;
  final String kind;
  final paths = <String>[];
  final unexpected = <String>[];
  _Evidence evidence = _Evidence.complete;
  final sourcePermissionStarted = Completer<void>();
  Completer<void>? holdSourcePermission;
  String reviewPausePath = '/vms/101';
  String? malformedAuthPath;
  int configStatus = 200;
  final configReadStarted = Completer<void>();
  Completer<void>? holdConfigRead;

  String get volume =>
      'archive:backup/vzdump-$kind-101-2026_01_01-00_00_00.'
      '${kind == 'qemu' ? 'vma' : 'tar'}.zst';

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = request.uri;
    final path = uri.path;
    final expectedQuery = switch (path) {
      '/api2/json/nodes/lab/storage/archive/content' => const {
        'content': 'backup',
        'vmid': '101',
      },
      '/api2/json/cluster/nextid' => const {'vmid': '901'},
      '/api2/json/nodes/lab/vzdump/extractconfig' => {'volume': volume},
      '/api2/json/access/permissions' => switch (uri.queryParameters['path']) {
        '/vms/901' => const {'path': '/vms/901'},
        '/vms/101' => const {'path': '/vms/101'},
        '/storage/archive' => const {'path': '/storage/archive'},
        '/storage/target' => const {'path': '/storage/target'},
        _ => null,
      },
      '/api2/json/nodes/lab/tasks' => const {'limit': '20', 'source': 'all'},
      _ => const <String, String>{},
    };
    if (request.method != 'GET' ||
        uri.origin != Uri.parse(_profile.endpoint).origin ||
        request.data != null ||
        request.headers['Authorization'] != _credentials.header ||
        request.followRedirects ||
        request.maxRedirects != 0 ||
        expectedQuery == null ||
        !mapEquals(uri.queryParameters, expectedQuery) ||
        uri.queryParametersAll.values.any((values) => values.length != 1)) {
      unexpected.add('${request.method} $uri');
      throw StateError('Unexpected restore fixture request');
    }

    paths.add(
      path == '/api2/json/access/permissions'
          ? '$path:${uri.queryParameters['path']}'
          : path,
    );
    if (path == '/api2/json/access/permissions' &&
        malformedAuthPath != null &&
        uri.queryParameters['path'] == malformedAuthPath) {
      return ResponseBody.fromString(
        '{"data":',
        401,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    var status = 200;
    Object? data;
    switch (path) {
      case '/api2/json/version':
        data = {'version': version};
      case '/api2/json/cluster/resources':
        data = [
          {'type': 'node', 'node': 'lab', 'status': 'online'},
          {
            'type': kind,
            'node': 'lab',
            'vmid': 101,
            'name': 'Fixture guest',
            'status': 'stopped',
          },
        ];
      case '/api2/json/nodes/lab/storage':
        data = [
          {
            'storage': 'archive',
            'type': 'dir',
            'enabled': 1,
            'active': 1,
            'content': evidence == _Evidence.sharedStorage
                ? 'backup,${kind == 'qemu' ? 'images' : 'rootdir'}'
                : 'backup',
            'avail': 123456,
          },
          if (evidence == _Evidence.duplicateSourceStorage)
            {
              'storage': 'archive',
              'type': 'dir',
              'enabled': 0,
              'active': 0,
              'content': 'backup',
            },
          {
            'storage': 'target',
            'type': 'dir',
            'enabled': 1,
            'active': 1,
            'content':
                (kind == 'qemu') != (evidence == _Evidence.incompatibleStorage)
                ? 'images'
                : 'rootdir',
            'avail': 123456,
          },
        ];
      case '/api2/json/nodes/lab/tasks':
        data = const [];
      case '/api2/json/nodes/lab/storage/archive/content':
        data = [
          {
            'volid': volume,
            'content': 'backup',
            'vmid': 101,
            'size': evidence == _Evidence.revisedArchiveSize ? 96 : 42,
            if (evidence != _Evidence.missingArchiveTime)
              'ctime': evidence == _Evidence.replacedArchive
                  ? 1767312000
                  : 1767225600,
          },
          if (evidence == _Evidence.malformedArchiveList)
            {'content': 'backup', 'vmid': 101},
        ];
      case '/api2/json/cluster/nextid':
        data = evidence == _Evidence.vmidUnconfirmed ? 902 : 901;
      case '/api2/json/nodes/lab/vzdump/extractconfig':
        expect(request.responseType, ResponseType.stream);
        if (!configReadStarted.isCompleted) configReadStarted.complete();
        if (holdConfigRead case final pending?) await pending.future;
        if (configStatus == 401) {
          return ResponseBody.fromString('{INVALID', 401);
        }
        data =
            'onboot: 1\nnet0: private-network\ncipassword: private-password\n';
      case '/api2/json/access/permissions':
        if (uri.queryParameters['path'] == reviewPausePath &&
            holdSourcePermission != null) {
          if (!sourcePermissionStarted.isCompleted) {
            sourcePermissionStarted.complete();
          }
          await holdSourcePermission!.future;
        }
        switch (uri.queryParameters['path']) {
          case '/vms/901':
            status = evidence == _Evidence.vmDenied ? 403 : 200;
            data = {
              '/vms/901': {'VM.Allocate': 0},
            };
          case '/vms/101':
            status = switch (evidence) {
              _Evidence.sourceVmDenied => 403,
              _Evidence.sourceReadFailed => 503,
              _ => 200,
            };
            data = {
              (evidence == _Evidence.sourceWrongPath
                  ? '/vms/901'
                  : '/vms/101'): evidence == _Evidence.sourceCapped
                  ? {for (var i = 0; i < 130; i++) 'VM.Unrelated$i': 1}
                  : {'VM.Backup': 0},
            };
          case '/storage/archive':
            status = evidence == _Evidence.sourceRevoked ? 401 : 200;
            data = {
              '/storage/archive': evidence == _Evidence.sourceStorageMissing
                  ? {'Datastore.Audit': 1}
                  : {'Datastore.AllocateSpace': 0},
            };
          case '/storage/target':
            status = evidence == _Evidence.revoked ? 401 : 200;
            data = {
              (evidence == _Evidence.wrongStorageMap
                  ? '/storage/archive'
                  : '/storage/target'): {
                'Datastore.AllocateSpace': 1,
              },
            };
        }
      default:
        unexpected.add(path);
        throw StateError('Unlisted restore fixture path');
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
  void close({bool force = false}) {}
}

Future<
  ({
    AppController controller,
    _RestoreFixture fixture,
    Guest guest,
    GuestBackupArchive archive,
  })
>
_openRestoreScope(
  String version, {
  bool allowInvalidCertificates = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(
    ConnectionProfile(
      id: _profile.id,
      name: _profile.name,
      endpoint: _profile.endpoint,
      allowInvalidCertificates: allowInvalidCertificates,
    ),
    _credentials,
  );
  await repo.setActive(_profile.id);
  final fixture = _RestoreFixture(version, 'qemu');
  final controller = AppController(
    repository: repo,
    gatewayFactory: (profile, credentials) {
      final http = Dio();
      final gateway = DioPveGateway(
        profile,
        credentials,
        http: http,
        retryWait: (_) async => fail('Unexpected transport retry'),
      );
      // Install AFTER constructor: an insecure synthetic profile configures
      // an IO adapter, which must never be used in the socket-free test.
      http.httpClientAdapter = fixture;
      return gateway;
    },
  );
  addTearDown(controller.dispose);
  addTearDown(() => expect(fixture.unexpected, isEmpty));
  await controller.initialize();
  final guest = controller.inventory!.guests.single;
  final archives = await controller.inspectGuestBackupArchives(
    profileId: _profile.id,
    generation: controller.connectionGeneration,
    guest: guest,
    storage: 'archive',
  );
  return (
    controller: controller,
    fixture: fixture,
    guest: guest,
    archive: archives!.archives.single,
  );
}

Future<GuestRestorePlanPreflight?> _inspectScope(
  AppController controller,
  Guest guest,
  GuestBackupArchive archive, {
  bool Function()? reviewIsCurrent,
}) => controller.inspectGuestRestorePlan(
  profileId: _profile.id,
  generation: controller.connectionGeneration,
  guest: guest,
  archive: archive,
  reviewIsCurrent: reviewIsCurrent,
  request: const GuestRestorePlanRequest(
    targetNode: 'lab',
    targetVmid: 901,
    targetStorage: 'target',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (version, insecure) in [('9.3.0', false), ('9.2.0', true)]) {
    test(
      'unreviewed or insecure restore scope does not check source ACL: $version/$insecure',
      () async {
        final (
          :controller,
          :fixture,
          :guest,
          :archive,
        ) = await _openRestoreScope(
          version,
          allowInvalidCertificates: insecure,
        );
        fixture.paths.clear();
        final plan = (await _inspectScope(controller, guest, archive))!;
        expect(plan.sourceArchiveVisible, isTrue);
        expect(plan.sourceVmBackup, RestoreSourceGrant.notChecked);
        expect(
          plan.sourceDatastoreAllocateSpace,
          RestoreSourceGrant.notChecked,
        );
        expect(plan.vmAllocateAvailable, isTrue);
        expect(plan.datastoreAllocateSpaceAvailable, isTrue);
        expect(plan.preflightComplete, isFalse);
        expect(
          plan.blockers,
          contains(contains('Source permissions were not checked')),
        );
        expect(
          fixture.paths.where((path) => path.contains('/access/permissions:')),
          [
            '/api2/json/access/permissions:/vms/901',
            '/api2/json/access/permissions:/storage/target',
          ],
        );
      },
    );
  }

  test(
    'an in-flight source ACL cannot finish after the foreground scope is lost',
    () async {
      final (:controller, :fixture, :guest, :archive) = await _openRestoreScope(
        '9.2.0',
      );
      fixture.paths.clear();
      final gate = fixture.holdSourcePermission = Completer<void>();
      final pending = _inspectScope(controller, guest, archive);
      await fixture.sourcePermissionStarted.future.timeout(
        const Duration(seconds: 5),
      );
      controller.setForeground(false);
      gate.complete();
      expect(await pending, isNull);
      expect(fixture.paths.last, '/api2/json/access/permissions:/vms/101');
      expect(
        fixture.paths,
        isNot(contains('/api2/json/access/permissions:/storage/archive')),
      );
    },
  );

  test(
    'destination ACL authentication loss never proceeds to source reads',
    () async {
      final (:controller, :fixture, :guest, :archive) = await _openRestoreScope(
        '9.2.0',
      );
      fixture.paths.clear();
      fixture.evidence = _Evidence.revoked;
      await expectLater(
        _inspectScope(controller, guest, archive),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 401),
        ),
      );
      expect(
        fixture.paths.last,
        '/api2/json/access/permissions:/storage/target',
      );
      expect(controller.isInventoryWriteSafe, isFalse);
    },
  );

  for (final pendingPath in ['/vms/101', '/storage/archive']) {
    test(
      'retiring a restore review stops after its in-flight $pendingPath GET',
      () async {
        final (:controller, :fixture, :guest, :archive) =
            await _openRestoreScope('9.2.0');
        fixture.paths.clear();
        fixture.reviewPausePath = pendingPath;
        final gate = fixture.holdSourcePermission = Completer<void>();
        var current = true;
        final pending = _inspectScope(
          controller,
          guest,
          archive,
          reviewIsCurrent: () => current,
        );
        await fixture.sourcePermissionStarted.future.timeout(
          const Duration(seconds: 5),
        );
        current = false;
        gate.complete();
        expect(await pending, isNull);
        expect(
          fixture.paths.last,
          '/api2/json/access/permissions:$pendingPath',
        );
        expect(controller.isInventoryWriteSafe, isTrue);
      },
    );
  }

  for (final path in ['/vms/901', '/vms/101']) {
    test(
      'malformed JSON ACL 401 at $path retires without another GET',
      () async {
        final (:controller, :fixture, :guest, :archive) =
            await _openRestoreScope('9.2.0');
        fixture.paths.clear();
        fixture.malformedAuthPath = path;
        await expectLater(
          _inspectScope(controller, guest, archive),
          throwsA(
            isA<PveFailure>().having((error) => error.status, 'status', 401),
          ),
        );
        expect(fixture.paths.last, '/api2/json/access/permissions:$path');
        expect(controller.isInventoryWriteSafe, isFalse);
      },
    );
  }

  test(
    'archive config requires exact preflight ownership and permits one explicit GET',
    () async {
      final (:controller, :fixture, :guest, :archive) = await _openRestoreScope(
        '9.2.0',
      );
      final plan = (await _inspectScope(controller, guest, archive))!;
      expect(
        fixture.paths.where((path) => path.endsWith('extractconfig')),
        isEmpty,
      );
      expect(controller.canInspectRestoreArchiveConfig(plan), isTrue);
      fixture.paths.clear();
      final evidence = await controller.inspectRestoreArchiveConfig(
        plan,
        isReviewCurrent: () => true,
      );
      expect(evidence?.findings, {
        RestoreArchiveFinding.autoStartDeclared,
        RestoreArchiveFinding.networkDeclared,
      });
      expect(fixture.paths, ['/api2/json/nodes/lab/vzdump/extractconfig']);
      expect(
        await controller.inspectRestoreArchiveConfig(
          plan,
          isReviewCurrent: () => true,
        ),
        isNull,
      );
      expect(fixture.paths, hasLength(1));
    },
  );

  test(
    'archive config never borrows a fresh permission result after source size drift',
    () async {
      final (:controller, :fixture, :guest, :archive) = await _openRestoreScope(
        '9.2.0',
      );
      fixture.evidence = _Evidence.revisedArchiveSize;
      final drift = (await _inspectScope(controller, guest, archive))!;
      expect(drift.preflightComplete, isTrue);
      expect(controller.canInspectRestoreArchiveConfig(drift), isFalse);
      fixture.paths.clear();
      expect(
        await controller.inspectRestoreArchiveConfig(
          drift,
          isReviewCurrent: () => true,
        ),
        isNull,
      );
      expect(fixture.paths, isEmpty);
    },
  );

  for (final authLost in [false, true]) {
    test(
      'archive configuration response respects exact scope: authLost=$authLost',
      () async {
        final (:controller, :fixture, :guest, :archive) =
            await _openRestoreScope('9.2.0');
        final plan = (await _inspectScope(controller, guest, archive))!;
        fixture.paths.clear();
        final pause = fixture.holdConfigRead = Completer<void>();
        if (authLost) fixture.configStatus = 401;
        var live = true;
        final pending = controller.inspectRestoreArchiveConfig(
          plan,
          isReviewCurrent: () => live,
        );
        await fixture.configReadStarted.future.timeout(
          const Duration(seconds: 5),
        );
        if (!authLost) live = false;
        pause.complete();
        expect(await pending, isNull);
        expect(fixture.paths, ['/api2/json/nodes/lab/vzdump/extractconfig']);
        expect(controller.isInventoryWriteSafe, !authLost);
      },
    );
  }

  for (final version in ['8.4.0', '9.2.0']) {
    for (final kind in ['qemu', 'lxc']) {
      test('restore read contract for synthetic $version $kind', () async {
        SharedPreferences.setMockInitialValues({});
        final repo = ProfileRepository(
          await SharedPreferences.getInstance(),
          _Vault(),
        );
        await repo.save(_profile, _credentials);
        await repo.setActive(_profile.id);
        final fixture = _RestoreFixture(version, kind);
        final controller = AppController(
          repository: repo,
          gatewayFactory: (profile, credentials) => DioPveGateway(
            profile,
            credentials,
            http: Dio()..httpClientAdapter = fixture,
            retryWait: (_) async => fail('Fixture expected no transport retry'),
          ),
        );
        addTearDown(controller.dispose);
        addTearDown(() => expect(fixture.unexpected, isEmpty));
        await controller.initialize();
        expect(controller.active?.lastServerVersion, version);
        final guest = controller.inventory!.guests.single;
        final generation = controller.connectionGeneration;
        final archives = await controller.inspectGuestBackupArchives(
          profileId: _profile.id,
          generation: generation,
          guest: guest,
          storage: 'archive',
        );
        final archive = archives!.archives.single;
        expect(archive.volid, fixture.volume);

        Future<GuestRestorePlanPreflight?> inspect({_Evidence? evidence}) =>
            controller.inspectGuestRestorePlan(
              profileId: _profile.id,
              generation: generation,
              guest: guest,
              archive: archive,
              request: GuestRestorePlanRequest(
                targetNode: 'lab',
                targetVmid: 901,
                targetStorage: evidence == _Evidence.sharedStorage
                    ? 'archive'
                    : 'target',
              ),
            );

        for (final evidence in _Evidence.values.where(
          (item) => item != _Evidence.revoked,
        )) {
          fixture.evidence = evidence;
          fixture.paths.clear();
          if (evidence == _Evidence.sourceRevoked) {
            await expectLater(
              inspect(evidence: evidence),
              throwsA(isA<PveFailure>().having((e) => e.status, 'status', 401)),
            );
            expect(controller.isInventoryWriteSafe, isFalse);
          } else {
            final result = (await inspect(evidence: evidence))!;
            expect(result.sourceArchive.volid, fixture.volume);
            final sourceConfirmed = !const {
              _Evidence.malformedArchiveList,
              _Evidence.replacedArchive,
              _Evidence.missingArchiveTime,
            }.contains(evidence);
            expect(
              result.sourceArchiveVisible,
              sourceConfirmed,
              reason: evidence.name,
            );
            expect(
              result.sourceArchive.createdAt,
              archive.createdAt,
              reason: evidence.name,
            );
            expect(
              result.sourceArchive.sizeBytes,
              evidence == _Evidence.revisedArchiveSize ? 96 : 42,
            );
            expect(
              result.targetStorageUsable,
              evidence != _Evidence.incompatibleStorage &&
                  evidence != _Evidence.duplicateSourceStorage,
            );
            expect(result.targetStorageAvailableBytes, 123456);
            expect(result.targetVmid, 901);
            expect(result.vmAllocateAvailable, evidence != _Evidence.vmDenied);
            expect(
              result.datastoreAllocateSpaceAvailable,
              evidence != _Evidence.wrongStorageMap,
            );
            expect(
              result.targetVmidAvailable,
              evidence != _Evidence.vmidUnconfirmed,
            );
            expect(
              result.preflightComplete,
              evidence == _Evidence.complete ||
                  evidence == _Evidence.revisedArchiveSize ||
                  evidence == _Evidence.sharedStorage,
            );

            expect(result.sourceVmBackup, switch (evidence) {
              _Evidence.sourceVmDenied => RestoreSourceGrant.denied,
              _Evidence.sourceWrongPath ||
              _Evidence.sourceCapped ||
              _Evidence.sourceReadFailed => RestoreSourceGrant.unavailable,
              _Evidence.duplicateSourceStorage => RestoreSourceGrant.notChecked,
              _ when !sourceConfirmed => RestoreSourceGrant.notChecked,
              _ => RestoreSourceGrant.reported,
            });
            expect(result.sourceDatastoreAllocateSpace, switch (evidence) {
              _Evidence.sourceStorageMissing => RestoreSourceGrant.missing,
              _Evidence.duplicateSourceStorage => RestoreSourceGrant.notChecked,
              _ when !sourceConfirmed => RestoreSourceGrant.notChecked,
              _ => RestoreSourceGrant.reported,
            });

            final blocker = switch (evidence) {
              _Evidence.complete ||
              _Evidence.revisedArchiveSize ||
              _Evidence.sharedStorage => null,
              _Evidence.vmDenied => 'Permission check denied for target VMID',
              _Evidence.wrongStorageMap =>
                'No exact permission report for target storage',
              _Evidence.vmidUnconfirmed =>
                'Target VMID availability could not be confirmed',
              _Evidence.incompatibleStorage => 'not uniquely active with',
              _Evidence.malformedArchiveList =>
                'incomplete fresh archive response',
              _Evidence.replacedArchive || _Evidence.missingArchiveTime =>
                'creation time could not be re-confirmed',
              _Evidence.duplicateSourceStorage => 'source backup storage',
              _Evidence.sourceVmDenied =>
                'Permission check denied for source archive guest',
              _Evidence.sourceStorageMissing =>
                'does not report Datastore.AllocateSpace on source backup storage',
              _Evidence.sourceWrongPath =>
                'No exact permission report for source archive guest',
              _Evidence.sourceCapped =>
                'Permission report incomplete for source archive guest',
              _Evidence.sourceReadFailed =>
                'Permission check unavailable for source archive guest',
              _Evidence.revoked || _Evidence.sourceRevoked => throw StateError(
                'No result expected on 401',
              ),
            };
            if (blocker == null) {
              expect(result.blockers, isEmpty);
            } else {
              expect(result.blockers, contains(contains(blocker)));
            }
          }
          expect(fixture.paths, [
            '/api2/json/cluster/resources',
            '/api2/json/nodes/lab/storage/archive/content',
            '/api2/json/nodes/lab/storage',
            '/api2/json/cluster/nextid',
            '/api2/json/access/permissions:/vms/901',
            evidence == _Evidence.sharedStorage
                ? '/api2/json/access/permissions:/storage/archive'
                : '/api2/json/access/permissions:/storage/target',
            if (!const {
              _Evidence.malformedArchiveList,
              _Evidence.replacedArchive,
              _Evidence.missingArchiveTime,
              _Evidence.duplicateSourceStorage,
            }.contains(evidence)) ...[
              '/api2/json/access/permissions:/vms/101',
              if (evidence != _Evidence.sharedStorage)
                '/api2/json/access/permissions:/storage/archive',
            ],
          ]);
          expect(controller.tasks, isEmpty);
        }
        fixture.paths.clear();
        expect(await inspect(), isNull);
        expect(fixture.paths, isEmpty);
      });
    }
  }
}
