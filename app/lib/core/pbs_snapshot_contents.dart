/// Presentation-only summary of an existing PBS 4.2 snapshot-list row.
/// Only counts leave the parser. No raw names, sizes, paths or key metadata.
enum PbsContentKind { fixedIndex, dynamicIndex, blob, manifest, other }

enum PbsContentsState { notReported, unrecognized, tooMany, reported }

/// Literal reports about one entry, not an assessment of its contents.
enum PbsCryptMode {
  encrypted,
  signedOnly,
  neither,
  notReported,
  unrecognized,
  noUsableSize,
}

final class PbsSnapshotContents {
  const PbsSnapshotContents._(
    this.state, {
    this.counts = const {},
    this.withSize = 0,
    this.cryptModes = const {},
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
  final Map<PbsCryptMode, int> cryptModes;

  int modeCount(PbsCryptMode mode) => cryptModes[mode] ?? 0;
  bool get hasReportedEncryption => modeCount(PbsCryptMode.encrypted) > 0;
  bool get encryptionUncertain =>
      state != PbsContentsState.reported ||
      omitted > 0 ||
      counts.containsKey(PbsContentKind.other) ||
      cryptModes.isEmpty ||
      modeCount(PbsCryptMode.notReported) > 0 ||
      modeCount(PbsCryptMode.unrecognized) > 0 ||
      modeCount(PbsCryptMode.noUsableSize) > 0;

  static PbsCryptMode _reportedMode(Map row) {
    if (!row.containsKey('crypt-mode')) return PbsCryptMode.notReported;
    return switch (row['crypt-mode']) {
      'encrypt' => PbsCryptMode.encrypted,
      'sign-only' => PbsCryptMode.signedOnly,
      'none' => PbsCryptMode.neither,
      _ => PbsCryptMode.unrecognized,
    };
  }

  int get recognized => counts.values.fold(0, (sum, count) => sum + count);

  static PbsSnapshotContents fromReported(Object? raw, {bool present = true}) {
    if (!present) return notReported;
    if (raw is! List) {
      return const PbsSnapshotContents._(PbsContentsState.unrecognized);
    }
    if (raw.length > maxEntries) {
      return const PbsSnapshotContents._(PbsContentsState.tooMany);
    }
    final unique = <String, ({bool hasSize, PbsCryptMode mode})>{};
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
      final hasSize = size is int && size >= 0 && size <= 9007199254740991;
      // PBS attaches size and mode to manifest-backed entries together.
      // Do not promote a partial row into an affirmative observation.
      unique[name] = (
        hasSize: hasSize,
        mode: hasSize ? _reportedMode(row) : PbsCryptMode.noUsableSize,
      );
    }
    for (final name in duplicates) {
      unique.remove(name);
    }
    final counts = <PbsContentKind, int>{};
    final modes = <PbsCryptMode, int>{};
    for (final MapEntry(key: name, value: entry) in unique.entries) {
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
      // PBS supplies a synthesized mode for the manifest itself. Do not
      // interpret it as a data entry. Other names are not reviewed.
      if (kind != PbsContentKind.manifest && kind != PbsContentKind.other) {
        modes.update(entry.mode, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return PbsSnapshotContents._(
      PbsContentsState.reported,
      counts: Map.unmodifiable(counts),
      withSize: unique.values.where((entry) => entry.hasSize).length,
      cryptModes: Map.unmodifiable(modes),
      omitted: raw.length - unique.length,
    );
  }
}
