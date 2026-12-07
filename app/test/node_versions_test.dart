import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_versions.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'Core versions and displayed packages are checked beyond the visible cap',
    () {
      final model = NodeVersions.fromRows([
        {
          'Package': 'proxmox-ve',
          'CurrentState': 'Installed',
          'OldVersion': '9.2.1',
          'RunningKernel': '6.17.4',
        },
        {
          'Package': 'ambiguous',
          'CurrentState': 'Installed',
          'OldVersion': '1.0',
        },
        for (var i = 0; i < NodeVersions.maxRows; i++)
          {
            'Package': 'synthetic-$i',
            'CurrentState': 'Installed',
            'OldVersion': '1.0',
          },
        {'Package': 'proxmox-ve', 'CurrentState': 'NotInstalled'},
        {
          'Package': 'ambiguous',
          'CurrentState': 'Installed',
          'OldVersion': '2.0',
        },
        {
          'Package': 'pve-manager',
          'CurrentState': 'Installed',
          'OldVersion': '9.2.2',
          'ManagerVersion': 'pve-manager/9.2.1',
        },
      ]);
      expect(model.partial, isTrue);
      expect(model.overLimit, isFalse);
      expect(model.runningKernel, isNull);
      expect(model.runningManager, 'pve-manager/9.2.1');
      expect(model.packages, hasLength(NodeVersions.maxRows));
      expect(
        model.packages.any(
          (p) => p.name == 'proxmox-ve' || p.name == 'ambiguous',
        ),
        isFalse,
      );
    },
  );

  test(
    'A package reply over the scan cap refuses the prefix and runtime strings',
    () {
      final exactly = List.generate(
        NodeVersions.maxScanRows,
        (i) => {
          'Package': 'synthetic-$i',
          'CurrentState': 'Installed',
          'OldVersion': '1.0',
        },
      );
      expect(NodeVersions.fromRows(exactly).overLimit, isFalse);
      final model = NodeVersions.fromRows([
        {
          'Package': 'proxmox-ve',
          'CurrentState': 'Installed',
          'OldVersion': '9.2.1',
          'RunningKernel': '6.17.4',
        },
        ...exactly,
      ]);
      expect(model.overLimit, isTrue);
      expect(model.partial, isTrue);
      expect(model.packages, isEmpty);
      expect(model.runningKernel, isNull);
      expect(model.runningManager, isNull);
      expect(NodeVersions.fromRows([]).overLimit, isFalse);
    },
  );

  test('Installed package versions never fall back to APT candidates', () {
    final versions = NodeVersions.fromRows([
      {
        'Package': 'pve-manager',
        'CurrentState': 'Installed',
        'OldVersion': '8.4.22',
        'Version': '9.2.26',
        'ManagerVersion': 'pve-manager/8.4.21/fixture',
      },
      {
        'Package': 'proxmox-ve',
        'CurrentState': 'Installed',
        'OldVersion': '8.4.0',
        'RunningKernel': '6.8.12-19-pve',
      },
      {
        'Package': 'uninstalled',
        'CurrentState': 'NotInstalled',
        'Version': '2.0',
      },
      {
        'Package': 'partial',
        'CurrentState': 'HalfConfigured',
        'OldVersion': '3.0',
      },
      {'Package': 'unreported', 'CurrentState': 'Installed', 'Version': '4.0'},
      {
        'Package': 'duplicate',
        'CurrentState': 'Installed',
        'OldVersion': '5.0',
      },
      {
        'Package': 'duplicate',
        'CurrentState': 'Installed',
        'OldVersion': '6.0',
      },
    ]);
    expect(versions.partial, isTrue);
    expect(versions.runningKernel, '6.8.12-19-pve');
    expect(versions.runningManager, 'pve-manager/8.4.21/fixture');
    expect(versions.packages, [
      (name: 'pve-manager', installedVersion: '8.4.22'),
      (name: 'proxmox-ve', installedVersion: '8.4.0'),
      (name: 'unreported', installedVersion: null),
    ]);
    final duplicateCore = NodeVersions.fromRows([
      {
        'Package': 'pve-manager',
        'CurrentState': 'Installed',
        'OldVersion': '8.4',
        'ManagerVersion': '8.4',
      },
      {'Package': 'pve-manager'},
    ]);
    expect(duplicateCore.runningManager, isNull);
    expect(duplicateCore.packages, isEmpty);
    expect(duplicateCore.partial, isTrue);
    final capped = NodeVersions.fromRows(
      List.generate(
        NodeVersions.maxRows + 1,
        (i) => {
          'Package': 'pkg-$i',
          'CurrentState': 'Installed',
          'OldVersion': '1:1.0~beta+test-1',
        },
      ),
    );
    expect(capped.partial, isTrue);
    expect(capped.packages.length, NodeVersions.maxRows);
  });

  test('Package versions uses only the exact node APT versions GET', () async {
    final requests = <RequestOptions>[];
    final dio = Dio();
    Object? body = <Object?>[];
    var status = 200;
    dio.interceptors.add(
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
        endpoint: 'https://pve.example.invalid:8006',
      ),
      const ApiCredentials(tokenId: 'reader@pve!fixture', secret: 'synthetic'),
      http: dio,
    );
    addTearDown(gateway.close);
    expect((await gateway.nodeVersions('node-1')).packages, isEmpty);
    body = null;
    await expectLater(
      gateway.nodeVersions('node-1'),
      throwsA(isA<PveFailure>()),
    );
    status = 403;
    await expectLater(
      gateway.nodeVersions('node-1'),
      throwsA(
        isA<PveFailure>().having((failure) => failure.status, 'status', 403),
      ),
    );
    await expectLater(
      gateway.nodeVersions('../etc'),
      throwsA(isA<PveFailure>()),
    );
    expect(requests.length, 3);
    for (final request in requests) {
      expect(request.method, 'GET');
      expect(request.uri.path, '/api2/json/nodes/node-1/apt/versions');
      expect(request.uri.queryParameters, isEmpty);
    }
  });
}
