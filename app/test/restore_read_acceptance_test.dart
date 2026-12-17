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
  revoked,
}

final class _RestoreFixture implements HttpClientAdapter {
  _RestoreFixture(this.version, this.kind);

  final String version;
  final String kind;
  final paths = <String>[];
  final unexpected = <String>[];
  _Evidence evidence = _Evidence.complete;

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
      '/api2/json/access/permissions' => switch (uri.queryParameters['path']) {
        '/vms/901' => const {'path': '/vms/901'},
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
      case '/api2/json/access/permissions':
        if (uri.queryParameters['path'] == '/vms/901') {
          status = evidence == _Evidence.vmDenied ? 403 : 200;
          data = {
            '/vms/901': {'VM.Allocate': 0},
          };
        } else {
          status = evidence == _Evidence.revoked ? 401 : 200;
          final reportedPath = evidence == _Evidence.wrongStorageMap
              ? '/storage/archive'
              : '/storage/target';
          data = {
            reportedPath: {'Datastore.AllocateSpace': 1},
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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

        Future<GuestRestorePlanPreflight?> inspect() =>
            controller.inspectGuestRestorePlan(
              profileId: _profile.id,
              generation: generation,
              guest: guest,
              archive: archive,
              request: const GuestRestorePlanRequest(
                targetNode: 'lab',
                targetVmid: 901,
                targetStorage: 'target',
              ),
            );

        for (final evidence in _Evidence.values) {
          fixture.evidence = evidence;
          fixture.paths.clear();
          if (evidence == _Evidence.revoked) {
            await expectLater(
              inspect(),
              throwsA(isA<PveFailure>().having((e) => e.status, 'status', 401)),
            );
            expect(controller.isInventoryWriteSafe, isFalse);
          } else {
            final result = (await inspect())!;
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
              evidence != _Evidence.incompatibleStorage,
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
                  evidence == _Evidence.revisedArchiveSize,
            );

            final blocker = switch (evidence) {
              _Evidence.complete || _Evidence.revisedArchiveSize => null,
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
              _Evidence.revoked => throw StateError(
                'No result expected on 401',
              ),
            };
            if (blocker == null) {
              expect(result.blockers, isEmpty);
            } else {
              expect(result.blockers.single, contains(blocker));
            }
          }
          expect(fixture.paths, [
            '/api2/json/cluster/resources',
            '/api2/json/nodes/lab/storage/archive/content',
            '/api2/json/nodes/lab/storage',
            '/api2/json/cluster/nextid',
            '/api2/json/access/permissions:/vms/901',
            '/api2/json/access/permissions:/storage/target',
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
