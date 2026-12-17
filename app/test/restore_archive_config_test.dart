import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpException;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/core/restore_archive_config.dart';

const _archive = GuestBackupArchive(
  node: 'safe-node',
  storage: 'backup',
  volid: 'backup:backup/vzdump-qemu-101-2026_01_01-00_00_00.vma.zst',
  kind: 'qemu',
  vmid: 101,
);

final class _ResponseAdapter implements HttpClientAdapter {
  _ResponseAdapter(this.response);

  final ResponseBody response;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    expect(request.method, 'GET');
    expect(request.uri.path, '/api2/json/nodes/safe-node/vzdump/extractconfig');
    expect(request.uri.queryParametersAll, {
      'volume': [_archive.volid],
    });
    expect(request.data, isNull);
    expect(request.responseType, ResponseType.stream);
    expect(request.receiveDataWhenStatusError, isFalse);
    expect(request.followRedirects, isFalse);
    expect(request.maxRedirects, 0);
    expect(request.headers['accept-encoding'], 'identity');
    return response;
  }

  @override
  void close({bool force = false}) {}
}

DioPveGateway _gateway(_ResponseAdapter adapter) {
  final gateway = DioPveGateway(
    const ConnectionProfile(
      id: 'synthetic',
      name: 'Synthetic',
      endpoint: 'https://fixture.invalid:8006',
    ),
    const ApiCredentials(tokenId: 'fixture@pve!readonly', secret: 'fixture'),
    http: Dio()..httpClientAdapter = adapter,
    retryWait: (_) async => fail('Archive configuration must not retry'),
  );
  addTearDown(gateway.close);
  return gateway;
}

ResponseBody _wire(String config) => ResponseBody.fromString(
  jsonEncode({'data': config}),
  200,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

void main() {
  test(
    'archive config yields only explicit typed statements from the base section',
    () {
      final evidence = RestoreArchiveConfigEvidence.parse(
        'onboot: 1\nnet0: virtio=PRIVATE-MAC,bridge=PRIVATE-BRIDGE\n'
        'hostpci0: 00:00\nhookscript: PRIVATE-SCRIPT\n'
        'cipassword: PRIVATE-PASSWORD\n'
        '[PENDING]\ntemplate: 1\n',
        kind: 'qemu',
      );
      expect(evidence.findings, {
        RestoreArchiveFinding.autoStartDeclared,
        RestoreArchiveFinding.networkDeclared,
        RestoreArchiveFinding.hostDeviceOrShareDeclared,
        RestoreArchiveFinding.hookDeclared,
      });
      expect(evidence.toString(), isNot(contains('PRIVATE')));
      expect(
        RestoreArchiveConfigEvidence.parse(
          'onboot: 0\ncores: 1\n[snapshot]\nnet0: snapshot-only\n',
          kind: 'qemu',
        ).findings,
        isEmpty,
      );
      expect(
        RestoreArchiveConfigEvidence.parse(
          'arch: amd64\nmp0: synthetic\nlxc.mount.entry: private\n',
          kind: 'lxc',
        ).findings,
        {RestoreArchiveFinding.mountDeclared},
      );
    },
  );

  test('archive config rejects rather than clearing malformed evidence', () {
    for (final config in [
      '',
      'net0 without a delimiter',
      'onboot: 1\nonboot: 0',
      'cores: 1\u0000',
      'notes: ${'x' * 40000}',
    ]) {
      expect(
        () => RestoreArchiveConfigEvidence.parse(config, kind: 'qemu'),
        throwsFormatException,
      );
    }
  });

  test(
    'archive config streams one exact GET with no automatic retries',
    () async {
      final adapter = _ResponseAdapter(_wire('onboot: 1\ncores: 1\n'));
      final result = await _gateway(
        adapter,
      ).archiveConfiguration(_archive, isCurrent: () => true);
      expect(result.findings, {RestoreArchiveFinding.autoStartDeclared});
      expect(adapter.calls, 1);
    },
  );

  test(
    'archive config enforces the cumulative wire budget before decoding and cancels the body',
    () async {
      var bodyCancelled = false;
      Stream<Uint8List> oversized() async* {
        try {
          yield Uint8List(restoreArchiveConfigMaxWireBytes - 2)..[0] = 0xff;
          yield Uint8List(3);
          fail('Body retained after crossing its wire limit');
        } finally {
          bodyCancelled = true;
        }
      }

      final adapter = _ResponseAdapter(ResponseBody(oversized(), 200));
      await expectLater(
        _gateway(adapter).archiveConfiguration(_archive, isCurrent: () => true),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('review limit'),
          ),
        ),
      );
      expect(bodyCancelled, isTrue);
      expect(adapter.calls, 1);
    },
  );

  test(
    'archive wire rejects encoded or oversized declared responses before listening',
    () async {
      for (final headers in [
        {
          Headers.contentEncodingHeader: ['gzip'],
        },
        {
          'content-range': ['bytes 0-200/400'],
        },
        {
          Headers.contentLengthHeader: ['8', '10'],
        },
        {
          Headers.contentLengthHeader: [
            '${restoreArchiveConfigMaxWireBytes + 1}',
          ],
        },
      ]) {
        var listened = false;
        var closed = false;
        final source = StreamController<Uint8List>(
          onListen: () => listened = true,
        );
        addTearDown(() => unawaited(source.close()));
        final adapter = _ResponseAdapter(
          ResponseBody(
            source.stream,
            200,
            headers: headers,
            onClose: () => closed = true,
          ),
        );
        await expectLater(
          _gateway(
            adapter,
          ).archiveConfiguration(_archive, isCurrent: () => true),
          throwsA(isA<PveFailure>()),
        );
        await Future<void>.delayed(Duration.zero);
        expect(listened, isFalse);
        expect(closed, isTrue);
        expect(adapter.calls, 1);
      }
    },
  );

  test(
    'archive wire envelope requires one literal data key and one JSON string',
    () async {
      for (final wire in [
        '{"data":"cores: 1","data":"onboot: 1"}',
        r'{"\u0064ata":"onboot: 1"}',
        '{"data":"onboot: 1","messages":[]}',
        '{"data":{"config":"onboot: 1"}}',
        r'{"data":"cores: 1\q"}',
        '{"data":"onboot: 1"}{}',
      ]) {
        final gateway = _gateway(
          _ResponseAdapter(ResponseBody.fromString(wire, 200)),
        );
        await expectLater(
          gateway.archiveConfiguration(_archive, isCurrent: () => true),
          throwsA(isA<PveFailure>()),
        );
      }
      final supported = _gateway(
        _ResponseAdapter(
          ResponseBody.fromString(
            '\n\t { "data" : "onboot: 1\\ncores: 2\\nname: escaped \\"quote\\"" }\r\n ',
            200,
          ),
        ),
      );
      final evidence = await supported.archiveConfiguration(
        _archive,
        isCurrent: () => true,
      );
      expect(evidence.findings, {RestoreArchiveFinding.autoStartDeclared});
    },
  );

  test('archive extraction sanitizes raw body stream errors', () async {
    final adapter = _ResponseAdapter(
      ResponseBody(
        Stream<Uint8List>.error(
          HttpException(
            'CONFIDENTIAL body diagnostic',
            uri: Uri.parse(
              'https://fixture.invalid/private/archive?target=CONFIDENTIAL',
            ),
          ),
        ),
        200,
      ),
    );
    await expectLater(
      _gateway(adapter).archiveConfiguration(_archive, isCurrent: () => true),
      throwsA(
        isA<PveFailure>().having(
          (failure) => failure.message,
          'message',
          'Archive configuration was not available.',
        ),
      ),
    );
  });

  test(
    'archive extraction keeps a 401 typed without listening to its body or retrying',
    () async {
      var listened = false;
      final body = StreamController<Uint8List>(onListen: () => listened = true);
      addTearDown(() => unawaited(body.close()));
      final adapter = _ResponseAdapter(ResponseBody(body.stream, 401));
      await expectLater(
        _gateway(adapter).archiveConfiguration(_archive, isCurrent: () => true),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 401),
        ),
      );
      expect(adapter.calls, 1);
      expect(listened, isFalse);
    },
  );
}
