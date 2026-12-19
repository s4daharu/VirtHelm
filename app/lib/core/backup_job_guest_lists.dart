import 'backup_schedule.dart';

typedef BackupJobGuestRead = ({
  BackupSchedule job,
  DateTime acceptedAt,
  BackupScheduleCoverage coverage,
});

enum GuestListPresence { both, onlyA, onlyB }

typedef GuestListEntry = ({int id, String kind, GuestListPresence where});

/// Compares only top-level guest entries of two permission-filtered reads.
/// Disk configuration, guest names and inventory facts are not inputs.
abstract final class BackupJobGuestLists {
  static bool canChoose(BackupScheduleInventory roster) =>
      !roster.scanLimited &&
      !roster.truncated &&
      roster.skipped == 0 &&
      roster.rows.length >= 2 &&
      roster.rows.map((row) => row.id.toLowerCase()).toSet().length ==
          roster.rows.length;

  static bool usable(BackupScheduleCoverage read) =>
      !read.scanLimited &&
      !read.truncated &&
      read.skipped == 0 &&
      read.guests.every((guest) => guest.kind == 'qemu' || guest.kind == 'lxc');

  static List<GuestListEntry>? compare(
    BackupScheduleInventory roster,
    BackupJobGuestRead a,
    BackupJobGuestRead b,
  ) {
    if (!canChoose(roster) ||
        identical(a.job, b.job) ||
        !roster.rows.contains(a.job) ||
        !roster.rows.contains(b.job) ||
        !usable(a.coverage) ||
        !usable(b.coverage) ||
        b.acceptedAt.isBefore(a.acceptedAt)) {
      return null;
    }
    final left = {for (final g in a.coverage.guests) g.vmid: g.kind};
    final right = {for (final g in b.coverage.guests) g.vmid: g.kind};
    final ids = {...left.keys, ...right.keys}.toList()..sort();
    final entries = <GuestListEntry>[];
    for (final id in ids) {
      final l = left[id];
      final r = right[id];
      if (l != null && r != null && l != r) return null;
      entries.add((
        id: id,
        kind: (l ?? r)!,
        where: l == null
            ? GuestListPresence.onlyB
            : r == null
            ? GuestListPresence.onlyA
            : GuestListPresence.both,
      ));
    }
    return List.unmodifiable(entries);
  }
}
