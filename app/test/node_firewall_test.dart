import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_firewall.dart';
import 'package:virthelm/core/node_firewall_rules.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'Firewall projection distinguishes absent, invalid and explicit flags',
    () {
      final result = NodeFirewall.fromOptions({
        'enable': 1,
        'nftables': false,
        'ndp': '1',
        'nosmurfs': 0.0,
        'digest': 'not retained',
      });
      expect(result.settings, {
        NodeFirewallFlag.enabled: FirewallSetting.enabled,
        NodeFirewallFlag.nftables: FirewallSetting.disabled,
        NodeFirewallFlag.ndp: FirewallSetting.unrecognized,
        NodeFirewallFlag.tcpFlags: FirewallSetting.notReported,
        NodeFirewallFlag.smurfProtection: FirewallSetting.unrecognized,
      });
      expect(
        NodeFirewall.fromOptions(const {}).settings.values,
        everyElement(FirewallSetting.notReported),
      );
      expect(
        NodeFirewall.fromOptions({
          'enable': null,
        }).settings[NodeFirewallFlag.enabled],
        FirewallSetting.unrecognized,
      );
    },
  );

  test(
    'Firewall option reads only the scoped GET, never infers defaults',
    () async {
      final requests = <RequestOptions>[];
      final http = Dio();
      Object? body = {'enable': 0, 'log_level_in': 'info'};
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
      final result = await gateway.nodeFirewall('node-1');
      expect(
        result.settings[NodeFirewallFlag.enabled],
        FirewallSetting.disabled,
      );
      expect(
        result.settings[NodeFirewallFlag.nftables],
        FirewallSetting.notReported,
      );
      body = <Object?>[];
      await expectLater(
        gateway.nodeFirewall('node-1'),
        throwsA(isA<PveFailure>()),
      );
      status = 403;
      await expectLater(
        gateway.nodeFirewall('node-1'),
        throwsA(isA<PveFailure>().having((f) => f.status, 'status', 403)),
      );
      await expectLater(
        gateway.nodeFirewall('../wrong'),
        throwsA(isA<PveFailure>()),
      );
      expect(requests, hasLength(3));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/nodes/node-1/firewall/options');
        expect(request.uri.queryParameters, isEmpty);
      }
    },
  );
  test(
    'Node firewall rules keep only auditable metadata in position order',
    () {
      final result = NodeFirewallRules.fromRows([
        {'pos': 4, 'type': 'group', 'action': 'private-group', 'enable': 1},
        {'pos': 2, 'type': 'forward', 'action': 'REJECT', 'enable': 0},
        {
          'pos': 0,
          'type': 'in',
          'action': 'ACCEPT',
          'source': 'private-address',
          'enable': 1,
        },
        {'pos': 1, 'type': 'out', 'action': 'unexpected'},
        {'pos': 3, 'type': '<script>', 'action': 'ACCEPT', 'enable': '1'},
      ]);
      expect(result.rows, [
        (
          position: 0,
          kind: NodeFirewallRuleKind.input,
          action: NodeFirewallRuleAction.accept,
          enabled: FirewallSetting.enabled,
        ),
        (
          position: 1,
          kind: NodeFirewallRuleKind.output,
          action: NodeFirewallRuleAction.unrecognized,
          enabled: FirewallSetting.notReported,
        ),
        (
          position: 2,
          kind: NodeFirewallRuleKind.forward,
          action: NodeFirewallRuleAction.reject,
          enabled: FirewallSetting.disabled,
        ),
        (
          position: 3,
          kind: NodeFirewallRuleKind.unrecognized,
          action: NodeFirewallRuleAction.unrecognized,
          enabled: FirewallSetting.unrecognized,
        ),
        (
          position: 4,
          kind: NodeFirewallRuleKind.group,
          action: NodeFirewallRuleAction.groupReference,
          enabled: FirewallSetting.enabled,
        ),
      ]);
      expect(result.rows.toString(), isNot(contains('private')));
    },
  );

  test(
    'Node firewall rules discard both rows of a duplicate beyond the display cap',
    () {
      final result = NodeFirewallRules.fromRows([
        for (var i = 0; i < 129; i++)
          {'pos': i, 'type': 'in', 'action': 'DROP', 'enable': 1},
        {'pos': 0, 'type': '?'},
        {'pos': -1},
        {'pos': '2'},
        {'pos': 2.0},
      ]);
      expect(result.rows, hasLength(128));
      expect(result.rows.first.position, 1);
      expect(result.rows.last.position, 128);
      expect(result.omitted, 5);
      final truncated = NodeFirewallRules.fromRows([
        for (var i = 0; i < 130; i++) {'pos': i},
      ]);
      expect(truncated.rows, hasLength(128));
      expect(truncated.omitted, 2);
      expect(truncated.overLimit, isFalse);
      expect(
        NodeFirewallRules.fromRows(List.filled(1024, null)).overLimit,
        isFalse,
      );
      final tooMany = NodeFirewallRules.fromRows(List.filled(1025, null));
      expect(tooMany.overLimit, isTrue);
      expect(tooMany.rows, isEmpty);
    },
  );

  test(
    'Node firewall rules gateway uses only the explicit scoped GET',
    () async {
      final requests = <RequestOptions>[];
      final http = Dio();
      Object? body = [
        {'pos': 0, 'type': 'out', 'action': 'DROP', 'enable': 1},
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
            if (status != 200) {
              handler.reject(
                DioException.badResponse(
                  statusCode: status,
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
          id: 'test',
          name: 'Fixture',
          endpoint: 'https://pve.example.invalid:8006',
        ),
        const ApiCredentials(tokenId: 'audit@pve!fixture', secret: 'synthetic'),
        http: http,
      );
      addTearDown(gateway.close);
      expect(
        (await gateway.nodeFirewallRules('node-1')).rows.single.position,
        0,
      );
      await expectLater(
        gateway.nodeFirewallRules('../outside'),
        throwsA(isA<PveFailure>()),
      );
      body = {'unexpected': 'private'};
      await expectLater(
        gateway.nodeFirewallRules('node-1'),
        throwsA(isA<PveFailure>()),
      );
      for (final code in [403, 503]) {
        status = code;
        await expectLater(
          gateway.nodeFirewallRules('node-1'),
          throwsA(isA<PveFailure>().having((f) => f.status, 'status', code)),
        );
      }
      expect(requests, hasLength(4));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/nodes/node-1/firewall/rules');
        expect(request.uri.queryParameters, isEmpty);
        expect(request.data, isNull);
      }
    },
  );
}
