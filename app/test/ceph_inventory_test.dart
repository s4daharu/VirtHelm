import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/ceph_inventory.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'Pools accept the reviewed IDs but drop ambiguous names and duplicates',
    () {
      final pools = CephInventory.readPools([
        {
          'pool': '2',
          'pool_name': 'legacy',
          'type': 'replicated',
          'bytes_used': 0,
          'pg_num': 32,
          'application_metadata': {'private': true},
        },
        {'pool': 5, 'pool_name': '.mgr', 'type': 'erasure', 'bytes_used': -1},
        {'pool': 3, 'pool_name': 'one'},
        {'pool': '3', 'pool_name': 'two'},
        {'pool': 4, 'pool_name': 'name-conflict'},
        {'pool': 8, 'pool_name': 'name-conflict'},
        {'pool': 9, 'pool_name': 'too/far'},
      ]);
      expect(pools.partial, isTrue);
      expect(pools.rows.map((row) => row.name), ['.mgr', 'legacy']);
      expect(pools.rows.first.usedBytes, isNull);
      expect(pools.rows.first.placementGroups, isNull);
      expect(pools.rows.last, (
        id: 2,
        name: 'legacy',
        type: 'Replicated',
        usedBytes: 0,
        placementGroups: 32,
      ));
      expect(CephInventory.readPools([]).partial, isFalse);
      expect(
        CephInventory.readPools(
          List.generate(257, (id) => {'pool': id, 'pool_name': 'pool$id'}),
        ).rows.length,
        CephInventory.maxPools,
      );
    },
  );

  test('Ceph pools check both identities past the display limit', () {
    final fixtures = <Object?>[
      {'pool': 1, 'pool_name': 'repeatid'},
      {'pool': 2, 'pool_name': 'repeatname'},
      {'pool': 3, 'pool_name': 'independent'},
      ...List.filled(CephInventory.maxPoolScanRows - 5, null),
      {'pool': '1', 'pool_name': 'invalid/name'},
      {'pool': 'unreadable', 'pool_name': 'repeatname'},
    ];
    final result = CephInventory.readPools(fixtures);
    expect(result.rows.single.name, 'independent');
    expect(result.partial, isTrue);
    expect(result.scanLimited, isFalse);
    final oversized = CephInventory.readPools([...fixtures, null]);
    expect(oversized.rows, isEmpty);
    expect(oversized.partial, isTrue);
    expect(oversized.scanLimited, isTrue);
  });

  test('OSDs only expose numeric leaf identities and separate up from in', () {
    final osds = CephInventory.readOsds([
      {
        'type': 'root',
        'children': [
          {
            'type': 'host',
            'name': 'hidden',
            'children': [
              {
                'type': 'osd',
                'id': 0,
                'status': 'down',
                'in': '1',
                'device_class': 'nvme',
                'blfsdev': '/dev/private',
              },
              {'type': 'osd', 'id': 2, 'status': 'up', 'in': 0},
              {'type': 'osd', 'id': 3, 'status': 'unexpected', 'in': true},
              {'type': 'osd', 'id': 4},
              {'type': 'osd', 'id': 4, 'children': []},
            ],
          },
        ],
      },
    ]);
    expect(osds.partial, isTrue);
    expect(osds.rows, [
      (id: 0, status: 'Down', inPlacement: true, deviceClass: 'NVMe'),
      (id: 2, status: 'Up', inPlacement: false, deviceClass: null),
      (id: 3, status: null, inPlacement: null, deviceClass: null),
    ]);
    expect(CephInventory.readOsds([]).partial, isFalse);
  });

  test('OSD coverage exhaustion withholds even earlier parsed entries', () {
    const early = {'type': 'osd', 'id': 100, 'status': 'up'};
    Object? branch = {'type': 'osd', 'id': 100, 'status': 'down'};
    for (var i = 0; i < CephInventory.maxDepth; i++) {
      branch = {
        'type': 'host',
        'children': [branch],
      };
    }
    final deep = CephInventory.readOsds([early, branch]);
    expect(deep.rows, isEmpty);
    expect(deep.partial, isTrue);
    expect(deep.scanLimited, isTrue);
    final exact = List.generate(
      CephInventory.maxTreeEntries,
      (id) => {'type': 'osd', 'id': id},
    );
    final complete = CephInventory.readOsds(exact);
    expect(complete.rows, hasLength(CephInventory.maxTreeEntries));
    expect(complete.partial, isFalse);
    expect(complete.scanLimited, isFalse);
    final wide = CephInventory.readOsds([...exact, early]);
    expect(wide.rows, isEmpty);
    expect(wide.partial, isTrue);
    expect(wide.scanLimited, isTrue);
  });

  test('malformed pool rows still claim a readable name or ID', () {
    const input = [
      {'pool': 1, 'pool_name': 'alternate'},
      {'pool': 1, 'pool_name': 'invalid/name'},
      {'pool': '2', 'pool_name': 'repeated'},
      {'pool': 'unreadable', 'pool_name': 'repeated'},
      {'pool': 3, 'pool_name': 'independent'},
    ];
    for (final rows in [input, input.reversed.toList()]) {
      final result = CephInventory.readPools(rows);
      expect(result.partial, isTrue);
      expect(result.rows.single.name, 'independent');
    }
  });

  test('disagreeing OSD names and IDs withhold both claimed devices', () {
    const input = [
      {'type': 'osd', 'id': 1, 'name': 'osd.1', 'status': 'up'},
      {'type': 'osd', 'id': '2', 'name': 'osd.2', 'status': 'up'},
      {'type': 'osd', 'id': 1, 'name': 'osd.2', 'status': 'down'},
      {'type': 'osd', 'id': 3, 'name': 'osd.3', 'status': 'down'},
      {'type': 'osd', 'id': 4, 'name': 'osd.4', 'status': 'up'},
      {'type': 'osd', 'id': -1, 'name': 'osd.4', 'status': 'down'},
    ];
    for (final rows in [input, input.reversed.toList()]) {
      final result = CephInventory.readOsds([
        {'type': 'root', 'children': rows},
      ]);
      expect(result.partial, isTrue);
      expect(result.rows.single.id, 3);
      expect(result.rows.single.status, 'Down');
    }
  });

  test(
    'Gateway uses only explicit node-scoped GETs and preserves denied/invalid responses',
    () async {
      final requests = <RequestOptions>[];
      final dio = Dio();
      Object? body = <Object?>[];
      var status = 200;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            final response = Response<dynamic>(
              requestOptions: request,
              statusCode: status,
              data: {'data': body},
            );
            if (status == 200) {
              handler.resolve(response);
            } else {
              handler.reject(
                DioException.badResponse(
                  statusCode: status,
                  requestOptions: request,
                  response: response,
                ),
              );
            }
          },
        ),
      );
      final gateway = DioPveGateway(
        const ConnectionProfile(
          id: "fixture",
          name: "Fixture",
          endpoint: "https://pve.example.invalid:8006",
        ),
        const ApiCredentials(
          tokenId: "reader@pve!fixture",
          secret: "synthetic",
        ),
        http: dio,
      );
      addTearDown(gateway.close);
      expect((await gateway.cephPools('node-1')).rows, isEmpty);
      body = {
        'root': {
          'children': [
            {'id': 5, 'type': 'osd'},
          ],
        },
        'flags': 'hidden',
      };
      expect((await gateway.cephOsds('node-1')).rows.single.id, 5);
      body = {'root': {}};
      await expectLater(gateway.cephOsds('node-1'), throwsA(isA<PveFailure>()));
      status = 403;
      await expectLater(
        gateway.cephPools('node-1'),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
      );
      await expectLater(
        gateway.cephOsds('../unreviewed'),
        throwsA(isA<PveFailure>()),
      );
      expect(requests.map((r) => (r.method, r.uri.path, r.uri.query)), [
        ('GET', '/api2/json/nodes/node-1/ceph/pool', ''),
        ('GET', '/api2/json/nodes/node-1/ceph/osd', ''),
        ('GET', '/api2/json/nodes/node-1/ceph/osd', ''),
        ('GET', '/api2/json/nodes/node-1/ceph/pool', ''),
      ]);
    },
  );
}
