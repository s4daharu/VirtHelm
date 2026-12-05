import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/cluster_status.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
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
