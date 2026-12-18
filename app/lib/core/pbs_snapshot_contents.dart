/// Presentation-only summary of an existing PBS 4.2 snapshot-list row.
/// No raw filenames, byte counts, encryption metadata or paths escape this parser.
enum PbsContentKind { fixedIndex, dynamicIndex, blob, manifest, other }

enum PbsContentsState { notReported, unrecognized, tooMany, reported }

final class PbsSnapshotContents {
  const PbsSnapshotContents._(
    this.state, {
    this.counts = const {},
    this.withSize = 0,
    this.omitted = 0,
  });
  static const notReported = PbsSnapshotContents._(
    PbsContentsState.notReported,
  );
  static const maxEntries = 128;
  static final _archiveName = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]{0,254}$');
  final PbsContentsState state;
  final Map<PbsContentKind, int> counts;
  final int withSize;
  final int omitted;
  int get recognized => counts.values.fold(0, (sum, count) => sum + count);

  static PbsSnapshotContents fromReported(Object? raw, {bool present = true}) {
    if (!present) return notReported;
    if (raw is! List) {
      return const PbsSnapshotContents._(PbsContentsState.unrecognized);
    }
    if (raw.length > maxEntries) {
      return const PbsSnapshotContents._(PbsContentsState.tooMany);
    }
    final unique = <String, bool>{};
    final duplicates = <String>{};
    for (final row in raw) {
      if (row is! Map) continue;
      final name = row['filename'];
      if (name is! String ||
          name.length > 255 ||
          !_archiveName.hasMatch(name)) {
        continue;
      }
      if (unique.containsKey(name)) duplicates.add(name);
      final size = row['size'];
      unique[name] = size is int && size >= 0 && size <= 9007199254740991;
    }
    for (final name in duplicates) {
      unique.remove(name);
    }
    final counts = <PbsContentKind, int>{};
    for (final name in unique.keys) {
      final kind = name == 'index.json.blob'
          ? PbsContentKind.manifest
          : name.endsWith('.fidx')
          ? PbsContentKind.fixedIndex
          : name.endsWith('.didx')
          ? PbsContentKind.dynamicIndex
          : name.endsWith('.blob')
          ? PbsContentKind.blob
          : PbsContentKind.other;
      counts[kind] = (counts[kind] ?? 0) + 1;
    }
    return PbsSnapshotContents._(
      PbsContentsState.reported,
      counts: Map.unmodifiable(counts),
      withSize: unique.values.where((hasSize) => hasSize).length,
      omitted: raw.length - unique.length,
    );
  }
}
