import 'guest_list_filter.dart';
import 'guest_saved_view.dart';
import 'saved_counts_pair_labels.dart';

/// A separate, closed v1 grammar. Nothing in the wire representation is
/// interpolated from source names, searches, identifiers or arbitrary text.
final class PortableGuestFilter {
  const PortableGuestFilter._(this.status, this.kind, this.sort);
  static const maxLength = 80;
  static const _header = 'virthelm:guest-filter:v1';
  static const _statuses = {'all', 'running', 'stopped', 'templates'};
  static const _kinds = {
    'all': GuestKindFilter.all,
    'qemu': GuestKindFilter.qemu,
    'lxc': GuestKindFilter.lxc,
  };
  static const _sorts = {
    'name': GuestSort.name,
    'vmid': GuestSort.vmid,
    'cpu': GuestSort.cpu,
    'memory': GuestSort.memory,
  };

  final String status;
  final GuestKindFilter kind;
  final GuestSort sort;

  String get document => '$_header/$status/${kind.name}/${sort.name}';

  static PortableGuestFilter? parse(String source) {
    if (source.isEmpty || source.length > maxLength) return null;
    final parts = source.split('/');
    if (parts.length != 4 ||
        parts.first != _header ||
        !_statuses.contains(parts[1])) {
      return null;
    }
    final kind = _kinds[parts[2]], sort = _sorts[parts[3]];
    if (kind == null || sort == null) return null;
    return PortableGuestFilter._(parts[1], kind, sort);
  }

  static PortableGuestFilter? fromView(SavedGuestView view) {
    if (view.search.isNotEmpty ||
        view.node != null ||
        view.tag != null ||
        view.pool != null ||
        !_statuses.contains(view.status) ||
        !_kinds.containsValue(view.kind) ||
        !_sorts.containsValue(view.sort)) {
      return null;
    }
    return PortableGuestFilter._(view.status, view.kind, view.sort);
  }

  /// Only use normalization to refuse ambiguous display labels, never to
  /// rewrite a locally chosen name or as an identity for an existing view.
  static String? localNameKey(String name) {
    if (name.isEmpty ||
        name.length > maxSavedGuestViewNameLength ||
        name.trim() != name) {
      return null;
    }
    final key = savedCountsLabelKey(name, selected: true);
    return key == null || key.isEmpty ? null : key;
  }

  static bool sameLocalName(String existing, String? key) =>
      key != null && savedCountsLabelKey(existing) == key;

  SavedGuestView localView(String name) =>
      SavedGuestView.create(name: name, status: status, kind: kind, sort: sort);
}
