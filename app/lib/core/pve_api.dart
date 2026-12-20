import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'backup_schedule.dart';
import 'ceph_inventory.dart';
import 'ceph_status.dart';
import 'cluster_status.dart';
import 'replication_configuration.dart';
import 'datacenter_firewall.dart';
import 'guest_filesystems.dart';
import 'guest_firewall.dart';
import 'guest_network.dart';
import 'guest_os.dart';
import 'guest_notes.dart';
import 'ha_status.dart';
import 'models.dart';
import 'node_certificates.dart';
import 'node_clock.dart';
import 'node_disks.dart';
import 'node_firewall.dart';
import 'firewall_rules.dart';
import 'node_interfaces.dart';
import 'node_services.dart';
import 'node_versions.dart';
import 'restore_archive_config.dart';
import 'sdn_inventory.dart';
import 'storage_content.dart';
import 'task_audit.dart';
import 'task_temporal_context.dart' show workerProcessClaim;
import 'zfs_pools.dart';

abstract class ZfsPoolGateway {
  Future<ZfsPoolList> zfsPools(String node);
}

abstract class ReplicationConfigurationGateway {
  Future<ReplicationConfiguration> replicationConfiguration();
}

abstract class SdnInventoryGateway {
  Future<SdnInventoryList> sdnInventoryList(
    SdnListKind kind, {
    SdnViewMode mode = SdnViewMode.running,
  });
}

abstract class NodeCertificatesGateway {
  Future<NodeCertificates> nodeCertificates(String node);
}

abstract class NodeDisksGateway {
  Future<NodeDisks> nodeDisks(String node);
}

abstract class NodeInterfacesGateway {
  Future<NodeInterfaces> nodeInterfaces(String node);
}

abstract class StorageContentGateway {
  Future<StorageContent> storageContent(
    StoragePool storage,
    StorageContentKind kind,
  );
}

abstract class DatacenterFirewallGateway {
  Future<DatacenterFirewall> datacenterFirewall();
}

abstract class DatacenterFirewallRulesGateway {
  Future<FirewallRules> datacenterFirewallRules();
}

abstract class NodeFirewallRulesGateway {
  Future<FirewallRules> nodeFirewallRules(String node);
}

abstract class NodeFirewallGateway {
  Future<NodeFirewall> nodeFirewall(String node);
}

abstract class NodeClockGateway {
  Future<NodeClock> nodeClock(String node);
}

abstract class NodeVersionsGateway {
  Future<NodeVersions> nodeVersions(String node);
}

abstract class NodeServicesGateway {
  Future<NodeServices> nodeServices(String node);
}

abstract class CephInventoryGateway {
  Future<CephInventory<CephPool>> cephPools(String node);
  Future<CephInventory<CephOsd>> cephOsds(String node);
}

abstract class CephStatusGateway {
  Future<CephStatusObservation> cephStatus();
}

abstract class HaStatusGateway {
  Future<HaStatusObservation> haStatus();
}

abstract class ClusterStatusGateway {
  Future<ClusterStatusObservation> clusterStatus();
}

abstract class BackupScheduleGateway {
  Future<BackupScheduleInventory> backupSchedules();
  Future<BackupScheduleCoverage> backupScheduleCoverage(BackupSchedule job);
  Future<BackupJobGapReport> backupJobGaps();
}

abstract class GuestOsGateway {
  Future<GuestOsReport> guestOs(Guest guest);
}

abstract class GuestFilesystemGateway {
  Future<GuestFilesystemInventory> guestFilesystems(Guest guest);
}

abstract class GuestNetworkGateway {
  Future<GuestNetworkInventory> guestNetworkAddresses(Guest guest);
}

abstract class GuestFirewallRulesGateway {
  Future<FirewallRules> guestFirewallRules(Guest guest);
}

abstract class GuestFirewallGateway {
  Future<GuestFirewall> guestFirewall(Guest guest);
}

abstract class GuestNotesGateway {
  Future<GuestNotes> guestNotes(Guest guest);
}

abstract class GuestPermissionGateway {
  Future<GuestPermissionSnapshot> guestPermissions(Guest guest);
}

abstract class PathPermissionGateway {
  Future<GuestPermissionSnapshot> permissionsForPath(
    String path, {
    bool retryRead = true,
  });
}

abstract class RestoreArchiveConfigGateway {
  Future<RestoreArchiveConfigEvidence> archiveConfiguration(
    GuestBackupArchive archive, {
    required bool Function() isCurrent,
    Future<void>? revoked,
  });
}

enum _ArchiveWireRejection { invalid, oversized }

/// Dio 5.11 subscribes eagerly even for a streamed response. Enforce this
/// operation's budget immediately upstream of Dio's buffering or decoding.
final class _BoundedArchiveAdapter implements HttpClientAdapter {
  _BoundedArchiveAdapter(
    this._transport, {
    required this.ownsTransport,
    required this.canRead,
  });

  final HttpClientAdapter _transport;
  final bool ownsTransport;
  final bool Function() canRead;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final response = await _transport.fetch(
      options,
      requestStream,
      cancelFuture,
    );
    // Let the HTTP client recognize 401/403 without subscribing to their body.
    if (response.statusCode != 200) return response;
    ResponseBody reject(_ArchiveWireRejection reason) {
      // Do not subscribe to the raw stream. Dio owns closing the response;
      // the scoped client's finally block also closes the underlying socket.
      response.stream = Stream<Uint8List>.error(reason);
      return response;
    }

    if (!canRead()) return reject(_ArchiveWireRejection.invalid);
    List<String> header(String name) => [
      for (final entry in response.headers.entries)
        if (entry.key.toLowerCase() == name) ...entry.value,
    ];
    final encoding = header(Headers.contentEncodingHeader);
    final transfer = header(HttpHeaders.transferEncodingHeader);
    final lengths = header(Headers.contentLengthHeader);
    final length =
        lengths.length == 1 && RegExp(r'^[0-9]+$').hasMatch(lengths.single)
        ? int.tryParse(lengths.single)
        : null;
    if ((encoding.isNotEmpty &&
            (encoding.length != 1 ||
                encoding.single.toLowerCase() != 'identity')) ||
        (transfer.isNotEmpty &&
            (transfer.length != 1 ||
                transfer.single.toLowerCase() != 'chunked')) ||
        (lengths.isNotEmpty && (length == null || transfer.isNotEmpty)) ||
        header(HttpHeaders.contentRangeHeader).isNotEmpty) {
      return reject(_ArchiveWireRejection.invalid);
    }
    if (length != null && length > restoreArchiveConfigMaxWireBytes) {
      return reject(_ArchiveWireRejection.oversized);
    }
    final wire = response.stream;
    Stream<Uint8List> boundedWire() async* {
      var total = 0;
      await for (final chunk in wire) {
        if (!canRead()) throw _ArchiveWireRejection.invalid;
        if (chunk.length > restoreArchiveConfigMaxWireBytes - total) {
          throw _ArchiveWireRejection.oversized;
        }
        total += chunk.length;
        if (length != null && total > length) {
          throw _ArchiveWireRejection.invalid;
        }
        if (chunk.isNotEmpty) yield chunk;
      }
      if (length != null && total != length) {
        throw _ArchiveWireRejection.invalid;
      }
    }

    response.stream = boundedWire();
    return response;
  }

  @override
  void close({bool force = false}) {
    if (ownsTransport) _transport.close(force: force);
  }
}

/// JSON object decoders coalesce duplicate keys. Match exactly one literal
/// member first; decode just its JSON string, including valid string escapes.
String _decodeArchiveConfigEnvelope(String envelope) {
  const invalid = FormatException('Unexpected archive configuration response.');
  var cursor = 0;
  void skipWhitespace() {
    while (cursor < envelope.length) {
      final unit = envelope.codeUnitAt(cursor);
      if (unit != 0x20 && unit != 0x09 && unit != 0x0a && unit != 0x0d) break;
      cursor++;
    }
  }

  void expect(String token) {
    skipWhitespace();
    if (!envelope.startsWith(token, cursor)) throw invalid;
    cursor += token.length;
  }

  expect('{');
  expect('"data"');
  expect(':');
  expect('"');
  final start = cursor - 1;
  while (cursor < envelope.length) {
    final unit = envelope.codeUnitAt(cursor++);
    if (unit == 0x5c) {
      cursor++; // Skip the next escaped unit; the scalar decoder validates it.
    } else if (unit == 0x22) {
      final close = cursor;
      expect('}');
      skipWhitespace();
      if (cursor != envelope.length) throw invalid;
      return jsonDecode(envelope.substring(start, close)) as String;
    } else if (unit < 0x20) {
      throw invalid;
    }
  }
  throw invalid;
}

abstract class GuestBackupGateway implements PathPermissionGateway {
  Future<GuestPermissionSnapshot> guestPermissions(Guest guest);
  Future<List<String>> backupStorages(String node);
  Future<String> startGuestBackup(Guest guest, GuestBackupRequest request);
}

abstract class GuestSnapshotCreateGateway {
  Future<GuestPermissionSnapshot> guestPermissions(Guest guest);
  Future<GuestSnapshotInventory> guestSnapshots(Guest guest);
  Future<String> createGuestSnapshot(
    Guest guest,
    GuestSnapshotCreateRequest request,
  );
}

abstract class GuestSnapshotMutationGateway {
  Future<GuestPermissionSnapshot> guestPermissions(Guest guest);
  Future<GuestSnapshotInventory> guestSnapshots(Guest guest);
  Future<String> deleteGuestSnapshot(Guest guest, GuestSnapshot snapshot);
  Future<String> rollbackGuestSnapshot(Guest guest, GuestSnapshot snapshot);
}

abstract class GuestCloneGateway {
  Future<int> nextFreeVmid();
  Future<void> assertVmidAvailable(int vmid);
  Future<GuestPermissionSnapshot> permissionsForVmid(
    int vmid, {
    bool retryRead = true,
  });
  Future<String> cloneTemplate(Guest source, GuestCloneRequest request);
}

abstract class GuestMigrationGateway {
  Future<GuestPermissionSnapshot> guestPermissions(Guest guest);
  Future<GuestMigrationPreflight> migrationPreflight(
    Guest guest,
    String targetNode,
  );
  Future<String> migrateGuest(Guest guest, GuestMigrationRequest request);
}

abstract class GuestDeleteGateway {
  Future<GuestPermissionSnapshot> guestPermissions(Guest guest);
  Future<String> deleteGuest(Guest guest);
}

abstract class GuestCreateGateway {
  Future<int> nextFreeVmid();
  Future<void> assertVmidAvailable(int vmid);
  Future<GuestPermissionSnapshot> permissionsForVmid(
    int vmid, {
    bool retryRead = true,
  });
  Future<String> createQemu(QemuCreateRequest request);
}

abstract class LxcCreateGateway implements PathPermissionGateway {
  Future<int> nextFreeVmid();
  Future<void> assertVmidAvailable(int vmid);
  Future<GuestPermissionSnapshot> permissionsForVmid(
    int vmid, {
    bool retryRead = true,
  });
  Future<LxcCreateOptions> lxcCreateOptions(String node);
  Future<String> createLxc(LxcCreateRequest request);
}

abstract class LxcCreateReviewGateway implements LxcCreateGateway {
  Future<LxcCreateOptions> lxcCreateSelection(
    LxcCreateRequest request, {
    required bool Function() stillCurrent,
  });
}

/// The tracked worker exists locally, but its status reply is not evidence
/// about that exact worker. The operation must remain held.
final class GuestPowerStatusUnverified extends PveFailure {
  const GuestPowerStatusUnverified()
    : super('The power task status did not match the submitted task.');
}

abstract class PveGateway {
  Future<String> version();
  Future<Inventory> inventory();
  Future<ReadCollection<StoragePool>> storageOverview(List<String> nodes);
  Future<ReadCollection<RecentServerTask>> recentTasks(List<String> nodes);
  Future<GuestBackupArchiveInventory> guestBackupArchives(
    Guest guest,
    String storage,
  );
  Future<String> guestStatus(Guest guest);
  Future<String> submit(Guest guest, GuestAction action);
  Future<ServerTaskStatus> taskStatus(TrackedTask task);
  Future<TaskLogResult> taskLog(
    String node,
    String upid, {
    int start = 0,
    bool retryRead = true,
  });
  Future<GuestSnapshotInventory> guestSnapshots(Guest guest);
  Future<GuestConfiguration> guestConfiguration(Guest guest);
  Future<GuestMetricSeries> guestMetrics(
    Guest guest,
    GuestMetricTimeframe timeframe,
  );
  Future<NodeMetricSeries> nodeMetrics(
    String node,
    NodeMetricTimeframe timeframe,
  );
  Future<StorageMetricSeries> storageMetrics(
    StoragePool storage,
    StorageMetricTimeframe timeframe,
  );
  void close();
}

typedef GatewayFactory =
    PveGateway Function(ConnectionProfile profile, ApiCredentials credentials);

/// A new Dio instance is created for each profile; credentials are origin-scoped.
/// Redirects are rejected so Authorization is never forwarded to another host.
class DioPveGateway
    implements
        PveGateway,
        ClusterStatusGateway,
        ReplicationConfigurationGateway,
        HaStatusGateway,
        CephStatusGateway,
        CephInventoryGateway,
        NodeServicesGateway,
        NodeCertificatesGateway,
        NodeDisksGateway,
        NodeInterfacesGateway,
        NodeVersionsGateway,
        NodeClockGateway,
        NodeFirewallGateway,
        NodeFirewallRulesGateway,
        DatacenterFirewallRulesGateway,
        DatacenterFirewallGateway,
        StorageContentGateway,
        SdnInventoryGateway,
        ZfsPoolGateway,
        BackupScheduleGateway,
        GuestPermissionGateway,
        GuestFilesystemGateway,
        GuestOsGateway,
        GuestNetworkGateway,
        GuestNotesGateway,
        GuestFirewallGateway,
        GuestFirewallRulesGateway,
        GuestBackupGateway,
        RestoreArchiveConfigGateway,
        GuestSnapshotCreateGateway,
        GuestSnapshotMutationGateway,
        GuestCloneGateway,
        GuestMigrationGateway,
        GuestDeleteGateway,
        GuestCreateGateway,
        LxcCreateReviewGateway {
  DioPveGateway(
    ConnectionProfile profile,
    ApiCredentials credentials, {
    Dio? http,
    Future<void> Function(Duration)? retryWait,
    Random? retryRandom,
  }) : _http = http ?? Dio(),
       _usesInjectedTransport = http != null,
       _tokenId = credentials.tokenId,
       _strictTls = !profile.allowInvalidCertificates,
       _retryWait = retryWait ?? _defaultRetryWait,
       _retryRandom = retryRandom ?? Random() {
    if (!credentials.isValid) {
      throw const FormatException('Invalid token identifier or secret.');
    }
    // Revalidate even if a profile came from corrupted preferences.
    if (normalizePveEndpoint(profile.endpoint) != profile.endpoint) {
      throw const FormatException('Invalid stored endpoint.');
    }
    if (profile.allowInvalidCertificates) {
      final origin = Uri.parse(profile.endpoint);
      // Never use HttpOverrides: the exception belongs to this profile's
      // client and exact host/port, not other connections or redirects.
      _http.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.badCertificateCallback = (certificate, host, port) =>
              host == origin.host && port == origin.port;
          return client;
        },
      );
    }
    final options = _http.options;
    options.baseUrl = '${profile.endpoint}/api2/json';
    options.connectTimeout = const Duration(seconds: 10);
    options.receiveTimeout = const Duration(seconds: 25);
    options.sendTimeout = const Duration(seconds: 15);
    options.followRedirects = false;
    options.maxRedirects = 0;
    options.headers['Authorization'] = credentials.header;
    options.validateStatus = (status) =>
        status != null && status >= 200 && status < 300;
  }

  final Dio _http;
  final bool _usesInjectedTransport;
  final String _tokenId;
  final bool _strictTls;
  final Future<void> Function(Duration) _retryWait;
  final Random _retryRandom;
  bool _closed = false;

  static Future<void> _defaultRetryWait(Duration delay) =>
      Future<void>.delayed(delay);

  // Only retry idempotent reads on transport timeouts or temporary HTTP
  // failures. Never retry certificate, auth, permission or redirect failures.
  static bool _shouldRetryRead(DioException error) {
    if (error.type == DioExceptionType.badCertificate ||
        error.error is TlsException) {
      return false;
    }
    final status = error.response?.statusCode;
    if (status != null) {
      return status == 408 || status == 429 || (status >= 500 && status <= 599);
    }
    return error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout;
  }

  // Only identify transport failures from typed Dio/Socket errors. Do not
  // display raw OS error text: it can include the server's hostname or IP.
  // An unreachable route is not proof that the Android device is offline.
  static PveTransportFailure? _transportFailure(DioException error) {
    if (error.response != null ||
        error.type == DioExceptionType.badCertificate ||
        error.error is TlsException) {
      return null;
    }
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
        return PveTransportFailure.connectTimeout;
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return PveTransportFailure.responseTimeout;
      case DioExceptionType.connectionError:
      case DioExceptionType.unknown:
        final cause = error.error;
        if (cause is SocketException) {
          final code = cause.osError?.errorCode;
          final detail = cause.message.toLowerCase();
          if (code == -2 ||
              code == -3 ||
              detail.contains('failed host lookup')) {
            return PveTransportFailure.dnsFailure;
          }
          if (code == 101 ||
              code == 113 ||
              detail.contains('network is unreachable') ||
              detail.contains('no route to host')) {
            return PveTransportFailure.networkUnreachable;
          }
          return PveTransportFailure.connectionLost;
        }
        if (error.type == DioExceptionType.connectionError) {
          return PveTransportFailure.connectionLost;
        }
        return null;
      default:
        return null;
    }
  }

  Future<Response<dynamic>> _sendRequest(
    String path, {
    required bool mutation,
    bool deleteMutation = false,
    bool retryRead = true,
    Options? readOptions,
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? mutationData,
  }) async {
    if (_closed) throw const PveFailure('Connection closed.');
    if (mutation) {
      if (deleteMutation) {
        return _http.delete<dynamic>(
          path,
          data: mutationData,
          options: mutationData == null
              ? null
              : Options(contentType: Headers.formUrlEncodedContentType),
        );
      }
      return _http.post<dynamic>(
        path,
        data: mutationData,
        options: mutationData == null
            ? null
            : Options(contentType: Headers.formUrlEncodedContentType),
      );
    }

    // At most three GET attempts, with a bounded exponential backoff + jitter.
    // A closed profile gateway must not issue a delayed follow-up request.
    for (var attempt = 0; ; attempt++) {
      if (_closed) throw const PveFailure('Connection closed.');
      try {
        return await _http.get<dynamic>(
          path,
          queryParameters: queryParameters,
          options: readOptions,
        );
      } on DioException catch (error) {
        if (_closed || !retryRead || attempt >= 2 || !_shouldRetryRead(error)) {
          rethrow;
        }
        await _retryWait(
          Duration(
            milliseconds: 200 * (1 << attempt) + _retryRandom.nextInt(100),
          ),
        );
      }
    }
  }

  static String _segment(String value) => Uri.encodeComponent(value);

  /// An explicitly selected archive only. Stream and cap bytes BEFORE JSON
  /// decoding, and never pass any raw body or diagnostic text to callers.
  @override
  Future<RestoreArchiveConfigEvidence> archiveConfiguration(
    GuestBackupArchive archive, {
    required bool Function() isCurrent,
    Future<void>? revoked,
  }) async {
    const expired = PveFailure('Archive configuration review expired.');
    const unavailable = PveFailure('Archive configuration was not available.');
    const oversized = PveFailure(
      'Archive configuration exceeds the review limit.',
    );
    if (_closed || !isCurrent()) throw expired;
    if (!_strictTls || !supportsRestoreArchiveConfig(archive)) {
      throw unavailable;
    }
    const timeLimit = Duration(seconds: 15);
    final cancel = CancelToken();
    final elapsed = Stopwatch()..start();
    final injected = _usesInjectedTransport ? _http.httpClientAdapter : null;
    // A one-shot client with no transparent decompression or shared I/O.
    // The validated origin and token are identical to the active gateway.
    final archiveHttp =
        Dio(
            BaseOptions(
              baseUrl: _http.options.baseUrl,
              headers: {
                HttpHeaders.authorizationHeader:
                    _http.options.headers['Authorization'],
                HttpHeaders.acceptEncodingHeader: 'identity',
              },
              connectTimeout: const Duration(seconds: 10),
            ),
          )
          ..httpClientAdapter = _BoundedArchiveAdapter(
            injected ??
                IOHttpClientAdapter(
                  createHttpClient: () => HttpClient()..autoUncompress = false,
                ),
            ownsTransport: injected == null,
            canRead: () =>
                !_closed &&
                !cancel.isCancelled &&
                isCurrent() &&
                elapsed.elapsed < timeLimit,
          );
    if (revoked != null) unawaited(revoked.then((_) => cancel.cancel()));
    final deadline = Timer(timeLimit, cancel.cancel);
    try {
      final response = await archiveHttp.get<ResponseBody>(
        '/nodes/${_segment(archive.node)}/vzdump/extractconfig',
        queryParameters: {'volume': archive.volid},
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          receiveDataWhenStatusError: false,
          followRedirects: false,
          maxRedirects: 0,
          receiveTimeout: const Duration(seconds: 10),
          validateStatus: (status) => status == 200,
        ),
      );
      if (_closed || !isCurrent()) throw expired;
      final stream = response.data?.stream;
      if (stream == null) throw unavailable;
      final buffer = BytesBuilder();
      await for (final bytes in stream.timeout(const Duration(seconds: 10))) {
        if (_closed || !isCurrent()) throw expired;
        if (elapsed.elapsed >= timeLimit) throw unavailable;
        if (bytes.length > restoreArchiveConfigMaxWireBytes - buffer.length) {
          throw oversized;
        }
        buffer.add(bytes);
      }
      if (_closed || !isCurrent()) throw expired;
      if (cancel.isCancelled || elapsed.elapsed >= timeLimit) {
        throw unavailable;
      }
      return RestoreArchiveConfigEvidence.parse(
        _decodeArchiveConfigEnvelope(utf8.decode(buffer.takeBytes())),
        kind: archive.kind,
      );
    } on DioException catch (error) {
      if (_closed || !isCurrent()) throw expired;
      if (error.error == _ArchiveWireRejection.oversized) throw oversized;
      throw switch (error.response?.statusCode) {
        401 => const PveFailure('Authentication was rejected.', status: 401),
        403 => const PveFailure(
          'Archive configuration access was denied.',
          status: 403,
        ),
        _ => unavailable,
      };
    } on _ArchiveWireRejection catch (error) {
      throw error == _ArchiveWireRejection.oversized ? oversized : unavailable;
    } catch (error) {
      if (identical(error, oversized)) throw oversized;
      if (!identical(error, expired) && !_closed && isCurrent()) {
        throw unavailable;
      }
      throw expired;
    } finally {
      deadline.cancel();
      cancel.cancel();
      archiveHttp.close(force: true);
    }
  }

  Future<dynamic> _request(
    String path, {
    bool mutation = false,
    bool deleteMutation = false,
    bool retryRead = true,
    bool classifyGuestAgent = false,
    PveFailure? malformedResponseFailure,
    Map<String, dynamic>? queryParameters,
    Object? Function(Map<Object?, Object?> envelope)? projectEnvelope,
    Map<String, dynamic>? mutationData,
  }) async {
    try {
      final response = await _sendRequest(
        path,
        mutation: mutation,
        deleteMutation: deleteMutation,
        retryRead: retryRead,
        // A non-success status is independent of its error body. With a
        // scoped strict parser, malformed error JSON must not mask a 401
        // or turn a temporary HTTP error into a decoding failure.
        readOptions: malformedResponseFailure == null
            ? null
            : Options(receiveDataWhenStatusError: false),
        queryParameters: queryParameters,
        mutationData: mutationData,
      );
      final raw = response.data;
      if (raw is! Map || !raw.containsKey('data')) {
        throw malformedResponseFailure ??
            PveFailure(
              mutation
                  ? 'Unexpected Proxmox API response. The action outcome is unknown; inspect server tasks before retrying.'
                  : 'Unexpected Proxmox API response.',
              mayHaveExecuted: mutation,
            );
      }
      return projectEnvelope == null ? raw['data'] : projectEnvelope(raw);
    } on DioException catch (e) {
      if (malformedResponseFailure != null &&
          e.response == null &&
          e.error is FormatException) {
        // Dio wraps JSON transformation errors without a response.
        // Never copy the parser error or its response text into a failure.
        throw malformedResponseFailure;
      }
      final response = e.response;
      final code = response?.statusCode;
      if (classifyGuestAgent && code == 500) {
        final body = response?.data;
        const confirmedAgentErrors = {
          'QEMU guest agent is not running',
          'QEMU guest agent is not configured',
        };
        if (confirmedAgentErrors.contains(response?.statusMessage?.trim()) ||
            (body is Map && confirmedAgentErrors.contains(body['message']))) {
          throw const GuestNetworkAgentUnavailable();
        }
      }
      final unknown =
          mutation &&
          (e.type == DioExceptionType.connectionError ||
              e.type == DioExceptionType.connectionTimeout ||
              e.type == DioExceptionType.receiveTimeout ||
              e.type == DioExceptionType.sendTimeout ||
              e.type == DioExceptionType.unknown ||
              e.type == DioExceptionType.cancel ||
              code == 408 ||
              (code != null && (code >= 500 || (code >= 300 && code < 400))));
      final transportFailure = _transportFailure(e);
      final message =
          e.type == DioExceptionType.badCertificate || e.error is TlsException
          ? 'TLS certificate validation failed. Verify the server hostname, certificate validity, and trusted CA. A trusted certificate is recommended.'
          : switch (code) {
              401 => 'Authentication failed. Check or rotate your API token.',
              403 => 'Permission denied by Proxmox. Check token ACLs.',
              404 => 'Resource not found. It may have moved or been removed.',
              null =>
                unknown
                    ? 'Connection lost. The action may have executed; inspect server tasks before retrying.'
                    : switch (transportFailure) {
                        PveTransportFailure.dnsFailure =>
                          'DNS lookup failed. Check the server address and DNS or VPN settings.',
                        PveTransportFailure.networkUnreachable =>
                          'Network unavailable to the server. Check Wi-Fi, mobile data, and VPN.',
                        PveTransportFailure.connectTimeout =>
                          'Connection timed out. Check the server, network, or VPN.',
                        PveTransportFailure.responseTimeout =>
                          'Server response timed out. Check connectivity and refresh.',
                        PveTransportFailure.connectionLost =>
                          'Could not connect to Proxmox. Check the server, network, or VPN.',
                        null =>
                          'Could not reach this Proxmox server. Check network, VPN, and certificate trust.',
                      },
              _ =>
                code >= 300 && code < 400
                    ? 'The server tried to redirect the request. Redirects are blocked for security.${unknown ? ' The action outcome is unknown; inspect server tasks before retrying.' : ''}'
                    : unknown
                    ? 'Server error; the action outcome is unknown. Inspect server tasks before retrying.'
                    : 'Proxmox request failed (HTTP $code).',
            };
      throw PveFailure(
        message,
        status: code,
        mayHaveExecuted: unknown,
        transportFailure: transportFailure,
      );
    }
  }

  @override
  Future<ZfsPoolList> zfsPools(String node) async {
    if (!ZfsPoolList.isNodeName(node)) {
      throw const PveFailure('Invalid node name.');
    }
    final response = await _request(
      '/nodes/${Uri.encodeComponent(node)}/disks/zfs',
    );
    if (response is! List) {
      throw const PveFailure('Proxmox returned an invalid ZFS pool list.');
    }
    return ZfsPoolList.fromRows(response);
  }

  @override
  Future<ReplicationConfiguration> replicationConfiguration() async {
    // Node replication status is a different handler and can modify configuration.
    const invalid = PveFailure(
      'Proxmox returned an invalid replication configuration.',
    );
    final rows = await _request(
      '/cluster/replication',
      retryRead: false,
      malformedResponseFailure: invalid,
    );
    if (rows is! List) {
      throw invalid;
    }
    return ReplicationConfiguration.fromRows(rows);
  }

  @override
  Future<SdnInventoryList> sdnInventoryList(
    SdnListKind kind, {
    SdnViewMode mode = SdnViewMode.running,
  }) async {
    final path = switch (kind) {
      SdnListKind.zones => '/cluster/sdn/zones',
      SdnListKind.vnets => '/cluster/sdn/vnets',
    };
    final response = await _request(path, queryParameters: {mode.name: 1});
    if (response is! List) {
      throw const PveFailure('Proxmox returned an invalid SDN list.');
    }
    return SdnInventoryList.fromRows(kind, response, mode: mode);
  }

  @override
  Future<NodeInterfaces> nodeInterfaces(String node) async {
    if (!NodeInterfaces.isNodeName(node)) {
      throw const PveFailure('Invalid node name for network inventory.');
    }
    return await _request(
      '/nodes/${Uri.encodeComponent(node)}/network',
      projectEnvelope: (envelope) {
        final rows = envelope['data'];
        if (rows is! List) {
          throw const PveFailure('Proxmox returned an invalid network list.');
        }
        final changes = switch (envelope['changes']) {
          null || '' => NodeNetworkChanges.notReported,
          String() => NodeNetworkChanges.pending,
          _ => NodeNetworkChanges.unknown,
        };
        return NodeInterfaces.fromRows(rows, changes: changes);
      },
    );
  }

  @override
  Future<StorageContent> storageContent(
    StoragePool storage,
    StorageContentKind kind,
  ) async {
    if (!StorageContent.validLocation(storage.node, storage.id) ||
        !storage.contentTypes.contains(kind.content)) {
      throw const PveFailure('Invalid storage or content type.');
    }
    final response = await _request(
      '/nodes/${_segment(storage.node)}/storage/${_segment(storage.id)}/content',
      queryParameters: {'content': kind.content},
    );
    if (response is! List) {
      throw const PveFailure(
        'Proxmox returned an invalid storage content list.',
      );
    }
    return StorageContent.fromRows(response, storage: storage.id, kind: kind);
  }

  @override
  Future<DatacenterFirewall> datacenterFirewall() async {
    final response = await _request('/cluster/firewall/options');
    if (response is! Map<String, dynamic>) {
      throw const PveFailure(
        'Proxmox returned invalid datacenter firewall settings.',
      );
    }
    return DatacenterFirewall.fromOptions(response);
  }

  @override
  Future<NodeFirewall> nodeFirewall(String node) async {
    if (!NodeFirewall.isNodeName(node)) {
      throw const PveFailure('Invalid node name for firewall settings.');
    }
    final response = await _request(
      '/nodes/${Uri.encodeComponent(node)}/firewall/options',
    );
    if (response is! Map<String, dynamic>) {
      throw const PveFailure('Proxmox returned invalid firewall settings.');
    }
    return NodeFirewall.fromOptions(response);
  }

  @override
  Future<FirewallRules> nodeFirewallRules(String node) async {
    if (!Node.canFavoriteName(node)) {
      throw const PveFailure('Invalid node name for firewall rules.');
    }
    return _readFirewallRules('/nodes/${_segment(node)}/firewall/rules');
  }

  @override
  Future<FirewallRules> datacenterFirewallRules() =>
      _readFirewallRules('/cluster/firewall/rules');

  Future<FirewallRules> _readFirewallRules(String path) async {
    final response = await _request(path, retryRead: false);
    if (response is! List) {
      throw const PveFailure('Proxmox returned an invalid firewall rule list.');
    }
    return FirewallRules.fromRows(response);
  }

  @override
  Future<NodeClock> nodeClock(String node) async {
    if (!NodeClock.isNodeName(node)) {
      throw const PveFailure('Invalid node name for clock readings.');
    }
    final response = await _request(
      '/nodes/${Uri.encodeComponent(node)}/time',
      retryRead: false,
    );
    if (response is! Map<String, dynamic>) {
      throw const PveFailure('Proxmox returned an invalid clock reading.');
    }
    return NodeClock.fromApi(response);
  }

  @override
  Future<NodeVersions> nodeVersions(String node) async {
    if (!NodeVersions.isNodeName(node)) {
      throw const PveFailure('Invalid node name for package inventory.');
    }
    final response = await _request(
      '/nodes/${Uri.encodeComponent(node)}/apt/versions',
    );
    if (response is! List) {
      throw const PveFailure('Proxmox returned an invalid package list.');
    }
    return NodeVersions.fromRows(response);
  }

  @override
  Future<NodeDisks> nodeDisks(String node) async {
    if (!NodeDisks.isNodeName(node)) {
      throw const PveFailure('Invalid node name for disk inventory.');
    }
    final response = await _request(
      '/nodes/${Uri.encodeComponent(node)}/disks/list',
      queryParameters: const {'skipsmart': 1, 'include-partitions': 0},
    );
    if (response is! List) {
      throw const PveFailure('Proxmox returned an invalid disk list.');
    }
    return NodeDisks.fromRows(response);
  }

  @override
  Future<NodeCertificates> nodeCertificates(String node) async {
    if (!NodeCertificates.isNodeName(node)) {
      throw const PveFailure('Invalid node name for certificate inventory.');
    }
    final response = await _request(
      '/nodes/${Uri.encodeComponent(node)}/certificates/info',
    );
    if (response is! List) {
      throw const PveFailure('Proxmox returned an invalid certificate list.');
    }
    return NodeCertificates.fromRows(response);
  }

  @override
  Future<NodeServices> nodeServices(String node) async {
    if (!NodeServices.isNodeName(node)) {
      throw const PveFailure('Invalid node name for service status.');
    }
    final response = await _request(
      '/nodes/${Uri.encodeComponent(node)}/services',
    );
    if (response is! List) {
      throw const PveFailure('Proxmox returned an invalid service list.');
    }
    return NodeServices.fromRows(response);
  }

  Future<dynamic> _readCephInventory(String node, CephInventoryKind kind) {
    if (!CephInventory.isNodeName(node)) {
      throw const PveFailure('Invalid node name for Ceph inventory.');
    }
    final resource = kind == CephInventoryKind.pools ? 'pool' : 'osd';
    return _request('/nodes/${Uri.encodeComponent(node)}/ceph/$resource');
  }

  @override
  Future<CephInventory<CephPool>> cephPools(String node) async {
    final response = await _readCephInventory(node, CephInventoryKind.pools);
    if (response is! List) {
      throw const PveFailure('Proxmox returned an invalid Ceph pool list.');
    }
    return CephInventory.readPools(response);
  }

  @override
  Future<CephInventory<CephOsd>> cephOsds(String node) async {
    final response = await _readCephInventory(node, CephInventoryKind.osds);
    final root = response is Map ? response['root'] : null;
    final children = root is Map ? root['children'] : null;
    if (children is! List) {
      throw const PveFailure('Proxmox returned an invalid Ceph OSD tree.');
    }
    return CephInventory.readOsds(children);
  }

  @override
  Future<CephStatusObservation> cephStatus() async {
    final response = await _request('/cluster/ceph/status');
    if (response is! Map) {
      throw const PveFailure('Proxmox returned invalid Ceph status.');
    }
    return CephStatusObservation.fromMap(response);
  }

  @override
  Future<HaStatusObservation> haStatus() async {
    final response = await _request('/cluster/ha/status/current');
    if (response is! List) {
      throw const PveFailure('Proxmox returned invalid HA status.');
    }
    return HaStatusObservation.fromRows(response);
  }

  @override
  Future<ClusterStatusObservation> clusterStatus() async {
    final response = await _request('/cluster/status');
    if (response is! List) {
      throw const PveFailure('Proxmox returned invalid cluster status.');
    }
    return ClusterStatusObservation.fromRows(response);
  }

  @override
  Future<BackupScheduleInventory> backupSchedules() async {
    final raw = await _request('/cluster/backup');
    if (raw is! List) {
      throw const PveFailure(
        'Proxmox returned an invalid backup schedule list.',
      );
    }
    return BackupScheduleInventory.fromRows(
      raw,
      fetchedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<BackupScheduleCoverage> backupScheduleCoverage(
    BackupSchedule job,
  ) async {
    final response = await _request(
      '/cluster/backup/${_segment(job.id)}/included_volumes',
    );
    if (response is! Map || response['children'] is! List) {
      throw const PveFailure('Proxmox returned invalid backup inclusion data.');
    }
    return BackupScheduleCoverage.fromRows(response['children'] as List);
  }

  @override
  Future<BackupJobGapReport> backupJobGaps() async {
    final response = await _request('/cluster/backup-info/not-backed-up');
    if (response is! List) {
      throw const PveFailure(
        'Proxmox returned invalid backup job membership data.',
      );
    }
    return BackupJobGapReport.fromRows(response);
  }

  @override
  Future<String> version() async {
    final value = await _request('/version');
    if (value is! Map) {
      throw const PveFailure('Unexpected server version response.');
    }
    final version = asText(value['version']);
    if (version == null) {
      throw const PveFailure('Server did not provide a version.');
    }
    try {
      return normalizeServerVersion(version);
    } on FormatException {
      throw const PveFailure('Server returned an invalid version.');
    }
  }

  @override
  Future<Inventory> inventory() async {
    final value = await _request('/cluster/resources');
    if (value is! List) {
      throw const PveFailure('Unexpected cluster resources response.');
    }
    return Inventory.fromResources(value);
  }

  static ReadCollection<StoragePool> _nodeStorageRows(
    List<dynamic> raw,
    String node,
  ) {
    var malformed = 0;
    final byId = <String, StoragePool>{};
    final seen = <String>{};
    for (final entry in raw) {
      final rawId = entry is Map ? entry['storage'] : null;
      final id = rawId is String ? rawId.trim() : '';
      if (entry is! Map || id.isEmpty) {
        malformed++;
        continue;
      }
      // Claim recognizable IDs even on malformed peers; keeping one
      // copy would make an ambiguous pool look uniquely observed.
      if (!seen.add(id)) {
        malformed += byId.remove(id) == null ? 1 : 2;
        continue;
      }
      if (rawId != id || (entry['node'] != null && entry['node'] != node)) {
        malformed++;
        continue;
      }
      try {
        byId[id] = StoragePool.fromApi(
          Map<String, dynamic>.from(entry),
          node: node,
        );
      } on FormatException {
        malformed++;
      } on TypeError {
        malformed++;
      }
    }
    return ReadCollection(
      values: byId.values.toList(),
      malformedRecords: malformed,
    );
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    final values = <StoragePool>[];
    var denied = 0;
    var failed = 0;
    var malformed = 0;
    for (final node in nodes.toSet()) {
      try {
        final raw = await _request('/nodes/${_segment(node)}/storage');
        if (raw is! List) {
          failed++;
          continue;
        }
        final rows = _nodeStorageRows(raw, node);
        values.addAll(rows.values);
        malformed += rows.malformedRecords;
      } on PveFailure catch (error) {
        if (error.status == 401) rethrow;
        if (error.status == 403) {
          denied++;
        } else {
          failed++;
        }
      }
    }
    values.sort((a, b) {
      final nodeOrder = a.node.compareTo(b.node);
      return nodeOrder == 0 ? a.id.compareTo(b.id) : nodeOrder;
    });
    return ReadCollection(
      values: values,
      permissionDeniedNodes: denied,
      failedNodes: failed,
      malformedRecords: malformed,
    );
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    const perNodeLimit = 20;
    const perNodeScanLimit = 80;
    const combinedLimit = 60;
    final byIdentity = <TaskIdentity, RecentServerTask>{};
    final seen = <TaskIdentity>{};
    var denied = 0;
    var failed = 0;
    var malformed = 0;
    var omitted = 0;
    for (final node in nodes.toSet()) {
      try {
        final raw = await _request(
          '/nodes/${_segment(node)}/tasks',
          queryParameters: const {'limit': perNodeLimit, 'source': 'all'},
        );
        if (raw is! List) {
          failed++;
          continue;
        }
        if (raw.length > perNodeScanLimit) {
          omitted += raw.length;
          continue;
        }
        if (raw.length > perNodeLimit) omitted += raw.length - perNodeLimit;
        for (var index = 0; index < raw.length; index++) {
          final entry = raw[index];
          final inWindow = index < perNodeLimit;
          final upid = entry is Map ? entry['upid'] : null;
          final id = upid is String ? taskIdentity(node, upid) : null;
          if (id == null || entry is! Map) {
            if (inWindow) malformed++;
            continue;
          }
          if (!seen.add(id)) {
            // A discarded tail row can still dispute an in-window UPID.
            if (byIdentity.remove(id) != null) malformed++;
            if (inWindow) malformed++;
            continue;
          }
          if (!inWindow) continue;
          if (entry['node'] != null && entry['node'] != node) {
            malformed++;
            continue;
          }
          try {
            byIdentity[id] = RecentServerTask.fromApi(
              Map<String, dynamic>.from(entry),
              node: node,
            );
          } on FormatException {
            malformed++;
          } on TypeError {
            malformed++;
          }
        }
      } on PveFailure catch (error) {
        if (error.status == 401) rethrow;
        if (error.status == 403) {
          denied++;
        } else {
          failed++;
        }
      }
    }
    final values = byIdentity.values.toList()
      ..sort((a, b) {
        final left = a.startedAt?.millisecondsSinceEpoch ?? 0;
        final right = b.startedAt?.millisecondsSinceEpoch ?? 0;
        final byTime = right.compareTo(left);
        if (byTime != 0) return byTime;
        final byNode = a.node.compareTo(b.node);
        return byNode != 0 ? byNode : a.upid.compareTo(b.upid);
      });
    if (values.length > combinedLimit) {
      omitted += values.length - combinedLimit;
    }
    return ReadCollection(
      values: values.take(combinedLimit).toList(growable: false),
      permissionDeniedNodes: denied,
      failedNodes: failed,
      malformedRecords: malformed,
      omittedRecords: omitted,
    );
  }

  String _guestPath(Guest guest) {
    if (guest.kind != 'qemu' && guest.kind != 'lxc') {
      throw const FormatException('Unsupported guest kind.');
    }
    if (guest.vmid < 1 || guest.node.isEmpty) {
      throw const FormatException('Invalid guest identity.');
    }
    return '/nodes/${_segment(guest.node)}/${guest.kind}/${guest.vmid}';
  }

  String _validateGuestTaskUpid(
    Object? value,
    Guest guest,
    String expectedWorker,
    String label,
  ) {
    if (value is! String || !value.startsWith('UPID:')) {
      throw PveFailure(
        'Server returned an unexpected $label task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    final parts = value.split(':');
    if (parts.length != 9 ||
        parts[1] != guest.node ||
        !parts.skip(2).take(3).every(RegExp(r'^[0-9A-Fa-f]+$').hasMatch) ||
        parts[5] != expectedWorker ||
        parts[6] != guest.vmid.toString() ||
        parts[7].trim().isEmpty ||
        parts[8].isNotEmpty) {
      throw PveFailure(
        'Server returned a mismatched $label task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    return value;
  }

  @override
  Future<String> guestStatus(Guest guest) async {
    final value = await _request('${_guestPath(guest)}/status/current');
    if (value is! Map) {
      throw const PveFailure('Unexpected guest status response.');
    }
    // Older responses may omit these fields. Never use a matching state
    // from a reply that contradicts the guest selected for the read.
    if (value.containsKey('vmid') && asInteger(value['vmid']) != guest.vmid) {
      throw const PveFailure(
        'Guest status VMID is invalid or does not match the selected guest.',
      );
    }
    if (value.containsKey('template')) {
      final flag = value['template'];
      if ((flag is num && flag != 0 && flag != 1) ||
          asFlag(flag) != guest.isTemplate) {
        throw const PveFailure(
          'Guest status template flag is invalid or has changed. Refresh and review again.',
        );
      }
    }
    return asText(value['status']) ?? 'unknown';
  }

  // Direct QEMU/LXC workers use the authenticated principal as-is,
  // including the API-token suffix. See the versioned source evidence in
  // docs/263-validation-guest-power-version-matrix.md.
  List<String>? _powerReceiptFields(String node, Object? value) {
    if (value is! String || taskIdentity(node, value) == null) return null;
    final fields = value.split(':');
    if (fields[2].length != 8 ||
        (fields[3].length != 8 && fields[3].length != 9) ||
        fields[4].length != 8 ||
        fields[7] != _tokenId) {
      return null;
    }
    return fields;
  }

  @override
  Future<String> submit(Guest guest, GuestAction action) async {
    final value = await _request(
      '${_guestPath(guest)}/status/${action.apiAction}',
      mutation: true,
    );
    final fields = _powerReceiptFields(guest.node, value);
    if (fields == null || fields[6] != guest.vmid.toString()) {
      throw const PveFailure(
        'The server did not return a matching power task. The outcome is unknown; check Proxmox before retrying.',
        mayHaveExecuted: true,
      );
    }
    final prefix = guest.kind == 'qemu' ? 'qm' : 'vz';
    final worker = switch (action) {
      GuestAction.start => '${prefix}start',
      GuestAction.shutdown => '${prefix}shutdown',
      GuestAction.reboot => '${prefix}reboot',
      GuestAction.stop => '${prefix}stop',
    };
    if (fields[5] == worker) return value as String;
    final haWorker = switch (action) {
      GuestAction.start => 'hastart',
      GuestAction.shutdown || GuestAction.stop => 'hastop',
      GuestAction.reboot => null,
    };
    if (fields[5] == haWorker) {
      throw const PveFailure(
        'The server returned an HA power request, not direct action confirmation. The outcome is unknown; check Proxmox before retrying.',
        mayHaveExecuted: true,
      );
    }
    throw const PveFailure(
      'The server did not return a matching power task. The outcome is unknown; check Proxmox before retrying.',
      mayHaveExecuted: true,
    );
  }

  static const _directPowerWorkers = {
    'qmstart',
    'qmshutdown',
    'qmstop',
    'qmreboot',
    'vzstart',
    'vzshutdown',
    'vzstop',
    'vzreboot',
  };

  static final _powerWarnings = RegExp(r'^warnings\s*:');

  static final _controlInExit = RegExp(r'[\x00-\x1f\x7f]');

  static String? _verifiedPowerExit(Object? raw) {
    if (raw is! String ||
        raw.isEmpty ||
        raw.length > 1024 ||
        raw.trim() != raw ||
        _controlInExit.hasMatch(raw)) {
      return null;
    }
    if (raw == 'OK') return raw;
    final lower = raw.toLowerCase();
    // These are not definite worker failures. In particular, a log sentinel
    // is evidence that the result could not be read, not that nothing ran.
    if (const {
          'ok',
          'unknown',
          'running',
          'stopped',
          'unexpected status',
        }.contains(lower) ||
        lower.startsWith('unable to get last line from task log') ||
        _powerWarnings.hasMatch(lower)) {
      return null;
    }
    // Worker errors can contain endpoint or command details. Power
    // reconciliation needs only a verified non-OK result, never the text.
    return 'failed';
  }

  static final _unsafeBackupReceiptText = RegExp(
    r'[\p{Default_Ignorable_Code_Point}\p{Cc}\p{Cs}\p{Zl}\p{Zp}]',
    unicode: true,
  );
  static final _backupReceiptVmid = RegExp(r'^[1-9][0-9]{0,8}$');

  static ServerTaskStatus _backupInvestigationStatus(
    TrackedTask task,
    Object? value,
  ) {
    const unconfirmed = PveFailure(
      'The task status did not confirm this backup worker.',
    );
    final process = workerProcessClaim(task.upid);
    if (value is! Map ||
        process == null ||
        process.node != task.node ||
        taskIdentity(task.node, task.upid) == null) {
      throw unconfirmed;
    }
    final fields = task.upid.split(':');
    final actor = fields[7].split('!');
    if (fields[5] != 'vzdump' ||
        !_backupReceiptVmid.hasMatch(fields[6]) ||
        fields[4].length != 8 ||
        actor.length > 2 ||
        actor.any((part) => part.isEmpty || part.trim() != part) ||
        _unsafeBackupReceiptText.hasMatch(fields[7]) ||
        value['upid'] != task.upid ||
        value['node'] != task.node ||
        value['type'] != fields[5] ||
        value['id'] != fields[6] ||
        value['user'] != actor.first ||
        value['tokenid'] != (actor.length == 2 ? actor.last : null)) {
      throw unconfirmed;
    }
    for (final (name, expected) in [
      ('pid', process.pid),
      ('pstart', process.processStart),
      ('starttime', int.parse(fields[4], radix: 16)),
    ]) {
      if (value.containsKey(name) &&
          (value[name] is! int || value[name] != expected)) {
        throw unconfirmed;
      }
    }
    final status = value['status'];
    final rawExit = value['exitstatus'];
    if (status == 'running' && rawExit == null) {
      return const ServerTaskStatus(status: 'running');
    }
    if (status == 'stopped' &&
        rawExit is String &&
        !_unsafeBackupReceiptText.hasMatch(rawExit)) {
      final exit = _verifiedPowerExit(rawExit);
      if (exit != null) {
        return ServerTaskStatus(status: 'stopped', exitStatus: exit);
      }
    }
    throw unconfirmed;
  }

  @override
  Future<ServerTaskStatus> taskStatus(TrackedTask task) async {
    final value = await _request(
      '/nodes/${_segment(task.node)}/tasks/${_segment(task.upid)}/status',
      retryRead: !task.requiresBackupInvestigationReceipt,
      malformedResponseFailure: task.requiresPowerReceipt
          ? const GuestPowerStatusUnverified()
          : null,
    );
    if (task.requiresBackupInvestigationReceipt) {
      return _backupInvestigationStatus(task, value);
    }
    if (task.requiresPowerReceipt) {
      final fields = _powerReceiptFields(task.node, task.upid);
      final principal = _tokenId.split('!');
      if (fields == null ||
          !_directPowerWorkers.contains(fields[5]) ||
          value is! Map ||
          value['upid'] != task.upid ||
          value['node'] != task.node ||
          value['type'] != fields[5] ||
          value['id'] != fields[6] ||
          value['user'] != principal.first ||
          value['tokenid'] != principal.last) {
        throw const GuestPowerStatusUnverified();
      }
      final status = value['status'];
      if (status == 'running' && value['exitstatus'] == null) {
        return const ServerTaskStatus(status: 'running');
      }
      if (status == 'stopped') {
        final exit = _verifiedPowerExit(value['exitstatus']);
        if (exit == null) throw const GuestPowerStatusUnverified();
        return ServerTaskStatus(status: 'stopped', exitStatus: exit);
      }
      throw const GuestPowerStatusUnverified();
    }
    if (value is! Map) {
      throw const PveFailure('Unexpected task status response.');
    }
    if (isHaMigrationWorker(task.node, task.upid) &&
        value.containsKey('upid') &&
        value['upid'] != task.upid) {
      throw const PveFailure(
        'HA migration request status did not match the task.',
      );
    }
    return ServerTaskStatus(
      status: asText(value['status']) ?? 'unknown',
      exitStatus: asText(value['exitstatus']),
    );
  }

  @override
  Future<TaskLogResult> taskLog(
    String node,
    String upid, {
    int start = 0,
    bool retryRead = true,
  }) async {
    if (start < 0 || start > 400 || start % 100 != 0) {
      throw const FormatException('Invalid task log page.');
    }
    if (node.isEmpty || !upid.startsWith('UPID:')) {
      throw const FormatException('Invalid task identity.');
    }
    final raw = await _request(
      '/nodes/${_segment(node)}/tasks/${_segment(upid)}/log',
      queryParameters: {'start': start, 'limit': 100},
      retryRead: retryRead,
    );
    if (raw is! List) {
      throw const PveFailure('Unexpected task log response.');
    }
    if (raw.length > 100) {
      throw const PveFailure('The server returned more than 100 log lines.');
    }
    // Count identifiers before parsing text so a malformed duplicate
    // cannot leave its otherwise valid counterpart looking authoritative.
    final occurrences = <int, int>{};
    for (final row in raw) {
      if (row is Map && row['n'] is int) {
        final number = row['n'] as int;
        if (number > start && number <= start + 100) {
          occurrences.update(number, (count) => count + 1, ifAbsent: () => 1);
        }
      }
    }
    final entries = <TaskLogEntry>[];
    var malformed = 0;
    for (final row in raw) {
      if (row is! Map || row['n'] is! int || occurrences[row['n']] != 1) {
        malformed++;
        continue;
      }
      try {
        entries.add(TaskLogEntry.fromApi(Map<String, dynamic>.from(row)));
      } on FormatException {
        malformed++;
      } on TypeError {
        malformed++;
      }
    }
    entries.sort((a, b) => a.number.compareTo(b.number));
    return TaskLogResult(
      entries: List<TaskLogEntry>.unmodifiable(entries),
      malformedRecords: malformed,
    );
  }

  @override
  Future<GuestBackupArchiveInventory> guestBackupArchives(
    Guest guest,
    String storage,
  ) async {
    final normalizedStorage = storage.trim();
    if (normalizedStorage.isEmpty ||
        normalizedStorage.length > 64 ||
        !RegExp(
          r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$',
        ).hasMatch(normalizedStorage)) {
      throw const FormatException('Invalid backup storage.');
    }

    final raw = await _request(
      '/nodes/${_segment(guest.node)}/storage/'
      '${_segment(normalizedStorage)}/content',
      queryParameters: {'content': 'backup', 'vmid': guest.vmid},
    );
    if (raw is! List) {
      throw const PveFailure('Unexpected backup archive response.');
    }

    const archiveLimit = 500;
    const archiveScanLimit = 2048;
    if (raw.length > archiveScanLimit) {
      return GuestBackupArchiveInventory(
        storage: normalizedStorage,
        archives: const [],
        truncated: true,
        scanLimited: true,
      );
    }
    final byVolume = <String, GuestBackupArchive>{};
    final seen = <String>{};
    var ignored = 0;
    for (final (index, row) in raw.indexed) {
      final inWindow = index < archiveLimit;
      final volume = row is Map ? asText(row['volid'])?.trim() : null;
      if (row is! Map ||
          volume == null ||
          volume.isEmpty ||
          volume.length > 512) {
        if (inWindow) ignored++;
        continue;
      }
      // Claim the volume even in the undisplayed tail.
      if (!seen.add(volume)) {
        if (byVolume.remove(volume) != null) ignored++;
        if (inWindow) ignored++;
        continue;
      }
      if (!inWindow) continue;
      try {
        byVolume[volume] = GuestBackupArchive.fromApi(
          Map<String, dynamic>.from(row),
          guest: guest,
          storage: normalizedStorage,
        );
      } on FormatException {
        ignored++;
      } on TypeError {
        ignored++;
      }
    }

    final archives = byVolume.values.toList();
    archives.sort((a, b) {
      final aTime = a.createdAt;
      final bTime = b.createdAt;
      if (aTime != null && bTime != null) {
        final timeOrder = bTime.compareTo(aTime);
        if (timeOrder != 0) return timeOrder;
      } else if (aTime != null) {
        return -1;
      } else if (bTime != null) {
        return 1;
      }
      return a.volid.compareTo(b.volid);
    });

    return GuestBackupArchiveInventory(
      storage: normalizedStorage,
      archives: List<GuestBackupArchive>.unmodifiable(archives),
      ignoredRecords: ignored,
      truncated: raw.length > archiveLimit,
    );
  }

  @override
  Future<List<String>> backupStorages(String node) async {
    final normalizedNode = node.trim();
    if (normalizedNode.isEmpty ||
        normalizedNode.length > 64 ||
        !RegExp(
          r'^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$',
        ).hasMatch(normalizedNode)) {
      throw const FormatException('Invalid node.');
    }
    final raw = await _request('/nodes/${_segment(normalizedNode)}/storage');
    if (raw is! List) {
      throw const PveFailure('Unexpected storage response.');
    }

    final result =
        _nodeStorageRows(raw, normalizedNode).values
            .where(
              (pool) =>
                  pool.enabled == true &&
                  pool.active == true &&
                  pool.contentTypes.contains('backup'),
            )
            .map((pool) => pool.id)
            .toList()
          ..sort();
    return List<String>.unmodifiable(result);
  }

  @override
  Future<String> startGuestBackup(
    Guest guest,
    GuestBackupRequest request,
  ) async {
    if (guest.isTemplate) {
      throw const FormatException(
        'Templates cannot use this guarded backup workflow.',
      );
    }
    if (!guest.isRunning && !guest.isStopped) {
      throw const FormatException(
        'Guest state must be running or stopped before starting a backup.',
      );
    }
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) throw FormatException(validationError);

    final value = await _request(
      '/nodes/${_segment(guest.node)}/vzdump',
      mutation: true,
      mutationData: {
        'vmid': guest.vmid,
        'storage': normalized.storage,
        'mode': 'snapshot',
      },
    );
    if (value is! String || !value.startsWith('UPID:')) {
      throw const PveFailure(
        'Server returned an unexpected backup task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }

    final parts = value.split(':');
    if (parts.length != 9 ||
        parts[1] != guest.node ||
        !parts.skip(2).take(3).every(RegExp(r'^[0-9A-Fa-f]+$').hasMatch) ||
        parts[5] != 'vzdump' ||
        parts[6] != guest.vmid.toString() ||
        parts[7].trim().isEmpty ||
        parts[8].isNotEmpty) {
      throw const PveFailure(
        'Server returned a mismatched backup task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    return value;
  }

  @override
  Future<GuestSnapshotInventory> guestSnapshots(Guest guest) async {
    final raw = await _request('${_guestPath(guest)}/snapshot');
    if (raw is! List) {
      throw const PveFailure('Unexpected guest snapshot response.');
    }

    const snapshotLimit = 500;
    const snapshotScanLimit = 2048;
    if (raw.length > snapshotScanLimit) {
      return const GuestSnapshotInventory(
        snapshots: [],
        truncated: true,
        scanLimited: true,
      );
    }
    final unique = <String, GuestSnapshot>{};
    final seen = <String>{};
    var malformed = 0;
    for (final (index, row) in raw.indexed) {
      final inWindow = index < snapshotLimit;
      final name = row is Map ? GuestSnapshot.identityName(row['name']) : null;
      if (row is! Map || name == null) {
        if (inWindow) malformed++;
        continue;
      }
      if (!seen.add(name)) {
        if (unique.remove(name) != null) malformed++;
        if (inWindow) malformed++;
        continue;
      }
      if (!inWindow) continue;
      try {
        unique[name] = GuestSnapshot.fromApi(Map<String, dynamic>.from(row));
      } on FormatException {
        malformed++;
      } on TypeError {
        malformed++;
      }
    }
    final snapshots = unique.values.toList();
    snapshots.sort((a, b) {
      if (a.isCurrent != b.isCurrent) return a.isCurrent ? -1 : 1;
      final aTime = a.createdAt;
      final bTime = b.createdAt;
      if (aTime != null && bTime != null) {
        final compareTime = bTime.compareTo(aTime);
        return compareTime == 0 ? a.name.compareTo(b.name) : compareTime;
      }
      if (aTime != null) return -1;
      if (bTime != null) return 1;
      return a.name.compareTo(b.name);
    });
    return GuestSnapshotInventory(
      snapshots: List<GuestSnapshot>.unmodifiable(snapshots),
      malformedRecords: malformed,
      truncated: raw.length > snapshotLimit,
    );
  }

  @override
  Future<String> createGuestSnapshot(
    Guest guest,
    GuestSnapshotCreateRequest request,
  ) async {
    if (guest.isTemplate) {
      throw const FormatException(
        'Templates cannot use this snapshot workflow.',
      );
    }
    if (!guest.isRunning && !guest.isStopped) {
      throw const FormatException(
        'Guest state must be running or stopped before taking a snapshot.',
      );
    }
    final normalized = request.normalized();
    final validationError = normalized.validationErrorFor(guest.kind);
    if (validationError != null) throw FormatException(validationError);

    final value = await _request(
      '${_guestPath(guest)}/snapshot',
      mutation: true,
      mutationData: {'snapname': normalized.name},
    );
    final expectedWorker = guest.kind == 'qemu' ? 'qmsnapshot' : 'vzsnapshot';
    return _validateGuestTaskUpid(value, guest, expectedWorker, 'snapshot');
  }

  @override
  Future<String> deleteGuestSnapshot(
    Guest guest,
    GuestSnapshot snapshot,
  ) async {
    if (guest.isTemplate) {
      throw const FormatException(
        'Templates cannot use this snapshot workflow.',
      );
    }
    if (!guest.isRunning && !guest.isStopped) {
      throw const FormatException(
        'Guest state must be running or stopped before deleting a snapshot.',
      );
    }
    final validationError = snapshot.mutationValidationError;
    if (validationError != null) throw FormatException(validationError);

    final value = await _request(
      '${_guestPath(guest)}/snapshot/${_segment(snapshot.normalizedName)}',
      mutation: true,
      deleteMutation: true,
    );
    final expectedWorker = guest.kind == 'qemu'
        ? 'qmdelsnapshot'
        : 'vzdelsnapshot';
    return _validateGuestTaskUpid(
      value,
      guest,
      expectedWorker,
      'snapshot delete',
    );
  }

  @override
  Future<String> rollbackGuestSnapshot(
    Guest guest,
    GuestSnapshot snapshot,
  ) async {
    if (guest.isTemplate) {
      throw const FormatException(
        'Templates cannot use this snapshot workflow.',
      );
    }
    if (!guest.isStopped) {
      throw const FormatException(
        'Guest must be stopped before rolling back a snapshot.',
      );
    }
    final validationError = snapshot.mutationValidationError;
    if (validationError != null) throw FormatException(validationError);
    if (snapshot.includesMemory == true) {
      throw const FormatException(
        'Snapshots that include QEMU RAM state require a separate '
        'power-aware rollback workflow.',
      );
    }

    final value = await _request(
      '${_guestPath(guest)}/snapshot/${_segment(snapshot.normalizedName)}/rollback',
      mutation: true,
    );
    final expectedWorker = guest.kind == 'qemu' ? 'qmrollback' : 'vzrollback';
    return _validateGuestTaskUpid(
      value,
      guest,
      expectedWorker,
      'snapshot rollback',
    );
  }

  @override
  Future<GuestOsReport> guestOs(Guest guest) async {
    if (!isGuestOsTarget(guest)) {
      throw const PveFailure('Guest OS lookup requires a running VM.');
    }
    final raw = await _request(
      '${_guestPath(guest)}/agent/get-osinfo',
      retryRead: false,
      classifyGuestAgent: true,
    );
    try {
      return GuestOsReport.fromApi(raw);
    } on FormatException {
      throw const PveFailure('Unexpected guest operating system response.');
    }
  }

  @override
  Future<GuestFilesystemInventory> guestFilesystems(Guest guest) async {
    if (!isGuestFilesystemTarget(guest)) {
      throw const PveFailure('Guest filesystem lookup requires a running VM.');
    }
    final raw = await _request(
      '${_guestPath(guest)}/agent/get-fsinfo',
      retryRead: false,
      classifyGuestAgent: true,
    );
    try {
      return GuestFilesystemInventory.fromApi(raw);
    } on FormatException {
      throw const PveFailure('Unexpected guest filesystem response.');
    }
  }

  @override
  Future<GuestNetworkInventory> guestNetworkAddresses(Guest guest) async {
    if (!isGuestNetworkTarget(guest)) {
      throw const PveFailure(
        'Guest IP lookup requires a running VM or container.',
      );
    }
    final isLxc = guest.kind == 'lxc';
    final path = isLxc ? 'interfaces' : 'agent/network-get-interfaces';
    final raw = await _request(
      '${_guestPath(guest)}/$path',
      retryRead: false,
      classifyGuestAgent: !isLxc,
    );
    if (isLxc && raw == null) {
      throw const PveFailure(
        'Proxmox could not observe this container’s interfaces.',
      );
    }
    try {
      return isLxc
          ? GuestNetworkInventory.fromLxcApi(raw)
          : GuestNetworkInventory.fromApi(raw);
    } on FormatException {
      throw const PveFailure('Unexpected guest network response.');
    }
  }

  @override
  Future<GuestFirewall> guestFirewall(Guest guest) async {
    if (!isGuestFirewallTarget(guest)) {
      throw const PveFailure('Invalid guest for firewall settings.');
    }
    final raw = await _request(
      '${_guestPath(guest)}/firewall/options',
      retryRead: false,
    );
    if (raw is! Map<String, dynamic>) {
      throw const PveFailure('Unexpected guest firewall response.');
    }
    return GuestFirewall.fromOptions(raw);
  }

  @override
  Future<FirewallRules> guestFirewallRules(Guest guest) async {
    if (!isGuestFirewallRulesTarget(guest)) {
      throw const PveFailure('Invalid guest for firewall rules.');
    }
    return _readFirewallRules('${_guestPath(guest)}/firewall/rules');
  }

  @override
  Future<GuestNotes> guestNotes(Guest guest) async {
    if (!isGuestNotesTarget(guest)) {
      throw const PveFailure('Invalid guest for notes.');
    }
    final raw = await _request(
      '${_guestPath(guest)}/config',
      queryParameters: {'current': 1},
      retryRead: false,
    );
    if (raw is! Map) {
      throw const PveFailure('Unexpected guest notes response.');
    }
    try {
      return GuestNotes.fromConfig(raw);
    } on FormatException {
      throw const PveFailure('Unexpected guest notes response.');
    }
  }

  @override
  Future<GuestConfiguration> guestConfiguration(Guest guest) async {
    final raw = await _request('${_guestPath(guest)}/config');
    if (raw is! Map) {
      throw const PveFailure('Unexpected guest configuration response.');
    }
    try {
      return GuestConfiguration.fromApi(
        Map<String, dynamic>.from(raw),
        kind: guest.kind,
      );
    } on FormatException {
      throw const PveFailure('Unexpected guest configuration response.');
    } on TypeError {
      throw const PveFailure('Unexpected guest configuration response.');
    }
  }

  @override
  Future<GuestPermissionSnapshot> guestPermissions(Guest guest) =>
      permissionsForVmid(guest.vmid);

  @override
  Future<GuestPermissionSnapshot> permissionsForVmid(
    int vmid, {
    bool retryRead = true,
  }) async {
    if (vmid < 1 || vmid > 999999999) {
      throw const FormatException('Invalid VMID.');
    }
    final raw = await _request(
      '/access/permissions',
      queryParameters: {'path': '/vms/$vmid'},
      retryRead: retryRead,
      // Preserve a definitive HTTP denial even when its body is unreadable.
      malformedResponseFailure: retryRead
          ? null
          : const PveFailure('Unexpected permission response.'),
    );
    if (raw is! Map) {
      throw const PveFailure('Unexpected guest permission response.');
    }
    try {
      return GuestPermissionSnapshot.fromApi(
        Map<String, dynamic>.from(raw),
        vmid: vmid,
      );
    } on FormatException {
      throw const PveFailure('Unexpected guest permission response.');
    } on TypeError {
      throw const PveFailure('Unexpected guest permission response.');
    }
  }

  @override
  Future<int> nextFreeVmid() async {
    final raw = await _request('/cluster/nextid');
    final value = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
    if (value == null || value < 100 || value > 999999999) {
      throw const PveFailure('Unexpected next-VMID response.');
    }
    return value;
  }

  @override
  Future<void> assertVmidAvailable(int vmid) async {
    if (vmid < 100 || vmid > 999999999) {
      throw const FormatException('Invalid destination VMID.');
    }
    final raw = await _request(
      '/cluster/nextid',
      queryParameters: {'vmid': vmid},
    );
    final value = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
    if (value != vmid) {
      throw const PveFailure(
        'Destination VMID could not be confirmed as available.',
      );
    }
  }

  @override
  Future<String> cloneTemplate(Guest source, GuestCloneRequest request) async {
    if (!source.isTemplate) {
      throw const FormatException('Clone source must be a template.');
    }
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) {
      throw FormatException(validationError);
    }
    final nameField = source.kind == 'lxc' ? 'hostname' : 'name';
    final value = await _request(
      '${_guestPath(source)}/clone',
      mutation: true,
      mutationData: {
        'newid': normalized.newVmid,
        'full': 1,
        nameField: normalized.name,
      },
    );
    if (value is! String || !value.startsWith('UPID:')) {
      throw const PveFailure(
        'Server returned an unexpected clone task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    // Proxmox identifies clone workers by the source VMID, not the new VMID.
    final parts = value.split(':');
    final expectedWorker = source.kind == 'lxc' ? 'vzclone' : 'qmclone';
    if (parts.length != 9 ||
        parts[1] != source.node ||
        !parts.skip(2).take(3).every(RegExp(r'^[0-9A-Fa-f]+$').hasMatch) ||
        parts[5] != expectedWorker ||
        parts[6] != source.vmid.toString() ||
        parts[7].trim().isEmpty ||
        parts[8].isNotEmpty) {
      throw const PveFailure(
        'Server returned a mismatched clone task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    return value;
  }

  @override
  Future<GuestMigrationPreflight> migrationPreflight(
    Guest guest,
    String targetNode,
  ) async {
    if (guest.isTemplate) {
      throw const FormatException('Templates cannot be migrated.');
    }
    final request = GuestMigrationRequest(targetNode: targetNode).normalized();
    final validationError = request.validationError;
    if (validationError != null) throw FormatException(validationError);
    if (request.targetNode == guest.node) {
      throw const FormatException('Destination node must differ from source.');
    }
    final raw = await _request(
      '${_guestPath(guest)}/migrate',
      queryParameters: {'target': request.targetNode},
    );
    if (raw is! Map) {
      throw const PveFailure('Unexpected migration preflight response.');
    }
    try {
      return GuestMigrationPreflight.fromApi(
        Map<String, dynamic>.from(raw),
        kind: guest.kind,
      );
    } on FormatException {
      throw const PveFailure('Unexpected migration preflight response.');
    } on TypeError {
      throw const PveFailure('Unexpected migration preflight response.');
    }
  }

  @override
  Future<String> migrateGuest(
    Guest guest,
    GuestMigrationRequest request,
  ) async {
    if (guest.isTemplate) {
      throw const FormatException('Templates cannot be migrated.');
    }
    if (!guest.isRunning && !guest.isStopped) {
      throw const FormatException(
        'Guest state must be running or stopped before migration.',
      );
    }
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) throw FormatException(validationError);
    if (normalized.targetNode == guest.node) {
      throw const FormatException('Destination node must differ from source.');
    }

    final data = <String, dynamic>{'target': normalized.targetNode};
    if (guest.kind == 'qemu' && guest.isRunning) {
      data['online'] = 1;
    } else if (guest.kind == 'lxc' && guest.isRunning) {
      // Upstream LXC does not provide live migration; restart migration
      // performs an orderly stop, move and start on the destination.
      data['restart'] = 1;
    }

    final value = await _request(
      '${_guestPath(guest)}/migrate',
      mutation: true,
      mutationData: data,
    );
    if (value is! String || !value.startsWith('UPID:')) {
      throw const PveFailure(
        'Server returned an unexpected migration task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }

    final parts = value.split(':');
    final allowedWorkers = guest.kind == 'qemu'
        ? const {'qmigrate', 'hamigrate'}
        : const {'vzmigrate', 'hamigrate'};
    if (taskIdentity(guest.node, value) == null ||
        !allowedWorkers.contains(parts[5]) ||
        parts[6] != guest.vmid.toString()) {
      throw const PveFailure(
        'Server returned a mismatched migration task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    return value;
  }

  @override
  Future<String> deleteGuest(Guest guest) async {
    if (guest.isTemplate) {
      throw const FormatException(
        'Templates cannot be deleted by this workflow.',
      );
    }
    if (!guest.isStopped) {
      throw const FormatException('Stop the guest before deletion.');
    }
    final value = await _request(
      _guestPath(guest),
      mutation: true,
      deleteMutation: true,
    );
    if (value is! String || !value.startsWith('UPID:')) {
      throw const PveFailure(
        'Server returned an unexpected deletion task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    final parts = value.split(':');
    final expectedWorker = guest.kind == 'qemu' ? 'qmdestroy' : 'vzdestroy';
    if (parts.length != 9 ||
        parts[1] != guest.node ||
        !parts.skip(2).take(3).every(RegExp(r'^[0-9A-Fa-f]+$').hasMatch) ||
        parts[5] != expectedWorker ||
        parts[6] != guest.vmid.toString() ||
        parts[7].trim().isEmpty ||
        parts[8].isNotEmpty) {
      throw const PveFailure(
        'Server returned a mismatched deletion task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    return value;
  }

  @override
  Future<String> createQemu(QemuCreateRequest request) async {
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) {
      throw FormatException(validationError);
    }
    final value = await _request(
      '/nodes/${Uri.encodeComponent(normalized.node)}/qemu',
      mutation: true,
      mutationData: {
        'vmid': normalized.vmid,
        'name': normalized.name,
        'cores': normalized.cores,
        'memory': normalized.memoryMiB,
        'onboot': normalized.onBoot ? 1 : 0,
      },
    );
    if (value is! String || !value.startsWith('UPID:')) {
      throw const PveFailure(
        'Server returned an unexpected create task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    final parts = value.split(':');
    if (parts.length != 9 ||
        parts[1] != normalized.node ||
        !parts.skip(2).take(3).every(RegExp(r'^[0-9A-Fa-f]+$').hasMatch) ||
        parts[5] != 'qmcreate' ||
        parts[6] != normalized.vmid.toString() ||
        parts[7].trim().isEmpty ||
        parts[8].isNotEmpty) {
      throw const PveFailure(
        'Server returned a mismatched create task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    return value;
  }

  @override
  Future<GuestPermissionSnapshot> permissionsForPath(
    String path, {
    bool retryRead = true,
  }) async {
    final normalizedPath = path.trim();
    if (normalizedPath.isEmpty ||
        normalizedPath.length > 256 ||
        !normalizedPath.startsWith('/') ||
        RegExp(r'[\x00-\x1F\x7F?#]').hasMatch(normalizedPath)) {
      throw const FormatException('Invalid permission path.');
    }
    final raw = await _request(
      '/access/permissions',
      queryParameters: {'path': normalizedPath},
      retryRead: retryRead,
      // Preserve a definitive HTTP denial even when its body is unreadable.
      malformedResponseFailure: retryRead
          ? null
          : const PveFailure('Unexpected permission response.'),
    );
    if (raw is! Map) {
      throw const PveFailure('Unexpected permission response.');
    }
    try {
      return GuestPermissionSnapshot.fromApiPath(
        Map<String, dynamic>.from(raw),
        path: normalizedPath,
      );
    } on FormatException {
      throw const PveFailure('Unexpected permission response.');
    } on TypeError {
      throw const PveFailure('Unexpected permission response.');
    }
  }

  @override
  Future<LxcCreateOptions> lxcCreateOptions(String node) =>
      _lxcCreateOptions(node);

  @override
  Future<LxcCreateOptions> lxcCreateSelection(
    LxcCreateRequest request, {
    required bool Function() stillCurrent,
  }) {
    final selection = request.normalized();
    final error = selection.validationError;
    if (error != null) throw FormatException(error);
    return _lxcCreateOptions(
      selection.node,
      rootfsStorage: selection.rootfsStorage,
      templateStorage: selection.templateStorage,
      stillCurrent: stillCurrent,
    );
  }

  Future<LxcCreateOptions> _lxcCreateOptions(
    String node, {
    String? rootfsStorage,
    String? templateStorage,
    bool Function()? stillCurrent,
  }) async {
    const canceled = LxcCreateOptions(
      rootfsStorages: [],
      templates: [],
      incomplete: true,
    );
    bool current() => stillCurrent?.call() ?? true;
    if (!current()) return canceled;
    final normalizedNode = node.trim();
    if (normalizedNode.isEmpty ||
        normalizedNode.length > 64 ||
        !RegExp(
          r'^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$',
        ).hasMatch(normalizedNode)) {
      throw const FormatException('Invalid node.');
    }
    final raw = await _request('/nodes/${_segment(normalizedNode)}/storage');
    if (!current()) return canceled;
    if (raw is! List) {
      throw const PveFailure('Unexpected storage response.');
    }

    final rootfsStorages = <String>[];
    final templateStorages = <String>[];
    final rows = _nodeStorageRows(raw, normalizedNode);
    var incomplete = rows.malformedRecords != 0;
    for (final storage in rows.values) {
      if (storage.enabled != true || storage.active != true) continue;
      if ((rootfsStorage == null || storage.id == rootfsStorage) &&
          storage.contentTypes.contains('rootdir')) {
        rootfsStorages.add(storage.id);
      }
      if ((templateStorage == null || storage.id == templateStorage) &&
          storage.contentTypes.contains('vztmpl')) {
        templateStorages.add(storage.id);
      }
    }

    final templates = <LxcTemplate>[];
    for (final storage in templateStorages) {
      if (!current()) return canceled;
      try {
        final content = await _request(
          '/nodes/${_segment(normalizedNode)}/storage/'
          '${_segment(storage)}/content',
          queryParameters: {'content': 'vztmpl'},
        );
        if (!current()) return canceled;
        if (content is! List) {
          incomplete = true;
          continue;
        }
        final byVolid = <String, LxcTemplate>{};
        final seen = <String>{};
        for (final entry in content) {
          final rawVolid = entry is Map ? entry['volid'] : null;
          final volid = rawVolid is String ? rawVolid.trim() : '';
          if (entry is! Map || volid.isEmpty) {
            incomplete = true;
            continue;
          }
          if (!seen.add(volid)) {
            byVolid.remove(volid);
            incomplete = true;
            continue;
          }
          if (rawVolid != volid ||
              (entry['node'] != null && entry['node'] != normalizedNode) ||
              (entry['content'] != null && entry['content'] != 'vztmpl')) {
            incomplete = true;
            continue;
          }
          try {
            byVolid[volid] = LxcTemplate.fromApi(
              Map<String, dynamic>.from(entry),
              node: normalizedNode,
              storage: storage,
            );
          } on FormatException {
            incomplete = true;
          } on TypeError {
            incomplete = true;
          }
        }
        templates.addAll(byVolid.values);
      } on PveFailure catch (error) {
        if (error.status == 401) rethrow;
        incomplete = true;
      }
    }

    rootfsStorages.sort();
    templates.sort((a, b) {
      final storageOrder = a.storage.compareTo(b.storage);
      return storageOrder == 0
          ? a.displayName.compareTo(b.displayName)
          : storageOrder;
    });
    return LxcCreateOptions(
      rootfsStorages: List<String>.unmodifiable(rootfsStorages),
      templates: List<LxcTemplate>.unmodifiable(templates),
      incomplete: incomplete,
    );
  }

  @override
  Future<String> createLxc(LxcCreateRequest request) async {
    final normalized = request.normalized();
    final validationError = normalized.validationError;
    if (validationError != null) {
      throw FormatException(validationError);
    }
    final value = await _request(
      '/nodes/${Uri.encodeComponent(normalized.node)}/lxc',
      mutation: true,
      mutationData: {
        'vmid': normalized.vmid,
        'hostname': normalized.hostname,
        'cores': normalized.cores,
        'memory': normalized.memoryMiB,
        'onboot': normalized.onBoot ? 1 : 0,
        'ostemplate': normalized.templateVolid,
        'storage': normalized.rootfsStorage,
        'unprivileged': 1,
      },
    );
    if (value is! String || !value.startsWith('UPID:')) {
      throw const PveFailure(
        'Server returned an unexpected create task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    final parts = value.split(':');
    if (parts.length != 9 ||
        parts[1] != normalized.node ||
        !parts.skip(2).take(3).every(RegExp(r'^[0-9A-Fa-f]+$').hasMatch) ||
        parts[5] != 'vzcreate' ||
        parts[6] != normalized.vmid.toString() ||
        parts[7].trim().isEmpty ||
        parts[8].isNotEmpty) {
      throw const PveFailure(
        'Server returned a mismatched create task identifier. Check task history.',
        mayHaveExecuted: true,
      );
    }
    return value;
  }

  @override
  Future<GuestMetricSeries> guestMetrics(
    Guest guest,
    GuestMetricTimeframe timeframe,
  ) async {
    final raw = await _request(
      '${_guestPath(guest)}/rrddata',
      queryParameters: {'timeframe': timeframe.apiValue, 'cf': 'AVERAGE'},
    );
    if (raw is! List) {
      throw const PveFailure('Unexpected guest performance response.');
    }

    const pointLimit = 1500;
    final points = <GuestMetricPoint>[];
    var malformed = 0;
    for (final row in raw.take(pointLimit)) {
      if (row is! Map) {
        malformed++;
        continue;
      }
      try {
        points.add(GuestMetricPoint.fromApi(Map<String, dynamic>.from(row)));
      } on FormatException {
        malformed++;
      } on TypeError {
        malformed++;
      }
    }
    points.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return GuestMetricSeries(
      points: List<GuestMetricPoint>.unmodifiable(points),
      malformedRecords: malformed,
      truncated: raw.length > pointLimit,
    );
  }

  @override
  Future<NodeMetricSeries> nodeMetrics(
    String node,
    NodeMetricTimeframe timeframe,
  ) async {
    final normalizedNode = node.trim();
    if (normalizedNode.isEmpty || normalizedNode.length > 200) {
      throw const FormatException('Invalid node identity.');
    }
    final raw = await _request(
      '/nodes/${_segment(normalizedNode)}/rrddata',
      queryParameters: {'timeframe': timeframe.apiValue, 'cf': 'AVERAGE'},
    );
    if (raw is! List) {
      throw const PveFailure('Unexpected node performance response.');
    }

    const pointLimit = 1500;
    final points = <NodeMetricPoint>[];
    var malformed = 0;
    for (final row in raw.take(pointLimit)) {
      if (row is! Map) {
        malformed++;
        continue;
      }
      try {
        points.add(NodeMetricPoint.fromApi(Map<String, dynamic>.from(row)));
      } on FormatException {
        malformed++;
      } on TypeError {
        malformed++;
      }
    }
    points.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return NodeMetricSeries(
      points: List<NodeMetricPoint>.unmodifiable(points),
      malformedRecords: malformed,
      truncated: raw.length > pointLimit,
    );
  }

  @override
  Future<StorageMetricSeries> storageMetrics(
    StoragePool storage,
    StorageMetricTimeframe timeframe,
  ) async {
    final normalizedNode = storage.node.trim();
    final normalizedStorage = storage.id.trim();
    if (normalizedNode.isEmpty ||
        normalizedNode.length > 200 ||
        normalizedStorage.isEmpty ||
        normalizedStorage.length > 200) {
      throw const FormatException('Invalid storage identity.');
    }
    final raw = await _request(
      '/nodes/${_segment(normalizedNode)}/storage/'
      '${_segment(normalizedStorage)}/rrddata',
      queryParameters: {'timeframe': timeframe.apiValue, 'cf': 'AVERAGE'},
    );
    if (raw is! List) {
      throw const PveFailure('Unexpected storage performance response.');
    }

    const pointLimit = 1500;
    final points = <StorageMetricPoint>[];
    var malformed = 0;
    for (final row in raw.take(pointLimit)) {
      if (row is! Map) {
        malformed++;
        continue;
      }
      try {
        points.add(StorageMetricPoint.fromApi(Map<String, dynamic>.from(row)));
      } on FormatException {
        malformed++;
      } on TypeError {
        malformed++;
      }
    }
    points.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return StorageMetricSeries(
      points: List<StorageMetricPoint>.unmodifiable(points),
      malformedRecords: malformed,
      truncated: raw.length > pointLimit,
    );
  }

  @override
  void close() {
    _closed = true;
    _http.close(force: true);
  }
}
