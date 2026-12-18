/// Configuration flags only; none of these values report replication progress.
enum ReplicationRemoval { local, full }

final class ReplicationJobConfiguration {
  const ReplicationJobConfiguration._({
    required this.id,
    required this.guest,
    required this.target,
    this.source,
    this.disabled,
    this.removal,
  });
  final String id;
  final int guest;
  final String target;

  /// An optional stored bookkeeping marker, never current placement.
  final String? source;
  final bool? disabled;
  final ReplicationRemoval? removal;
}

final class ReplicationConfiguration {
  const ReplicationConfiguration._(
    this.entries,
    this.partial, {
    this.overLimit = false,
  });
  static const maxRows = 256;
  static const maxScanRows = 1024;
  final List<ReplicationJobConfiguration> entries;
  final bool partial;
  final bool overLimit;
  static final _job = RegExp(r'([0-9]{1,9})-([0-9]{1,9})');
  static final _node = RegExp(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,62}');
  static final _digits = RegExp(r'[0-9]{1,9}');

  static Match? _whole(RegExp expression, Object? value, int maxLength) {
    if (value is! String || value.length > maxLength) return null;
    final match = expression.matchAsPrefix(value);
    return match != null && match.end == value.length ? match : null;
  }

  static int? _number(Object? value, int minimum) {
    final num = value is int
        ? value
        : _whole(_digits, value, 9) != null
        ? int.parse(value as String)
        : null;
    return num != null && num >= minimum && num <= 999999999 ? num : null;
  }

  static String? _nodeName(Object? value) => _whole(_node, value, 63)?.group(0);
  static bool? _flag(Object? value) => value is double
      ? null
      : switch (value) {
          true || 1 || '1' => true,
          false || 0 || '0' => false,
          _ => null,
        };
  factory ReplicationConfiguration.fromRows(List<Object?> rows) {
    if (rows.length > maxScanRows) {
      return const ReplicationConfiguration._([], true, overLimit: true);
    }
    final accepted = <String, ReplicationJobConfiguration>{};
    final seen = <String>{};
    final disputed = <String>{};
    final targets = <(int, String), Set<String>>{};
    var partial = rows.length > maxRows;
    void dispute(String id) {
      disputed.add(id);
      accepted.remove(id);
      partial = true;
    }

    for (var index = 0; index < rows.length; index++) {
      final item = rows[index];
      if (item is! Map) {
        partial = true;
        continue;
      }
      final id = item['id'];
      final match = _whole(_job, id, 19);
      final idGuest = _number(match?.group(1), 100);
      final idNumber = _number(match?.group(2), 0);
      final idClaim = idGuest != null && idNumber != null
          ? '$idGuest-$idNumber'
          : null;
      final guest = _number(item['guest'], 100);
      final number = _number(item['jobnum'], 0);
      final fieldsClaim = guest != null && number != null
          ? '$guest-$number'
          : null;
      final target = _nodeName(item['target']);
      // The upstream parser permits only one local job per guest/destination.
      // Every plausible identity counts, even in a malformed or undisplayed row.
      if (target != null) {
        final names = <String?>{
          idClaim,
          fieldsClaim,
        }.whereType<String>().toList();
        final claims = {?idGuest, ?guest};
        for (final g in claims) {
          final key = (g, target);
          final prior = targets[key];
          if (prior != null) {
            for (final old in prior) {
              dispute(old);
            }
            for (final id in names) {
              dispute(id);
            }
          }
          (targets[key] ??= <String>{}).addAll(names);
        }
      }
      if (idClaim == null || id != idClaim || fieldsClaim != idClaim) {
        if (idClaim != null) dispute(idClaim);
        if (fieldsClaim != null) dispute(fieldsClaim);
        partial = true;
        continue;
      }
      // Even an invalid or off-screen row can dispute another row with this ID.
      if (!seen.add(idClaim)) {
        dispute(idClaim);
        continue;
      }
      if (target == null || item['type'] != 'local') {
        dispute(idClaim);
        continue;
      }
      final source = _nodeName(item['source']);
      final disabled = _flag(item['disable']);
      final removal = switch (item['remove_job']) {
        'local' => ReplicationRemoval.local,
        'full' => ReplicationRemoval.full,
        _ => null,
      };
      if ((item.containsKey('source') && source == null) ||
          (item.containsKey('disable') && disabled == null) ||
          (item.containsKey('remove_job') && removal == null)) {
        partial = true;
      }
      if (index < maxRows && !disputed.contains(idClaim)) {
        accepted[idClaim] = ReplicationJobConfiguration._(
          id: idClaim,
          guest: guest!,
          target: target,
          source: source,
          disabled: disabled,
          removal: removal,
        );
      }
    }
    return ReplicationConfiguration._(
      List.unmodifiable(accepted.values),
      partial,
    );
  }
}
