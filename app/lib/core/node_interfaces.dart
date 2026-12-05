enum NodeNetworkChanges { notReported, pending, unknown }

typedef NodeInterface = ({
  String name,
  String? typeLabel,
  bool? active,
  bool? autoStart,
});

final class NodeInterfaces {
  const NodeInterfaces._(this.rows, this.partial, this.changes);

  static const maxRows = 256;
  static final _ifaceName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:@-]{0,63}$');
  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

  final List<NodeInterface> rows;
  final bool partial;
  final NodeNetworkChanges changes;

  static bool isNodeName(String value) => _nodeName.hasMatch(value);

  static bool? _flag(Object? value) => switch (value) {
    bool flag => flag,
    int n when n == 0 || n == 1 => n == 1,
    _ => null,
  };

  factory NodeInterfaces.fromRows(
    List<Object?> body, {
    required NodeNetworkChanges changes,
  }) {
    final rows = <String, NodeInterface>{};
    final seen = <String>{};
    var partial = body.length > maxRows;
    for (final row in body.take(maxRows)) {
      final name = row is Map ? row['iface'] : null;
      if (row is! Map || name is! String || !_ifaceName.hasMatch(name)) {
        partial = true;
        continue;
      }
      if (!seen.add(name)) {
        rows.remove(name);
        partial = true;
        continue;
      }
      rows[name] = (
        name: name,
        typeLabel: switch (row['type']) {
          'bridge' => 'Bridge',
          'bond' => 'Bond',
          'eth' => 'Ethernet',
          'alias' => 'Alias',
          'vlan' => 'VLAN',
          'fabric' => 'Fabric',
          'OVSBridge' => 'OVS bridge',
          'OVSBond' => 'OVS bond',
          'OVSPort' => 'OVS port',
          'OVSIntPort' => 'OVS internal port',
          'vnet' => 'VNet',
          _ => null,
        },
        active: changes == NodeNetworkChanges.notReported
            ? _flag(row['active'])
            : null,
        autoStart: _flag(row['autostart']),
      );
    }
    return NodeInterfaces._(
      List.unmodifiable(
        rows.values.toList()..sort((a, b) => a.name.compareTo(b.name)),
      ),
      partial,
      changes,
    );
  }
}
