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
}
