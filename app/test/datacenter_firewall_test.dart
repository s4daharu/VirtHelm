import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/datacenter_firewall.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'Datacenter projection preserves temporary, missing and invalid states',
    () {
      final result = DatacenterFirewall.fromOptions({
        'enable': 1730000000,
        'policy_in': 'REJECT',
        'policy_out': 'ACCEPT',
        'policy_forward': 'DROP',
        'digest': 'discarded',
      });
      expect(result.state, DatacenterFirewallState.temporary);
      expect(result.input, DatacenterFirewallPolicy.reject);
      expect(result.output, DatacenterFirewallPolicy.accept);
      expect(result.forward, DatacenterFirewallPolicy.drop);
      expect(
        DatacenterFirewall.fromOptions({'enable': 1}).state,
        DatacenterFirewallState.enabled,
      );
      expect(
        DatacenterFirewall.fromOptions({'enable': 0}).state,
        DatacenterFirewallState.disabled,
      );
      expect(
        DatacenterFirewall.fromOptions({}).state,
        DatacenterFirewallState.notReported,
      );
      for (final invalid in [true, 1.0, -1, null, '1']) {
        expect(
          DatacenterFirewall.fromOptions({'enable': invalid}).state,
          DatacenterFirewallState.unrecognized,
        );
      }
      final incomplete = DatacenterFirewall.fromOptions({
        'policy_in': null,
        'policy_forward': 'REJECT',
      });
      expect(incomplete.input, DatacenterFirewallPolicy.unrecognized);
      expect(incomplete.output, DatacenterFirewallPolicy.notReported);
      expect(incomplete.forward, DatacenterFirewallPolicy.unrecognized);
    },
  );

  test(
    'Datacenter firewall requests only the cluster GET and preserves access denial',
    () async {
      final requests = <RequestOptions>[];
      final http = Dio();
      Object? body = <String, Object?>{'enable': 0};
      var status = 200;
      http.interceptors.add(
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
          id: 'test',
          name: 'Fixture',
          endpoint: 'https://pve.example.invalid:8006',
        ),
        const ApiCredentials(tokenId: 'audit@pve!fixture', secret: 'synthetic'),
        http: http,
      );
      addTearDown(gateway.close);
      expect(
        (await gateway.datacenterFirewall()).state,
        DatacenterFirewallState.disabled,
      );
      body = 5;
      await expectLater(
        gateway.datacenterFirewall(),
        throwsA(isA<PveFailure>()),
      );
      status = 403;
      await expectLater(
        gateway.datacenterFirewall(),
        throwsA(isA<PveFailure>().having((f) => f.status, 'status', 403)),
      );
      expect(requests, hasLength(3));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/cluster/firewall/options');
        expect(request.uri.queryParameters, isEmpty);
      }
    },
  );
  test(
    'Datacenter firewall rule wire read is limited to the cluster list',
    () async {
      final requests = <RequestOptions>[];
      final http = Dio();
      Object? body = [
        {
          'pos': 100,
          'type': 'in',
          'action': 'ACCEPT',
          'enable': 1,
          'source': 'private-address',
          'dport': 'private-port',
          'comment': 'private-note',
        },
        {
          'pos': 0,
          'type': 'group',
          'action': 'private-group',
          'digest': 'private-digest',
        },
        {'pos': 100, 'type': 'out', 'action': 'REJECT', 'enable': 1},
      ];
      var status = 200;
      http.interceptors.add(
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
          id: 'test',
          name: 'Fixture',
          endpoint: 'https://pve.example.invalid:8006',
        ),
        const ApiCredentials(tokenId: 'audit@pve!fixture', secret: 'synthetic'),
        http: http,
      );
      addTearDown(gateway.close);
      final result = await gateway.datacenterFirewallRules();
      expect(result.rows.single.position, 0);
      expect(result.rows.toString(), isNot(contains('private')));
      expect(result.omitted, 2);
      body = {'data': []};
      await expectLater(
        gateway.datacenterFirewallRules(),
        throwsA(isA<PveFailure>()),
      );
      body = [];
      expect((await gateway.datacenterFirewallRules()).rows, isEmpty);
      for (final denial in [403, 503]) {
        status = denial;
        await expectLater(
          gateway.datacenterFirewallRules(),
          throwsA(isA<PveFailure>().having((f) => f.status, 'status', denial)),
        );
      }
      expect(requests, hasLength(5));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/cluster/firewall/rules');
        expect(request.uri.queryParameters, isEmpty);
        expect(request.data, isNull);
      }
    },
  );
}
