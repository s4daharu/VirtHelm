import 'package:unorm_dart/unorm_dart.dart' as unorm;

import 'models.dart';

const maxSavedCountPairProfiles = 128;
const _maxCountPairRosterNameUnits = 4096;

// Origin/selected remain exact identities. Normalization is only used to
// *refuse* ambiguous human labels, never to look up or rebind an identity.
final _pairAscii = RegExp(r'^[\x20-\x7e]+$');
final _pairIgnorable = RegExp(
  r'\p{Default_Ignorable_Code_Point}',
  unicode: true,
);
final _pairUnsafeLayout = RegExp(
  r'[\p{Bidi_Control}\p{Cc}\p{Cs}\p{Zl}\p{Zp}]',
  unicode: true,
);
final _pairSpaces = RegExp(r'\s+', unicode: true);

String? savedCountsLabelKey(String name, {bool selected = false}) {
  if (name.length > 128) return null;
  if (_pairAscii.hasMatch(name)) {
    return name.trim().replaceAll(_pairSpaces, ' ').toLowerCase();
  }
  if (_pairUnsafeLayout.hasMatch(name) ||
      (selected && _pairIgnorable.hasMatch(name))) {
    return null;
  }
  // Include invisible neighboring aliases in collision checks rather than
  // skipping them. Reordering controls cannot be reasoned about by deletion.
  return unorm
      .nfkc(name.replaceAll(_pairIgnorable, ''))
      .toUpperCase()
      .toLowerCase()
      .trim()
      .replaceAll(_pairSpaces, ' ');
}

bool countPairLabelsUnambiguous(
  ConnectionProfile a,
  ConnectionProfile b,
  Iterable<({Object? id, Object? name})> roster,
) {
  if (a.id == b.id) return false;
  final x = savedCountsLabelKey(a.name, selected: true),
      y = savedCountsLabelKey(b.name, selected: true);
  if (x == null || y == null || x.isEmpty || y.isEmpty || x == y) {
    return false;
  }
  var ax = 0, by = 0, rows = 0, units = 0;
  for (final row in roster) {
    if (++rows > maxSavedCountPairProfiles) return false;
    final name = row.name;
    if (name is! String) continue;
    units += name.length;
    if (units > _maxCountPairRosterNameUnits) return false;
    if (row.id == a.id && name == a.name) {
      if (++ax != 1) return false;
      continue;
    }
    if (row.id == b.id && name == b.name) {
      if (++by != 1) return false;
      continue;
    }
    final normalized = savedCountsLabelKey(name);
    if (normalized == null || normalized == x || normalized == y) return false;
  }
  return ax == 1 && by == 1;
}
