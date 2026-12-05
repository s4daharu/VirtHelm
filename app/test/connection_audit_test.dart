import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/connection_audit.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'audit hints distinguish reported grants, missing data and explicit maps',
    () {
      const cluster = ConnectionAuditTarget.cluster;
      GuestPermissionSnapshot report(Map<String, dynamic> raw) =>
          GuestPermissionSnapshot.fromApiPath(raw, path: cluster.path);
      expect(
        readAuditGrant(
          cluster,
          report({
            '/nodes/a': {'Sys.Audit': 1},
          }),
        ),
        AuditGrantStatus.unknown,
      );
      expect(
        readAuditGrant(cluster, report({'/': {}})),
        AuditGrantStatus.notListed,
      );
      expect(
        readAuditGrant(
          cluster,
          report({
            '/': {'Sys.Audit': 0},
          }),
        ),
        AuditGrantStatus.reported,
      );
      expect(
        readAuditGrant(
          cluster,
          report({
            '/': {'Sys.Audit': 'unreadable'},
          }),
        ),
        AuditGrantStatus.unknown,
      );
      expect(
        ConnectionAuditTarget.fromId(ConnectionAuditKind.node, '../hidden'),
        isNull,
      );
      final targets = ConnectionAuditTargets(
        nodes: List.generate(65, (n) => 'n${n.toString().padLeft(2, '0')}'),
        storages: ['backup', 'backup'],
      );
      expect(targets.nodes.truncated, isTrue);
      expect(targets.nodes.values.length, 64);
      expect(targets.storages.values.single.path, '/storage/backup');
    },
  );

  test(
    'self audit calls exactly one GET per requested path and never sends a userid',
    () async {
      final requests = <RequestOptions>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            handler.resolve(
              Response<dynamic>(
                requestOptions: request,
                statusCode: 200,
                data: {
                  'data': {
                    '/storage/backup': {'Datastore.Audit': 0},
                    '/': {'Sys.Modify': 1},
                  },
                },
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
        const ApiCredentials(tokenId: 'audit@pve!read', secret: 'synthetic'),
        http: dio,
      );
      addTearDown(gateway.close);
      final target = ConnectionAuditTarget.fromId(
        ConnectionAuditKind.storage,
        'backup',
      )!;
      final report = await gateway.permissionsForPath(target.path);
      expect(report.privileges, {'Datastore.Audit'});
      expect(readAuditGrant(target, report), AuditGrantStatus.reported);
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.uri.path, '/api2/json/access/permissions');
      expect(request.queryParameters, {'path': '/storage/backup'});
      expect(request.followRedirects, isFalse);
    },
  );
}
