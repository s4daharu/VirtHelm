typedef NodePackageVersion = ({String name, String? installedVersion});

final class NodeVersions {
  const NodeVersions._(
    this.packages,
    this.runningKernel,
    this.runningManager,
    this.partial,
  );

  static const maxRows = 192;
  static final _package = RegExp(r'^[a-z0-9][a-z0-9.+-]{0,95}$');
  static final _version = RegExp(r'^[A-Za-z0-9][A-Za-z0-9.+:~/\-]{0,111}$');
  static final _node = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static const _otherStates = {
    'NotInstalled',
    'UnPacked',
    'HalfConfigured',
    'HalfInstalled',
    'ConfigFiles',
  };

  final List<NodePackageVersion> packages;
  final String? runningKernel;
  final String? runningManager;
  final bool partial;

  static bool isNodeName(String name) => _node.hasMatch(name);

  static String? _readVersion(Object? value) =>
      value is String && _version.hasMatch(value) ? value : null;

  factory NodeVersions.fromRows(List<Object?> body) {
    final packages = <String, NodePackageVersion>{};
    final seen = <String>{};
    String? kernel;
    String? manager;
    var partial = body.length > maxRows;
    for (final row in body.take(maxRows)) {
      final name = row is Map ? row['Package'] : null;
      if (row is! Map || name is! String || !_package.hasMatch(name)) {
        partial = true;
        continue;
      }
      if (!seen.add(name)) {
        packages.remove(name);
        if (name == 'proxmox-ve') kernel = null;
        if (name == 'pve-manager') manager = null;
        partial = true;
        continue;
      }
      if (name == 'proxmox-ve') kernel = _readVersion(row['RunningKernel']);
      if (name == 'pve-manager') manager = _readVersion(row['ManagerVersion']);
      final state = row['CurrentState'];
      if (state != 'Installed') {
        if (!_otherStates.contains(state)) partial = true;
        continue;
      }
      final version = _readVersion(row['OldVersion']);
      if (version == null) partial = true;
      packages[name] = (name: name, installedVersion: version);
    }
    return NodeVersions._(
      List.unmodifiable(packages.values),
      kernel,
      manager,
      partial,
    );
  }
}
