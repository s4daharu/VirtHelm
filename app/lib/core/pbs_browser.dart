import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'pbs_origin.dart';
import 'pbs_snapshot_contents.dart';

part 'pbs_prune_rules.dart';
part 'pbs_usage_history.dart';

final _credentialId = RegExp(
  r'^[A-Za-z0-9_.-]+@[A-Za-z0-9_.-]+![A-Za-z0-9_.-]+$',
);
final _credentialSecret = RegExp(r'^[A-Za-z0-9._~-]+$');
final _identifier = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]*$');
final _reviewedVersion = RegExp(r'^4\.2(?:\.\d+)?(?:-\d+)?$');
const pbsMaxResponseBytes = 1024 * 1024;
const pbsMaxVisibleRows = 250;
const _pbsMaxScannedRows = 4096;

class PbsConnection {
  PbsConnection({
    required String address,
    required String tokenId,
    required String secret,
  }) : origin = parsePbsOrigin(address),
       _authorization = _parseToken(tokenId, secret);

  final Uri origin;
  String get address => formatPbsOrigin(origin);
  final String _authorization;

  static String _parseToken(String tokenId, String secret) {
    final id = tokenId.trim();
    if (id.length > 192 ||
        !_credentialId.hasMatch(id) ||
        secret.length > 256 ||
        !_credentialSecret.hasMatch(secret)) {
      throw const FormatException('Enter the PBS token ID and its secret.');
    }
    return 'PBSAPIToken $id:$secret';
  }
}

enum PbsFailureKind {
  denied,
  authentication,
  tls,
  redirect,
  unsupported,
  versionBlocked,
  unavailable,
  invalid,
  oversized,
  expired,
}

class PbsFailure implements Exception {
  const PbsFailure(this.kind);
  final PbsFailureKind kind;

  String get message => switch (kind) {
    PbsFailureKind.denied => 'This PBS token cannot read the selected item.',
    PbsFailureKind.authentication =>
      'PBS rejected the token. Check its ID and secret.',
    PbsFailureKind.tls =>
      'PBS certificate validation failed. Use a certificate this device trusts.',
    PbsFailureKind.redirect =>
      'PBS returned a redirect. Connect to the trusted server directly.',
    PbsFailureKind.unsupported =>
      'This preview supports Proxmox Backup Server 4.2.',
    PbsFailureKind.versionBlocked =>
      'PBS blocked the version check. No token was sent.',
    PbsFailureKind.unavailable =>
      'PBS did not return this item. Check the connection and try again.',
    PbsFailureKind.invalid => 'PBS returned data in an unexpected format.',
    PbsFailureKind.oversized =>
      'The response exceeds the preview size limit. Try a smaller scope.',
    PbsFailureKind.expired => 'The PBS session ended. Connect again.',
  };
}

class PbsRows<T> {
  const PbsRows({
    required this.items,
    this.malformed = 0,
    this.truncated = false,
  });

  final List<T> items;
  final int malformed;
  final bool truncated;
}

typedef PbsGroup = ({String type, String id, int? count});

enum PbsVerification { passed, failed, notReported, unrecognized }

typedef PbsSnapshot = ({
  DateTime time,
  bool? protected,
  PbsVerification verification,
  int? reportedSizeBytes,
});

/// The normal browse list keeps previously discovered timestamps visible.
/// A comparison must not promote timestamps disputed by the bounded scan.
final class PbsSnapshotRows extends PbsRows<PbsSnapshot> {
  const PbsSnapshotRows({
    required super.items,
    super.malformed,
    super.truncated,
    this.disputedEpochMicros = const {},
    this.reportedContents = const {},
  });

  final Set<int> disputedEpochMicros;
  final Map<int, PbsSnapshotContents> reportedContents;
}

const _maxExactPbsInteger = 9007199254740991;

int? _boundedPbsInteger(Object? raw) =>
    raw is int && raw >= 0 && raw <= _maxExactPbsInteger ? raw : null;

final _invalidTaskText = RegExp(r'[\s\x00-\x1f\x7f]');

PbsVerification _snapshotVerification(Object? raw) {
  if (raw == null) return PbsVerification.notReported;
  if (raw is! Map) return PbsVerification.unrecognized;
  final upid = raw['upid'];
  if (upid is! String ||
      upid.length <= 6 ||
      upid.length > 512 ||
      !upid.startsWith('UPID:') ||
      !upid.endsWith(':') ||
      upid.contains(_invalidTaskText)) {
    return PbsVerification.unrecognized;
  }
  return switch (raw['state']) {
    'ok' => PbsVerification.passed,
    'failed' => PbsVerification.failed,
    _ => PbsVerification.unrecognized,
  };
}

enum PbsStorageBackend { filesystem, s3, unconfirmed }

typedef PbsLocalCapacity = ({int total, int used, int available});
typedef PbsS3Traffic = ({
  int downloaded,
  int uploaded,
  int gets,
  int posts,
  int puts,
  int heads,
  int deletes,
});
typedef PbsStorageMetrics = ({
  PbsStorageBackend backend,
  PbsLocalCapacity? capacity,
  PbsS3Traffic? traffic,
});

PbsStorageMetrics _storageMetrics(Object? data, String selected) {
  // The actual status response has no store field. Bind it to the exact
  // request; never accept a contradictory identity if an extra is present.
  if (data is! Map ||
      (data.containsKey('store') && data['store'] != selected)) {
    throw const PbsFailure(PbsFailureKind.invalid);
  }
  final backend = switch (data['backend-type']) {
    'filesystem' => PbsStorageBackend.filesystem,
    's3' => PbsStorageBackend.s3,
    _ => PbsStorageBackend.unconfirmed,
  };
  final total = _boundedPbsInteger(data['total']);
  final used = _boundedPbsInteger(data['used']);
  final avail = _boundedPbsInteger(data['avail']);
  // PBS deliberately returns 0/0/0 for some restricted reads. Available
  // may legitimately be zero on an observable filesystem. Reserved blocks
  // mean available need not equal total minus used.
  final PbsLocalCapacity? capacity =
      backend != PbsStorageBackend.unconfirmed &&
          total != null &&
          total > 0 &&
          used != null &&
          avail != null &&
          used <= total &&
          avail <= total - used
      ? (total: total, used: used, available: avail)
      : null;
  // The server can attach store-wide S3 counters even when it withholds
  // local filesystem statistics. Do not expose that broader activity.
  final traffic = backend == PbsStorageBackend.s3 && capacity != null
      ? _s3Traffic(data['s3-statistics'])
      : null;
  return (backend: backend, capacity: capacity, traffic: traffic);
}

PbsS3Traffic? _s3Traffic(Object? value) {
  if (value is! Map) return null;
  final downloaded = _boundedPbsInteger(value['downloaded']);
  final uploaded = _boundedPbsInteger(value['uploaded']);
  final gets = _boundedPbsInteger(value['get']);
  final posts = _boundedPbsInteger(value['post']);
  final puts = _boundedPbsInteger(value['put']);
  final heads = _boundedPbsInteger(value['head']);
  final deletes = _boundedPbsInteger(value['delete']);
  if (downloaded == null ||
      uploaded == null ||
      gets == null ||
      posts == null ||
      puts == null ||
      heads == null ||
      deletes == null) {
    return null;
  }
  return (
    downloaded: downloaded,
    uploaded: uploaded,
    gets: gets,
    posts: posts,
    puts: puts,
    heads: heads,
    deletes: deletes,
  );
}

enum PbsJobOutcome { completed, warnings, other, notReported, unrecognized }

typedef PbsJobReport = ({
  PbsJobOutcome outcome,
  DateTime? endedAt,
  DateTime? nextAt,
  bool incomplete,
});

typedef PbsGarbageCollectionStatus = PbsJobReport;

typedef PbsVerificationJob = ({
  String id,
  String namespace,
  PbsJobReport report,
});

enum PbsSyncDirection { pull, push, unconfirmed }

typedef PbsSyncJob = ({
  String id,
  String namespace,
  PbsSyncDirection direction,
  PbsJobReport report,
});

enum PbsPruneScheduling { enabled, disabled, unconfirmed }

typedef PbsPruneJob = ({
  String id,
  String namespace,
  PbsPruneScheduling scheduling,
  PbsPruneRules rules,
  PbsJobReport report,
});

// PBS omits a false disable flag. A contradictory or malformed scheduler
// reply must not advertise a next run. Do not retain schedule text.
PbsPruneScheduling _pruneScheduling(Map row) {
  if (row['disable'] == true) return PbsPruneScheduling.disabled;
  if (row.containsKey('disable') && row['disable'] != false) {
    return PbsPruneScheduling.unconfirmed;
  }
  final schedule = row['schedule'];
  return schedule is String &&
          schedule.isNotEmpty &&
          schedule.length <= 256 &&
          schedule == schedule.trim() &&
          !_jobControlText.hasMatch(schedule)
      ? PbsPruneScheduling.enabled
      : PbsPruneScheduling.unconfirmed;
}

// These fields are scheduler observations, not a live job check.
// Ignore counters, configuration text, UPIDs and raw result/error strings.
PbsJobReport _jobReport(Map data, {bool allowNext = true}) {
  DateTime? timestamp(Object? value) =>
      value is int && value > 0 && value <= 253402300799
      ? DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true)
      : null;

  final endedAt = timestamp(data['last-run-endtime']);
  var nextAt = allowNext ? timestamp(data['next-run']) : null;
  if (endedAt != null && nextAt != null && !nextAt.isAfter(endedAt)) {
    nextAt = null;
  }
  final state = data['last-run-state'];
  final outcome = switch (state) {
    null => PbsJobOutcome.notReported,
    String text
        when endedAt != null &&
            text.isNotEmpty &&
            text.length <= 512 &&
            text == text.trim() &&
            !_jobControlText.hasMatch(text) =>
      switch (text) {
        'OK' => PbsJobOutcome.completed,
        'unknown' => PbsJobOutcome.unrecognized,
        _ when _jobWarnings.hasMatch(text) => PbsJobOutcome.warnings,
        _ when text.startsWith('WARNINGS:') => PbsJobOutcome.unrecognized,
        _ => PbsJobOutcome.other,
      },
    _ => PbsJobOutcome.unrecognized,
  };
  return (
    outcome: outcome,
    endedAt: endedAt,
    nextAt: nextAt,
    incomplete:
        outcome == PbsJobOutcome.unrecognized ||
        (data['last-run-endtime'] != null && endedAt == null) ||
        (endedAt != null && state == null) ||
        (data['next-run'] != null && nextAt == null),
  );
}

final _jobWarnings = RegExp(r'^WARNINGS: [0-9]{1,10}$');
final _jobControlText = RegExp(r'[\x00-\x1f\x7f]');

abstract interface class PbsBrowserGateway {
  Future<({String version, PbsRows<String> stores})> open();
  Future<PbsRows<String>> namespaces(String datastore);
  Future<PbsStorageMetrics> storageMetrics(String datastore);
  Future<PbsUsageHistory> usageHistory(String datastore);
  Future<PbsGarbageCollectionStatus> garbageCollectionStatus(String datastore);
  Future<PbsRows<PbsVerificationJob>> verificationJobs(String datastore);
  Future<PbsRows<PbsPruneJob>> pruneJobs(String datastore);
  Future<PbsRows<PbsSyncJob>> syncJobs(String datastore);
  Future<PbsRows<PbsGroup>> groups(String datastore, String namespace);
  Future<PbsSnapshotRows> snapshots(
    String datastore,
    String namespace,
    PbsGroup group,
  );
  void cancelPendingRead();
  void close();
}

typedef PbsGatewayFactory = PbsBrowserGateway Function(PbsConnection);

class DioPbsBrowserGateway implements PbsBrowserGateway {
  DioPbsBrowserGateway(PbsConnection connection, {HttpClientAdapter? adapter})
    : _origin = connection.origin,
      _auth = connection._authorization,
      _http = Dio(BaseOptions(connectTimeout: const Duration(seconds: 8))) {
    if (adapter != null) _http.httpClientAdapter = adapter;
  }

  final Uri _origin;
  final Dio _http;
  String? _auth;
  CancelToken _cancel = CancelToken();
  bool _ready = false;
  Set<String> _visibleDatastores = const {};

  @override
  Future<({String version, PbsRows<String> stores})> open() async {
    _ready = false;
    _visibleDatastores = const {};
    // Reopening replaces the whole preview, including any pending reads.
    cancelPendingRead();
    final cancel = _cancel;
    final data = await _get(['version'], authenticated: false, token: cancel);
    final version = data is Map ? data['version'] : null;
    if (version is! String ||
        version.length > 32 ||
        !_reviewedVersion.hasMatch(version)) {
      throw const PbsFailure(PbsFailureKind.unsupported);
    }
    final stores = _rows(
      await _get(['admin', 'datastore'], token: cancel),
      (row) => _safeId(row['store'], 32),
      (store) => store,
    );
    if (cancel.isCancelled) throw const PbsFailure(PbsFailureKind.expired);
    _visibleDatastores = Set.unmodifiable(stores.items);
    _ready = true;
    return (version: version, stores: stores);
  }

  void _assertReady() {
    if (!_ready || _auth == null) {
      throw const PbsFailure(PbsFailureKind.expired);
    }
  }

  @override
  Future<PbsRows<String>> namespaces(String datastore) async {
    final selected = _validatedVisibleStore(datastore);
    return _rows(
      await _get(['admin', 'datastore', selected, 'namespace']),
      (row) => _namespace(row['ns']),
      (ns) => ns,
    );
  }

  String _validatedVisibleStore(String datastore) {
    _assertReady();
    final selected = _validatedStore(datastore);
    if (!_visibleDatastores.contains(selected)) {
      throw const PbsFailure(PbsFailureKind.invalid);
    }
    return selected;
  }

  @override
  Future<PbsUsageHistory> usageHistory(String datastore) async {
    final selected = _validatedVisibleStore(datastore);
    return PbsUsageHistory.fromRows(
      await _get(
        ['admin', 'datastore', selected, 'rrd'],
        query: {'timeframe': 'week', 'cf': 'AVERAGE'},
      ),
      store: selected,
    );
  }

  @override
  Future<PbsStorageMetrics> storageMetrics(String datastore) async {
    final selected = _validatedVisibleStore(datastore);
    // Leave verbose off: no snapshot enumeration, GC lookup or extra calls.
    return _storageMetrics(
      await _get(['admin', 'datastore', selected, 'status']),
      selected,
    );
  }

  @override
  Future<PbsGarbageCollectionStatus> garbageCollectionStatus(
    String datastore,
  ) async {
    final selected = _validatedVisibleStore(datastore);
    final data = await _get(['admin', 'datastore', selected, 'gc']);
    if (data is! Map || data['store'] != selected) {
      throw const PbsFailure(PbsFailureKind.invalid);
    }
    return _jobReport(data);
  }

  @override
  Future<PbsRows<PbsVerificationJob>> verificationJobs(String datastore) async {
    final selected = _validatedVisibleStore(datastore);
    return _scopedJobs(
      await _get(['admin', 'verify'], query: {'store': selected}),
      selected,
      (row, id, namespace) =>
          (id: id, namespace: namespace, report: _jobReport(row)),
    );
  }

  @override
  Future<PbsRows<PbsSyncJob>> syncJobs(String datastore) async {
    final selected = _validatedVisibleStore(datastore);
    // The PBS list defaults to pull only. Keep both directions scoped to
    // the currently visible local datastore; never read remote configs.
    return _scopedJobs(
      await _get(
        ['admin', 'sync'],
        query: {'store': selected, 'sync-direction': 'all'},
      ),
      selected,
      (row, id, namespace) => (
        id: id,
        namespace: namespace,
        // Only an omitted config field has the documented pull default.
        direction: switch (row['sync-direction']) {
          'pull' => PbsSyncDirection.pull,
          'push' => PbsSyncDirection.push,
          null when !row.containsKey('sync-direction') => PbsSyncDirection.pull,
          _ => PbsSyncDirection.unconfirmed,
        },
        report: _jobReport(row),
      ),
    );
  }

  @override
  Future<PbsRows<PbsPruneJob>> pruneJobs(String datastore) async {
    final selected = _validatedVisibleStore(datastore);
    return _scopedJobs(
      await _get(['admin', 'prune'], query: {'store': selected}),
      selected,
      (row, id, namespace) {
        final scheduling = _pruneScheduling(row);
        return (
          id: id,
          namespace: namespace,
          scheduling: scheduling,
          rules: PbsPruneRules.fromRow(row, namespace: namespace),
          report: _jobReport(
            row,
            allowNext: scheduling == PbsPruneScheduling.enabled,
          ),
        );
      },
    );
  }

  @override
  Future<PbsRows<PbsGroup>> groups(String datastore, String namespace) async {
    final selected = _validatedVisibleStore(datastore);
    return _rows(
      await _get([
        'admin',
        'datastore',
        selected,
        'groups',
      ], query: _namespaceQuery(namespace)),
      (row) => _matchesNamespace(row, namespace) ? _group(row) : null,
      (group) => (group.type, group.id),
      onDuplicate: (group) => (type: group.type, id: group.id, count: null),
    );
  }

  @override
  Future<PbsSnapshotRows> snapshots(
    String datastore,
    String namespace,
    PbsGroup group,
  ) async {
    final selected = _validatedVisibleStore(datastore);
    if (!_backupTypes.contains(group.type) || _safeId(group.id, 128) == null) {
      throw const PbsFailure(PbsFailureKind.invalid);
    }
    final disputed = <int>{};
    final result =
        _rows<({PbsSnapshot snapshot, Object? files, bool hasFiles})>(
          await _get(
            ['admin', 'datastore', selected, 'snapshots'],
            query: {
              ..._namespaceQuery(namespace),
              'backup-type': group.type,
              'backup-id': group.id,
            },
          ),
          (row) {
            // PBS normally omits these scope echoes. Never trust a row
            // that explicitly contradicts the path/query, including null.
            if ((row.containsKey('store') && row['store'] != selected) ||
                (row.containsKey('ns') && row['ns'] != namespace) ||
                row['backup-type'] != group.type ||
                row['backup-id'] != group.id) {
              return null;
            }
            final time = row['backup-time'];
            if (time is! int || time < 0 || time > 253402300799) return null;
            final timestamp = DateTime.fromMillisecondsSinceEpoch(
              time * 1000,
              isUtc: true,
            );
            final protected = row['protected'];
            return (
              files: row['files'],
              hasFiles: row.containsKey('files'),
              snapshot: (
                time: timestamp,
                protected: protected is bool ? protected : null,
                verification: _snapshotVerification(row['verification']),
                reportedSizeBytes: _boundedPbsInteger(row['size']),
              ),
            );
          },
          (entry) => entry.snapshot.time,
          onDuplicate: (entry) {
            disputed.add(entry.snapshot.time.microsecondsSinceEpoch);
            return (
              files: null,
              hasFiles: false,
              snapshot: (
                time: entry.snapshot.time,
                protected: null,
                verification: PbsVerification.unrecognized,
                reportedSizeBytes: null,
              ),
            );
          },
        );
    return PbsSnapshotRows(
      items: List.unmodifiable(
        result.items.map((item) => item.snapshot).toList()
          ..sort((a, b) => b.time.compareTo(a.time)),
      ),
      malformed: result.malformed,
      truncated: result.truncated,
      disputedEpochMicros: Set.unmodifiable(disputed),
      reportedContents: Map.unmodifiable({
        for (final entry in result.items)
          if (!disputed.contains(entry.snapshot.time.microsecondsSinceEpoch))
            entry.snapshot.time.microsecondsSinceEpoch:
                PbsSnapshotContents.fromReported(
                  entry.files,
                  present: entry.hasFiles,
                ),
      }),
    );
  }

  Future<Object?> _get(
    List<String> path, {
    Map<String, String>? query,
    bool authenticated = true,
    CancelToken? token,
  }) async {
    final cancel = token ?? _cancel;
    final authorization = _auth;
    if (authorization == null || cancel.isCancelled) {
      throw const PbsFailure(PbsFailureKind.expired);
    }
    final uri = _origin.replace(
      pathSegments: ['api2', 'json', ...path],
      queryParameters: query?.isNotEmpty == true ? query : null,
    );
    try {
      final response = await _http.getUri<ResponseBody>(
        uri,
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          maxRedirects: 0,
          receiveDataWhenStatusError: false,
          receiveTimeout: const Duration(seconds: 12),
          sendTimeout: const Duration(seconds: 8),
          validateStatus: (status) => status == 200,
          headers: {
            HttpHeaders.acceptHeader: 'application/json',
            if (authenticated) HttpHeaders.authorizationHeader: authorization,
          },
        ),
      );
      final stream = response.data?.stream;
      if (stream == null) throw const PbsFailure(PbsFailureKind.invalid);
      final buffer = BytesBuilder(copy: false);
      final elapsed = Stopwatch()..start();
      await for (final bytes in stream.timeout(const Duration(seconds: 12))) {
        if (elapsed.elapsed > const Duration(seconds: 15)) {
          throw const PbsFailure(PbsFailureKind.unavailable);
        }
        if (buffer.length + bytes.length > pbsMaxResponseBytes) {
          throw const PbsFailure(PbsFailureKind.oversized);
        }
        buffer.add(bytes);
      }
      if (cancel.isCancelled) throw const PbsFailure(PbsFailureKind.expired);
      final decoded = jsonDecode(utf8.decode(buffer.takeBytes()));
      if (decoded is! Map || !decoded.containsKey('data')) {
        throw const PbsFailure(PbsFailureKind.invalid);
      }
      return decoded['data'];
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      throw PbsFailure(
        cancel.isCancelled
            ? PbsFailureKind.expired
            : e.type == DioExceptionType.badCertificate ||
                  e.error is TlsException
            ? PbsFailureKind.tls
            : status != null && status >= 300 && status < 400
            ? PbsFailureKind.redirect
            : !authenticated && (status == 401 || status == 403)
            ? PbsFailureKind.versionBlocked
            : switch (status) {
                401 => PbsFailureKind.authentication,
                403 => PbsFailureKind.denied,
                _ => PbsFailureKind.unavailable,
              },
      );
    } on FormatException {
      throw const PbsFailure(PbsFailureKind.invalid);
    } on TimeoutException {
      throw const PbsFailure(PbsFailureKind.unavailable);
    } on SocketException {
      throw const PbsFailure(PbsFailureKind.unavailable);
    }
  }

  @override
  void cancelPendingRead() {
    if (_auth == null) return;
    final previous = _cancel;
    _cancel = CancelToken();
    previous.cancel();
  }

  @override
  void close() {
    _ready = false;
    _visibleDatastores = const {};
    _auth = null;
    _cancel.cancel();
    _http.close(force: true);
  }
}

const _backupTypes = {'vm', 'ct', 'host'};

String? _safeId(Object? value, int maxLength) =>
    value is String &&
        value.length <= maxLength &&
        value == value.trim() &&
        _identifier.hasMatch(value)
    ? value
    : null;

/// The accepted PBS job-ID contract; display projections must use the same bounds.
bool isPbsJobId(String value) =>
    value.length >= 3 && _safeId(value, 32) != null;

String _validatedStore(String value) {
  if (_safeId(value, 32) == null) {
    throw const PbsFailure(PbsFailureKind.invalid);
  }
  return value;
}

String? _namespace(Object? value) {
  if (value is! String || value.length > 263) return null;
  if (value.isEmpty) return '';
  final parts = value.split('/');
  return parts.length <= 8 && parts.every((p) => _safeId(p, 32) != null)
      ? value
      : null;
}

Map<String, String> _namespaceQuery(String value) {
  if (_namespace(value) == null) throw const PbsFailure(PbsFailureKind.invalid);
  return {if (value.isNotEmpty) 'ns': value};
}

bool _matchesNamespace(Map row, String namespace) =>
    row['ns'] == null || row['ns'] == namespace;

PbsGroup? _group(Map row) {
  final type = row['backup-type'];
  final id = _safeId(row['backup-id'], 128);
  if (type is! String || !_backupTypes.contains(type) || id == null) {
    return null;
  }
  final count = row['backup-count'];
  return (type: type, id: id, count: count is int && count >= 0 ? count : null);
}

PbsRows<T> _scopedJobs<T>(
  Object? data,
  String store,
  T Function(Map row, String id, String namespace) parse,
) {
  if (data is! List) throw const PbsFailure(PbsFailureKind.invalid);
  if (data.length > _pbsMaxScannedRows) {
    throw const PbsFailure(PbsFailureKind.oversized);
  }

  final seen = <String>{};
  final jobs = <String, T>{};
  var malformed = 0;
  for (final (index, row) in data.indexed) {
    final id = row is Map ? row['id'] : null;
    if (row is! Map || id is! String || !isPbsJobId(id)) {
      malformed++;
      continue;
    }
    // The job ID is unique across the configuration. A conflicting row in
    // the omitted tail (even if malformed or for another store) cannot
    // leave the displayed copy looking authoritative.
    if (!seen.add(id)) {
      malformed += jobs.remove(id) == null ? 1 : 2;
      continue;
    }
    final namespace = row.containsKey('ns') ? _namespace(row['ns']) : '';
    if (row['store'] != store || namespace == null) {
      malformed++;
      continue;
    }
    if (index < pbsMaxVisibleRows) {
      jobs[id] = parse(row, id, namespace);
    }
  }
  return PbsRows(
    items: List.unmodifiable(jobs.values),
    malformed: malformed,
    truncated: data.length > pbsMaxVisibleRows,
  );
}

PbsRows<T> _rows<T>(
  Object? data,
  T? Function(Map row) parse,
  Object Function(T) key, {
  T Function(T)? onDuplicate,
}) {
  if (data is! List) throw const PbsFailure(PbsFailureKind.invalid);
  if (data.length > _pbsMaxScannedRows) {
    throw const PbsFailure(PbsFailureKind.oversized);
  }
  final values = <Object, T>{};
  var malformed = 0;
  for (var index = 0; index < data.length; index++) {
    final entry = data[index];
    final value = entry is Map ? parse(entry) : null;
    if (value == null) {
      malformed++;
      continue;
    }
    final id = key(value);
    if (values.containsKey(id)) {
      malformed++;
      if (onDuplicate != null) values[id] = onDuplicate(value);
    } else if (index < pbsMaxVisibleRows) {
      // Keep the existing preview bounds, but check every bounded row for
      // conflicting metadata on visible groups and snapshots.
      values[id] = value;
    }
  }
  return PbsRows(
    items: List.unmodifiable(values.values),
    malformed: malformed,
    truncated: data.length > pbsMaxVisibleRows,
  );
}
