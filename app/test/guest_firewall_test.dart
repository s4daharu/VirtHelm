import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_firewall.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'Guest projection keeps explicit flags and only recognized policy labels',
    () {
      final options = GuestFirewall.fromOptions({
        'enable': 1,
        'policy_in': 'DROP',
        'policy_out': 'unexpected',
        'macfilter': false,
        'ipfilter': 0.0,
        'dhcp': '1',
        'radv': null,
        'digest': 'discard',
      }).options;
      expect(options, {
        GuestFirewallOption.enabled: GuestFirewallValue.enabled,
        GuestFirewallOption.input: GuestFirewallValue.drop,
        GuestFirewallOption.output: GuestFirewallValue.unrecognized,
        GuestFirewallOption.macFilter: GuestFirewallValue.disabled,
        GuestFirewallOption.ipFilter: GuestFirewallValue.unrecognized,
        GuestFirewallOption.dhcp: GuestFirewallValue.unrecognized,
        GuestFirewallOption.ndp: GuestFirewallValue.notReported,
        GuestFirewallOption.radv: GuestFirewallValue.unrecognized,
      });
      expect(supportsGuestFirewallVersion('8.4.22'), isTrue);
      expect(supportsGuestFirewallVersion('9.2.26'), isTrue);
      expect(supportsGuestFirewallVersion('9.3.1'), isFalse);
    },
  );

  test('QEMU and LXC firewall settings use only exact scoped GETs', () async {
    final requests = <RequestOptions>[];
    final http = Dio();
    Object? data = {'enable': 1};
    http.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {'data': data},
            ),
          );
        },
      ),
    );
    final gateway = DioPveGateway(
      const ConnectionProfile(
        id: 'fixture',
        name: 'Fixture',
        endpoint: 'https://pve.invalid:8006',
      ),
      const ApiCredentials(tokenId: 'reader@pve!fixture', secret: 'synthetic'),
      http: http,
    );
    addTearDown(gateway.close);
    Guest guest(String kind, {bool template = false, String node = 'pve1'}) =>
        Guest(
          kind: kind,
          node: node,
          vmid: 101,
          name: 'Fixture',
          status: 'stopped',
          isTemplate: template,
        );
    for (final kind in ['qemu', 'lxc']) {
      expect(
        (await gateway.guestFirewall(
          guest(kind),
        )).options[GuestFirewallOption.enabled],
        GuestFirewallValue.enabled,
      );
      expect(
        requests.last.uri.path,
        '/api2/json/nodes/pve1/$kind/101/firewall/options',
      );
      expect(requests.last.method, 'GET');
      expect(requests.last.uri.queryParameters, isEmpty);
    }
    await expectLater(
      gateway.guestFirewall(guest('qemu', template: true)),
      throwsA(isA<PveFailure>()),
    );
    await expectLater(
      gateway.guestFirewall(guest('lxc', node: '../wrong')),
      throwsA(isA<PveFailure>()),
    );
    expect(requests, hasLength(2));
    data = [];
    await expectLater(
      gateway.guestFirewall(guest('qemu')),
      throwsA(isA<PveFailure>()),
    );
  });
  test(
    'Guest firewall rule wire reads keep QEMU and LXC paths exact',
    () async {
      final requests = <RequestOptions>[];
      final http = Dio();
      Object? body = [
        {
          'pos': 0,
          'type': 'in',
          'action': 'ACCEPT',
          'enable': 1,
          'source': 'private-address',
          'dport': 'private-port',
          'comment': 'private-note',
        },
        {
          'pos': 1,
          'type': 'group',
          'action': 'private-group',
          'digest': 'private-digest',
        },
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
          id: 'fixture',
          name: 'Fixture',
          endpoint: 'https://pve.invalid:8006',
        ),
        const ApiCredentials(
          tokenId: 'reader@pve!fixture',
          secret: 'synthetic',
        ),
        http: http,
      );
      addTearDown(gateway.close);
      Guest guest(
        String kind, {
        bool template = false,
        String node = 'pve-lab',
        int id = 101,
      }) => Guest(
        kind: kind,
        node: node,
        vmid: id,
        name: 'Fixture',
        status: 'stopped',
        isTemplate: template,
      );
      for (final kind in ['qemu', 'lxc']) {
        final report = await gateway.guestFirewallRules(guest(kind));
        expect(report.rows.map((row) => row.position), [0, 1]);
        expect(report.rows.toString(), isNot(contains('private')));
        expect(
          requests.last.uri.path,
          '/api2/json/nodes/pve-lab/$kind/101/firewall/rules',
        );
      }
      for (final invalid in [
        guest('qemu', template: true),
        guest('lxc', node: '../wrong'),
        guest('lxc', node: 'LOCALHOST'),
        guest('qemu', node: 'Unknown'),
        guest('qemu', id: 99),
        guest('docker'),
      ]) {
        await expectLater(
          gateway.guestFirewallRules(invalid),
          throwsA(isA<PveFailure>()),
        );
      }
      expect(requests, hasLength(2));
      body = {'unexpected': []};
      await expectLater(
        gateway.guestFirewallRules(guest('qemu')),
        throwsA(isA<PveFailure>()),
      );
      for (final code in [403, 503]) {
        status = code;
        await expectLater(
          gateway.guestFirewallRules(guest('lxc')),
          throwsA(isA<PveFailure>().having((f) => f.status, 'status', code)),
        );
      }
      expect(requests, hasLength(5));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.queryParameters, isEmpty);
        expect(request.data, isNull);
      }
    },
  );
}
