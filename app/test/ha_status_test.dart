import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/ha_status.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test('late HA identity claims are checked before any row can be shown', () {
    final fixtures = <Object?>[
      {'type': 'master', 'id': 'master', 'node': 'a'},
      {'type': 'fencing', 'id': 'fencing', 'armed-state': 'armed'},
      {'type': 'service', 'id': 'service:ct:12', 'sid': 'ct:12'},
      {'type': 'lrm', 'id': 'lrm:b', 'node': 'b'},
      ...List.filled(HaStatusObservation.maxScanRows - 6, null),
      {'type': 'fencing', 'id': 'master', 'node': 'b'},
      {'type': 'service', 'id': 'different', 'sid': 'ct:12'},
    ];
    final result = HaStatusObservation.fromRows(fixtures);
    expect(result.entries.single.kind, HaEntryKind.localManager);
    expect(result.entries.single.node, 'b');
    expect(result.truncated, isTrue);
    expect(result.overLimit, isFalse);
    final oversized = HaStatusObservation.fromRows([...fixtures, null]);
    expect(oversized.entries, isEmpty);
    expect(oversized.truncated, isTrue);
    expect(oversized.overLimit, isTrue);
  });

  test('HA keeps reported and requested state separate', () {
    final status = HaStatusObservation.fromRows([
      {'type': 'quorum', 'id': 'quorum', 'quorate': 0},
      {
        'type': 'master',
        'id': 'master',
        'node': 'one',
        'timestamp': 1700000000,
        'status': 'sensitive free text',
      },
      {
        'type': 'lrm',
        'id': 'lrm:one',
        'node': 'one',
        'maintenance-requested': 0,
        'maintenance-request-queued': 1,
      },
      {
        'type': 'fencing',
        'id': 'fencing',
        'node': 'one',
        'armed-state': 'standby',
      },
      {
        'type': 'service',
        'id': 'service:vm:100',
        'sid': 'vm:100',
        'crm_state': 'stopped',
        'request_state': 'started',
      },
      {
        'type': 'service',
        'id': 'service:ct:200',
        'sid': 'ct:200',
        'status': 'started',
        'state': 'started',
        'request_state': 'enabled',
      },
    ]);
    expect(status.entries.map((e) => e.kind), [
      HaEntryKind.coordinator,
      HaEntryKind.localManager,
      HaEntryKind.fencing,
      HaEntryKind.service,
      HaEntryKind.service,
    ]);
    expect(status.entries[0].timestamp, DateTime.utc(2023, 11, 14, 22, 13, 20));
    expect(status.entries[1].maintenanceRequested, isFalse);
    expect(status.entries[1].maintenanceQueued, isTrue);
    expect(status.entries[2].observedState, 'standby');
    expect(status.entries[3].observedState, isNull);
    expect(status.entries[3].requestedState, 'enabled');
    expect(status.entries[4].observedState, 'stopped');
    expect(status.entries[4].requestedState, 'started');
    expect(status.omittedRows, 0);
  });

  test(
    'ambiguous IDs, unknown structured values and caps stay conservative',
    () {
      final status = HaStatusObservation.fromRows([
        {'type': 'master', 'id': 'master', 'node': 'one'},
        {'type': 'master', 'id': 'master', 'node': 'two'},
        {'type': 'service', 'id': 'service:vm:101', 'sid': 'vm:102'},
        {'type': 'fencing', 'id': 'fencing', 'armed-state': 'look at me'},
        {
          'type': 'lrm',
          'id': 'lrm:n',
          'node': 'n',
          'maintenance-requested': 'maybe',
          'timestamp': 999999999999999,
        },
        ...List.generate(
          HaStatusObservation.maxRows,
          (i) => {
            'type': 'service',
            'id': 'service:ct:${1000 + i}',
            'sid': 'ct:${1000 + i}',
          },
        ),
      ]);
      expect(status.truncated, isTrue);
      expect(status.omittedRows, 3);
      expect(
        status.entries.any((e) => e.kind == HaEntryKind.coordinator),
        isFalse,
      );
      expect(status.entries.first.maintenanceRequested, isNull);
      expect(status.entries.first.timestamp, isNull);
      expect(status.entries[1].observedState, isNull);
    },
  );

  test('malformed HA records make both claimed identities ambiguous', () {
    const reports = [
      {'type': 'master', 'id': 'master', 'node': 'a'},
      {'type': 'lrm', 'id': 'lrm:a', 'node': 'a', 'maintenance-requested': 0},
      {'type': 'lrm', 'id': 'lrm:b', 'node': 'b', 'maintenance-requested': 1},
      {'type': 'service', 'id': 'service:vm:100', 'sid': 'vm:100'},
      {'type': 'service', 'id': 'service:vm:200', 'sid': 'vm:200'},
      {'type': 'service', 'id': 'service:ct:300', 'sid': 'ct:300'},
      {'type': 'fencing', 'id': 'fencing', 'armed-state': 'armed'},
    ];
    const conflicts = [
      {'type': 'lrm', 'id': 'lrm:a', 'node': 'b'},
      {'type': 'service', 'id': 'service:vm:100', 'sid': 'vm:200'},
      {'type': 'master', 'id': 'disagrees', 'node': 'b'},
      {'type': 'unrecognized', 'id': 'fencing'},
    ];
    final all = [...reports, ...conflicts];
    for (final input in [all, all.reversed.toList()]) {
      final result = HaStatusObservation.fromRows(input);
      expect(result.entries.single.guest, 'ct:300');
      expect(result.omittedRows, all.length - 1);
      expect(result.truncated, isFalse);
    }
  });

  test(
    'HA status uses a parameter-free GET and does not retry ACL denial',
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
                    'type': 'service',
                    'id': 'service:vm:102',
                    'sid': 'vm:102',
                    'crm_state': 'started',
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
        (await gateway.haStatus()).entries.single.observedState,
        'started',
      );
      denied = true;
      await expectLater(
        gateway.haStatus(),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 403),
        ),
      );
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/cluster/ha/status/current');
        expect(request.uri.query, isEmpty);
        expect(request.followRedirects, isFalse);
      }
    },
  );
}
