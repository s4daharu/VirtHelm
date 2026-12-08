import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_filesystems.dart';
import 'package:virthelm/core/guest_network.dart';
import 'package:virthelm/core/guest_os.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

const _guest = Guest(
  node: 'pve-lab',
  vmid: 101,
  kind: 'qemu',
  name: 'Fixture VM',
  status: 'running',
);

Map<String, Object> ip(String value, int prefix, {String family = 'ipv4'}) => {
  'ip-address': value,
  'prefix': prefix,
  'ip-address-type': family,
};

Map<String, Object> response(List<Object?> entries) => {
  'result': [
    {'name': 'Ethernet 2', 'ip-addresses': entries},
    {'name': 'unassigned0'},
  ],
};

DioPveGateway gateway({
  required List<RequestOptions> requests,
  int status = 200,
  String? reason,
  Object? body,
}) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        requests.add(options);
        final reply = Response<dynamic>(
          requestOptions: options,
          statusCode: status,
          statusMessage: reason,
          data: body,
        );
        if (status < 300) {
          handler.resolve(reply);
        } else {
          handler.reject(
            DioException(
              requestOptions: options,
              response: reply,
              type: DioExceptionType.badResponse,
            ),
          );
        }
      },
    ),
  );
  final result = DioPveGateway(
    const ConnectionProfile(
      id: 'fixture',
      name: 'Lab',
      endpoint: 'https://lab.invalid:8006',
    ),
    const ApiCredentials(tokenId: 'fixture@pve!app', secret: 'synthetic'),
    http: dio,
  );
  addTearDown(result.close);
  return result;
}

void main() {
  test(
    'guest OS accepts only bounded report fields and no invented values',
    () {
      final report = GuestOsReport.fromApi({
        'result': {
          'pretty-name': '  Fixture Linux 12  ',
          'name': 'Fixture Linux',
          'kernel-release': '6.8.0',
          'machine': 'x86_64',
          'hostname': 'not projected',
        },
      });
      expect(report.name, 'Fixture Linux 12');
      expect(report.kernelRelease, '6.8.0');
      expect(report.machine, 'x86_64');
      final partial = GuestOsReport.fromApi({
        'result': {
          'pretty-name': 'Not\u202eUsable',
          'name': 'Microsoft Windows',
          'kernel-release': 'a' * 121,
          'machine': 7,
        },
      });
      expect(partial.name, 'Microsoft Windows');
      expect(partial.kernelRelease, isNull);
      expect(partial.machine, isNull);
      expect(GuestOsReport.fromApi({'result': {}}).isEmpty, isTrue);
      expect(
        () => GuestOsReport.fromApi({'result': []}),
        throwsFormatException,
      );
    },
  );

  test('guest OS uses one exact GET and only for a running QEMU VM', () async {
    for (final rejected in const [
      Guest(
        node: 'pve-lab',
        vmid: 101,
        name: 'CT',
        kind: 'lxc',
        status: 'running',
      ),
      Guest(
        node: 'pve-lab',
        vmid: 101,
        name: 'VM',
        kind: 'qemu',
        status: 'stopped',
      ),
    ]) {
      final requests = <RequestOptions>[];
      await expectLater(
        gateway(requests: requests).guestOs(rejected),
        throwsA(isA<PveFailure>()),
      );
      expect(requests, isEmpty);
    }
    for (final status in [200, 403, 500]) {
      final requests = <RequestOptions>[];
      final api = gateway(
        requests: requests,
        status: status,
        body: {
          'data': {
            'result': {'pretty-name': 'Fixture OS'},
          },
        },
      );
      if (status == 200) {
        expect((await api.guestOs(_guest)).name, 'Fixture OS');
      } else {
        await expectLater(
          api.guestOs(_guest),
          throwsA(isA<PveFailure>().having((e) => e.status, 'status', status)),
        );
      }
      final request = requests.single;
      expect(request.method, 'GET');
      expect(
        request.path,
        endsWith('/nodes/pve-lab/qemu/101/agent/get-osinfo'),
      );
      expect(request.queryParameters, isEmpty);
      expect(request.followRedirects, isFalse);
    }
  });

  test(
    'filesystem rows preserve reported bytes and omit unsupported fields',
    () {
      final report = GuestFilesystemInventory.fromApi({
        'result': [
          {
            'mountpoint': '/',
            'type': 'ext4',
            'used-bytes': 1024,
            'total-bytes': 4096,
            'total-bytes-privileged': 6000,
            'disk': [
              {'serial': 'not projected'},
            ],
          },
          {'mountpoint': '/mnt', 'type': 'tmpfs'},
          {
            'mountpoint': '/unknown',
            'type': 'test',
            'used-bytes': 4,
            'total-bytes': 1,
          },
          {'mountpoint': '\u202einvalid', 'type': 'ext4'},
        ],
      });
      expect(report.partial, isTrue);
      expect(report.filesystems.map((r) => r.mountPoint), [
        '/',
        '/mnt',
        '/unknown',
      ]);
      expect(report.filesystems.first.usedBytes, 1024);
      expect(report.filesystems.first.totalBytes, 4096);
      for (final row in report.filesystems.skip(1)) {
        expect(row.usedBytes, isNull);
        expect(row.totalBytes, isNull);
      }
    },
  );

  test(
    'filesystem report caps rows and distinguishes a malformed envelope',
    () {
      expect(
        () => GuestFilesystemInventory.fromApi({'result': {}}),
        throwsFormatException,
      );
      expect(
        GuestFilesystemInventory.fromApi({'result': []}).filesystems,
        isEmpty,
      );
      final report = GuestFilesystemInventory.fromApi({
        'result': [
          for (var i = 0; i <= maxGuestFilesystems; i++)
            {'mountpoint': '/mount-$i', 'type': 'test', 'used-bytes': 0},
        ],
      });
      expect(report.filesystems.length, maxGuestFilesystems);
      expect(report.filesystems.last.usedBytes, 0);
      expect(report.partial, isTrue);
    },
  );

  test('filesystem reads withhold disputed mounts and oversized results', () {
    for (final oversize in [false, true]) {
      final report = GuestFilesystemInventory.fromApi({
        'result': [
          {'mountpoint': '/disputed', 'type': 'ext4', 'used-bytes': 2},
          {'mountpoint': '/independent', 'type': 'tmpfs', 'used-bytes': 4},
          ...List.filled(253, null),
          {'mountpoint': '/disputed'},
          if (oversize) null,
        ],
      });
      expect(report.partial, isTrue);
      expect(report.scanLimited, oversize);
      if (oversize) {
        expect(report.filesystems, isEmpty);
      } else {
        expect(report.filesystems.single.mountPoint, '/independent');
        expect(report.filesystems.single.usedBytes, 4);
      }
    }
  });

  test(
    'filesystems use only the exact running VM GET without retry or redirect',
    () async {
      final requests = <RequestOptions>[];
      final api = gateway(
        requests: requests,
        status: 500,
        reason: 'QEMU guest agent is not running',
        body: {'data': null},
      );
      await expectLater(
        api.guestFilesystems(_guest),
        throwsA(isA<GuestNetworkAgentUnavailable>()),
      );
      final request = requests.single;
      expect(request.method, 'GET');
      expect(
        request.path,
        endsWith('/nodes/pve-lab/qemu/101/agent/get-fsinfo'),
      );
      expect(request.followRedirects, isFalse);
      expect(request.queryParameters, isEmpty);
      const container = Guest(
        node: 'pve-lab',
        vmid: 101,
        name: 'Container',
        kind: 'lxc',
        status: 'running',
      );
      await expectLater(
        api.guestFilesystems(container),
        throwsA(isA<PveFailure>()),
      );
      expect(requests, hasLength(1));
      final successful = <RequestOptions>[];
      final current = gateway(
        requests: successful,
        body: {
          'data': {
            'result': [
              {
                'mountpoint': '/',
                'type': 'ext4',
                'used-bytes': 4096,
                'total-bytes': 8192,
              },
            ],
          },
        },
      );
      final report = await current.guestFilesystems(_guest);
      expect(report.filesystems.single.usedBytes, 4096);
      expect(successful.single.method, 'GET');
      expect(successful.single.path, request.path);
    },
  );

  test('accepts only the reviewed server families', () {
    for (final version in ['8.4.10', '9.2', '9.2.26', '8.4.1-2']) {
      expect(supportsGuestNetworkVersion(version), isTrue);
    }
    for (final version in [null, '8.40', '9.20.1', '9.3', '9.2-preview']) {
      expect(supportsGuestNetworkVersion(version), isFalse);
    }
  });

  test(
    'validates exact family and prefix, hides loopback and ignores extra data',
    () {
      final result = GuestNetworkInventory.fromApi(
        response([
          ip('192.0.2.40', 24),
          ip('192.0.2.40', 24),
          ip('127.0.0.1', 8),
          ip('::ffff:127.0.0.1', 104, family: 'ipv6'),
          ip('0.0.0.0', 0),
          ip('fe80::1', 64, family: 'ipv6'),
          ip('fe80::1%eth0', 64, family: 'ipv6'),
          ip('2001:db8::1', 129, family: 'ipv6'),
          ip('192.0.2.51', 24, family: 'ipv6'),
          ip('192.0.2.52', 33),
          {'ip-address': 'not-an-ip', 'ip-address-type': 'ipv4', 'prefix': 24},
        ]),
      );
      expect(result.addresses.map((row) => row.address), [
        '192.0.2.40',
        'fe80::1',
      ]);
      expect(result.addresses.last.isLinkLocal, isTrue);
      expect(result.addresses.first.interface, 'Ethernet 2');
      expect(result.malformedRecords, 5);
      expect(result.truncated, isFalse);
    },
  );

  test(
    'malformed envelope is not an empty result and row budgets are bounded',
    () {
      expect(
        () => GuestNetworkInventory.fromApi({'result': null}),
        throwsFormatException,
      );
      expect(GuestNetworkInventory.fromApi({'result': []}).addresses, isEmpty);
      final result = GuestNetworkInventory.fromApi({
        'result': List.generate(
          60,
          (i) => {
            'name': 'eth$i',
            'ip-addresses': List.generate(
              30,
              (j) => ip('192.0.${i + 2}.${j + 1}', 24),
            ),
          },
        ),
      });
      expect(result.addresses.length, maxGuestAddresses);
      expect(result.truncated, isTrue);
      expect(result.malformedRecords, 0);
    },
  );

  test('uses only the fixed read endpoint on the configured origin', () async {
    final calls = <RequestOptions>[];
    final api = gateway(
      requests: calls,
      body: {
        'data': response([ip('192.0.2.42', 24)]),
      },
    );
    final result = await api.guestNetworkAddresses(_guest);
    expect(result.addresses.single.address, '192.0.2.42');
    expect(
      calls.single.uri.toString(),
      'https://lab.invalid:8006/api2/json/nodes/pve-lab/qemu/101/agent/network-get-interfaces',
    );
    expect(calls.single.method, 'GET');
    expect(calls.single.followRedirects, isFalse);
    expect(calls.single.data, isNull);
  });

  test(
    'permission denial and unrelated failures cannot impersonate a stopped agent',
    () async {
      const unavailable = 'QEMU guest agent is not running';
      for (final (status, reason) in [
        (403, unavailable),
        (500, 'unsafe arbitrary error'),
        (500, unavailable),
      ]) {
        final calls = <RequestOptions>[];
        final api = gateway(requests: calls, status: status, reason: reason);
        await expectLater(
          api.guestNetworkAddresses(_guest),
          throwsA(
            status == 500 && reason == unavailable
                ? isA<GuestNetworkAgentUnavailable>()
                : isA<PveFailure>()
                      .having((e) => e.status, 'http status', status)
                      .having(
                        (e) => e.message,
                        'safe message',
                        isNot(contains(reason)),
                      ),
          ),
        );
        expect(calls.length, 1);
      }
    },
  );

  test('invalid, stopped and template targets do not reach Dio', () async {
    final calls = <RequestOptions>[];
    final api = gateway(requests: calls);
    for (final (kind, status, node, isTemplate) in [
      ('unknown', 'running', 'pve-lab', false),
      ('lxc', 'stopped', 'pve-lab', false),
      ('qemu', 'stopped', 'pve-lab', false),
      ('qemu', 'running', '../pve-lab', false),
      ('qemu', 'running', 'pve-lab', true),
    ]) {
      await expectLater(
        api.guestNetworkAddresses(
          Guest(
            node: node,
            vmid: 101,
            kind: kind,
            name: 'Fixture',
            status: status,
            isTemplate: isTemplate,
          ),
        ),
        throwsA(isA<PveFailure>()),
      );
    }
    expect(calls, isEmpty);
  });

  test(
    'LXC expects a direct list and does not invent addresses from legacy strings',
    () {
      expect(
        () => GuestNetworkInventory.fromLxcApi({'result': []}),
        throwsFormatException,
      );
      expect(GuestNetworkInventory.fromLxcApi([]).addresses, isEmpty);
      final report = GuestNetworkInventory.fromLxcApi([
        {'name': 'eth0', 'inet': '192.0.2.240/24', 'hardware-address': '00'},
        {
          'name': 'eth1',
          'ip-addresses': [ip('2001:db8::42', 64, family: 'inet6')],
        },
      ]);
      expect(report.addresses.single.address, '2001:db8::42');
      expect(report.addresses.single.interface, 'eth1');
      expect(report.malformedRecords, 1);
    },
  );

  test(
    'LXC uses only the container interfaces GET, never the QEMU agent route',
    () async {
      const container = Guest(
        node: 'pve-lab',
        vmid: 102,
        kind: 'lxc',
        name: 'Fixture CT',
        status: 'running',
      );
      final calls = <RequestOptions>[];
      final api = gateway(
        requests: calls,
        body: {
          'data': [
            {
              'name': 'eth0',
              'ip-addresses': [ip('192.0.2.42', 24, family: 'inet')],
            },
          ],
        },
      );
      expect(
        (await api.guestNetworkAddresses(container)).addresses.single.address,
        '192.0.2.42',
      );
      expect(
        calls.single.uri.toString(),
        'https://lab.invalid:8006/api2/json/nodes/pve-lab/lxc/102/interfaces',
      );
      expect(calls.single.method, 'GET');
      expect(calls.single.followRedirects, isFalse);
      expect(calls.single.data, isNull);
    },
  );

  test(
    'LXC access denial or unrelated 500 never turns into an agent error or retry',
    () async {
      const container = Guest(
        node: 'pve-lab',
        vmid: 102,
        kind: 'lxc',
        name: 'Fixture CT',
        status: 'running',
      );
      for (final status in [403, 500]) {
        final calls = <RequestOptions>[];
        final api = gateway(
          requests: calls,
          status: status,
          reason: 'QEMU guest agent is not running',
        );
        await expectLater(
          api.guestNetworkAddresses(container),
          throwsA(
            allOf(
              isA<PveFailure>().having((e) => e.status, 'status', status),
              isNot(isA<GuestNetworkAgentUnavailable>()),
            ),
          ),
        );
        expect(calls.length, 1);
      }
    },
  );

  test(
    'a null LXC observation does not claim the container has no addresses',
    () async {
      const container = Guest(
        node: 'pve-lab',
        vmid: 102,
        kind: 'lxc',
        name: 'Fixture CT',
        status: 'running',
      );
      final calls = <RequestOptions>[];
      final api = gateway(requests: calls, body: {'data': null});
      await expectLater(
        api.guestNetworkAddresses(container),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.message,
            'message',
            contains('could not observe'),
          ),
        ),
      );
      expect(calls.length, 1);
    },
  );
}
