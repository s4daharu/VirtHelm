import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'pbs_origin.dart';

const pbsEndpointPresetsKey = 'pbs_endpoint_presets_v1';
const _maxSaved = 8;
const _maxBytes = 8192;
final _unsafeLabel = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u200e-\u200f\u202a-\u202e\u2066-\u2069]|[^\s@]+@[^\s!]+![^\s]+',
);

/// Local locator only. It does not represent trust, saved credentials, a
/// session, a PVE profile, or any previous PBS response.
final class PbsEndpointPreset {
  const PbsEndpointPreset._(this.label, this.address);

  factory PbsEndpointPreset.create({
    required String address,
    required String label,
  }) {
    final name = label.trim();
    if (name.isEmpty || name.length > 48 || _unsafeLabel.hasMatch(label)) {
      throw const FormatException('Use a short label without credentials.');
    }
    return PbsEndpointPreset._(name, formatPbsOrigin(parsePbsOrigin(address)));
  }

  final String label;
  final String address;
}

final class PbsPresetSnapshot {
  const PbsPresetSnapshot._(this.presets, {this.available = true});

  final List<PbsEndpointPreset> presets;
  final bool available;
}

enum PbsPresetChange { saved, stale, duplicate, full, unavailable, unconfirmed }

abstract interface class PbsPresetStorage {
  Object? read();
  Future<bool> write(String value);
  Future<void> reload();
}

final class _PreferencesStorage implements PbsPresetStorage {
  const _PreferencesStorage(this._prefs);

  final SharedPreferences _prefs;

  @override
  Object? read() => _prefs.get(pbsEndpointPresetsKey);

  @override
  Future<bool> write(String value) =>
      _prefs.setString(pbsEndpointPresetsKey, value);

  @override
  Future<void> reload() => _prefs.reload();
}

typedef PbsPresetPreferenceQueue =
    Future<T> Function<T>(Future<T> Function() operation);

/// One process-local writer. Only acknowledged writes and actual platform
/// reloads can replace the non-optimistic snapshot shown to a browser.
final class PbsPresetRepository {
  PbsPresetRepository(PbsPresetStorage storage) : this._(storage, null);

  PbsPresetRepository.fromPreferences(
    SharedPreferences preferences, {
    required PbsPresetPreferenceQueue serializeWithProfilePreferences,
  }) : this._(
         _PreferencesStorage(preferences),
         serializeWithProfilePreferences,
       );

  PbsPresetRepository._(this._storage, this._sharedQueue) {
    _snapshot = _read();
  }

  final PbsPresetStorage _storage;
  final PbsPresetPreferenceQueue? _sharedQueue;
  Future<void> _queue = Future<void>.value();
  late PbsPresetSnapshot _snapshot;
  PbsPresetSnapshot get snapshot => _snapshot;

  static const _unavailable = PbsPresetSnapshot._([], available: false);

  PbsPresetSnapshot _read() {
    try {
      final value = _storage.read();
      if (value == null) return PbsPresetSnapshot._(const []);
      if (value is! String ||
          value.length > _maxBytes ||
          utf8.encode(value).length > _maxBytes) {
        return _unavailable;
      }
      // Positional records leave no map keys to coalesce or optional secret,
      // token, default origin, certificate policy or server response fields.
      final document = jsonDecode(value);
      if (document is! List ||
          document.length != 2 ||
          document[0] is! int ||
          document[0] != 1 ||
          document[1] is! List) {
        return _unavailable;
      }
      final rows = document[1] as List;
      if (rows.length > _maxSaved) return _unavailable;
      final presets = <PbsEndpointPreset>[];
      final origins = <String>{};
      for (final row in rows) {
        if (row is! List ||
            row.length != 2 ||
            row[0] is! String ||
            row[1] is! String) {
          return _unavailable;
        }
        final preset = PbsEndpointPreset.create(label: row[0], address: row[1]);
        if (preset.label != row[0] ||
            preset.address != row[1] ||
            !origins.add(preset.address)) {
          return _unavailable;
        }
        presets.add(preset);
      }
      return PbsPresetSnapshot._(List.unmodifiable(presets));
    } catch (_) {
      return _unavailable;
    }
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    // Legacy reload replaces the entire cached preferences snapshot. Do not
    // let it race unrelated optimistic writes on this same prefs instance.
    final sharedQueue = _sharedQueue;
    if (sharedQueue != null) return sharedQueue<T>(action);
    final run = _queue.then((_) => action());
    _queue = run.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return run;
  }

  bool _authorized(bool Function() isCurrent) {
    try {
      return isCurrent();
    } catch (_) {
      return false;
    }
  }

  // Only local storage is touched, never the PBS gateway. No retry after an
  // ambiguous mutation; reload is a separate read of platform storage.
  Future<bool> reload({required bool Function() isCurrent}) =>
      _serialize(() async {
        if (!_authorized(isCurrent)) return false;
        await _reloadPlatform();
        return _snapshot.available;
      });

  Future<void> _reloadPlatform() async {
    try {
      await _storage.reload();
      _snapshot = _read();
    } catch (_) {
      _snapshot = _unavailable;
    }
  }

  Future<PbsPresetChange> save(
    PbsEndpointPreset preset, {
    required PbsPresetSnapshot expected,
    required bool Function() isCurrent,
  }) => _serialize(() async {
    if (!_authorized(isCurrent) || !identical(expected, _snapshot)) {
      return PbsPresetChange.stale;
    }
    if (!_snapshot.available) return PbsPresetChange.unavailable;
    final current = _snapshot.presets;
    if (current.any((item) => item.address == preset.address)) {
      return PbsPresetChange.duplicate;
    }
    if (current.length >= _maxSaved) return PbsPresetChange.full;
    return _store([...current, preset]);
  });

  Future<PbsPresetChange> remove(
    PbsEndpointPreset preset, {
    required PbsPresetSnapshot expected,
    required bool Function() isCurrent,
  }) => _serialize(() async {
    if (!_authorized(isCurrent) || !identical(expected, _snapshot)) {
      return PbsPresetChange.stale;
    }
    if (!_snapshot.available) return PbsPresetChange.unavailable;
    final current = _snapshot.presets;
    if (!current.contains(preset)) return PbsPresetChange.stale;
    return _store(current.where((item) => !identical(item, preset)).toList());
  });

  Future<PbsPresetChange> _store(List<PbsEndpointPreset> next) async {
    try {
      final written = await _storage.write(
        jsonEncode([
          1,
          [
            for (final item in next) [item.label, item.address],
          ],
        ]),
      );
      if (written) {
        _snapshot = PbsPresetSnapshot._(List.unmodifiable(next));
        return PbsPresetChange.saved;
      }
    } catch (_) {
      // No raw storage diagnostics or optimistic state escape this store.
    }
    await _reloadPlatform();
    return PbsPresetChange.unconfirmed;
  }
}
