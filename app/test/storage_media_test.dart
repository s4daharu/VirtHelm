import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/storage_media.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test('Installer media accepts only requested storage and content', () {
    final result = StorageMedia.fromRows(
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
      kind: StorageMediaKind.iso,
    );
    expect(result.partial, isTrue);
    expect(result.files, [
      (name: 'Another.iso', sizeBytes: null),
      (name: 'Installer x64.iso', sizeBytes: 1024),
    ]);
    final capped = StorageMedia.fromRows(
      List.generate(
        StorageMedia.maxRows + 1,
        (i) => {'volid': 'local:vztmpl/template-$i.tar.zst'},
      ),
      storage: 'local',
      kind: StorageMediaKind.template,
    );
    expect(capped.partial, isTrue);
    expect(capped.files.length, StorageMedia.maxRows);
    expect(
      StorageMedia.fromRows(
        [],
        storage: 'local',
        kind: StorageMediaKind.iso,
      ).partial,
      isFalse,
    );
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
      contentTypes: ['iso'],
    );
    expect(
      (await gateway.storageMedia(storage, StorageMediaKind.iso)).files,
      isEmpty,
    );
    await expectLater(
      gateway.storageMedia(storage, StorageMediaKind.template),
      throwsA(isA<PveFailure>()),
    );
    body = null;
    await expectLater(
      gateway.storageMedia(storage, StorageMediaKind.iso),
      throwsA(isA<PveFailure>()),
    );
    status = 403;
    await expectLater(
      gateway.storageMedia(storage, StorageMediaKind.iso),
      throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
    );
    await expectLater(
      gateway.storageMedia(
        const StoragePool(
          node: 'node-1',
          id: '../bad',
          type: 'dir',
          contentTypes: ['iso'],
        ),
        StorageMediaKind.iso,
      ),
      throwsA(isA<PveFailure>()),
    );
    expect(requests.length, 3);
    for (final request in requests) {
      expect(request.method, 'GET');
      expect(
        request.uri.path,
        '/api2/json/nodes/node-1/storage/local-media/content',
      );
      expect(request.uri.queryParameters, {'content': 'iso'});
    }
  });
}
