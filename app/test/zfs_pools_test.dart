import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/core/zfs_pools.dart';

void main() {
  test(
    'ZfsPoolList checks tail identities and withholds an oversized list',
    () {
      final fixtures = <Object?>[
        {'name': 'target', 'health': 'ONLINE'},
        {'name': 'stable', 'health': 'ONLINE'},
        ...List.generate(
          ZfsPoolList.maxScanRows - 3,
          (i) => {'name': 'row-$i'},
        ),
        {'name': 'target', 'health': 'FAULTED'},
      ];
      final validated = ZfsPoolList.fromRows(fixtures);
      expect(validated.pools.map((row) => row.name), isNot(contains('target')));
      expect(validated.pools.map((row) => row.name), contains('stable'));
      expect(
        validated.pools.map((row) => row.name),
        isNot(contains('row-500')),
      );
      expect(validated.pools.length, ZfsPoolList.maxRows - 1);
      expect(validated.partial, isTrue);
      expect(validated.overLimit, isFalse);
      final oversized = ZfsPoolList.fromRows([...fixtures, null]);
      expect(oversized.pools, isEmpty);
      expect(oversized.partial, isTrue);
      expect(oversized.overLimit, isTrue);
    },
  );

  test('ZFS uses bounded coherent raw capacity and known health', () {
    final pools = ZfsPoolList.fromRows([
      {'name': 'tank', 'health': 'DEGRADED', 'size': 1024, 'alloc': 0},
      {'name': 'archive', 'health': 'other text', 'size': 100, 'alloc': 120},
    ]);
    expect(pools.pools.first.health, isNull);
    expect(pools.pools.first.size, isNull);
    expect(pools.pools.last.health, 'DEGRADED');
    expect(pools.pools.last.allocated, 0);
    expect(pools.partial, isFalse);
  });

  test('ZFS omits ambiguous, malformed and excess entries', () {
    final pools = ZfsPoolList.fromRows([
      {'name': 'dupe'},
      {'name': 'dupe', 'health': 'ONLINE'},
      {'name': '/dev/not-a-pool'},
      ...List.generate(ZfsPoolList.maxRows, (i) => {'name': 'p$i'}),
    ]);
    expect(pools.partial, isTrue);
    expect(pools.pools, hasLength(ZfsPoolList.maxRows - 3));
    expect(pools.pools.any((p) => p.name == 'dupe'), isFalse);
  });

  test(
    'ZFS only reads the selected safe node path and never retries denial',
    () async {
      final dio = Dio();
      final calls = <RequestOptions>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            calls.add(request);
            final response = Response<dynamic>(
              requestOptions: request,
              statusCode: 403,
            );
            handler.reject(
              DioException.badResponse(
                statusCode: 403,
                requestOptions: request,
                response: response,
              ),
            );
          },
        ),
      );
      final gateway = DioPveGateway(
        const ConnectionProfile(
          id: 'lab',
          name: 'Lab',
          endpoint: 'https://lab.example:8006',
        ),
        const ApiCredentials(tokenId: 'audit@pve!app', secret: 'synthetic'),
        http: dio,
      );
      addTearDown(gateway.close);
      await expectLater(
        gateway.zfsPools('bad/path'),
        throwsA(isA<PveFailure>()),
      );
      expect(calls, isEmpty);
      await expectLater(
        gateway.zfsPools('pve-1'),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 403),
        ),
      );
      expect(calls.single.uri.path, '/api2/json/nodes/pve-1/disks/zfs');
      expect(calls.single.method, 'GET');
      expect(calls.single.uri.query, isEmpty);
      expect(calls.single.followRedirects, isFalse);
    },
  );
}
