enum HaEntryKind { coordinator, localManager, fencing, service }

final class HaStatusEntry {
  const HaStatusEntry({
    required this.kind,
    this.node,
    this.guest,
    this.observedState,
    this.requestedState,
    this.maintenanceRequested,
    this.maintenanceQueued,
    this.timestamp,
  });

  final HaEntryKind kind;
  final String? node;
  final String? guest;
  final String? observedState;
  final String? requestedState;
  final bool? maintenanceRequested;
  final bool? maintenanceQueued;
  final DateTime? timestamp;
}

/// A bounded projection of a single HA response, not an availability decision.
final class HaStatusObservation {
  const HaStatusObservation._(this.entries, this.omittedRows, this.truncated);

  static const maxRows = 512;
  static final _node = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static final _sid = RegExp(r'^(vm|ct):[1-9][0-9]{0,8}$');
  static const _runtimeStates = {
    'started',
    'stopped',
    'disabled',
    'ignored',
    'ignored_on',
    'request_stop',
    'request_start',
    'migrate',
    'relocate',
    'freeze',
    'fence',
    'recovery',
    'error',
    'queued',
  };
  static const _requestedStates = {
    'started',
    'stopped',
    'enabled',
    'disabled',
    'ignored',
  };

  final List<HaStatusEntry> entries;
  final int omittedRows;
  final bool truncated;

  static String? _known(Object? value, Set<String> allowed) =>
      value is String && allowed.contains(value) ? value : null;

  static bool? _flag(Object? value) => switch (value) {
    true || 1 || '1' => true,
    false || 0 || '0' => false,
    _ => null,
  };

  static DateTime? _readTime(Object? value) {
    final seconds = switch (value) {
      int n => n,
      String s when s.length <= 11 => int.tryParse(s),
      _ => null,
    };
    if (seconds == null || seconds <= 0 || seconds > 253402300799) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  factory HaStatusObservation.fromRows(List<Object?> rows) {
    final entries = <String, HaStatusEntry>{};
    final ambiguous = <String>{};
    var omitted = 0;
    for (final value in rows.take(maxRows)) {
      if (value is! Map) {
        omitted++;
        continue;
      }
      final rawNode = value['node'];
      final node = rawNode is String && _node.hasMatch(rawNode)
          ? rawNode
          : null;
      final id = value['id'];
      final sid = value['sid'];
      // This view reports HA only; quorum has its own independently sourced page.
      if (value['type'] == 'quorum' && id == 'quorum') continue;
      final entry = switch (value['type']) {
        'master' when id == 'master' && node != null => HaStatusEntry(
          kind: HaEntryKind.coordinator,
          node: node,
          timestamp: _readTime(value['timestamp']),
        ),
        'lrm' when node != null && id == 'lrm:$node' => HaStatusEntry(
          kind: HaEntryKind.localManager,
          node: node,
          timestamp: _readTime(value['timestamp']),
          maintenanceRequested: _flag(value['maintenance-requested']),
          maintenanceQueued: _flag(value['maintenance-request-queued']),
        ),
        'fencing' when id == 'fencing' => HaStatusEntry(
          kind: HaEntryKind.fencing,
          node: node,
          observedState: _known(value['armed-state'], const {
            'armed',
            'standby',
            'disarming',
            'disarmed',
          }),
        ),
        'service'
            when sid is String && _sid.hasMatch(sid) && id == 'service:$sid' =>
          HaStatusEntry(
            kind: HaEntryKind.service,
            node: node,
            guest: sid,
            observedState: _known(value['crm_state'], _runtimeStates),
            requestedState: _known(value['request_state'], _requestedStates),
          ),
        _ => null,
      };
      if (entry == null || id is! String || ambiguous.contains(id)) {
        omitted++;
      } else if (entries.remove(id) != null) {
        ambiguous.add(id);
        omitted += 2;
      } else {
        entries[id] = entry;
      }
    }
    final ordered = entries.values.toList()
      ..sort((a, b) {
        final rank = a.kind.index.compareTo(b.kind.index);
        return rank != 0
            ? rank
            : (a.guest ?? a.node ?? '').compareTo(b.guest ?? b.node ?? '');
      });
    return HaStatusObservation._(
      List.unmodifiable(ordered),
      omitted,
      rows.length > maxRows,
    );
  }
}
