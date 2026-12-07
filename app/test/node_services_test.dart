import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_services.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'Service results allowlist state and remove ambiguous unit identities',
    () {
      final result = NodeServices.fromRows([
        {
          'service': 'pveproxy',
          'active-state': 'active',
          'state': 'running',
          'unit-state': 'enabled',
        },
        {
          'service': 'pvestatd',
          'active-state': 'failed',
          'state': 'auto-restart',
          'unit-state': 'disabled',
        },
        {
          'service': 'reporting',
          'state': 'exited',
          'unit-state': 'not-found',
          'desc': 'private text',
          'name': 'private label',
        },
        {
          'service': 'unknown-unit',
          'active-state': 'provider-future',
          'unit-state': 'provider-future',
        },
        {'service': 'duplicate', 'active-state': 'active'},
        {'service': 'duplicate', 'active-state': 'failed'},
        {'service': 'duplicate', 'active-state': 'inactive'},
        {'service': '../unsupported'},
        null,
      ]);
      expect(result.partial, isTrue);
      expect(result.rows.map((r) => r.id), [
        'pvestatd',
        'reporting',
        'unknown-unit',
        'pveproxy',
      ]);
      expect(result.rows.first, (
        id: 'pvestatd',
        activity: NodeServiceActivity.failed,
        execution: 'Auto-restart',
        unitState: 'Disabled',
      ));
      expect(result.rows[1], (
        id: 'reporting',
        activity: NodeServiceActivity.unknown,
        execution: 'Exited',
        unitState: 'Not installed',
      ));
      expect(result.rows[2].unitState, isNull);
      expect(result.rows.last.unitState, 'Enabled');
      final many = NodeServices.fromRows(
        List.generate(NodeServices.maxRows + 1, (i) => {'service': 'unit-$i'}),
      );
      expect(many.partial, isTrue);
      expect(many.rows.length, NodeServices.maxRows);
      expect(NodeServices.fromRows([]).partial, isFalse);
    },
  );

  test('Service list scans beyond the display cap before ranking units', () {
    final result = NodeServices.fromRows([
      {'service': 'conflicting', 'active-state': 'failed'},
      for (var i = 0; i < NodeServices.maxRows; i++)
        {'service': 'normal-$i', 'active-state': 'active'},
      {'service': 'late-failure', 'active-state': 'failed'},
      {'service': 'conflicting'},
    ]);
    expect(result.partial, isTrue);
    expect(result.overLimit, isFalse);
    expect(result.rows.length, NodeServices.maxRows);
    expect(result.rows.first.id, 'late-failure');
    expect(result.rows.any((row) => row.id == 'conflicting'), isFalse);
  });

  test('Unscannable service results are not a successful empty list', () {
    final exact = NodeServices.fromRows(
      List.generate(NodeServices.maxScanRows, (i) => {'service': 'unit-$i'}),
    );
    expect(exact.overLimit, isFalse);
    expect(exact.rows, hasLength(NodeServices.maxRows));

    final oversized = NodeServices.fromRows(
      List.generate(
        NodeServices.maxScanRows + 1,
        (i) => {'service': 'unit-$i'},
      ),
    );
    expect(oversized.rows, isEmpty);
    expect(oversized.partial, isTrue);
    expect(oversized.overLimit, isTrue);
    expect(NodeServices.fromRows([]).overLimit, isFalse);
  });

  test(
    'Service list uses only exact node GET without retry on denial',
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
      expect((await gateway.nodeServices('node-1')).rows, isEmpty);
      body = null;
      await expectLater(
        gateway.nodeServices('node-1'),
        throwsA(isA<PveFailure>()),
      );
      status = 403;
      await expectLater(
        gateway.nodeServices('node-1'),
        throwsA(
          isA<PveFailure>().having((failure) => failure.status, 'status', 403),
        ),
      );
      await expectLater(
        gateway.nodeServices('../etc'),
        throwsA(isA<PveFailure>()),
      );
      expect(
        requests.map((r) => (r.method, r.uri.path, r.uri.query)).toList(),
        List.filled(3, ('GET', '/api2/json/nodes/node-1/services', '')),
      );
    },
  );
}
