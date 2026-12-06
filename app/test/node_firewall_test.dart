import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_firewall.dart';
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
}
