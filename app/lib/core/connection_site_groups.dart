import 'dart:convert';

import 'models.dart';
import 'saved_counts_pair_labels.dart';

/// A display-only projection of a bounded set of saved PVE metadata rows.
/// Nothing here is an authorization, credential, connection, or export model.
class ConnectionSiteRoster {
  ConnectionSiteRoster._(
    this._slots,
    this._complete, [
    this._losslessRenameSource = false,
  ]);
  final bool _losslessRenameSource;
  final bool _complete;
  static final unavailable = ConnectionSiteRoster._(const {}, false);
  static const maxRawLength = 256 * 1024;
  static const maxProfiles = 2048;
  static const labelKey = 'localSiteGroup';
  // Keep local annotations out of ConnectionProfile and all portable/native
  // models. A damaged row cannot transplant a label just by copying it.
  static List<Object> annotation(ConnectionProfile p, String label) => [
    1,
    p.id,
    p.endpoint,
    p.allowInvalidCertificates,
    label,
  ];

  static String? _label(ConnectionProfile p, Object? value) {
    if (value
        case [
          1,
          final String id,
          final String origin,
          final bool tls,
          final String label,
        ]
        when p.id == id &&
            p.endpoint == origin &&
            p.allowInvalidCertificates == tls &&
            validLabel(label)) {
      return label;
    }
    return null;
  }

  static final _safeLabel = RegExp(
    r'^[\p{L}\p{N}][\p{L}\p{M}\p{N} ._-]*$',
    unicode: true,
  );

  static bool validLabel(String label) =>
      label.isNotEmpty &&
      label.length <= 40 &&
      label == label.trim() &&
      _safeLabel.matchAsPrefix(label)?.end == label.length;

  final Map<String, ({ConnectionProfile profile, String? label, int index})>
  _slots;

  static ConnectionSiteRoster read(String? raw) {
    if (raw == null || raw.length > maxRawLength) return unavailable;
    try {
      final rows = jsonDecode(raw);
      if (rows is! List || rows.length > maxProfiles) return unavailable;
      final slots =
          <String, ({ConnectionProfile profile, String? label, int index})>{};
      final seen = <String>{};
      var validLabels = true;
      for (var index = 0; index < rows.length; index++) {
        final row = rows[index];
        if (row is! Map<String, dynamic> || row['id'] is! String) continue;
        final id = row['id'] as String, key = id.trim();
        if (!seen.add(key)) {
          slots.remove(key);
          continue;
        }
        if (key != id ||
            id.isEmpty ||
            id.length > 128 ||
            (row.containsKey('allowInvalidCertificates') &&
                row['allowInvalidCertificates'] is! bool)) {
          continue;
        }
        try {
          final p = ConnectionProfile.fromJson(row);
          if (p.name.trim().isEmpty ||
              p.endpoint.length > 2048 ||
              normalizePveEndpoint(p.endpoint) != p.endpoint) {
            continue;
          }
          final label = row[labelKey];
          final name = _label(p, label);
          if (row.containsKey(labelKey) && name == null) validLabels = false;
          slots[id] = (profile: p, label: name, index: index);
        } on Object {
          continue;
        }
      }
      return ConnectionSiteRoster._(
        Map.unmodifiable(slots),
        validLabels && slots.length == rows.length,
        validLabels &&
            slots.length == rows.length &&
            rows.length <= maxSavedCountPairProfiles &&
            slots.values.any((s) => s.label != null) &&
            _canReencode(raw, rows),
      );
    } on FormatException {
      return unavailable;
    }
  }

  int? indexOf(ConnectionProfile p) {
    final s = _slots[p.id];
    return s != null && s.profile.name == p.name && _sameOrigin(s.profile, p)
        ? s.index
        : null;
  }

  String? groupOf(ConnectionProfile p) =>
      indexOf(p) == null ? null : _slots[p.id]?.label;

  /// Normal profile CRUD already serializes its complete list. Preserve only
  /// existing, explicitly bound annotations in that write, independently of
  /// the stricter presentation limits. Never use this for showing/editing rows.
  static Map<String, String> preserveForProfileWrite(
    String? raw,
    List<ConnectionProfile> next,
  ) {
    if (raw == null || !raw.contains('"$labelKey"')) return const {};
    try {
      final rows = jsonDecode(raw);
      if (rows is! List) return const {};
      final targets = {for (final p in next) p.id: p};
      final seen = <String>{}, labels = <String, String>{};
      for (final row in rows) {
        if (row is! Map<String, dynamic> || row['id'] is! String) continue;
        final id = row['id'] as String, key = id.trim(), target = targets[key];
        if (target == null) continue;
        if (!seen.add(key)) {
          labels.remove(key);
          continue;
        }
        if (id != key ||
            row['endpoint'] != target.endpoint ||
            row['name'] is! String ||
            (row['name'] as String).trim().isEmpty ||
            (row.containsKey('allowInvalidCertificates') &&
                row['allowInvalidCertificates'] is! bool) ||
            (row['allowInvalidCertificates'] == true) !=
                target.allowInvalidCertificates) {
          continue;
        }
        final label = _label(target, row[labelKey]);
        if (label != null) labels[key] = label;
      }
      return labels;
    } on FormatException {
      return const {};
    }
  }

  static bool _sameOrigin(ConnectionProfile a, ConnectionProfile b) =>
      a.id == b.id &&
      a.endpoint == b.endpoint &&
      a.allowInvalidCertificates == b.allowInvalidCertificates;

  List<String> groupsFor(Iterable<ConnectionProfile> profiles) =>
      (profiles.map(groupOf).whereType<String>().toSet().toList()..sort());

  bool includesExactRoster(List<ConnectionProfile> profiles) =>
      _complete &&
      profiles.length == _slots.length &&
      profiles.length <= maxSavedCountPairProfiles &&
      profiles.length == profiles.map((p) => p.id).toSet().length &&
      profiles.every((p) => indexOf(p) != null);

  /// Strict board projection. Never silently omit a malformed/duplicate row or
  /// choose the first among visually interchangeable group or profile names.
  List<ConnectionProfile>? overviewMembers(
    String site,
    List<ConnectionProfile> profiles,
  ) {
    if (!validLabel(site) || !includesExactRoster(profiles)) return null;
    final key = savedCountsLabelKey(site, selected: true);
    if (key == null || key.isEmpty) return null;
    final matches = <ConnectionProfile>[];
    final names = <String>{};
    for (final p in profiles) {
      final label = groupOf(p);
      if (label == null) continue;
      if (label != site) {
        if (savedCountsLabelKey(label) == key) return null;
        continue;
      }
      final name = savedCountsLabelKey(p.name, selected: true);
      if (name == null ||
          name.isEmpty ||
          !names.add(name) ||
          matches.length >= 16) {
        return null;
      }
      matches.add(p);
    }
    return matches.isEmpty ? null : List.unmodifiable(matches);
  }

  // A JSON decoder can coalesce duplicate map keys or round an unknown
  // extended number. Ordinary app records round-trip byte for byte. Refuse
  // a group-wide rewrite unless that is also true of every unknown field.
  static bool _canReencode(String raw, List<dynamic> rows) {
    try {
      return jsonEncode(rows) == raw;
    } on Object {
      return false;
    }
  }

  /// Group-wide edits must account for every row, not just the visible matches.
  /// Normalization rejects confusing choices; it never selects a target.
  List<ConnectionProfile>? renameMembers(
    String site,
    List<ConnectionProfile> profiles,
  ) {
    final matches = overviewMembers(site, profiles);
    if (matches == null || !_losslessRenameSource) return null;
    final ids = <String>{}, names = <String>{}, groups = <String, String>{};
    for (final p in profiles) {
      final id = savedCountsLabelKey(p.id, selected: true);
      final name = savedCountsLabelKey(p.name, selected: true);
      if (id == null ||
          id.isEmpty ||
          !ids.add(id) ||
          name == null ||
          name.isEmpty ||
          !names.add(name)) {
        return null;
      }
      final label = groupOf(p);
      if (label == null) continue;
      final key = savedCountsLabelKey(label, selected: true);
      if (key == null ||
          key.isEmpty ||
          _filterNames.contains(key) ||
          groups.putIfAbsent(key, () => label) != label) {
        return null;
      }
    }
    return matches;
  }

  static const _filterNames = {'all sites', 'ungrouped'};

  bool acceptsNewGroup(String label) {
    if (!validLabel(label)) return false;
    final key = savedCountsLabelKey(label, selected: true);
    return key != null &&
        key.isNotEmpty &&
        !_filterNames.contains(key) &&
        !_slots.values.any(
          (s) => s.label != null && savedCountsLabelKey(s.label!) == key,
        );
  }

  bool matchesFilter(ConnectionProfile p, String? filter) =>
      filter == null || (indexOf(p) != null && (groupOf(p) ?? '') == filter);
}

enum SiteGroupChange { saved, stale, invalid, unavailable }
