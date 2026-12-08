import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_interfaces.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'NodeInterfaces checks tail identities and withholds an oversized list',
    () {
      final fixtures = <Object?>[
        {'iface': 'target', 'active': 1},
        {'iface': 'stable', 'active': 1},
        ...List.generate(
          NodeInterfaces.maxScanRows - 3,
          (i) => {'iface': 'row-$i'},
        ),
        {'iface': 'target', 'active': 0},
      ];
      final validated = NodeInterfaces.fromRows(
        fixtures,
        changes: NodeNetworkChanges.pending,
      );
      expect(validated.rows.map((row) => row.name), isNot(contains('target')));
      expect(validated.rows.map((row) => row.name), contains('stable'));
      expect(validated.rows.map((row) => row.name), isNot(contains('row-500')));
      expect(validated.rows.length, NodeInterfaces.maxRows - 1);
      expect(validated.partial, isTrue);
      expect(validated.overLimit, isFalse);
      final oversized = NodeInterfaces.fromRows([
        ...fixtures,
        null,
      ], changes: NodeNetworkChanges.pending);
      expect(oversized.rows, isEmpty);
      expect(oversized.partial, isTrue);
      expect(oversized.overLimit, isTrue);
      expect(oversized.changes, NodeNetworkChanges.pending);
    },
  );

  test(
    'Interface projection preserves explicit flags but masks activity with pending changes',
    () {
      final body = [
        {
          'iface': 'vmbr0',
          'type': 'bridge',
          'active': 1,
          'autostart': true,
          'address': '192.0.2.4',
          'options': ['private option'],
        },
        {'iface': 'eno1', 'type': 'eth', 'active': false, 'autostart': 0},
        {'iface': 'outdated', 'type': 'unknown', 'active': '1'},
        {'iface': 'duplicate', 'type': 'bond'},
        {'iface': 'duplicate', 'type': 'vlan'},
        {'iface': 'duplicate'},
        {'iface': '../bad', 'type': 'bridge'},
      ];
      final inventory = NodeInterfaces.fromRows(
        body,
        changes: NodeNetworkChanges.notReported,
      );
      expect(inventory.partial, isTrue);
      expect(inventory.rows, [
        (name: 'eno1', typeLabel: 'Ethernet', active: false, autoStart: false),
        (name: 'outdated', typeLabel: null, active: null, autoStart: null),
        (name: 'vmbr0', typeLabel: 'Bridge', active: true, autoStart: true),
      ]);
      for (final changes in [
        NodeNetworkChanges.pending,
        NodeNetworkChanges.unknown,
      ]) {
        final result = NodeInterfaces.fromRows(body, changes: changes);
        expect(result.rows.every((row) => row.active == null), isTrue);
        expect(result.rows.last.autoStart, isTrue);
      }
      final capped = NodeInterfaces.fromRows(
        List.generate(NodeInterfaces.maxRows + 1, (i) => {'iface': 'eth$i'}),
        changes: NodeNetworkChanges.notReported,
      );
      expect(capped.partial, isTrue);
      expect(capped.rows.length, NodeInterfaces.maxRows);
    },
  );

  test(
    'Interface GET projects the pending indicator and handles denial',
    () async {
      final requests = <RequestOptions>[];
      final dio = Dio();
      Object? body = <Object?>[];
      var status = 200;
      Object? changes;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            final response = Response<dynamic>(
              requestOptions: request,
              statusCode: status,
              data: {'data': body, 'changes': changes},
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
      expect((await gateway.nodeInterfaces('node-1')).rows, isEmpty);
      body = [
        {'iface': 'vmbr7', 'active': true},
      ];
      changes = 'private raw change data';
      final pending = await gateway.nodeInterfaces('node-1');
      expect(pending.changes, NodeNetworkChanges.pending);
      expect(pending.rows.single.active, isNull);
      changes = 42;
      final invalid = await gateway.nodeInterfaces('node-1');
      expect(invalid.changes, NodeNetworkChanges.unknown);
      expect(invalid.rows.single.active, isNull);
      body = null;
      await expectLater(
        gateway.nodeInterfaces('node-1'),
        throwsA(isA<PveFailure>()),
      );
      status = 403;
      await expectLater(
        gateway.nodeInterfaces('node-1'),
        throwsA(
          isA<PveFailure>().having((failure) => failure.status, 'status', 403),
        ),
      );
      await expectLater(
        gateway.nodeInterfaces('../etc'),
        throwsA(isA<PveFailure>()),
      );
      expect(requests.length, 5);
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/nodes/node-1/network');
        expect(request.uri.queryParameters, isEmpty);
      }
    },
  );
}
