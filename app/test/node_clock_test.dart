import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_clock.dart';
import 'package:virthelm/core/pve_api.dart';

const sample = 1760000000;

void main() {
  test('UTC and offset come from the same reported sample', () {
    final india = NodeClock.fromApi({
      'time': sample,
      'localtime': sample + 19800,
      'timezone': 'Asia/Kolkata',
      'ntp': 'unreviewed',
    });
    expect(india.utc.value, DateTime.utc(2025, 10, 9, 8, 53, 20));
    expect(india.zone.value, 'Asia/Kolkata');
    expect(india.offsetMinutes, 330);
    expect(
      NodeClock.fromApi({
        'time': sample,
        'localtime': sample - 12600,
      }).offsetMinutes,
      -210,
    );
    expect(
      NodeClock.fromApi({'time': sample, 'localtime': sample}).offsetMinutes,
      0,
    );
  });

  test('Missing, malformed and inconsistent fields do not imply UTC', () {
    final missing = NodeClock.fromApi({'timezone': 'UTC'});
    expect(missing.utc.reported, isFalse);
    expect(missing.offsetMinutes, isNull);
    final invalid = NodeClock.fromApi({
      'time': sample * 1000,
      'timezone': 'Etc/../\u202Elt',
      'localtime': sample,
    });
    expect(invalid.utc.reported, isTrue);
    expect(invalid.utc.value, isNull);
    expect(invalid.zone.reported, isTrue);
    expect(invalid.zone.value, isNull);
    expect(invalid.offsetMinutes, isNull);
    for (final local in [sample.toString(), sample + 13, sample + 54000]) {
      expect(
        NodeClock.fromApi({'time': sample, 'localtime': local}).offsetMinutes,
        isNull,
      );
    }
  });

  test('Node clock uses only the exact node GET with no retries', () async {
    final requests = <RequestOptions>[];
    final dio = Dio();
    Object? body = {'time': sample, 'timezone': 'UTC', 'localtime': sample};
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
        id: 'fixture',
        name: 'Fixture',
        endpoint: 'https://pve.example.invalid:8006',
      ),
      const ApiCredentials(tokenId: 'reader@pve!fixture', secret: 'synthetic'),
      http: dio,
      retryWait: (_) async => fail('Clock lookup must not retry.'),
    );
    addTearDown(gateway.close);
    expect((await gateway.nodeClock('node-1')).offsetMinutes, 0);
    body = [];
    await expectLater(gateway.nodeClock('node-1'), throwsA(isA<PveFailure>()));
    for (final code in [403, 503]) {
      status = code;
      await expectLater(
        gateway.nodeClock('node-1'),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', code)),
      );
    }
    await expectLater(
      gateway.nodeClock('../other'),
      throwsA(isA<PveFailure>()),
    );
    expect(requests.length, 4);
    for (final request in requests) {
      expect(request.method, 'GET');
      expect(request.uri.path, '/api2/json/nodes/node-1/time');
      expect(request.uri.queryParameters, isEmpty);
      expect(request.data, isNull);
    }
  });
}
