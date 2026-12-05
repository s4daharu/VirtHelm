import 'models.dart';

enum ConnectionAuditKind { cluster, node, storage }

final class ConnectionAuditTarget {
  const ConnectionAuditTarget._(this.kind, this.id);

  static const cluster = ConnectionAuditTarget._(
    ConnectionAuditKind.cluster,
    '',
  );
  static final _identifier = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

  final ConnectionAuditKind kind;
  final String id;

  static ConnectionAuditTarget? fromId(ConnectionAuditKind kind, String id) {
    if (kind == ConnectionAuditKind.cluster || !_identifier.hasMatch(id)) {
      return null;
    }
    return ConnectionAuditTarget._(kind, id);
  }

  String get path => switch (kind) {
    ConnectionAuditKind.cluster => '/',
    ConnectionAuditKind.node => '/nodes/$id',
    ConnectionAuditKind.storage => '/storage/$id',
  };

  String get privilege => switch (kind) {
    ConnectionAuditKind.cluster || ConnectionAuditKind.node => 'Sys.Audit',
    ConnectionAuditKind.storage => 'Datastore.Audit',
  };

  @override
  bool operator ==(Object other) =>
      other is ConnectionAuditTarget && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

enum AuditGrantStatus { reported, notListed, unknown }

AuditGrantStatus readAuditGrant(
  ConnectionAuditTarget target,
  GuestPermissionSnapshot snapshot,
) {
  if (!snapshot.exactPathReported) return AuditGrantStatus.unknown;
  if (snapshot.has(target.privilege)) return AuditGrantStatus.reported;
  if (snapshot.truncated || snapshot.malformedPrivileges > 0) {
    return AuditGrantStatus.unknown;
  }
  return AuditGrantStatus.notListed;
}

final class ConnectionAuditTargets {
  ConnectionAuditTargets({
    required Iterable<String> nodes,
    required Iterable<String> storages,
  }) : nodes = _targets(ConnectionAuditKind.node, nodes),
       storages = _targets(ConnectionAuditKind.storage, storages);

  static const maxEach = 64;
  final ({List<ConnectionAuditTarget> values, bool truncated}) nodes;
  final ({List<ConnectionAuditTarget> values, bool truncated}) storages;

  static ({List<ConnectionAuditTarget> values, bool truncated}) _targets(
    ConnectionAuditKind kind,
    Iterable<String> ids,
  ) {
    final sorted =
        ids
            .map((id) => ConnectionAuditTarget.fromId(kind, id))
            .whereType<ConnectionAuditTarget>()
            .toSet()
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    return (
      values: List.unmodifiable(sorted.take(maxEach)),
      truncated: sorted.length > maxEach,
    );
  }

  bool contains(ConnectionAuditTarget target) => switch (target.kind) {
    ConnectionAuditKind.cluster => target == ConnectionAuditTarget.cluster,
    ConnectionAuditKind.node => nodes.values.contains(target),
    ConnectionAuditKind.storage => storages.values.contains(target),
  };
}
