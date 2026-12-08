import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

const profile = ConnectionProfile(
  id: 'profile-1',
  name: 'Lab',
  endpoint: 'https://pve.invalid:8006',
);
const credentials = ApiCredentials(tokenId: 'test@pve!test', secret: 'x');

void main() {
  test(
    'backup storage discovery keeps only active backup-capable storage',
    () async {
      late RequestOptions request;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            request = options;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'data': [
                    {
                      'storage': 'backup-a',
                      'type': 'pbs',
                      'enabled': 1,
                      'active': 1,
                      'content': 'backup',
                    },
                    {
                      'storage': 'local',
                      'type': 'dir',
                      'enabled': 1,
                      'active': 1,
                      'content': 'iso,vztmpl,rootdir,images',
                    },
                    {
                      'storage': 'disabled-backup',
                      'type': 'dir',
                      'enabled': 0,
                      'active': 1,
                      'content': 'backup',
                    },
                    'malformed',
                  ],
                },
              ),
            );
          },
        ),
      );
      final gateway = DioPveGateway(profile, credentials, http: dio);
      addTearDown(gateway.close);

      final result = await gateway.backupStorages('pve1');

      expect(request.method, 'GET');
      expect(request.path, '/nodes/pve1/storage');
      expect(result, ['backup-a']);
    },
  );

  test('backup preflight excludes conflicting and other-node pools', () async {
    Map<String, Object> pool(String id, {String? node, int active = 1}) => {
      'storage': id,
      'type': 'dir',
      'enabled': 1,
      'active': active,
      'content': 'backup',
      'node': ?node,
    };
    final rows = [
      pool('unique', node: 'pve1'),
      pool('implicit-scope'),
      pool('wrong-node', node: 'pve2'),
      pool('active-conflict'),
      pool('active-conflict', active: 0),
      pool('cross-node-conflict', node: 'pve2'),
      pool('cross-node-conflict', node: 'pve1'),
      pool('padded'),
      pool(' padded '),
      pool('same-row'),
      pool('same-row'),
    ];
    var reverse = false;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          expect(request.method, 'GET');
          expect(request.path, '/nodes/pve1/storage');
          handler.resolve(
            Response<dynamic>(
              requestOptions: request,
              statusCode: 200,
              data: {'data': reverse ? rows.reversed.toList() : rows},
            ),
          );
        },
      ),
    );
    final gateway = DioPveGateway(profile, credentials, http: dio);
    addTearDown(gateway.close);

    expect(await gateway.backupStorages('pve1'), ['implicit-scope', 'unique']);
    reverse = true;
    expect(await gateway.backupStorages('pve1'), ['implicit-scope', 'unique']);
  });

  test('backup archive listing is exact-guest scoped and newest first', () async {
    const guest = Guest(
      node: 'pve1',
      vmid: 101,
      kind: 'qemu',
      name: 'Web',
      status: 'running',
    );
    late RequestOptions request;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          request = options;
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'data': [
                  {
                    'content': 'backup',
                    'volid':
                        'backup-a:backup/vzdump-qemu-101-2026_11_10-10_00_00.vma.zst',
                    'vmid': 101,
                    'size': 1024,
                    'ctime': 1700000000,
                    'format': 'vma.zst',
                    'protected': 1,
                  },
                  {
                    'content': 'backup',
                    'volid': 'backup-a:backup/vm/101/2026-11-11T10:00:00Z',
                    'vmid': '101',
                    'size': 2048,
                    'ctime': 1800000000,
                  },
                  {
                    'content': 'backup',
                    'volid':
                        'backup-a:backup/vzdump-lxc-101-2026_11_10-10_00_00.tar.zst',
                    'vmid': 101,
                  },
                  {
                    'content': 'backup',
                    'volid':
                        'backup-a:backup/vzdump-qemu-202-2026_11_10-10_00_00.vma.zst',
                    'vmid': 202,
                  },
                  'malformed',
                ],
              },
            ),
          );
        },
      ),
    );
    final gateway = DioPveGateway(profile, credentials, http: dio);
    addTearDown(gateway.close);

    final result = await gateway.guestBackupArchives(guest, 'backup-a');

    expect(request.method, 'GET');
    expect(request.path, '/nodes/pve1/storage/backup-a/content');
    expect(request.queryParameters, {'content': 'backup', 'vmid': 101});
    expect(result.storage, 'backup-a');
    expect(result.archives, hasLength(2));
    expect(result.ignoredRecords, 3);
    expect(result.truncated, isFalse);
    expect(result.latest?.volid, contains('backup/vm/101/'));
    expect(result.archives.last.format, 'vma.zst');
    expect(result.archives.last.protected, isTrue);
  });

  test('backup archives omit every copy of an ambiguous volume', () async {
    const guest = Guest(
      node: 'pve1',
      vmid: 101,
      kind: 'qemu',
      name: 'Web',
      status: 'running',
    );
    const duplicate = 'backup-a:backup/vm/101/2026-11-11T10:00:00Z';
    const malformedPeer = 'backup-a:backup/vm/101/2026-11-12T10:00:00Z';
    const independent = 'backup-a:backup/vm/101/2026-11-10T10:00:00Z';
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.method, 'GET');
            expect(options.queryParameters, {'content': 'backup', 'vmid': 101});
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'data': [
                    {'volid': duplicate, 'content': 'backup', 'size': 1},
                    {'volid': duplicate, 'content': 'backup', 'size': 2},
                    {'volid': malformedPeer, 'content': 'iso'},
                    {'volid': ' $malformedPeer ', 'content': 'backup'},
                    {'volid': independent, 'content': 'backup', 'size': 3},
                  ],
                },
              ),
            );
          },
        ),
      );
    final gateway = DioPveGateway(profile, credentials, http: dio);
    addTearDown(gateway.close);
    final result = await gateway.guestBackupArchives(guest, 'backup-a');
    expect(result.archives.single.volid, independent);
    expect(result.latest?.sizeBytes, 3);
    expect(result.ignoredRecords, 4);
    expect(result.truncated, isFalse);
  });

  test('backup archives reject tail conflicts and oversized lists', () async {
    const guest = Guest(
      node: 'pve1',
      vmid: 101,
      kind: 'qemu',
      name: 'Web',
      status: 'running',
    );
    const disputed = 'backup-a:backup/vm/101/2026-11-11T10:00:00Z';
    const independent = 'backup-a:backup/vm/101/2026-11-10T10:00:00Z';
    var oversize = false;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.method, 'GET');
            expect(options.queryParameters, {'content': 'backup', 'vmid': 101});
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'data': [
                    {'volid': disputed, 'content': 'backup'},
                    {'volid': independent, 'content': 'backup'},
                    ...List.filled(2045, null),
                    {'volid': ' $disputed ', 'content': 'iso'},
                    if (oversize) null,
                  ],
                },
              ),
            );
          },
        ),
      );
    final gateway = DioPveGateway(profile, credentials, http: dio);
    addTearDown(gateway.close);

    final exact = await gateway.guestBackupArchives(guest, 'backup-a');
    expect(exact.archives.single.volid, independent);
    expect(exact.ignoredRecords, 499);
    expect(exact.incomplete, isTrue);
    expect(exact.truncated, isTrue);
    expect(exact.scanLimited, isFalse);

    oversize = true;
    final large = await gateway.guestBackupArchives(guest, 'backup-a');
    expect(large.archives, isEmpty);
    expect(large.incomplete, isTrue);
    expect(large.truncated, isTrue);
    expect(large.scanLimited, isTrue);
  });

  test('LXC PBS-style backup archive identity is accepted', () async {
    const guest = Guest(
      node: 'pve1',
      vmid: 101,
      kind: 'lxc',
      name: 'CT',
      status: 'stopped',
    );
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'data': [
                  {
                    'content': 'backup',
                    'volid': 'pbs:backup/ct/101/2026-11-11T10:00:00Z',
                    'vmid': 101,
                    'size': 4096,
                  },
                ],
              },
            ),
          );
        },
      ),
    );
    final gateway = DioPveGateway(profile, credentials, http: dio);
    addTearDown(gateway.close);

    final result = await gateway.guestBackupArchives(guest, 'pbs');

    expect(result.archives, hasLength(1));
    expect(result.archives.single.kind, 'lxc');
    expect(result.archives.single.vmid, 101);
    expect(result.archives.single.sizeBytes, 4096);
  });

  test('invalid backup archive storage is rejected before I/O', () async {
    const guest = Guest(
      node: 'pve1',
      vmid: 101,
      kind: 'qemu',
      name: 'Web',
      status: 'running',
    );
    var requests = 0;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests++;
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {'data': <dynamic>[]},
            ),
          );
        },
      ),
    );
    final gateway = DioPveGateway(profile, credentials, http: dio);
    addTearDown(gateway.close);

    await expectLater(
      gateway.guestBackupArchives(guest, 'bad/storage'),
      throwsA(isA<FormatException>()),
    );
    expect(requests, 0);
  });

  test('QEMU backup posts only vmid storage and snapshot mode', () async {
    const guest = Guest(
      node: 'pve1',
      vmid: 101,
      kind: 'qemu',
      name: 'Web',
      status: 'running',
    );
    late RequestOptions request;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          request = options;
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'data':
                    'UPID:pve1:00000001:00000002:00000003:vzdump:101:test-user:',
              },
            ),
          );
        },
      ),
    );
    final gateway = DioPveGateway(profile, credentials, http: dio);
    addTearDown(gateway.close);

    final upid = await gateway.startGuestBackup(
      guest,
      const GuestBackupRequest(storage: 'backup-a'),
    );

    expect(upid, contains(':vzdump:101:'));
    expect(request.method, 'POST');
    expect(request.path, '/nodes/pve1/vzdump');
    expect(request.queryParameters, isEmpty);
    expect(request.data, {
      'vmid': 101,
      'storage': 'backup-a',
      'mode': 'snapshot',
    });
    expect((request.data as Map).containsKey('prune-backups'), isFalse);
    expect((request.data as Map).containsKey('script'), isFalse);
    expect((request.data as Map).containsKey('fleecing'), isFalse);
    expect((request.data as Map).containsKey('bwlimit'), isFalse);
    expect((request.data as Map).containsKey('performance'), isFalse);
    expect((request.data as Map).containsKey('ionice'), isFalse);
  });

  test('invalid backup storage is rejected before I/O', () async {
    const guest = Guest(
      node: 'pve1',
      vmid: 101,
      kind: 'qemu',
      name: 'Web',
      status: 'running',
    );
    var requests = 0;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests++;
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {'data': 'unused'},
            ),
          );
        },
      ),
    );
    final gateway = DioPveGateway(profile, credentials, http: dio);
    addTearDown(gateway.close);

    await expectLater(
      gateway.startGuestBackup(
        guest,
        const GuestBackupRequest(storage: 'bad/storage'),
      ),
      throwsA(isA<FormatException>()),
    );
    expect(requests, 0);
  });

  test('mismatched backup UPID is treated as an uncertain outcome', () async {
    const guest = Guest(
      node: 'pve1',
      vmid: 101,
      kind: 'qemu',
      name: 'Web',
      status: 'running',
    );
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'data':
                    'UPID:pve2:00000001:00000002:00000003:vzdump:101:test-user:',
              },
            ),
          );
        },
      ),
    );
    final gateway = DioPveGateway(profile, credentials, http: dio);
    addTearDown(gateway.close);

    await expectLater(
      gateway.startGuestBackup(
        guest,
        const GuestBackupRequest(storage: 'backup-a'),
      ),
      throwsA(
        isA<PveFailure>()
            .having((error) => error.mayHaveExecuted, 'unknown outcome', isTrue)
            .having(
              (error) => error.message,
              'message',
              contains('mismatched'),
            ),
      ),
    );
  });
}
