import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/storage_content.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test('Installer media accepts only requested storage and content', () {
    final result = StorageContent.fromRows(
      [
        {'volid': 'local:iso/Installer x64.iso', 'size': 1024},
        {'volid': 'local:iso/Another.iso', 'size': -1},
        {'volid': 'other:iso/wrong.iso'},
        {'volid': 'local:vztmpl/wrong.tar.zst'},
        {'volid': 'local:iso/../outside.iso'},
        {'volid': 'local:iso/double.iso'},
        {'volid': 'local:iso/double.iso'},
        {'volid': 'local:iso/conflict.iso', 'content': 'backup'},
      ],
      storage: 'local',
      kind: StorageContentKind.iso,
    );
    expect(result.partial, isTrue);
    expect(result.entries, [
      (name: 'Another.iso', sizeBytes: null),
      (name: 'Installer x64.iso', sizeBytes: 1024),
    ]);
    final capped = StorageContent.fromRows(
      List.generate(
        StorageContent.maxRows + 1,
        (i) => {'volid': 'local:vztmpl/template-$i.tar.zst'},
      ),
      storage: 'local',
      kind: StorageContentKind.template,
    );
    expect(capped.partial, isTrue);
    expect(capped.entries.length, StorageContent.maxRows);
    expect(
      StorageContent.fromRows(
        [],
        storage: 'local',
        kind: StorageContentKind.iso,
      ).partial,
      isFalse,
    );
  });

  test(
    'guest volume projection rejects conflicting identities and private data',
    () {
      final result = StorageContent.fromRows(
        [
          {
            'volid': 'local:101/vm-101-disk-0.qcow2',
            'size': 1024,
            'used': 500,
            'vmid': 101,
            'vtype': 'vm-vol',
            'parent': '/hidden/parent',
            'notes': 'Private notes',
          },
          {'volid': 'local:vm-102-disk-0', 'approximate-size': 4096},
          {'volid': 'other:vm-107-disk-0'},
          {'volid': 'local:/path/vm-105-disk-0'},
          {'volid': 'local:../vm-105-disk-0'},
          {'volid': 'local:103/vm-104-disk-0'},
          {'volid': 'local:vm-103-disk-0', 'vmid': 999},
          {'volid': 'local:subvol-105-disk-0', 'vtype': 'ct-vol'},
          {'volid': 'local:vm-106-state-latest', 'vtype': 'vm-state'},
          {'volid': 'local:109/vm-109-disk-0'},
          {'volid': 'local:vm-109-disk-0'},
        ],
        storage: 'local',
        kind: StorageContentKind.vm,
      );
      expect(result.partial, isTrue);
      expect(result.entries, [
        (name: 'vm-101-disk-0.qcow2', sizeBytes: 1024),
        (name: 'vm-102-disk-0', sizeBytes: null),
      ]);
      final container = StorageContent.fromRows(
        [
          {'volid': 'local:subvol-105-disk-0', 'vtype': 'ct-vol'},
        ],
        storage: 'local',
        kind: StorageContentKind.container,
      );
      expect(container.partial, isFalse);
      expect(container.entries.single.name, 'subvol-105-disk-0');
    },
  );

  test('content duplicates after the display cap are still excluded', () {
    final rows = [
      {'volid': 'local:iso/ambiguous.iso', 'size': 10},
      for (var i = 0; i < StorageContent.maxRows; i++)
        {'volid': 'local:iso/media-$i.iso'},
      {'volid': 'local:iso/ambiguous.iso', 'content': 'backup'},
    ];
    for (final order in [rows, rows.reversed.toList()]) {
      final result = StorageContent.fromRows(
        order,
        storage: 'local',
        kind: StorageContentKind.iso,
      );
      expect(result.overLimit, isFalse);
      expect(result.partial, isTrue);
      expect(result.entries.length, StorageContent.maxRows);
      expect(result.entries.any((e) => e.name == 'ambiguous.iso'), isFalse);
    }

    final volume = StorageContent.fromRows(
      [
        {'volid': 'local:vm-101-disk-0', 'size': 10},
        for (var i = 0; i < StorageContent.maxRows; i++)
          {'volid': 'local:vm-${i + 200}-disk-0'},
        {'volid': 'local:101/vm-101-disk-0', 'vmid': 999},
      ],
      storage: 'local',
      kind: StorageContentKind.vm,
    );
    expect(volume.partial, isTrue);
    expect(volume.entries.length, StorageContent.maxRows);
    expect(volume.entries.any((e) => e.name == 'vm-101-disk-0'), isFalse);
  });

  test('no prefix is shown when the scan limit is exceeded', () {
    final rows = List.generate(
      StorageContent.maxScanRows + 1,
      (i) => {'volid': 'local:iso/media-$i.iso'},
    );
    StorageContent show(List<Object?> input) => StorageContent.fromRows(
      input,
      storage: 'local',
      kind: StorageContentKind.iso,
    );
    final atLimit = show(rows.sublist(0, StorageContent.maxScanRows));
    expect(atLimit.overLimit, isFalse);
    expect(atLimit.partial, isTrue);
    expect(atLimit.entries.length, StorageContent.maxRows);

    final over = show(rows);
    expect(over.overLimit, isTrue);
    expect(over.partial, isTrue);
    expect(over.entries, isEmpty);
    expect(show([]).overLimit, isFalse);
    expect(show([]).partial, isFalse);
  });

  test('Media GET is restricted by storage and declared content', () async {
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
    const storage = StoragePool(
      node: 'node-1',
      id: 'local-media',
      type: 'dir',
      contentTypes: ['iso', 'images', 'rootdir'],
    );
    expect(
      (await gateway.storageContent(storage, StorageContentKind.iso)).entries,
      isEmpty,
    );
    await expectLater(
      gateway.storageContent(storage, StorageContentKind.template),
      throwsA(isA<PveFailure>()),
    );
    expect(
      (await gateway.storageContent(storage, StorageContentKind.vm)).entries,
      isEmpty,
    );
    expect(
      (await gateway.storageContent(
        storage,
        StorageContentKind.container,
      )).entries,
      isEmpty,
    );
    body = null;
    await expectLater(
      gateway.storageContent(storage, StorageContentKind.iso),
      throwsA(isA<PveFailure>()),
    );
    status = 403;
    await expectLater(
      gateway.storageContent(storage, StorageContentKind.iso),
      throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
    );
    await expectLater(
      gateway.storageContent(
        const StoragePool(
          node: 'node-1',
          id: '../bad',
          type: 'dir',
          contentTypes: ['iso', 'images', 'rootdir'],
        ),
        StorageContentKind.iso,
      ),
      throwsA(isA<PveFailure>()),
    );
    expect(requests.length, 5);
    expect(requests.map((r) => r.uri.queryParameters), [
      {'content': 'iso'},
      {'content': 'images'},
      {'content': 'rootdir'},
      {'content': 'iso'},
      {'content': 'iso'},
    ]);
    for (final request in requests) {
      expect(request.method, 'GET');
      expect(
        request.uri.path,
        '/api2/json/nodes/node-1/storage/local-media/content',
      );
    }
  });
}
