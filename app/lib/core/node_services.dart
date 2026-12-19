enum NodeServiceActivity {
  failed('Failed'),
  inactive('Inactive'),
  activating('Activating'),
  deactivating('Deactivating'),
  maintenance('Maintenance'),
  reloading('Reloading'),
  refreshing('Refreshing'),
  unknown('Not reported'),
  active('Active');

  const NodeServiceActivity(this.label);
  final String label;
}

typedef NodeService = ({
  String id,
  NodeServiceActivity activity,
  String? execution,
  String? unitState,
});

final class NodeServices {
  const NodeServices._(this.rows, this.partial, {this.overLimit = false});

  static const maxRows = 128;
  static const maxScanRows = 1024;
  static final _serviceId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.@:-]{0,95}$');
  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

  final List<NodeService> rows;
  final bool partial;
  final bool overLimit;

  static bool isNodeName(String value) => _nodeName.hasMatch(value);

  factory NodeServices.fromRows(List<Object?> body) {
    // A service beyond the display cutoff may contradict a retained row.
    if (body.length > maxScanRows) {
      return const NodeServices._([], true, overLimit: true);
    }
    final rows = <String, NodeService>{};
    final seen = <String>{};
    var partial = body.length > maxRows;
    for (final row in body) {
      final id = row is Map ? row['service'] : null;
      if (id is! String || !_serviceId.hasMatch(id) || row is! Map) {
        partial = true;
        continue;
      }
      if (!seen.add(id)) {
        rows.remove(id);
        partial = true;
        continue;
      }
      final startup = row['unit-state'];
      rows[id] = (
        id: id,
        activity: switch (row['active-state']) {
          'active' => NodeServiceActivity.active,
          'activating' => NodeServiceActivity.activating,
          'deactivating' => NodeServiceActivity.deactivating,
          'failed' => NodeServiceActivity.failed,
          'inactive' => NodeServiceActivity.inactive,
          'maintenance' => NodeServiceActivity.maintenance,
          'reloading' => NodeServiceActivity.reloading,
          'refreshing' => NodeServiceActivity.refreshing,
          _ => NodeServiceActivity.unknown,
        },
        execution: switch (row['state']) {
          'running' => 'Running',
          'exited' => 'Exited',
          'dead' => 'Stopped',
          'auto-restart' => 'Auto-restart',
          'auto-restart-queued' => 'Auto-restart queued',
          _ => null,
        },
        unitState: switch (startup) {
          'enabled' => 'Enabled',
          'enabled-runtime' => 'Enabled for this boot',
          'disabled' => 'Disabled',
          'masked' => 'Masked',
          'masked-runtime' => 'Masked for this boot',
          'static' => 'Static',
          'not-found' => 'Not installed',
          _ => null,
        },
      );
    }
    return NodeServices._(
      List.unmodifiable(
        (rows.values.toList()..sort((a, b) {
              final activity = a.activity.index.compareTo(b.activity.index);
              return activity != 0 ? activity : a.id.compareTo(b.id);
            }))
            .take(maxRows),
      ),
      partial,
    );
  }
}
