import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/core/replication_configuration.dart';

Map<String, Object?> row(String id, int guest, [int jobnum = 0]) => {
  'id': id,
  'guest': guest,
  'jobnum': jobnum,
  'type': 'local',
  'target': 'node-b',
};
void main() {
  test(
    'only exact configured guest and destination facts, no defaults inferred',
    () {
      final list = ReplicationConfiguration.fromRows([
        {
          ...row('101-0', 101),
          'disable': 1,
          'source': 'node-a',
          'remove_job': 'local',
          'comment': 'never retain',
          'error': 'do not surface',
        },
        {...row('102-1', 102, 1)},
        {
          ...row('103-0', 103),
          'source': 'user@host',
          'disable': 'later',
          'remove_job': 'unexpected',
        },
      ]);
      expect(list.entries.map((e) => e.id), ['101-0', '102-1', '103-0']);
      expect(list.entries[0].source, 'node-a');
      expect(list.entries[0].disabled, true);
      expect(list.entries[0].removal, ReplicationRemoval.local);
      expect(list.entries[1].source, isNull);
      expect(list.entries[1].disabled, isNull);
      expect(list.entries[2].source, isNull);
      expect(list.entries[2].disabled, isNull);
      expect(list.entries[2].removal, isNull);
      expect(list.partial, isTrue);
      expect(ReplicationConfiguration.fromRows([]).partial, isFalse);
    },
  );
  test(
    'all claims scanned, including inconsistent structured guest/job IDs, both orders',
    () {
      final a = row('101-0', 101);
      final b = row('102-0', 102);
      final bad = {...a, 'guest': 102};
      for (final rows in [
        [a, b, row('103-0', 103), bad],
        [bad, b, a, row('103-0', 103)],
      ]) {
        final list = ReplicationConfiguration.fromRows(rows);
        expect(list.entries.map((r) => r.id), ['103-0']);
        expect(list.partial, true);
      }
      final duplicate = ReplicationConfiguration.fromRows([
        a,
        ...List.filled(256, null),
        {...a, 'type': 'bad'},
      ]);
      expect(duplicate.entries, isEmpty);
      expect(duplicate.partial, true);
      expect(
        ReplicationConfiguration.fromRows([
          a,
          ...List.filled(1024, null),
        ]).overLimit,
        true,
      );
    },
  );
  test(
    'canonical numeric IDs and required local targets cannot be spoofed',
    () {
      final rows = [
        row('099-0', 99),
        row('100-01', 100, 1),
        row('100-0', 101),
        {...row('201-0', 201), 'target': 'bad/path'},
        {...row('202-0', 202), 'type': 'remote'},
        {...row('203-0', 203), 'jobnum': 'bad'},
        {...row('204-0', 204), 'id': '204-0\n'},
      ];
      final list = ReplicationConfiguration.fromRows(rows);
      expect(list.entries, isEmpty);
      expect(list.partial, true);
    },
  );
  test(
    'conflicting jobs for the same guest and destination are withheld even beyond display cap',
    () {
      final a = row('101-0', 101);
      final b = row('101-1', 101, 1);
      final c = row('101-2', 101, 2)..['target'] = 'another';
      for (final entries in [
        [a, c, b],
        [b, c, a],
        [a, c, ...List.filled(256, null), b],
      ]) {
        final report = ReplicationConfiguration.fromRows(entries);
        expect(report.partial, isTrue);
        expect(report.entries.map((v) => v.id), ['101-2']);
      }
    },
  );
  test(
    'only parameterless scoped GET and distinct denied and malformed results',
    () async {
      final requests = <RequestOptions>[];
      final dio = Dio();
      var status = 200;
      Object? data = [row('101-0', 101)];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (req, h) {
            requests.add(req);
            final resp = Response(
              requestOptions: req,
              statusCode: status,
              data: {'data': data},
            );
            if (status >= 400) {
              h.reject(
                DioException.badResponse(
                  statusCode: status,
                  requestOptions: req,
                  response: resp,
                ),
              );
            } else {
              h.resolve(resp);
            }
          },
        ),
      );
      final gw = DioPveGateway(
        const ConnectionProfile(
          id: 'lab',
          name: 'Lab',
          endpoint: 'https://cluster.example:8006',
        ),
        const ApiCredentials(tokenId: 'audit@pve!app', secret: 'synthetic'),
        http: dio,
      );
      addTearDown(gw.close);
      expect((await gw.replicationConfiguration()).entries.single.id, '101-0');
      data = 'invalid';
      await expectLater(
        gw.replicationConfiguration(),
        throwsA(isA<PveFailure>()),
      );
      status = 403;
      await expectLater(
        gw.replicationConfiguration(),
        throwsA(isA<PveFailure>().having((v) => v.status, 'status', 403)),
      );
      status = 503;
      await expectLater(
        gw.replicationConfiguration(),
        throwsA(isA<PveFailure>().having((v) => v.status, 'status', 503)),
      );
      expect(requests, hasLength(4));
      for (final req in requests) {
        expect(req.method, 'GET');
        expect(req.uri.path, '/api2/json/cluster/replication');
        expect(req.uri.query, isEmpty);
        expect(req.data, isNull);
        expect(req.followRedirects, isFalse);
        expect(req.receiveDataWhenStatusError, isFalse);
      }
    },
  );
}
