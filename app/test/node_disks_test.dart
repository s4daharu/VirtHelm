import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_disks.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test('NodeDisks checks tail identities and withholds an oversized list', () {
    final fixtures = <Object?>[
      {'devpath': '/dev/target', 'used': 'LVM'},
      {'devpath': '/dev/stable', 'used': 'LVM'},
      ...List.generate(
        NodeDisks.maxScanRows - 3,
        (i) => {'devpath': '/dev/row-$i'},
      ),
      {'devpath': ' /dev/target ', 'parent': '/dev/sdx'},
    ];
    final validated = NodeDisks.fromRows(fixtures);
    expect(validated.rows.map((row) => row.name), isNot(contains('target')));
    expect(validated.rows.map((row) => row.name), contains('stable'));
    expect(validated.rows.map((row) => row.name), isNot(contains('row-500')));
    expect(validated.rows.length, NodeDisks.maxRows - 1);
    expect(validated.partial, isTrue);
    expect(validated.overLimit, isFalse);
    final oversized = NodeDisks.fromRows([...fixtures, null]);
    expect(oversized.rows, isEmpty);
    expect(oversized.partial, isTrue);
    expect(oversized.overLimit, isTrue);
  });

  test(
    'Disk projection is bounded and excludes private identifiers and partitions',
    () {
      final inventory = NodeDisks.fromRows([
        {
          'devpath': '/dev/sdc',
          'size': 1073741824,
          'used': 'LVM',
          'gpt': 1,
          'serial': 'hidden',
          'wwn': 'hidden',
          'health': 'PASSED',
        },
        {
          'devpath': '/dev/nvme0n1',
          'size': -1,
          'used': 'unreviewed',
          'gpt': 1.0,
        },
        {'devpath': '/dev/sda', 'size': 5, 'used': 'ZFS'},
        {'devpath': '/dev/sda1', 'parent': '/dev/sda'},
        {'devpath': '/dev/sdc1', 'type': 'partition'},
        {'devpath': '/dev/sdb'},
        {'devpath': '/dev/sdb', 'used': 'mounted'},
        {'devpath': '/dev/sdb'},
        {'devpath': '/dev/nested/device'},
      ]);
      expect(inventory.partial, isTrue);
      expect(inventory.rows, [
        (
          name: 'nvme0n1',
          sizeBytes: null,
          reportedUse: null,
          gpt: null,
          media: NodeDiskMedia.notReported,
          nominalRpm: null,
        ),
        (
          name: 'sda',
          sizeBytes: 5,
          reportedUse: 'ZFS',
          gpt: null,
          media: NodeDiskMedia.notReported,
          nominalRpm: null,
        ),
        (
          name: 'sdc',
          sizeBytes: 1073741824,
          reportedUse: 'LVM',
          gpt: true,
          media: NodeDiskMedia.notReported,
          nominalRpm: null,
        ),
      ]);
      final capped = NodeDisks.fromRows(
        List.generate(
          NodeDisks.maxRows + 1,
          (i) => {'devpath': '/dev/disk-$i'},
        ),
      );
      expect(capped.partial, isTrue);
      expect(capped.rows.length, NodeDisks.maxRows);
      expect(NodeDisks.fromRows([]).partial, isFalse);
    },
  );

  test(
    'Disk media metadata is allowlisted and RPM remains bounded to HDDs',
    () {
      final rows = NodeDisks.fromRows([
        {
          'devpath': '/dev/sda',
          'type': 'hdd',
          'rpm': 7200,
          'health': 'FAILED',
          'serial': 'private',
        },
        {'devpath': '/dev/sdb', 'type': 'hdd', 'rpm': '5400'},
        {'devpath': '/dev/nvme0n1', 'type': 'nvme', 'rpm': 7200},
        {'devpath': '/dev/sdc', 'type': 'ssd', 'rpm': 7200},
        {'devpath': '/dev/sdd', 'type': 'usb', 'rpm': 7200},
        {'devpath': '/dev/sde', 'type': 'unknown', 'rpm': 7200},
        {'devpath': '/dev/sdf', 'rpm': 7200},
        {'devpath': '/dev/sdg', 'type': 'private', 'rpm': 7200},
        for (final (index, invalid) in [
          0,
          -1,
          1024,
          65535,
          7200.0,
          ' 7200',
          '07200',
          '7200.0',
          '99999999999999999',
        ].indexed)
          {'devpath': '/dev/invalid$index', 'type': 'hdd', 'rpm': invalid},
        {'devpath': '/dev/edge1', 'type': 'hdd', 'rpm': 1025},
        {'devpath': '/dev/edge2', 'type': 'hdd', 'rpm': '65534'},
      ]).rows;
      final values = {
        for (final row in rows) row.name: (row.media, row.nominalRpm),
      };
      expect(values['sda'], (NodeDiskMedia.hdd, 7200));
      expect(values['sdb'], (NodeDiskMedia.hdd, 5400));
      expect(values['nvme0n1'], (NodeDiskMedia.nvme, null));
      expect(values['sdc'], (NodeDiskMedia.ssd, null));
      expect(values['sdd'], (NodeDiskMedia.usb, null));
      expect(values['sde'], (NodeDiskMedia.unknown, null));
      expect(values['sdf'], (NodeDiskMedia.notReported, null));
      expect(values['sdg'], (NodeDiskMedia.unrecognized, null));
      expect(values['edge1'], (NodeDiskMedia.hdd, 1025));
      expect(values['edge2'], (NodeDiskMedia.hdd, 65534));
      for (var i = 0; i < 9; i++) {
        expect(values['invalid$i'], (NodeDiskMedia.hdd, null));
      }
      expect(rows.toString(), isNot(contains('FAILED')));
      expect(rows.toString(), isNot(contains('private')));
    },
  );

  test(
    'Disk inventory uses exact node GET with SMART and partitions disabled',
    () async {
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
        const ApiCredentials(
          tokenId: 'reader@pve!fixture',
          secret: 'synthetic',
        ),
        http: dio,
      );
      addTearDown(gateway.close);
      expect((await gateway.nodeDisks('node-1')).rows, isEmpty);
      body = null;
      await expectLater(
        gateway.nodeDisks('node-1'),
        throwsA(isA<PveFailure>()),
      );
      status = 403;
      await expectLater(
        gateway.nodeDisks('node-1'),
        throwsA(
          isA<PveFailure>().having((failure) => failure.status, 'status', 403),
        ),
      );
      for (final invalid in ['../etc', 'localhost', 'LOCALHOST', 'Unknown']) {
        await expectLater(
          gateway.nodeDisks(invalid),
          throwsA(isA<PveFailure>()),
        );
      }
      expect(requests.length, 3);
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api2/json/nodes/node-1/disks/list');
        expect(request.uri.queryParameters, {
          'skipsmart': '1',
          'include-partitions': '0',
        });
      }
    },
  );
}
