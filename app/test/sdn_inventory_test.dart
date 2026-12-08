import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/core/sdn_inventory.dart';

void main() {
  test('SDN projects only running row identifiers and known zone types', () {
    final zones = SdnInventoryList.fromRows(SdnListKind.zones, [
      {
        'zone': 'z-one',
        'type': 'vlan',
        'pending': {'zone': 'future'},
        'ipam': 'omit',
      },
      {'zone': 'z-two', 'type': 'unexpected value'},
    ]);
    expect(zones.entries.map((entry) => entry.name), ['z-one', 'z-two']);
    expect(zones.entries.first.zoneType, 'vlan');
    expect(zones.entries.last.zoneType, isNull);
    final vnets = SdnInventoryList.fromRows(SdnListKind.vnets, [
      {'vnet': 'testnet', 'zone': 'other', 'type': 'vnet', 'alias': 'omit'},
    ]);
    expect(vnets.entries.single.zone, 'other');
    expect(vnets.partial, isFalse);
  });

  test('SDN caps results and removes malformed or ambiguous entries', () {
    final rows = SdnInventoryList.fromRows(SdnListKind.vnets, [
      {'vnet': 'dupe', 'zone': 'z', 'type': 'vnet'},
      {'vnet': 'dupe', 'zone': 'other', 'type': 'vnet'},
      {'vnet': 'bad/path', 'zone': 'z', 'type': 'vnet'},
      {'vnet': 'wrong', 'zone': 'z', 'type': 'vlan'},
      {'vnet': 'nozone', 'type': 'vnet'},
      ...List.generate(
        SdnInventoryList.maxRows,
        (i) => {'vnet': 'v$i', 'zone': 'z', 'type': 'vnet'},
      ),
    ]);
    expect(rows.partial, isTrue);
    expect(rows.entries.length, SdnInventoryList.maxRows - 5);
    expect(rows.entries.any((entry) => !entry.name.startsWith('v')), isFalse);
  });

  test('Applied SDN withholds VNets disputed by malformed or tail rows', () {
    final rows = SdnInventoryList.fromRows(SdnListKind.vnets, [
      {'vnet': 'malformed', 'type': 'vnet'},
      {'vnet': 'malformed', 'zone': 'z', 'type': 'vnet'},
      {'vnet': 'late', 'zone': 'z', 'type': 'vnet'},
      {'vnet': 'valid', 'zone': 'z', 'type': 'vnet'},
      ...List.filled(SdnInventoryList.maxRows - 4, null),
      {'vnet': 'late', 'zone': 'other', 'type': 'wrong'},
      {'vnet': 'tailonly', 'zone': 'z', 'type': 'vnet'},
    ]);
    expect(rows.entries.map((entry) => entry.name), ['valid']);
    expect(rows.partial, isTrue);
    expect(rows.overLimit, isFalse);
  });

  test('Pending SDN checks unchanged zones through the exact scan limit', () {
    final rows = SdnInventoryList.fromRows(SdnListKind.zones, [
      {'zone': 'late', 'state': 'deleted'},
      {'zone': 'valid', 'state': 'new'},
      ...List.filled(SdnInventoryList.maxScanRows - 3, null),
      {'zone': 'late'},
    ], mode: SdnViewMode.pending);
    expect(rows.entries.map((entry) => entry.name), ['valid']);
    expect(rows.partial, isTrue);
    expect(rows.overLimit, isFalse);
  });

  test('SDN suppresses an unscannable response in either view', () {
    for (final mode in SdnViewMode.values) {
      final rows = SdnInventoryList.fromRows(SdnListKind.zones, [
        {'zone': 'valid', 'type': 'vlan', 'state': 'new'},
        ...List.filled(SdnInventoryList.maxScanRows, null),
      ], mode: mode);
      expect(rows.entries, isEmpty);
      expect(rows.partial, isTrue);
      expect(rows.overLimit, isTrue);
    }
  });

  test('SDN status requests exclusively running configuration', () async {
    final requests = <RequestOptions>[];
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request);
          if (request.uri.path.endsWith('/zones')) {
            final response = Response<dynamic>(
              requestOptions: request,
              statusCode: 403,
            );
            handler.reject(
              DioException.badResponse(
                requestOptions: request,
                statusCode: 403,
                response: response,
              ),
            );
          } else {
            handler.resolve(
              Response<dynamic>(
                requestOptions: request,
                statusCode: 200,
                data: {
                  'data': [
                    {'zone': 'lab', 'vnet': 'alpha', 'type': 'vnet'},
                  ],
                },
              ),
            );
          }
        },
      ),
    );
    final gateway = DioPveGateway(
      const ConnectionProfile(
        id: 'lab',
        name: 'Lab',
        endpoint: 'https://cluster.example:8006',
      ),
      const ApiCredentials(tokenId: 'audit@pve!app', secret: 'synthetic'),
      http: dio,
    );
    addTearDown(gateway.close);
    expect(
      (await gateway.sdnInventoryList(SdnListKind.vnets)).entries.single.name,
      'alpha',
    );
    await expectLater(
      gateway.sdnInventoryList(SdnListKind.zones),
      throwsA(isA<PveFailure>().having((error) => error.status, 'status', 403)),
    );
    expect(requests.map((r) => r.uri.path), [
      '/api2/json/cluster/sdn/vnets',
      '/api2/json/cluster/sdn/zones',
    ]);
    for (final request in requests) {
      expect(request.method, 'GET');
      expect(request.uri.queryParameters, {'running': '1'});
      expect(request.followRedirects, isFalse);
    }
  });
  test('Pending SDN identifies only server-reported changes', () {
    final rows = SdnInventoryList.fromRows(SdnListKind.vnets, [
      {
        'vnet': 'newnet',
        'type': 'vnet',
        'state': 'new',
        'pending': {'zone': 'not displayed'},
      },
      {'vnet': 'editnet', 'type': 'vnet', 'state': 'changed', 'zone': 'lab'},
      {'vnet': 'delnet', 'type': 'vnet', 'state': 'deleted', 'zone': 'lab'},
      {'vnet': 'stable', 'type': 'vnet', 'zone': 'lab'},
      {'vnet': 'unknown', 'type': 'vnet', 'state': 'unexpected'},
      {'vnet': 'dupe', 'type': 'vnet', 'state': 'new'},
      {'vnet': 'dupe', 'type': 'vnet'},
    ], mode: SdnViewMode.pending);
    expect(rows.entries.map((e) => e.name), ['delnet', 'editnet', 'newnet']);
    expect(rows.entries.map((e) => e.change), [
      SdnPendingChange.removed,
      SdnPendingChange.edited,
      SdnPendingChange.added,
    ]);
    expect(
      rows.entries.every((e) => e.zone == null && e.zoneType == null),
      isTrue,
    );
    expect(rows.partial, isTrue);
  });

  test('Pending SDN uses only the explicit pending query', () async {
    final dio = Dio();
    final requests = <RequestOptions>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request);
          handler.resolve(
            Response<dynamic>(
              requestOptions: request,
              statusCode: 200,
              data: {
                'data': [
                  {'vnet': 'newnet', 'type': 'vnet', 'state': 'new'},
                ],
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
        endpoint: 'https://cluster.example:8006',
      ),
      const ApiCredentials(tokenId: 'audit@pve!app', secret: 'synthetic'),
      http: dio,
    );
    addTearDown(gateway.close);
    final rows = await gateway.sdnInventoryList(
      SdnListKind.vnets,
      mode: SdnViewMode.pending,
    );
    expect(rows.entries.single.change, SdnPendingChange.added);
    expect(requests.single.method, 'GET');
    expect(requests.single.uri.queryParameters, {'pending': '1'});
  });
}
