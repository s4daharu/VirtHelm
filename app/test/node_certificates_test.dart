import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_certificates.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'Certificate inventory accepts only reviewed file roles and bounded UTC dates',
    () {
      final certs = NodeCertificates.fromRows([
        {
          'filename': 'pve-ssl.pem',
          'notbefore': 1700000000,
          'notafter': 1800000000,
          'pem': 'ignored',
          'san': ['private.example'],
        },
        {
          'filename': 'pve-root-ca.pem',
          'notbefore': 1800000000,
          'notafter': 1700000000,
        },
        {'filename': 'pveproxy-ssl.pem', 'notafter': 1900000000},
        {'filename': 'pveproxy-ssl.pem', 'notafter': 2000000000},
        {'filename': 'pveproxy-ssl.pem'},
        {'filename': '/etc/pve/pve-ssl.pem', 'notafter': 2000000000},
        {'filename': 'unknown.pem'},
      ]);
      expect(certs.partial, isTrue);
      expect(certs.rows.map((row) => row.kind), [
        NodeCertificateKind.clusterCa,
        NodeCertificateKind.node,
      ]);
      expect(certs.rows.first.starts, isNull);
      expect(certs.rows.first.expires, isNull);
      expect(certs.rows.last.starts!.isUtc, isTrue);
      expect(certs.rows.last.expires, DateTime.utc(2027, 1, 15, 8));
      final malformed = NodeCertificates.fromRows([
        {
          'filename': 'pveproxy-ssl.pem',
          'notbefore': '1700000000',
          'notafter': 999999999999999,
        },
      ]);
      expect(malformed.partial, isTrue);
      expect(malformed.rows.single.starts, isNull);
      expect(malformed.rows.single.expires, isNull);
      expect(NodeCertificates.fromRows([]).partial, isFalse);
    },
  );

  test(
    'Certificate inventory uses only exact node GET without retry on denial',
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
          id: 'fixture',
          name: 'Fixture',
          endpoint: 'https://pve.example.invalid:8006',
        ),
        const ApiCredentials(
          tokenId: 'reader@pve!fixture',
          secret: 'synthetic',
        ),
        http: dio,
      );
      addTearDown(gateway.close);
      expect((await gateway.nodeCertificates('node-1')).rows, isEmpty);
      body = null;
      await expectLater(
        gateway.nodeCertificates('node-1'),
        throwsA(isA<PveFailure>()),
      );
      status = 403;
      await expectLater(
        gateway.nodeCertificates('node-1'),
        throwsA(
          isA<PveFailure>().having((failure) => failure.status, 'status', 403),
        ),
      );
      await expectLater(
        gateway.nodeCertificates('../etc'),
        throwsA(isA<PveFailure>()),
      );
      expect(
        requests.map((r) => (r.method, r.uri.path, r.uri.query)).toList(),
        List.filled(3, (
          'GET',
          '/api2/json/nodes/node-1/certificates/info',
          '',
        )),
      );
    },
  );
}
