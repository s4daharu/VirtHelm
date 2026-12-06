import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pve_api.dart';

const _host = 'shared-host.invalid';
const _pveOrigin = 'https://$_host:8006';
const _pbsOrigin = 'https://$_host:8007';
const _versionPath = '/api2/json/version';
const _inventoryPath = '/api2/json/cluster/resources';
const _storesPath = '/api2/json/admin/datastore';
const _namespacePath = '$_storesPath/vault/namespace';
const _groupsPath = '$_storesPath/vault/groups';
const _snapshotsPath = '$_storesPath/vault/snapshots';

typedef _Reply = (int, Object?);

final class _Service implements HttpClientAdapter {
  _Service(this.origin, this.authorization, {required this.backup});

  final String origin;
  final String authorization;
  final bool backup;
  final requests = <String>[];
  final rejectedPaths = <String>[];
  bool revoked = false;
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = request.uri.path;
    final headers = {
      for (final entry in request.headers.entries)
        entry.key.toLowerCase(): entry.value,
    };
    final expectedAuth = backup && path == _versionPath ? null : authorization;
    final query = request.uri.queryParametersAll;
    final queryAllowed = switch (path) {
      _groupsPath =>
        query.length == 1 && _matchesOne(query['ns'], 'tenant/books'),
      _snapshotsPath =>
        query.length == 3 &&
            _matchesOne(query['ns'], 'tenant/books') &&
            _matchesOne(query['backup-type'], 'vm') &&
            _matchesOne(query['backup-id'], '101'),
      _ => query.isEmpty,
    };
    if (closed ||
        request.uri.origin != origin ||
        request.method != 'GET' ||
        request.data != null ||
        headers['authorization'] != expectedAuth ||
        headers.containsKey('cookie') ||
        headers.containsKey('csrfpreventiontoken') ||
        request.followRedirects ||
        request.maxRedirects != 0 ||
        !queryAllowed) {
      rejectedPaths.add(path);
      throw StateError('Request violated the synthetic service boundary.');
    }

    final _Reply reply = switch ((backup, path)) {
      (false, _versionPath) => (200, {'version': '9.2.26'}),
      (false, _inventoryPath) =>
        revoked
            ? (401, null)
            : (
                200,
                [
                  {'type': 'node', 'node': 'lab', 'status': 'online'},
                  {
                    'type': 'qemu',
                    'node': 'lab',
                    'vmid': 101,
                    'name': 'Live fixture VM',
                    'status': 'running',
                  },
                ],
              ),
      (true, _versionPath) => (200, {'version': '4.2.11'}),
      (true, _storesPath) => (
        200,
        [
          {'store': 'vault'},
        ],
      ),
      (true, _namespacePath) => (
        200,
        [
          {'ns': 'tenant/books'},
        ],
      ),
      (true, _groupsPath) => (
        200,
        [
          {'backup-type': 'vm', 'backup-id': '101', 'backup-count': 1},
        ],
      ),
      (true, _snapshotsPath) =>
        revoked
            ? (401, null)
            : (
                200,
                [
                  {
                    'backup-type': 'vm',
                    'backup-id': '101',
                    'backup-time': 1760000000,
                    'protected': true,
                  },
                ],
              ),
      _ => _reject(path),
    };
    requests.add(path);
    return ResponseBody.fromString(
      jsonEncode({'data': reply.$2}),
      reply.$1,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  Never _reject(String path) {
    rejectedPaths.add(path);
    throw StateError('Route is not part of this synthetic service.');
  }

  static bool _matchesOne(List<String>? values, String expected) =>
      values?.length == 1 && values!.single == expected;

  @override
  void close({bool force = false}) => closed = true;
}

void main() {
  for (final revokePve in [true, false]) {
    final rejectedService = revokePve ? 'PVE' : 'PBS';
    test(
      '$rejectedService rejection cannot cross the same-host origin',
      () async {
        const tokenId = 'fixture@pam!reader';
        final pveHttp = _Service(
          _pveOrigin,
          'PVEAPIToken=$tokenId=fixture-pve-secret',
          backup: false,
        );
        final pbsHttp = _Service(
          _pbsOrigin,
          'PBSAPIToken $tokenId:fixture-pbs-secret',
          backup: true,
        );
        final pve = DioPveGateway(
          const ConnectionProfile(
            id: 'pve-fixture',
            name: 'PVE fixture',
            endpoint: _pveOrigin,
          ),
          const ApiCredentials(tokenId: tokenId, secret: 'fixture-pve-secret'),
          http: Dio()..httpClientAdapter = pveHttp,
          retryWait: (_) async => fail('Authentication must not be retried'),
        );
        final pbs = DioPbsBrowserGateway(
          PbsConnection(
            address: _pbsOrigin,
            tokenId: tokenId,
            secret: 'fixture-pbs-secret',
          ),
          adapter: pbsHttp,
        );
        addTearDown(() {
          pve.close();
          pbs.close();
          expect(pveHttp.rejectedPaths, isEmpty);
          expect(pbsHttp.rejectedPaths, isEmpty);
        });

        final (pveVersion, pbsSession) = await (pve.version(), pbs.open()).wait;
        expect(pveVersion, '9.2.26');
        expect(pbsSession.version, '4.2.11');
        final store = pbsSession.stores.items.single;
        final namespace = (await pbs.namespaces(store)).items.single;
        final (inventory, groups) = await (
          pve.inventory(),
          pbs.groups(store, namespace),
        ).wait;
        final guest = inventory.guests.single;
        final group = groups.items.single;
        expect(guest.name, 'Live fixture VM');
        expect(guest.vmid, 101);
        expect(group.type, 'vm');
        expect(group.id, '101');

        if (revokePve) {
          pveHttp.revoked = true;
          await expectLater(
            pve.inventory(),
            throwsA(isA<PveFailure>().having((e) => e.status, 'status', 401)),
          );
          pve.close();
          expect(pbsHttp.closed, isFalse);
          expect(
            (await pbs.snapshots(store, namespace, group)).items.single.time,
            DateTime.fromMillisecondsSinceEpoch(1760000000000, isUtc: true),
          );
        } else {
          pbsHttp.revoked = true;
          await expectLater(
            pbs.snapshots(store, namespace, group),
            throwsA(
              isA<PbsFailure>().having(
                (e) => e.kind,
                'kind',
                PbsFailureKind.authentication,
              ),
            ),
          );
          pbs.close();
          expect(pveHttp.closed, isFalse);
          expect((await pve.inventory()).guests.single.name, 'Live fixture VM');
        }
        expect(pveHttp.requests, [
          _versionPath,
          _inventoryPath,
          _inventoryPath,
        ]);
        expect(pbsHttp.requests, [
          _versionPath,
          _storesPath,
          _namespacePath,
          _groupsPath,
          _snapshotsPath,
        ]);
      },
    );
  }
}
