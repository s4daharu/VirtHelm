enum NodeCertificateKind {
  clusterCa('Cluster CA'),
  node('Node certificate'),
  customProxy('Custom proxy certificate');

  const NodeCertificateKind(this.label);
  final String label;
}

typedef NodeCertificate = ({
  NodeCertificateKind kind,
  DateTime? starts,
  DateTime? expires,
});

final class NodeCertificates {
  const NodeCertificates._(this.rows, this.partial);

  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static const _maxRows = 16;

  final List<NodeCertificate> rows;
  final bool partial;

  static bool isNodeName(String value) => _nodeName.hasMatch(value);

  static DateTime? _utcTime(Object? value) =>
      value is int && value >= 0 && value <= 253402300799
      ? DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true)
      : null;

  factory NodeCertificates.fromRows(List<Object?> body) {
    final rows = <NodeCertificateKind, NodeCertificate>{};
    final seen = <NodeCertificateKind>{};
    var partial = body.length > _maxRows;
    for (final row in body.take(_maxRows)) {
      final kind = switch (row is Map ? row['filename'] : null) {
        'pve-root-ca.pem' => NodeCertificateKind.clusterCa,
        'pve-ssl.pem' => NodeCertificateKind.node,
        'pveproxy-ssl.pem' => NodeCertificateKind.customProxy,
        _ => null,
      };
      if (row is! Map || kind == null) {
        partial = true;
        continue;
      }
      if (!seen.add(kind)) {
        rows.remove(kind);
        partial = true;
        continue;
      }
      final starts = _utcTime(row['notbefore']);
      final expires = _utcTime(row['notafter']);
      final inverted =
          starts != null && expires != null && starts.isAfter(expires);
      partial |=
          inverted ||
          (starts == null && row['notbefore'] != null) ||
          (expires == null && row['notafter'] != null);
      rows[kind] = (
        kind: kind,
        starts: inverted ? null : starts,
        expires: inverted ? null : expires,
      );
    }
    return NodeCertificates._(
      List.unmodifiable([
        for (final kind in NodeCertificateKind.values) ?rows[kind],
      ]),
      partial,
    );
  }
}
