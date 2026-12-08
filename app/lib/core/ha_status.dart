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
  const HaStatusObservation._(
    this.entries,
    this.omittedRows,
    this.truncated, {
    this.overLimit = false,
  });

  static const maxRows = 512;
  static const maxScanRows = 1024;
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
  final bool overLimit;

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

  static String? _nodeName(Object? value) =>
      value is String && _node.hasMatch(value) ? value : null;

  static String? _serviceId(Object? value) =>
      value is String && _sid.hasMatch(value) ? value : null;

  static Set<String> _identityClaims(Map<dynamic, dynamic> row) {
    final rawId = row['id'];
    final id = rawId is String ? rawId : '';
    final node = _nodeName(row['node']);
    final sid = _serviceId(row['sid']);
    return {
      if (id == 'master' ||
          id == 'fencing' ||
          (id.startsWith('lrm:') && _nodeName(id.substring(4)) != null) ||
          (id.startsWith('service:') && _serviceId(id.substring(8)) != null))
        id,
      if (row['type'] == 'master') 'master',
      if (row['type'] == 'fencing') 'fencing',
      if (row['type'] == 'lrm' && node != null) 'lrm:$node',
      if (row['type'] == 'service' && sid != null) 'service:$sid',
    };
  }

  factory HaStatusObservation.fromRows(List<Object?> rows) {
    if (rows.length > maxScanRows) {
      return const HaStatusObservation._([], 0, true, overLimit: true);
    }
    final firstClaims = <String>{};
    final ambiguous = <String>{};
    // Claim both identities before decoding a row. A contradictory identity
    // cannot be discarded in a way that makes another row appear unique.
    for (final row in rows.whereType<Map<dynamic, dynamic>>()) {
      for (final id in _identityClaims(row)) {
        if (!firstClaims.add(id)) ambiguous.add(id);
      }
    }

    final entries = <HaStatusEntry>[];
    var omitted = 0;
    for (final value in rows.take(maxRows)) {
      if (value is! Map) {
        omitted++;
        continue;
      }
      final node = _nodeName(value['node']);
      final id = value['id'];
      final sid = _serviceId(value['sid']);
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
        'service' when sid != null && id == 'service:$sid' => HaStatusEntry(
          kind: HaEntryKind.service,
          node: node,
          guest: sid,
          observedState: _known(value['crm_state'], _runtimeStates),
          requestedState: _known(value['request_state'], _requestedStates),
        ),
        _ => null,
      };
      if (entry == null || ambiguous.contains(id)) {
        omitted++;
      } else {
        entries.add(entry);
      }
    }
    final ordered = entries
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
