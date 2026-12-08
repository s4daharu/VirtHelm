import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/cluster_status.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test('late cluster and member claims suppress conflicting evidence', () {
    final fixtures = <Object?>[
      {'type': 'cluster', 'id': 'cluster', 'quorate': 1, 'nodes': 2},
      {'type': 'node', 'id': 'node/a', 'name': 'a', 'online': 1},
      {'type': 'node', 'id': 'node/b', 'name': 'b', 'online': 0},
      ...List.filled(ClusterStatusObservation.maxScanRows - 4, null),
      {'type': 'cluster', 'id': 'node/a', 'quorate': 0},
    ];
    final result = ClusterStatusObservation.fromRows(fixtures);
    expect(result.quorum, ClusterQuorumState.conflicting);
    expect(result.configuredNodes, isNull);
    expect(result.nodes.single.name, 'b');
    expect(result.nodes.single.online, isFalse);
    expect(result.truncated, isTrue);
    expect(result.overLimit, isFalse);
  });

  test('oversized membership hides quorum, counts and node rows', () {
    final result = ClusterStatusObservation.fromRows([
      {'type': 'cluster', 'id': 'cluster', 'quorate': 1, 'nodes': 1},
      {'type': 'node', 'id': 'node/a', 'name': 'a'},
      ...List.filled(ClusterStatusObservation.maxScanRows - 1, null),
    ]);
    expect(result.overLimit, isTrue);
    expect(result.incomplete, isTrue);
    expect(result.quorum, ClusterQuorumState.notReported);
    expect(result.configuredNodes, isNull);
    expect(result.nodes, isEmpty);
  });

  test('reported quorum does not rely on visible node counts', () {
    final status = ClusterStatusObservation.fromRows([
      {'type': 'cluster', 'id': 'cluster', 'quorate': 1, 'nodes': 3},
      {'type': 'node', 'id': 'node/a', 'name': 'a', 'online': '0'},
      {'type': 'node', 'id': 'node/b', 'name': 'b', 'online': true, 'local': 1},
    ]);
    expect(status.quorum, ClusterQuorumState.quorate);
    expect(status.configuredNodes, 3);
    expect(status.incomplete, isTrue);
    expect(status.nodes.first.online, isFalse);
    expect(status.nodes.last.responding, isTrue);
  });

  test(
    'standalone-shaped, ambiguous and malformed responses do not imply quorum',
    () {
      final node = {
        'type': 'node',
        'id': 'node/a',
        'name': 'a',
        'online': 1,
        'local': 1,
      };
      final standalone = ClusterStatusObservation.fromRows([node]);
      expect(standalone.quorum, ClusterQuorumState.notReported);
      expect(standalone.configuredNodes, isNull);
      final conflicting = ClusterStatusObservation.fromRows([
        {'type': 'cluster', 'id': 'cluster', 'quorate': 1, 'nodes': 2},
        {'type': 'cluster', 'id': 'cluster', 'quorate': 0, 'nodes': 2},
        node,
        node,
        {'type': 'node', 'id': 'node/a', 'name': 'wrong-id', 'online': 1},
        ...List.generate(
          260,
          (i) => {'type': 'node', 'id': 'node/n$i', 'name': 'n$i'},
        ),
      ]);
      expect(conflicting.quorum, ClusterQuorumState.conflicting);
      expect(conflicting.configuredNodes, isNull);
      expect(conflicting.nodes.any((row) => row.name == 'a'), isFalse);
      expect(conflicting.nodes.first.online, isNull);
      expect(conflicting.truncated, isTrue);
      expect(conflicting.omittedRecords, 4);
    },
  );

  test('malformed aliases cannot confirm either claimed member', () {
    final a = {'type': 'node', 'id': 'node/a', 'name': 'a', 'online': 1};
    final b = {'type': 'node', 'id': 'node/b', 'name': 'b', 'online': 1};
    final c = {'type': 'node', 'id': 'node/c', 'name': 'c', 'online': 0};
    final conflict = {'type': 'node', 'id': 'node/a', 'name': 'b'};
    for (final rows in [
      [a, b, c, conflict],
      [conflict, b, a, c],
    ]) {
      final status = ClusterStatusObservation.fromRows(rows);
      expect(status.nodes.single.name, 'c');
      expect(status.nodes.single.online, isFalse);
      expect(status.omittedRecords, 3);
      expect(status.incomplete, isTrue);
    }
  });

  test('ambiguous or truncated responder claims do not label a node', () {
    final a = {
      'type': 'node',
      'id': 'node/a',
      'name': 'a',
      'online': 1,
      'local': 1,
    };
    final b = {
      'type': 'node',
      'id': 'node/b',
      'name': 'b',
      'online': 0,
      'local': 1,
    };
    final status = ClusterStatusObservation.fromRows([a, b]);
    expect(status.conflictingResponders, isTrue);
    expect(status.incomplete, isTrue);
    expect(status.nodes.map((node) => node.responding), [null, null]);
    expect(status.nodes.map((node) => node.online), [true, false]);

    final truncated = ClusterStatusObservation.fromRows([
      a,
      ...List.generate(
        ClusterStatusObservation.maxRows,
        (i) => {'type': 'node', 'id': 'node/n$i', 'name': 'n$i'},
      ),
    ]);
    expect(truncated.truncated, isTrue);
    expect(truncated.conflictingResponders, isFalse);
    expect(truncated.nodes.first.name, 'a');
    expect(truncated.nodes.first.responding, isNull);
    expect(truncated.nodes.first.online, isTrue);
  });

  test(
    'cluster status uses a parameter-free GET and does not retry ACL denial',
    () async {
      final requests = <RequestOptions>[];
      final dio = Dio();
      var denied = false;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            final response = Response<dynamic>(
              requestOptions: request,
              statusCode: denied ? 403 : 200,
              data: {
                'data': [
                  {
                    'type': 'cluster',
                    'id': 'cluster',
                    'quorate': false,
                    'nodes': 1,
                  },
                ],
              },
            );
            if (denied) {
              handler.reject(
                DioException.badResponse(
                  statusCode: 403,
                  requestOptions: request,
                  response: response,
                ),
              );
            } else {
              handler.resolve(response);
            }
          },
        ),
      );
      final gateway = DioPveGateway(
        const ConnectionProfile(
          id: 'cluster-lab',
          name: 'Cluster lab',
          endpoint: 'https://cluster.example:8006',
        ),
        const ApiCredentials(tokenId: 'audit@pve!app', secret: 'synthetic'),
        http: dio,
      );
      addTearDown(gateway.close);
      expect(
        (await gateway.clusterStatus()).quorum,
        ClusterQuorumState.notQuorate,
      );
      denied = true;
      await expectLater(
        gateway.clusterStatus(),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 403),
        ),
      );
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/cluster/status');
        expect(request.uri.query, isEmpty);
        expect(request.followRedirects, isFalse);
      }
    },
  );
}
