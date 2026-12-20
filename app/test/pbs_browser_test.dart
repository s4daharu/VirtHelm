import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';
import 'package:virthelm/core/pbs_snapshot_contents.dart';

PbsConnection _connection([String address = 'backup.invalid']) => PbsConnection(
  address: address,
  tokenId: 'audit@pbs!virt',
  secret: 'fixture-secret',
);

ResponseBody _response(
  Object? data, {
  int status = 200,
  Map<String, List<String>>? headers,
}) => ResponseBody.fromString(
  jsonEncode({'data': data}),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
    ...?headers,
  },
);

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final FutureOr<ResponseBody> Function(RequestOptions) reply;
  final cancellations = <Future<void>?>[];
  final requests = <RequestOptions>[];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    cancellations.add(cancelFuture);
    return reply(options);
  }

  @override
  void close({bool force = false}) => closed = true;
}

Matcher _kind(PbsFailureKind kind) =>
    isA<PbsFailure>().having((error) => error.kind, 'kind', kind);

Object? _auth(RequestOptions request) => request.headers.entries
    .where((entry) => entry.key.toLowerCase() == 'authorization')
    .firstOrNull
    ?.value;

void main() {
  test(
    'week history reads only the selected datastore and releases only typed local observations',
    () async {
      var code = 200;
      Object? payload;
      final adapter = _Adapter(
        (r) => switch (r.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.8'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/rrd' => _response(
            payload,
            status: code,
          ),
          _ => throw StateError('Unexpected network request'),
        },
      );
      final gateway = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(gateway.close);
      await expectLater(
        gateway.usageHistory('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      await gateway.open();
      await expectLater(
        gateway.usageHistory('hidden'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      expect(adapter.requests, hasLength(2));
      Map<String, Object?> row(int time, num used) => {
        'time': time,
        'used': used,
        'total': 4096,
        's3/total/uploaded': 65536,
        'comment': 'PRIVATE-DO-NOT-RETAIN',
      };
      payload = [
        row(90000, 3072.5),
        row(0, 0),
        row(1800, 78),
        row(1800, 3),
        {'time': 3600},
        row(5400, -1),
        row(7200, 2048.25),
        row(10800, 50000),
        'PRIVATE',
      ];
      final result = await gateway.usageHistory('vault');
      final req = adapter.requests.last;
      expect(req.uri.path, '/api2/json/admin/datastore/vault/rrd');
      expect(req.uri.queryParameters, {'timeframe': 'week', 'cf': 'AVERAGE'});
      expect(req.method, 'GET');
      expect(req.data, isNull);
      expect(_auth(req), 'PBSAPIToken audit@pbs!virt:fixture-secret');
      expect(result.usable, 3);
      expect(result.omitted, 6);
      expect(result.first!.used, 0.0);
      expect(result.last!.used, 3072.5);
      expect(result.days.map((d) => d.count), [2, 1]);
      expect(result.days.first.high, 2048.25);
      expect(result.days.last.low, 3072.5);
      expect(() => result.days.clear(), throwsUnsupportedError);
      expect(result.toString(), isNot(contains('PRIVATE')));
      expect(adapter.requests, hasLength(3));
      for (final invalid in [
        null,
        {},
        [
          row(0, 12),
          {...row(1800, 25), 'store': 'other'},
        ],
        [row(0, 12), row(1000000, 25)],
      ]) {
        payload = invalid;
        await expectLater(
          gateway.usageHistory('vault'),
          throwsA(_kind(PbsFailureKind.invalid)),
        );
      }
      payload = [
        for (var i = 0; i < 8193; i++) {'time': 1800 * i},
      ];
      await expectLater(
        gateway.usageHistory('vault'),
        throwsA(_kind(PbsFailureKind.oversized)),
      );
      payload = [
        {'time': 0, 'total': 0, 'used': 0},
        {'time': 1800, 'used': '0', 'total': 10},
        {'time': 3600, 'total': 9007199254740992, 'used': 1},
        {'time': 253402300800, 'total': 10, 'used': 1},
      ];
      final absent = await gateway.usageHistory('vault');
      expect(absent.usable, 0);
      expect(absent.first, isNull);
      expect(absent.days, isEmpty);
      // PBS asks the clock separately for each field. A one-second offset
      // can give two distinct timestamp sequences with no same-row total.
      payload = [
        for (var i = 0; i < 337; i++) {'time': i * 1800, 'total': 10000},
        for (var i = 0; i < 337; i++)
          {'time': i * 1800 + 1, 'used': i == 0 ? 0 : 12.25},
      ];
      final shifted = await gateway.usageHistory('vault');
      expect(shifted.usable, 337);
      expect(shifted.omitted, 337);
      expect(shifted.first!.used, 0);
      expect(shifted.last!.used, 12.25);
      expect(shifted.last!.time.millisecondsSinceEpoch, 604801000);
      payload = [
        {'time': 0, 'used': 9007199254740992},
        {'time': 1800, 'used': 0, 'total': null},
      ];
      expect((await gateway.usageHistory('vault')).usable, 0);
      final before = adapter.requests.length;
      code = 403;
      await expectLater(
        gateway.usageHistory('vault'),
        throwsA(_kind(PbsFailureKind.denied)),
      );
      expect(adapter.requests.length, before + 1);
    },
  );

  test(
    'only unique visible selected-scope snapshot rows produce local file evidence',
    () async {
      Map<String, Object?> row(int time) => {
        'ns': 'tenant/books',
        'backup-type': 'ct',
        'backup-id': '101',
        'backup-time': time,
        'files': [
          {
            'filename': 'private.img.fidx',
            'size': 0,
            'crypt-mode': 'encrypt',
            'comment': 'SECRET',
          },
        ],
      };
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/snapshots' => _response([
            row(0)..remove('files'),
            {...row(1), 'files': null},
            {...row(2), 'files': []},
            {...row(3), 'ns': 'tenant/other'},
            {...row(4), 'backup-type': 'vm'},
            {...row(5), 'backup-id': '102'},
            for (var n = 6; n < pbsMaxVisibleRows; n++)
              switch (n) {
                7 => {...(row(n)..remove('ns')), 'store': 'vault'},
                8 => {...row(n), 'store': 'another-vault'},
                9 => {...row(n), 'store': null},
                10 => {...row(n), 'ns': null},
                _ => row(n),
              },
            row(6),
            row(250),
          ]),
          _ => throw StateError('unexpected network request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();
      final result = await browser.snapshots('vault', 'tenant/books', (
        type: 'ct',
        id: '101',
        count: null,
      ));
      expect(result.truncated, isTrue);
      int us(int n) => Duration(seconds: n).inMicroseconds;
      final observed = result.reportedContents;
      expect(result.disputedEpochMicros, {us(6)});
      for (final n in [3, 4, 5, 6, 8, 9, 10, 250]) {
        expect(observed.containsKey(us(n)), isFalse);
      }
      expect(observed[us(0)]!.state, PbsContentsState.notReported);
      expect(observed[us(1)]!.state, PbsContentsState.unrecognized);
      expect(observed[us(2)]!.recognized, 0);
      expect(observed[us(7)]!.counts, {PbsContentKind.fixedIndex: 1});
      expect(observed[us(7)]!.withSize, 1);
      expect(observed[us(7)]!.cryptModes, {PbsCryptMode.encrypted: 1});
      expect(observed[us(0)]!.hasReportedEncryption, isFalse);
      expect(observed[us(7)]!.toString(), isNot(contains('SECRET')));
      expect(() => observed.clear(), throwsUnsupportedError);
      expect(adapter.requests.length, 3);
      expect(adapter.requests.last.uri.path, endsWith('/snapshots'));
    },
  );
  test(
    'storage metrics read one visible store without a verbose scan',
    () async {
      var code = 200;
      Object? response = {};
      final adapter = _Adapter(
        (r) => switch (r.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.8'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/status' => _response(
            response,
            status: code,
          ),
          _ => throw StateError('Unexpected request'),
        },
      );
      final gw = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(gw.close);
      await expectLater(
        gw.storageMetrics('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      await gw.open();
      await expectLater(
        gw.storageMetrics('other'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      expect(adapter.requests, hasLength(2));
      final counters = {
        'get': 10,
        'put': 0,
        'post': 3,
        'delete': 1,
        'head': 5,
        'downloaded': 1024,
        'uploaded': 2048,
      };
      final good = {
        'backend-type': 's3',
        'total': 100,
        'used': 75,
        'avail': 20,
        's3-statistics': counters,
        'comment': 'private-host',
      };
      response = good;
      final data = await gw.storageMetrics('vault');
      final req = adapter.requests.last;
      expect(req.method, 'GET');
      expect(
        req.uri.toString(),
        'https://backup.invalid:8007/api2/json/admin/datastore/vault/status',
      );
      expect(req.data, isNull);
      expect(_auth(req), 'PBSAPIToken audit@pbs!virt:fixture-secret');
      expect(data.backend, PbsStorageBackend.s3);
      expect(data.capacity, (total: 100, used: 75, available: 20));
      expect(data.traffic, (
        downloaded: 1024,
        uploaded: 2048,
        gets: 10,
        puts: 0,
        posts: 3,
        heads: 5,
        deletes: 1,
      ));
      expect(data.toString(), isNot(contains('private-host')));
      for (final triplet in [
        [0, 0, 0],
        [10, 6, 5],
        [-1, 0, 0],
        [10, 2.2, 0],
        [10, 0, '0'],
        [9007199254740992, 3, 4],
      ]) {
        response = {
          ...good,
          'total': triplet[0],
          'used': triplet[1],
          'avail': triplet[2],
        };
        final metric = await gw.storageMetrics('vault');
        expect(metric.capacity, isNull);
        expect(metric.traffic, isNull);
      }
      response = {...good, 'backend-type': 'filesystem', 'avail': 0};
      final local = await gw.storageMetrics('vault');
      expect(local.backend, PbsStorageBackend.filesystem);
      expect(local.capacity?.available, 0);
      expect(local.traffic, isNull);
      for (final value in [null, 'S3', 'unexpected']) {
        response = {...good, 'backend-type': value};
        final metric = await gw.storageMetrics('vault');
        expect(metric.backend, PbsStorageBackend.unconfirmed);
        expect(metric.capacity, isNull);
        expect(metric.traffic, isNull);
      }
      response = {...good}..remove('backend-type');
      expect(
        (await gw.storageMetrics('vault')).backend,
        PbsStorageBackend.unconfirmed,
      );
      for (final obj in [
        null,
        1,
        {'get': 0},
        {...counters, 'get': '1'},
        {...counters, 'post': -1},
        {...counters, 'uploaded': 9007199254740992},
      ]) {
        response = {...good, 's3-statistics': obj};
        final metric = await gw.storageMetrics('vault');
        expect(metric.capacity?.used, 75);
        expect(metric.traffic, isNull);
      }
      for (final value in [
        [],
        {'store': 'other', ...good},
      ]) {
        response = value;
        await expectLater(
          gw.storageMetrics('vault'),
          throwsA(_kind(PbsFailureKind.invalid)),
        );
      }
      final before = adapter.requests.length;
      code = 403;
      await expectLater(
        gw.storageMetrics('vault'),
        throwsA(_kind(PbsFailureKind.denied)),
      );
      expect(adapter.requests.length, before + 1);
    },
  );

  test(
    'sync status requests both directions for exactly one visible store',
    () async {
      var status = 200;
      final data = <Object?>[
        {
          'id': 'inbound',
          'store': 'vault',
          'remote-store': 'sensitive-ds',
          'last-run-state': 'OK',
          'last-run-endtime': 1760000000,
          'next-run': 1760003600,
        },
        {
          'id': 'outbound',
          'ns': 'team/cold',
          'store': 'vault',
          'sync-direction': 'push',
          'remote': 'sensitive-host',
          'remote-ns': 'sensitive-ns',
          'remote-store': 'sensitive-ds',
          'last-run-state': 'sensitive-error',
          'last-run-endtime': 1760000000,
          'comment': 'sensitive-comment',
        },
        for (final value in [null, 'PUSH', 1])
          {
            'id': 'unknown-${value ?? "null"}',
            'store': 'vault',
            'sync-direction': value,
          },
        {'id': 'explicit-pull', 'store': 'vault', 'sync-direction': 'pull'},
        {'id': 'wrong-store', 'store': 'other'},
        {'id': 'invalid-ns', 'store': 'vault', 'ns': '../oops'},
        {'id': 'dupe', 'store': 'vault'},
        for (var i = 0; i < pbsMaxVisibleRows; i++)
          {'id': 'next-$i', 'store': 'vault'},
        {'id': 'dupe', 'store': 'other'},
      ];
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.8'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/sync' => _response(data, status: status),
          _ => throw StateError('Unexpected endpoint'),
        },
      );
      final gateway = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(gateway.close);
      await expectLater(
        gateway.syncJobs('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      await gateway.open();
      await expectLater(
        gateway.syncJobs('outside'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      final jobs = await gateway.syncJobs('vault');
      expect(adapter.requests.length, 3);
      final request = adapter.requests.last;
      expect(request.method, 'GET');
      expect(request.uri.queryParameters, {
        'store': 'vault',
        'sync-direction': 'all',
      });
      expect(request.uri.scheme, 'https');
      expect(_auth(request), 'PBSAPIToken audit@pbs!virt:fixture-secret');
      expect(request.data, isNull);
      expect(jobs.items.take(6).map((j) => j.direction), [
        PbsSyncDirection.pull,
        PbsSyncDirection.push,
        ...List.filled(3, PbsSyncDirection.unconfirmed),
        PbsSyncDirection.pull,
      ]);
      expect(jobs.items.first.report.outcome, PbsJobOutcome.completed);
      expect(jobs.items[1].namespace, 'team/cold');
      expect(jobs.items[1].report.outcome, PbsJobOutcome.other);
      expect(jobs.items.first.report.nextAt, isNotNull);
      expect(jobs.items.map((j) => j.id), isNot(contains('dupe')));
      expect(jobs.items.toString(), isNot(contains('sensitive')));
      expect(jobs.items.toString(), isNot(contains('wrong-store')));
      expect(jobs.malformed, 4);
      expect(jobs.truncated, isTrue);
      data.clear();
      expect((await gateway.syncJobs('vault')).items, isEmpty);
      status = 403;
      await expectLater(
        gateway.syncJobs('vault'),
        throwsA(_kind(PbsFailureKind.denied)),
      );
      expect(adapter.requests.length, 5);
    },
  );

  test(
    'PBS content never reads a datastore outside the visible list',
    () async {
      final lists = [
        _response([
          {'store': 'vault'},
        ]),
        _response(null, status: 503),
        _response([
          {'store': 'replacement'},
          {'store': 123},
        ]),
      ].iterator;
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' when lists.moveNext() => lists.current,
          '/api2/json/admin/datastore/replacement/namespace' => _response([
            {'ns': 'retry'},
          ]),
          _ => throw StateError('No scoped read was authorized'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      final reads = <Future<Object?> Function(String)>[
        browser.namespaces,
        (store) => browser.groups(store, ''),
        (store) =>
            browser.snapshots(store, '', (type: 'vm', id: '101', count: 1)),
      ];

      await browser.open();
      for (final read in reads) {
        await expectLater(
          read('never-listed'),
          throwsA(_kind(PbsFailureKind.invalid)),
        );
      }
      expect(adapter.requests, hasLength(2));

      await expectLater(
        browser.open(),
        throwsA(_kind(PbsFailureKind.unavailable)),
      );
      for (final read in reads) {
        await expectLater(
          read('vault'),
          throwsA(_kind(PbsFailureKind.expired)),
        );
      }

      final refreshed = (await browser.open()).stores;
      expect(refreshed.items, ['replacement']);
      expect(refreshed.malformed, 1);
      for (final read in reads) {
        await expectLater(
          read('vault'),
          throwsA(_kind(PbsFailureKind.invalid)),
        );
      }
      expect((await browser.namespaces('replacement')).items, ['retry']);
      expect(adapter.requests.map((request) => request.uri.path), [
        '/api2/json/version',
        '/api2/json/admin/datastore',
        '/api2/json/version',
        '/api2/json/admin/datastore',
        '/api2/json/version',
        '/api2/json/admin/datastore',
        '/api2/json/admin/datastore/replacement/namespace',
      ]);
    },
  );

  test(
    'a late datastore list cannot replace the newer visible stores',
    () async {
      final firstListStarted = Completer<void>();
      final oldReply = Completer<ResponseBody>();
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' when !firstListStarted.isCompleted =>
            (() {
              firstListStarted.complete();
              return oldReply.future;
            })(),
          '/api2/json/admin/datastore' => _response([
            {'store': 'new-vault'},
          ]),
          '/api2/json/admin/datastore/new-vault/namespace' => _response([
            {'ns': 'team'},
          ]),
          _ => throw StateError('No scoped read was authorized'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);

      final discarded = expectLater(
        browser.open(),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      await firstListStarted.future;
      expect((await browser.open()).stores.items, ['new-vault']);
      oldReply.complete(
        _response([
          {'store': 'old-vault'},
        ]),
      );
      await discarded;

      await expectLater(
        browser.namespaces('old-vault'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      expect((await browser.namespaces('new-vault')).items, ['team']);
    },
  );

  test(
    'prune jobs use one scoped GET and retain only safe report fields',
    () async {
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/prune' => _response([
            {
              'store': 'vault',
              'id': 'root-job',
              'schedule': 'sun 02:13',
              'last-run-state': 'OK',
              'last-run-endtime': 1796126400,
              'next-run': 1796212800,
              'last-run-upid': 'raw-excluded',
              'comment': 'raw-excluded',
              'keep-last': 87654,
              'keep-hourly': 0,
              'keep-daily': 'raw-excluded',
              'keep-weekly': null,
              'keep-private': 'raw-excluded',
            },
            {
              'store': 'vault',
              'id': 'child-job',
              'ns': 'tenant/books',
              'schedule': 'daily',
              'disable': true,
              'last-run-state': 'raw-excluded',
              'last-run-endtime': 1796126400,
              'next-run': 1796212800,
            },
            {
              'store': 'vault',
              'id': 'unknown-job',
              'disable': 'false',
              'schedule': 'daily',
              'next-run': 1796212800,
            },
            {
              'store': 'vault',
              'id': 'missing-schedule',
              'disable': false,
              'next-run': 1796212800,
            },
            {
              'store': 'vault',
              'id': 'offline-job',
              'disable': true,
              'schedule': 'daily',
            },
            {'store': 'outside', 'id': 'secret-id', 'ns': 'secret-ns'},
          ]),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await expectLater(
        browser.pruneJobs('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      expect(adapter.requests, isEmpty);
      await browser.open();
      await expectLater(
        browser.pruneJobs('outside'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      await expectLater(
        browser.pruneJobs('../vault'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      final report = await browser.pruneJobs('vault');
      expect(
        report.items.map((job) => (job.id, job.namespace, job.scheduling)),
        [
          ('root-job', '', PbsPruneScheduling.enabled),
          ('child-job', 'tenant/books', PbsPruneScheduling.disabled),
          ('unknown-job', '', PbsPruneScheduling.unconfirmed),
          ('missing-schedule', '', PbsPruneScheduling.unconfirmed),
          ('offline-job', '', PbsPruneScheduling.disabled),
        ],
      );
      expect(
        report.items.map((job) => (job.rules.schedule, job.rules.enableFlag)),
        [
          (PbsPruneSchedule.configured, PbsPruneEnableFlag.byDefault),
          (PbsPruneSchedule.configured, PbsPruneEnableFlag.disabled),
          (PbsPruneSchedule.configured, PbsPruneEnableFlag.unknown),
          (PbsPruneSchedule.absent, PbsPruneEnableFlag.enabled),
          (PbsPruneSchedule.configured, PbsPruneEnableFlag.disabled),
        ],
      );
      expect(
        PbsPrunePairSource(report).compare('root-job', 'child-job'),
        isNull,
      );
      expect(report.items.first.rules.fields, {
        PbsPruneField.last: 87654,
        PbsPruneField.hourly: 0,
        PbsPruneField.daily: null,
        PbsPruneField.weekly: null,
      });
      expect(report.items[1].rules.fields, isEmpty);
      expect(report.items.first.report, (
        outcome: PbsJobOutcome.completed,
        endedAt: DateTime.utc(2026, 12, 1, 12),
        nextAt: DateTime.utc(2026, 12, 2, 12),
        incomplete: false,
      ));
      expect(report.items[1].report, (
        outcome: PbsJobOutcome.other,
        endedAt: DateTime.utc(2026, 12, 1, 12),
        nextAt: null,
        incomplete: true,
      ));
      expect(
        report.items
            .skip(2)
            .map((job) => (job.report.nextAt, job.report.incomplete)),
        [(null, true), (null, true), (null, false)],
      );
      expect(report.malformed, 1);
      for (final privateValue in ['raw-excluded', 'sun 02:13', 'secret-']) {
        expect(report.items.toString(), isNot(contains(privateValue)));
      }
      expect(adapter.requests.map((item) => item.uri.path), [
        '/api2/json/version',
        '/api2/json/admin/datastore',
        '/api2/json/admin/prune',
      ]);
      expect(_auth(adapter.requests.first), isNull);
      expect(
        _auth(adapter.requests.last),
        'PBSAPIToken audit@pbs!virt:fixture-secret',
      );
      expect(adapter.requests.last.uri.queryParameters, {'store': 'vault'});
      expect(
        adapter.requests.every(
          (item) =>
              item.method == 'GET' &&
              item.uri.origin == 'https://backup.invalid:8007' &&
              !item.followRedirects,
        ),
        isTrue,
      );
    },
  );

  test(
    'prune results reject ambiguous IDs across the bounded response',
    () async {
      Object? rows;
      var status = 200;
      var version = '4.2.11';
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': version}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/prune' => _response(rows, status: status),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();
      Map<String, Object> valid(String id) => {
        'store': 'vault',
        'id': id,
        'schedule': 'daily',
      };
      rows = [
        valid('duplicate'),
        valid('wrong-store'),
        valid('bad-ns'),
        valid('retained'),
        for (var i = 0; i < 246; i++) valid('job-$i'),
        valid('duplicate'),
        {'store': 'other', 'id': 'wrong-store'},
        {'store': 'vault', 'id': 'bad-ns', 'ns': '../invalid'},
      ];
      final report = await browser.pruneJobs('vault');
      expect(report.truncated, isTrue);
      expect(report.items, hasLength(247));
      expect(report.items.first.id, 'retained');
      expect(PbsPrunePairSource(report).incomplete, isTrue);
      expect(report.malformed, 6);
      rows = List.filled(4097, valid('duplicate'));
      await expectLater(
        browser.pruneJobs('vault'),
        throwsA(_kind(PbsFailureKind.oversized)),
      );
      rows = [];
      expect((await browser.pruneJobs('vault')).malformed, 0);
      status = 403;
      await expectLater(
        browser.pruneJobs('vault'),
        throwsA(_kind(PbsFailureKind.denied)),
      );
      expect(adapter.requests.last.uri.queryParameters, {'store': 'vault'});

      version = '4.3.0';
      await expectLater(
        browser.open(),
        throwsA(_kind(PbsFailureKind.unsupported)),
      );
      await expectLater(
        browser.pruneJobs('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      expect(adapter.requests.last.uri.path, '/api2/json/version');
      expect(_auth(adapter.requests.last), isNull);
    },
  );

  test(
    'verification jobs use one scoped GET with fixed, redacted status',
    () async {
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/verify' => _response([
            {
              'store': 'vault',
              'id': 'root-job',
              'last-run-state': 'OK',
              'last-run-endtime': 1796126400,
              'next-run': 1796212800,
              'last-run-upid': 'raw-excluded',
              'comment': 'raw-excluded',
              'schedule': 'raw-excluded',
            },
            {
              'store': 'vault',
              'id': 'child-job',
              'ns': 'tenant/books',
              'last-run-state': 'WARNINGS: 2',
              'last-run-endtime': 1796126400,
            },
            {
              'store': 'vault',
              'id': 'new-job',
              'ns': '',
              'last-run-upid': 'raw-excluded',
            },
            {
              'store': 'vault',
              'id': 'unknown-job',
              'last-run-state': 'OK',
              'last-run-endtime': '2026',
            },
            {
              'store': 'vault',
              'id': 'failed-job',
              'last-run-state': 'raw-excluded',
              'last-run-endtime': 1796126400,
            },
            {'store': 'outside', 'id': 'secret-id', 'ns': 'secret-ns'},
            {'store': 'vault', 'id': 'wrong-ns', 'ns': null},
            {'store': 'vault', 'id': 'tiny/path'},
          ]),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await expectLater(
        browser.verificationJobs('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      expect(adapter.requests, isEmpty);
      await browser.open();
      await expectLater(
        browser.verificationJobs('outside'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      await expectLater(
        browser.verificationJobs('../vault'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      final report = await browser.verificationJobs('vault');
      expect(
        report.items.map((job) => (job.id, job.namespace, job.report.outcome)),
        [
          ('root-job', '', PbsJobOutcome.completed),
          ('child-job', 'tenant/books', PbsJobOutcome.warnings),
          ('new-job', '', PbsJobOutcome.notReported),
          ('unknown-job', '', PbsJobOutcome.unrecognized),
          ('failed-job', '', PbsJobOutcome.other),
        ],
      );
      expect(report.items.first.report.endedAt, DateTime.utc(2026, 12, 1, 12));
      expect(report.items.first.report.nextAt, DateTime.utc(2026, 12, 2, 12));
      expect(report.items.last.report.nextAt, isNull);
      expect(report.items[3].report.incomplete, isTrue);
      expect(report.malformed, 3);
      expect(report.items.toString(), isNot(contains('raw-excluded')));
      expect(report.items.toString(), isNot(contains('secret-')));
      expect(adapter.requests.map((item) => item.uri.path), [
        '/api2/json/version',
        '/api2/json/admin/datastore',
        '/api2/json/admin/verify',
      ]);
      expect(_auth(adapter.requests.first), isNull);
      expect(
        _auth(adapter.requests.last),
        'PBSAPIToken audit@pbs!virt:fixture-secret',
      );
      expect(adapter.requests.last.uri.queryParameters, {'store': 'vault'});
      expect(
        adapter.requests.every(
          (item) =>
              item.method == 'GET' &&
              item.uri.origin == 'https://backup.invalid:8007' &&
              !item.followRedirects,
        ),
        isTrue,
      );
    },
  );

  test(
    'verification job identities are unique across the bounded response',
    () async {
      Object? rows;
      var status = 200;
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/verify' => _response(rows, status: status),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();

      Map<String, Object> good(String id) => {'store': 'vault', 'id': id};
      rows = [
        good('duplicate'),
        good('wrong-store'),
        good('bad-ns'),
        good('retained'),
        for (var i = 0; i < 246; i++) good('job-$i'),
        good('duplicate'),
        {'store': 'other', 'id': 'wrong-store'},
        {'store': 'vault', 'id': 'bad-ns', 'ns': '../invalid'},
      ];
      final report = await browser.verificationJobs('vault');
      expect(report.truncated, isTrue);
      expect(report.items, hasLength(247));
      expect(report.items.first.id, 'retained');
      expect(report.malformed, greaterThanOrEqualTo(3));
      expect(
        report.items.any(
          (job) =>
              const {'duplicate', 'wrong-store', 'bad-ns'}.contains(job.id),
        ),
        isFalse,
      );
      rows = [
        {'store': 'other', 'id': 'disputed'},
        good('disputed'),
      ];
      final omitted = await browser.verificationJobs('vault');
      expect(omitted.items, isEmpty);
      expect(omitted.malformed, greaterThan(0));

      rows = List.filled(4097, good('duplicate'));
      await expectLater(
        browser.verificationJobs('vault'),
        throwsA(_kind(PbsFailureKind.oversized)),
      );
      rows = {'jobs': []};
      await expectLater(
        browser.verificationJobs('vault'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      rows = [];
      final empty = await browser.verificationJobs('vault');
      expect(empty.items, isEmpty);
      expect(empty.malformed, 0);

      status = 403;
      await expectLater(
        browser.verificationJobs('vault'),
        throwsA(_kind(PbsFailureKind.denied)),
      );
      expect(adapter.requests.last.uri.queryParameters, {'store': 'vault'});
    },
  );

  test(
    'unreviewed PBS version cannot request verification or sync jobs',
    () async {
      final adapter = _Adapter((request) => _response({'version': '4.3.0'}));
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await expectLater(
        browser.open(),
        throwsA(_kind(PbsFailureKind.unsupported)),
      );
      await expectLater(
        browser.verificationJobs('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      await expectLater(
        browser.syncJobs('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      expect(adapter.requests.single.uri.path, '/api2/json/version');
      expect(_auth(adapter.requests.single), isNull);
    },
  );

  test(
    'GC status uses one authenticated GET for the reported datastore',
    () async {
      const payload = {
        'store': 'vault',
        'last-run-state': 'OK',
        'last-run-endtime': 1796126400,
        'next-run': 1796212800,
        'upid': 'private-task-id',
        'removed-bytes': 4000,
      };
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/gc' => _response(payload),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await expectLater(
        browser.garbageCollectionStatus('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      expect(adapter.requests, isEmpty);
      await browser.open();
      await expectLater(
        browser.garbageCollectionStatus('elsewhere'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      await expectLater(
        browser.garbageCollectionStatus('../vault'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      final result = await browser.garbageCollectionStatus('vault');
      expect(result, (
        outcome: PbsJobOutcome.completed,
        endedAt: DateTime.utc(2026, 12, 1, 12),
        nextAt: DateTime.utc(2026, 12, 2, 12),
        incomplete: false,
      ));
      expect(result.toString(), isNot(contains('private-task-id')));
      expect(adapter.requests.map((item) => item.uri.path), [
        '/api2/json/version',
        '/api2/json/admin/datastore',
        '/api2/json/admin/datastore/vault/gc',
      ]);
      expect(_auth(adapter.requests.first), isNull);
      expect(
        _auth(adapter.requests.last),
        'PBSAPIToken audit@pbs!virt:fixture-secret',
      );
      expect(
        adapter.requests.every(
          (item) =>
              item.method == 'GET' &&
              item.uri.origin == 'https://backup.invalid:8007' &&
              item.uri.query.isEmpty &&
              !item.followRedirects,
        ),
        isTrue,
      );
      browser.close();
      await expectLater(
        browser.garbageCollectionStatus('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      expect(adapter.requests, hasLength(3));
    },
  );

  test(
    'GC status omits malformed, unpaired and unknown evidence without exposing raw text',
    () async {
      Object? gc;
      var status = 200;
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/gc' => _response(
            gc,
            status: status,
          ),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();
      for (final wrong in [
        null,
        [],
        {'last-run-state': 'OK'},
        {'store': 'other'},
        {'store': 'vault '},
      ]) {
        gc = wrong;
        await expectLater(
          browser.garbageCollectionStatus('vault'),
          throwsA(_kind(PbsFailureKind.invalid)),
        );
      }
      for (final (fields, outcome, incomplete)
          in <(Map<String, Object?>, PbsJobOutcome, bool)>[
            ({}, PbsJobOutcome.notReported, false),
            (
              {'last-run-endtime': 1000, 'last-run-state': 'WARNINGS: 2'},
              PbsJobOutcome.warnings,
              false,
            ),
            (
              {'last-run-endtime': 1000, 'last-run-state': 'raw secret state'},
              PbsJobOutcome.other,
              false,
            ),
            (
              {'last-run-endtime': 1000, 'last-run-state': 'unknown'},
              PbsJobOutcome.unrecognized,
              true,
            ),
            (
              {
                'last-run-endtime': '1000',
                'last-run-state': 'OK',
                'next-run': 9007199254740991,
              },
              PbsJobOutcome.unrecognized,
              true,
            ),
            (
              {'last-run-endtime': 0, 'last-run-state': 'OK'},
              PbsJobOutcome.unrecognized,
              true,
            ),
            (
              {
                'last-run-endtime': 1000,
                'last-run-state': 'OK',
                'next-run': 999,
              },
              PbsJobOutcome.completed,
              true,
            ),
            (
              {
                'last-run-endtime': 1000,
                'last-run-state': 'WARNINGS: malformed',
              },
              PbsJobOutcome.unrecognized,
              true,
            ),
          ]) {
        gc = {'store': 'vault', ...fields};
        final result = await browser.garbageCollectionStatus('vault');
        expect(result.outcome, outcome, reason: '$fields');
        expect(result.incomplete, incomplete, reason: '$fields');
        expect(result.nextAt, isNull, reason: '$fields');
        expect(result.toString(), isNot(contains('raw secret state')));
      }
      for (final (code, kind) in [
        (403, PbsFailureKind.denied),
        (401, PbsFailureKind.authentication),
      ]) {
        status = code;
        await expectLater(
          browser.garbageCollectionStatus('vault'),
          throwsA(_kind(kind)),
        );
        expect(
          adapter.requests.last.uri.path,
          '/api2/json/admin/datastore/vault/gc',
        );
      }
      expect(adapter.requests.every((item) => item.method == 'GET'), isTrue);
    },
  );

  test(
    'GC status cannot bypass the unauthenticated PBS version gate',
    () async {
      final adapter = _Adapter((request) => _response({'version': '4.3.0'}));
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await expectLater(
        browser.open(),
        throwsA(_kind(PbsFailureKind.unsupported)),
      );
      await expectLater(
        browser.garbageCollectionStatus('vault'),
        throwsA(_kind(PbsFailureKind.expired)),
      );
      expect(adapter.requests.single.uri.path, '/api2/json/version');
      expect(_auth(adapter.requests.single), isNull);
    },
  );

  test(
    'requires a bare HTTPS origin and preserves explicit reverse proxy ports',
    () {
      expect(_connection().origin.toString(), 'https://backup.invalid:8007');
      expect(_connection('https://backup.invalid:443/').origin.port, 443);
      expect(_connection('https://[2001:db8::7]:8443').origin.port, 8443);
      for (final input in [
        'http://backup.invalid:8007',
        'https://user@backup.invalid',
        'https://backup.invalid/path/..',
        'https://backup.invalid?foo=bar',
        'https://backup.invalid#id',
        'https://backup.invalid:0',
        'https://backup.invalid:65536',
        'https://[fe80::1%25eth0]',
        'https://backup.invalid\\other.invalid',
        'https://%62ackup.invalid',
      ]) {
        expect(() => _connection(input), throwsFormatException, reason: input);
      }
      expect(
        () => PbsConnection(
          address: 'backup.invalid',
          tokenId: 'audit@pbs!virt',
          secret: 'token\r\nAuthorization: injected',
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'recognizes only reported PBS verify results without exposing task IDs',
    () async {
      const group = (type: 'ct', id: '101', count: null);
      const upid =
          'UPID:pbs-lab:00000123:00004567:00000000:68E77800:verificationjob:fixture:audit@pbs!virt:';
      final states = <Object?>[
        {'upid': upid, 'state': 'ok'},
        {'upid': upid, 'state': 'failed'},
        null,
        {'upid': upid, 'state': 'future-state'},
        {'state': 'ok'},
        {'upid': 'unparseable', 'state': 'ok'},
        'ok',
      ];
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/snapshots' => _response([
            for (final (index, state) in states.indexed)
              {
                'backup-type': 'ct',
                'backup-id': '101',
                'backup-time': 10000 - index,
                'verification': ?state,
              },
            {
              'backup-type': 'ct',
              'backup-id': '101',
              'backup-time': 9000,
              'verification': {'upid': upid, 'state': 'ok'},
            },
            {
              'backup-type': 'ct',
              'backup-id': '101',
              'backup-time': 9000,
              'verification': {'upid': upid, 'state': 'failed'},
            },
          ]),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();
      final snapshots = await browser.snapshots('vault', 'tenant/books', group);
      expect(snapshots.items.map((row) => row.verification), [
        PbsVerification.passed,
        PbsVerification.failed,
        PbsVerification.notReported,
        ...List.filled(5, PbsVerification.unrecognized),
      ]);
      expect(snapshots.malformed, 1);
      expect(snapshots.items.toString(), isNot(contains(upid)));
      expect(adapter.requests.map((r) => r.method), ['GET', 'GET', 'GET']);
    },
  );

  test(
    'snapshot size is optional, bounded and discarded for duplicate rows',
    () async {
      Map<String, Object?> row(int time, Object? size) => {
        'ns': 'tenant/books',
        'backup-type': 'ct',
        'backup-id': '101',
        'backup-time': time,
        'size': size,
      };
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/snapshots' => _response([
            row(110, 1073741824),
            row(109, 0),
            row(108, null),
            {...row(107, null)}..remove('size'),
            row(106, -1),
            row(105, '1024'),
            row(104, 1.5),
            row(103, 9007199254740992),
            row(102, 4096),
            row(102, 4096),
            row(101, 9007199254740991),
            {...row(99, 765), 'backup-id': 'not-selected'},
          ]),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();
      final snapshots = await browser.snapshots('vault', 'tenant/books', (
        type: 'ct',
        id: '101',
        count: null,
      ));
      expect(snapshots.items.map((row) => row.reportedSizeBytes), [
        1073741824,
        0,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        9007199254740991,
      ]);
      expect(snapshots.malformed, 2);
      expect(snapshots.disputedEpochMicros, {
        const Duration(seconds: 102).inMicroseconds,
      });
      expect(adapter.requests.map((request) => request.method), [
        'GET',
        'GET',
        'GET',
      ]);
    },
  );

  test(
    'PBS marks a duplicate timestamp even when the second row is in the omitted tail',
    () async {
      Map<String, Object?> row(int time, {String namespace = 'tenant/books'}) =>
          {
            'ns': namespace,
            'backup-type': 'ct',
            'backup-id': '101',
            'backup-time': time,
            'protected': false,
          };
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/snapshots' => _response([
            for (var time = 1; time <= pbsMaxVisibleRows; time++) row(time),
            row(2),
            row(3, namespace: 'tenant/sibling'),
          ]),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();
      final snapshots = await browser.snapshots('vault', 'tenant/books', (
        type: 'ct',
        id: '101',
        count: null,
      ));
      expect(snapshots.truncated, isTrue);
      expect(snapshots.disputedEpochMicros, {
        const Duration(seconds: 2).inMicroseconds,
      });
      expect(
        snapshots.items
            .singleWhere((row) => row.time.second == 2 && row.time.minute == 0)
            .protected,
        isNull,
      );
      expect(
        snapshots.items
            .singleWhere((row) => row.time.second == 3 && row.time.minute == 0)
            .protected,
        isFalse,
      );
    },
  );

  test(
    'duplicate PBS groups keep identity but lose the reported count',
    () async {
      Map<String, Object?> group(
        String type,
        Object? count, {
        String ns = 'lab',
      }) => {
        'backup-type': type,
        'backup-id': '101',
        'backup-count': count,
        'ns': ns,
      };
      var reverse = false;
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/groups' => _response([
            group('ct', reverse ? null : 10),
            group('vm', 2),
            group('ct', reverse ? 10 : null),
            group('ct', 1),
            group('vm', 99, ns: 'elsewhere'),
          ]),
          '/api2/json/admin/datastore/vault/snapshots' => _response([]),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();
      for (final order in [false, true]) {
        reverse = order;
        final rows = await browser.groups('vault', 'lab');
        expect(rows.items, [
          (type: 'ct', id: '101', count: null),
          (type: 'vm', id: '101', count: 2),
        ]);
        expect(rows.malformed, 3);
        expect(rows.truncated, isFalse);
        await browser.snapshots('vault', 'lab', rows.items.first);
        expect(adapter.requests.last.uri.queryParameters, {
          'ns': 'lab',
          'backup-type': 'ct',
          'backup-id': '101',
        });
      }
      expect(
        adapter.requests.every((request) => request.method == 'GET'),
        isTrue,
      );
    },
  );

  test(
    'snapshot counts require exact optional group scope echoes without changing browse rows',
    () async {
      const ns = 'tenant/books', store = 'vault';
      const group = (type: 'ct', id: '101', count: 0);
      Map<String, Object?> echoes = {};
      final adapter = _Adapter(
        (request) => switch (request.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': store},
          ]),
          '/api2/json/admin/datastore/vault/groups' => _response([
            {
              'backup-type': 'ct',
              'backup-id': '101',
              'backup-count': 0,
              ...echoes,
            },
          ]),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();
      for (final (raw, accepts, visible)
          in <(Map<String, Object?>, bool, bool)>[
            ({}, true, true),
            ({'store': store}, true, true),
            ({'ns': ns}, true, true),
            ({'store': store, 'ns': ns}, true, true),
            ({'store': null}, false, true),
            ({'store': 'other'}, false, true),
            ({'ns': null}, false, true),
            ({'ns': ''}, false, false),
            ({'ns': 'tenant/elsewhere'}, false, false),
            ({'store': 'VAULT', 'ns': ns}, false, true),
          ]) {
        echoes = raw;
        final rows = await browser.groups(store, ns);
        expect(rows.items, visible ? [group] : isEmpty, reason: '$raw');
        expect(
          PbsGroupCountSource.capture(
                rows,
                store: store,
                namespace: ns,
                group: group,
              ) !=
              null,
          accepts,
          reason: '$raw',
        );
        expect(
          PbsGroupCountSource.capture(
            rows,
            store: 'other',
            namespace: ns,
            group: group,
          ),
          isNull,
        );
        expect(
          PbsGroupCountSource.capture(
            rows,
            store: store,
            namespace: 'tenant/elsewhere',
            group: group,
          ),
          isNull,
        );
        expect(adapter.requests.last.uri.queryParameters, {'ns': ns});
      }
      expect(
        adapter.requests.every((request) => request.method == 'GET'),
        isTrue,
      );
    },
  );

  test('later PBS rows invalidate conflicting visible metadata', () async {
    Map<String, Object> group(int id, int count) => {
      'backup-type': 'ct',
      'backup-id': '$id',
      'backup-count': count,
    };
    Map<String, Object> snap(int time, {bool protected = true}) => {
      'backup-type': 'ct',
      'backup-id': '101',
      'backup-time': time,
      'size': 42,
      'protected': protected,
      'verification': {
        'upid': 'UPID:fixture:valid:',
        'state': protected ? 'ok' : 'failed',
      },
    };
    final adapter = _Adapter(
      (request) => switch (request.uri.path) {
        '/api2/json/version' => _response({'version': '4.2.11'}),
        '/api2/json/admin/datastore' => _response([
          {'store': 'vault'},
        ]),
        '/api2/json/admin/datastore/vault/groups' => _response([
          for (var i = 0; i < pbsMaxVisibleRows; i++) group(101 + i, 2),
          {...group(102, 5), 'ns': 'different'},
          group(101, 3),
        ]),
        '/api2/json/admin/datastore/vault/snapshots' => _response([
          for (var i = 0; i < pbsMaxVisibleRows; i++) snap(1000 + i),
          {...snap(1001, protected: false), 'backup-id': '102'},
          snap(1000, protected: false),
        ]),
        _ => throw StateError('Unexpected request'),
      },
    );
    final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
    addTearDown(browser.close);
    await browser.open();

    final groups = await browser.groups('vault', '');
    expect(groups.truncated, isTrue);
    expect(groups.malformed, 2);
    expect(groups.items.length, pbsMaxVisibleRows);
    expect(groups.items.first, (type: 'ct', id: '101', count: null));
    expect(groups.items[1].count, 2);
    final snapshots = await browser.snapshots('vault', '', groups.items.first);
    expect(snapshots.truncated, isTrue);
    expect(snapshots.malformed, 2);
    expect(snapshots.items.length, pbsMaxVisibleRows);
    final ambiguous = snapshots.items.last;
    expect(ambiguous.time.millisecondsSinceEpoch, 1000000);
    expect(ambiguous.reportedSizeBytes, isNull);
    expect(ambiguous.protected, isNull);
    expect(ambiguous.verification, PbsVerification.unrecognized);
    final neighbor = snapshots.items[snapshots.items.length - 2];
    expect(neighbor.verification, PbsVerification.passed);
    expect(neighbor.protected, isTrue);
    expect(neighbor.reportedSizeBytes, 42);
  });

  test('rejects a PBS list larger than the identity scan limit', () async {
    var rowCount = 4096;
    final adapter = _Adapter(
      (request) => switch (request.uri.path) {
        '/api2/json/version' => _response({'version': '4.2.11'}),
        '/api2/json/admin/datastore' => _response([
          {'store': 'vault'},
        ]),
        '/api2/json/admin/datastore/vault/groups' => _response(
          List.generate(
            rowCount,
            (i) => {'backup-type': 'vm', 'backup-id': '$i'},
          ),
        ),
        _ => throw StateError('Unexpected request'),
      },
    );
    final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
    addTearDown(browser.close);
    await browser.open();
    final bounded = await browser.groups('vault', '');
    expect(bounded.items.length, pbsMaxVisibleRows);
    expect(bounded.truncated, isTrue);
    rowCount++;
    await expectLater(
      browser.groups('vault', ''),
      throwsA(_kind(PbsFailureKind.oversized)),
    );
  });

  test(
    'uses an unauthenticated version probe and four exact GET paths',
    () async {
      final adapter = _Adapter(
        (r) => switch (r.uri.path) {
          '/api2/json/version' => _response({'version': '4.2.11'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/namespace' => _response([
            {'ns': ''},
            {'ns': 'tenant/books'},
          ]),
          '/api2/json/admin/datastore/vault/groups' => _response([
            {'backup-type': 'ct', 'backup-id': '101', 'backup-count': 2},
          ]),
          '/api2/json/admin/datastore/vault/snapshots' => _response([
            {
              'backup-type': 'ct',
              'backup-id': '101',
              'backup-time': 1000,
              'protected': true,
            },
            {
              'backup-type': 'ct',
              'backup-id': '101',
              'backup-time': 2000,
              'protected': false,
            },
            {'backup-type': 'vm', 'backup-id': '101', 'backup-time': 3000},
          ]),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      final session = await browser.open();
      expect(session.stores.items, ['vault']);
      expect((await browser.namespaces('vault')).items, ['', 'tenant/books']);
      final group = (await browser.groups(
        'vault',
        'tenant/books',
      )).items.single;
      final snapshots = await browser.snapshots('vault', 'tenant/books', group);
      expect(snapshots.items.map((row) => row.time.millisecondsSinceEpoch), [
        2000000,
        1000000,
      ]);
      expect(snapshots.items.last.protected, isTrue);
      expect(snapshots.malformed, 1);
      expect(adapter.requests.length, 5);
      expect(_auth(adapter.requests.first), isNull);
      expect(
        adapter.requests.skip(1).map(_auth),
        everyElement('PBSAPIToken audit@pbs!virt:fixture-secret'),
      );
      expect(
        adapter.requests.every(
          (r) =>
              r.uri.host == 'backup.invalid' &&
              r.uri.port == 8007 &&
              r.method == 'GET' &&
              !r.followRedirects &&
              r.data == null,
        ),
        isTrue,
      );
      expect(adapter.requests.last.uri.queryParameters, {
        'ns': 'tenant/books',
        'backup-type': 'ct',
        'backup-id': '101',
      });
    },
  );

  test('cancels a pending PBS read without closing the next read', () async {
    final started = Completer<void>();
    final late = Completer<ResponseBody>();
    final adapter = _Adapter(
      (request) => switch (request.uri.path) {
        '/api2/json/version' => _response({'version': '4.2'}),
        '/api2/json/admin/datastore' => _response([
          {'store': 'vault'},
        ]),
        '/api2/json/admin/datastore/vault/namespace' => _response([
          {'ns': 'tenant/books'},
        ]),
        '/api2/json/admin/datastore/vault/groups' => (() {
          started.complete();
          return late.future;
        })(),
        _ => throw StateError('Unexpected request'),
      },
    );
    final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
    addTearDown(browser.close);
    await browser.open();
    final discarded = expectLater(
      browser.groups('vault', 'tenant/books'),
      throwsA(_kind(PbsFailureKind.expired)),
    );
    await started.future;
    final cancelled = adapter.cancellations.last!;
    browser.cancelPendingRead();
    await cancelled;
    await discarded;
    expect(adapter.closed, isFalse);
    expect((await browser.namespaces('vault')).items, ['tenant/books']);
    expect(adapter.cancellations.last, isNot(same(cancelled)));
    expect(
      _auth(adapter.requests.last),
      'PBSAPIToken audit@pbs!virt:fixture-secret',
    );
    expect(adapter.requests.map((r) => r.method), everyElement('GET'));
    late.complete(_response([]));
  });

  test('back navigation can stop reading a partial response body', () async {
    final listening = Completer<void>();
    final cancelled = Completer<void>();
    final body = StreamController<Uint8List>(
      onListen: listening.complete,
      onCancel: cancelled.complete,
    );
    addTearDown(body.close);
    final adapter = _Adapter(
      (request) => switch (request.uri.path) {
        '/api2/json/version' => _response({'version': '4.2'}),
        '/api2/json/admin/datastore' => _response([
          {'store': 'vault'},
        ]),
        '/api2/json/admin/datastore/vault/namespace' => ResponseBody(
          body.stream,
          200,
        ),
        _ => throw StateError('Unexpected request'),
      },
    );
    final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
    addTearDown(browser.close);
    await browser.open();
    final abandoned = expectLater(
      browser.namespaces('vault'),
      throwsA(_kind(PbsFailureKind.expired)),
    );
    await listening.future;
    body.add(Uint8List.fromList(utf8.encode('{"data": [')));
    await Future<void>.delayed(Duration.zero);
    browser.cancelPendingRead();
    await abandoned;
    await cancelled.future;
    expect(adapter.closed, isFalse);
  });

  test(
    'rejects a blocked, redirected or unsupported probe without sending credentials',
    () async {
      for (final (status, ver, kind) in [
        (401, '4.2.11', PbsFailureKind.versionBlocked),
        (302, '4.2.11', PbsFailureKind.redirect),
        (200, '9.2.26', PbsFailureKind.unsupported),
      ]) {
        final adapter = _Adapter(
          (_) => _response(
            {'version': ver},
            status: status,
            headers: {
              'location': ['https://other.invalid'],
            },
          ),
        );
        final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
        addTearDown(browser.close);
        await expectLater(browser.open(), throwsA(_kind(kind)));
        expect(_auth(adapter.requests.single), isNull);
      }
    },
  );

  test(
    'subtree ACL denial differs from empty; root query omits the namespace',
    () async {
      final adapter = _Adapter(
        (r) => switch (r.uri.path) {
          '/api2/json/version' => _response({'version': '4.2'}),
          '/api2/json/admin/datastore' => _response([
            {'store': 'vault'},
          ]),
          '/api2/json/admin/datastore/vault/namespace' => _response(
            [],
            status: 403,
          ),
          '/api2/json/admin/datastore/vault/groups' => _response([]),
          _ => throw StateError('Unexpected request'),
        },
      );
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      await browser.open();
      await expectLater(
        browser.namespaces('vault'),
        throwsA(_kind(PbsFailureKind.denied)),
      );
      expect((await browser.groups('vault', '')).items, isEmpty);
      expect(adapter.requests.last.uri.hasQuery, isFalse);
      await expectLater(
        browser.groups('vault', '../injected'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      await expectLater(
        browser.namespaces('vault/other'),
        throwsA(_kind(PbsFailureKind.invalid)),
      );
      expect(adapter.requests.length, 4);
    },
  );

  test('bounds decoded rows and rejects oversized response bodies', () async {
    final huge = _Adapter(
      (_) => ResponseBody.fromBytes(Uint8List(pbsMaxResponseBytes + 1), 200),
    );
    final denied = DioPbsBrowserGateway(_connection(), adapter: huge);
    addTearDown(denied.close);
    await expectLater(denied.open(), throwsA(_kind(PbsFailureKind.oversized)));

    final adapter = _Adapter(
      (r) => r.uri.path.endsWith('version')
          ? _response({'version': '4.2'})
          : _response(
              List.generate(
                270,
                (index) => {'store': index == 0 ? '../bad' : 'vault$index'},
              ),
            ),
    );
    final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
    await expectLater(
      browser.namespaces('vault'),
      throwsA(_kind(PbsFailureKind.expired)),
    );
    final stores = (await browser.open()).stores;
    expect(stores.items.length, pbsMaxVisibleRows - 1);
    expect(stores.truncated, isTrue);
    expect(stores.malformed, 1);
    browser.close();
    expect(adapter.closed, isTrue);
    await expectLater(browser.open(), throwsA(_kind(PbsFailureKind.expired)));
    expect(adapter.requests.length, 2);
  });

  test(
    'real PBS TLS preflight refuses an untrusted certificate before HTTP',
    () async {
      final tmp = await Directory.systemTemp.createTemp('virthelm-pbs-tls-');
      addTearDown(() => tmp.delete(recursive: true));
      final key = '${tmp.path}/fixture.key';
      final cert = '${tmp.path}/fixture.pem';
      final result = await Process.run('openssl', [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-keyout',
        key,
        '-out',
        cert,
        '-subj',
        '/CN=invalid-pbs-fixture.invalid',
        '-days',
        '1',
      ]);
      expect(result.exitCode, 0);
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChain(cert)
          ..usePrivateKey(key),
      );
      addTearDown(() => server.close(force: true));
      var requests = 0;
      server.listen((request) {
        requests++;
        request.response.close();
      });
      final browser = DioPbsBrowserGateway(
        _connection('https://127.0.0.1:${server.port}'),
      );
      addTearDown(browser.close);
      await expectLater(browser.open(), throwsA(_kind(PbsFailureKind.tls)));
      expect(requests, 0);
    },
  );

  test(
    'namespace-limited discovery never falls back to a root group with the same ID',
    () async {
      const child = 'tenant/books';
      final adapter = _Adapter((request) {
        final path = request.uri.path;
        final ns = request.uri.queryParameters['ns'];
        if (path.endsWith('version')) return _response({'version': '4.2.15'});
        if (path.endsWith('datastore')) {
          return _response([
            {'store': 'vault'},
          ]);
        }
        if (path.endsWith('namespace')) {
          return _response([
            {'ns': child},
          ]);
        }
        if (ns != child) return _response([], status: 403);
        if (path.endsWith('groups')) {
          return _response([
            {'ns': child, 'backup-type': 'ct', 'backup-id': '101'},
          ]);
        }
        if (path.endsWith('snapshots')) {
          return _response([
            {
              'ns': '',
              'backup-type': 'ct',
              'backup-id': '101',
              'backup-time': 900,
            },
            {
              'ns': child,
              'backup-type': 'ct',
              'backup-id': '101',
              'backup-time': 100,
            },
          ]);
        }
        throw StateError('Unexpected request');
      });
      final browser = DioPbsBrowserGateway(_connection(), adapter: adapter);
      addTearDown(browser.close);
      expect((await browser.open()).stores.items, ['vault']);
      expect((await browser.namespaces('vault')).items, [child]);
      await expectLater(
        browser.groups('vault', ''),
        throwsA(_kind(PbsFailureKind.denied)),
      );
      final group = (await browser.groups('vault', child)).items.single;
      final snapshots = await browser.snapshots('vault', child, group);
      expect(snapshots.items.single.time.millisecondsSinceEpoch, 100000);
      expect(snapshots.malformed, 1);
      expect(adapter.requests.last.uri.queryParameters, {
        'ns': child,
        'backup-type': 'ct',
        'backup-id': '101',
      });
    },
  );
}
