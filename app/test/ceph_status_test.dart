import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/ceph_status.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test('Ceph projects only reported health and coherent raw capacity', () {
    final status = CephStatusObservation.fromMap({
      'health': {
        'status': 'HEALTH_ERR',
        'checks': {
          'OSD_DOWN': {
            'summary': {'message': 'redacted server detail'},
          },
        },
      },
      'pgmap': {
        'bytes_total': 100,
        'bytes_used': 74,
        'degraded_objects': 3,
        'misplaced_objects': 2,
        'unfound_objects': 0,
      },
    });
    expect(status.health, CephHealth.error);
    expect(status.hasData, isTrue);
    expect(status.usedBytes, 74);
    expect(status.totalBytes, 100);
    expect(status.degradedObjects, 3);
    expect(status.misplacedObjects, 2);
    expect(status.unfoundObjects, 0);
  });

  test('Ceph missing values are not treated as zero or healthy', () {
    final empty = CephStatusObservation.fromMap({});
    expect(empty.hasData, isFalse);
    expect(empty.health, CephHealth.notReported);
    final status = CephStatusObservation.fromMap({
      'health': {'status': 'injected text'},
      'pgmap': {
        'bytes_total': 50,
        'bytes_used': 98,
        'degraded_objects': -1,
        'misplaced_objects': 0,
        'unfound_objects': '0',
      },
    });
    expect(status.health, CephHealth.notReported);
    expect(status.hasCapacity, isFalse);
    expect(status.totalBytes, isNull);
    expect(status.degradedObjects, isNull);
    expect(status.misplacedObjects, 0);
    expect(status.unfoundObjects, isNull);
    final zero = CephStatusObservation.fromMap({
      'health': {'status': 'HEALTH_OK'},
      'pgmap': {'bytes_total': 1, 'bytes_used': 0},
    });
    expect(zero.hasCapacity, isTrue);
    expect(zero.health, CephHealth.ok);
  });

  test(
    'Ceph status uses a parameter-free GET and does not retry ACL denial',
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
                'data': {
                  'health': {'status': 'HEALTH_WARN'},
                  'pgmap': {'bytes_total': 100, 'bytes_used': 20},
                },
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
      expect((await gateway.cephStatus()).health, CephHealth.warning);
      denied = true;
      await expectLater(
        gateway.cephStatus(),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 403),
        ),
      );
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/cluster/ceph/status');
        expect(request.uri.query, isEmpty);
        expect(request.followRedirects, isFalse);
      }
    },
  );
}
