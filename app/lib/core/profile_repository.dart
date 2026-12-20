import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'alert_rules.dart';
import 'connection_site_groups.dart';
import 'app_preferences.dart';
import 'foreground_notifications.dart';
import 'guest_saved_view.dart';
import 'home_layout.dart';
import 'incident_history.dart';
import 'models.dart';
import 'offline_inventory.dart';
import 'offline_overview.dart';
import 'pbs_endpoint_presets.dart';
import 'profile_portability.dart';
import 'portable_guest_filter.dart';
import 'rejected_connection_recovery.dart';
import 'restore_test_record.dart';
import 'saved_counts_pair_labels.dart';

abstract class CredentialVault {
  Future<void> store(String id, ApiCredentials credentials);
  Future<ApiCredentials?> retrieve(String id);
  Future<void> remove(String id);
}

class SecureCredentialVault implements CredentialVault {
  SecureCredentialVault([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  String _key(String id) => 'virthelm:token:$id';

  @override
  Future<void> store(String id, ApiCredentials credentials) =>
      _storage.write(key: _key(id), value: credentials.encode());

  @override
  Future<ApiCredentials?> retrieve(String id) async {
    final value = await _storage.read(key: _key(id));
    return value == null ? null : ApiCredentials.decode(value);
  }

  @override
  Future<void> remove(String id) => _storage.delete(key: _key(id));
}

/// A local display write did not return confirmation. A non-null snapshot
/// contains values re-read from the platform, not its optimistic cache.
class DisplayPreferencesWriteUnconfirmed implements Exception {
  const DisplayPreferencesWriteUnconfirmed(this.reloaded);

  final PortableUiPreferences? reloaded;
}

/// The queued portability permit was retired before any platform write.
class DisplayPreferencesWriteStale implements Exception {
  const DisplayPreferencesWriteStale();
}

/// Only the latest, non-overlapped acknowledged write can restore consent.
/// Queued writes block captures before their optimistic cache changes.
class _OfflineConsentWrites {
  int pending = 0, active = 0;
  bool uncertain = false, overlapped = false;

  void dispatch() {
    if (active == 0) overlapped = false;
    if (++active > 1) overlapped = true;
  }

  void settle({required bool dispatched, required bool acknowledged}) {
    pending--;
    if (dispatched) {
      active--;
      uncertain = overlapped || !acknowledged;
    }
  }
}

/// SharedPreferences updates its local cache before acknowledging a write.
/// A different repository can see that optimistic value. An overview must
/// never be created from it or retain old counts across an intervening write.
class _SiteOverviewFence extends ChangeNotifier {
  // Only process-local identities, never cached counts or credentials.
  final countSources = <String, Object>{};
  void forgetCount(String id) {
    if (countSources.remove(id) != null) notifyListeners();
  }

  final _consentWrites = <String, _OfflineConsentWrites>{};
  bool _consentCapacityExceeded = false;

  bool consentConfirmed(String id) =>
      !_consentCapacityExceeded && !_consentWrites.containsKey(id);

  _OfflineConsentWrites? beginConsent(String id) {
    final existing = _consentWrites[id];
    if (existing == null &&
        _consentWrites.length >= ConnectionSiteRoster.maxProfiles) {
      _consentCapacityExceeded = true;
      countSources.clear();
      notifyListeners();
      return null;
    }
    final writes = _consentWrites[id] ??= _OfflineConsentWrites();
    writes.pending++;
    countSources.remove(id);
    notifyListeners();
    return writes;
  }

  void finishConsent(
    String id,
    _OfflineConsentWrites? writes, {
    required bool dispatched,
    required bool acknowledged,
  }) {
    if (writes == null || !identical(_consentWrites[id], writes)) return;
    writes.settle(dispatched: dispatched, acknowledged: acknowledged);
    if (writes.pending == 0 && !writes.uncertain) _consentWrites.remove(id);
    notifyListeners();
  }

  // Profile CRUD may suspend at other storage (including before the metadata
  // write). Serialize the entire relevant operation, not just setString.
  Future<void> profileTail = Future.value();
  int profileIntents = 0;
  Object profileRevision = Object();
  bool renaming = false;
  // An unacknowledged write might have reached disk. Without a trusted
  // independent read of this key, don't overwrite it or publish either label.
  bool uncertainRename = false;
  ConnectionSiteRoster? beforeSiteWrite;
  String? unconfirmedSiteTarget;
  Future<T> serializeProfile<T>(Future<T> Function() work) {
    final result = profileTail.then((_) => work());
    profileTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  void profileChanged() {
    profileRevision = Object();
    notifyListeners();
  }

  Object revision = Object();
  int pending = 0;
  bool uncertain = false;
  Object? get ready => pending == 0 && !uncertain ? revision : null;
  void begin() {
    pending++;
    revision = Object();
    notifyListeners();
  }

  void end({required bool confirmed}) {
    pending--;
    if (!confirmed) uncertain = true;
    revision = Object();
    notifyListeners();
  }
}

/// SharedPreferences changes its in-memory cache before acknowledging a write.
class _AcknowledgedHomeOrder {
  _AcknowledgedHomeOrder(this.value);
  HomePreviewOrder value;
  Object revision = Object();
  bool writing = false;
}

// A shared preference has a process-wide optimistic cache. Transfer reviews
// require a settled revision and never use a failed optimistic write.
final class _GuestViewWrites {
  Object revision = Object();
  int pending = 0;
  bool uncertain = false;
  // Pin the last acknowledged guest roster while an import is in flight or
  // unconfirmed, without mutating the preference cache for any other key.
  // Only a new acknowledged guest write or a process restart replaces it.
  (String?,)? beforeImport;
  String? observedRaw;
  Future<void> tail = Future.value();

  Future<T> serialize<T>(Future<T> Function() run) {
    final result = tail.then((_) => run());
    tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

class ProfileRepository {
  ProfileRepository(
    this._prefs,
    this.vault, {
    Duration Function()? countPreviewElapsed,
  }) : _countPreviewElapsed =
           countPreviewElapsed ?? (() => _defaultCountPreviewClock.elapsed);

  static final _defaultCountPreviewClock = Stopwatch()..start();
  final Duration Function() _countPreviewElapsed;
  final SharedPreferences _prefs;
  final CredentialVault vault;
  late final pbsEndpointPresets = PbsPresetRepository.fromPreferences(
    _prefs,
    serializeWithProfilePreferences: _mutateWithProfileCache,
  );

  static const _profilesKey = 'profile_metadata_v1';
  static const _activeKey = 'active_profile_v1';
  static const _favoritesKey = 'guest_favorites_v1';
  static const _guestViewsKey = 'guest_saved_views_v1';
  static const _thresholdRulesKey = 'foreground_threshold_rules_v1';
  static const _incidentHistoryKey = 'incident_history_v1';
  static const _foregroundNotificationPolicyKey =
      'foreground_notification_policy_v1';
  static const _foregroundNotificationStateKey =
      'foreground_notification_state_v1';
  static const _incidentNotificationMaintenanceKey =
      'incident_notification_maintenance_v1';
  static const _notificationLockScreenPrivacyKey =
      'notification_lock_screen_privacy_v1';
  static const _homeOrderKey = 'ui_home_preview_order_v1';
  static final _homeOrders = Expando<_AcknowledgedHomeOrder>();
  _AcknowledgedHomeOrder get _homeState =>
      _homeOrders[_prefs] ??= _AcknowledgedHomeOrder(
        HomePreviewOrder.decode(_prefs.get(_homeOrderKey)),
      );

  HomePreviewOrder get homeOrder => _homeState.value;
  Object get homeOrderRevision => _homeState.revision;

  Future<bool> saveHomeOrder(
    HomePreviewOrder value, {
    required bool Function() authorize,
  }) => _mutate(() async {
    final state = _homeState;
    if (state.writing || !authorize()) return false;
    state.writing = true;
    try {
      if (!await _prefs.setString(_homeOrderKey, value.name)) return false;
      state.value = value;
      state.revision = Object();
      return true;
    } finally {
      state.writing = false;
    }
  });

  static const _themeKey = 'ui_theme_v1';
  static const _refreshKey = 'ui_refresh_v1';
  static const _nodeMetricsKey = 'ui_node_metrics_v1';
  static const _highContrastKey = 'ui_high_contrast_v1';
  static const _reduceMotionKey = 'ui_reduce_motion_v1';
  static const _offlineEnabledPrefix = 'offline_counts_enabled_v1:';
  static const _offlineCountsPrefix = 'offline_counts_v1:';
  static const _offlineInventoryEnabledPrefix = 'offline_inventory_enabled_v1:';
  static const _offlineInventoryPrefix = 'offline_inventory_v1:';
  Future<void> _writes = Future<void>.value();
  final _offlineCacheScopes = <String, Object>{};
  // Partition the display caches without rotating the credential/session scope.
  // Weak keys retire automatically with the old profile configuration.
  final _manualCacheRevisions = Expando<Object>();
  Object? offlineCacheRevision(String id) =>
      _manualCacheRevisions[offlineCacheScope(id)];

  // Process-local fence for a dispatched replacement with no reliable store or
  // read-back acknowledgement. It holds no credential content.
  final _unconfirmedCredentialReplacements = <String>{};

  // Only the matching successful erase or replacement may make a rejected
  // cache readable again. Separate keys allow each cache to recover alone.
  final _rejectedOfflineSnapshots = <String, Object>{};

  /// Memory-only marker for the currently saved endpoint and credentials.
  Object offlineCacheScope(String profileId) =>
      _offlineCacheScopes.putIfAbsent(profileId, Object.new);

  // A vault operation can yield before metadata is written. Serialize local
  // mutations so overlapping saves/deletes cannot overwrite a stale snapshot.
  Future<T> _mutate<T>(Future<T> Function() operation) {
    final result = _writes.then((_) => operation());
    _writes = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return result;
  }

  // A legacy preference reload replaces the entire shared cache, even when
  // its caller requested only display options or PBS presets. Keep such
  // reloads from restoring a pre-rename snapshot after acknowledgement.
  Future<T> _mutateWithProfileCache<T>(Future<T> Function() work) =>
      _mutate(() => _siteFence.serializeProfile(work));

  String? _storedString(String key) {
    final value = _prefs.get(key);
    return value is String ? value : null;
  }

  List<ConnectionProfile> readProfiles() {
    final raw = _storedString(_profilesKey);
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final profiles = <ConnectionProfile>[];
      final ids = <String>{};
      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          final profile = ConnectionProfile.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (profile.id.trim().isEmpty ||
              profile.name.trim().isEmpty ||
              !ids.add(profile.id)) {
            continue;
          }
          profiles.add(profile);
        } catch (_) {
          // Corrupt non-secret metadata must not prevent access to valid
          // neighboring profiles or block the operator from adding a new one.
        }
      }
      return List.unmodifiable(profiles);
    } catch (_) {
      return [];
    }
  }

  String? get activeId => _storedString(_activeKey);

  AppThemePreference get themePreference {
    final raw = _prefs.get(_themeKey);
    for (final value in AppThemePreference.values) {
      if (raw == value.name) return value;
    }
    return AppThemePreference.system;
  }

  AutoRefreshPreference get autoRefreshPreference {
    final raw = _prefs.get(_refreshKey);
    for (final value in AutoRefreshPreference.values) {
      if (raw == value.name) return value;
    }
    return AutoRefreshPreference.off;
  }

  bool get showNodeMetrics {
    final raw = _prefs.get(_nodeMetricsKey);
    return raw is bool ? raw : true;
  }

  bool get highContrast {
    final raw = _prefs.get(_highContrastKey);
    return raw is bool ? raw : false;
  }

  bool get reduceMotion {
    final raw = _prefs.get(_reduceMotionKey);
    return raw is bool ? raw : false;
  }

  IncidentNotificationLockScreenPrivacy get notificationLockScreenPrivacy =>
      incidentNotificationLockScreenPrivacyFromStorage(
        _prefs.get(_notificationLockScreenPrivacyKey),
      );

  Future<void> setNotificationLockScreenPrivacy(
    IncidentNotificationLockScreenPrivacy value,
  ) => _mutate(() async {
    if (!await _prefs.setString(
      _notificationLockScreenPrivacyKey,
      value.name,
    )) {
      throw StateError('Could not save notification privacy preference.');
    }
  });

  Future<void> setThemePreference(
    AppThemePreference value, {
    bool Function()? authorize,
  }) => _writeDisplayPreference(
    () => _prefs.setString(_themeKey, value.name),
    authorize: authorize,
  );

  Future<void> setAutoRefreshPreference(AutoRefreshPreference value) =>
      _mutate(() async {
        if (!await _prefs.setString(_refreshKey, value.name)) {
          throw StateError('Could not save refresh preference.');
        }
      });

  Future<void> setShowNodeMetrics(bool value, {bool Function()? authorize}) =>
      _writeDisplayPreference(
        () => _prefs.setBool(_nodeMetricsKey, value),
        authorize: authorize,
      );

  Future<void> setHighContrast(bool value, {bool Function()? authorize}) =>
      _writeDisplayPreference(
        () => _prefs.setBool(_highContrastKey, value),
        authorize: authorize,
      );

  Future<void> setReduceMotion(bool value, {bool Function()? authorize}) =>
      _writeDisplayPreference(
        () => _prefs.setBool(_reduceMotionKey, value),
        authorize: authorize,
      );

  Future<void> _writeDisplayPreference(
    Future<bool> Function() write, {
    bool Function()? authorize,
  }) => _mutate(() async {
    // This runs after waiting in the shared queue, immediately before the
    // optimistic cache and platform are touched. Staleness is not failure.
    if (authorize != null && !authorize()) {
      throw const DisplayPreferencesWriteStale();
    }
    try {
      if (await write()) return;
    } catch (_) {
      // The platform result may be unknown; never retry the write.
    }
    PortableUiPreferences? reloaded;
    try {
      reloaded = await _readDisplayPreferencesFromPlatform();
    } catch (_) {
      // Legacy SharedPreferences may still contain an optimistic value.
      // Do not promote that cached value to observed device state.
    }
    throw DisplayPreferencesWriteUnconfirmed(reloaded);
  });

  Future<PortableUiPreferences> reloadDisplayPreferences() =>
      _mutate(_readDisplayPreferencesFromPlatform);

  Future<PortableUiPreferences> _readDisplayPreferencesFromPlatform() async {
    await _siteFence.serializeProfile(_prefs.reload);
    return (
      theme: themePreference,
      highContrast: highContrast,
      reduceMotion: reduceMotion,
      showNodeMetrics: showNodeMetrics,
    );
  }

  ForegroundNotificationPolicy readForegroundNotificationPolicy(
    String profileId,
  ) {
    final raw = _readProfileScopedJsonRoot(
      _foregroundNotificationPolicyKey,
    )[profileId];
    if (raw is! Map) return const ForegroundNotificationPolicy();
    try {
      return ForegroundNotificationPolicy.fromJson(
        Map<String, dynamic>.from(raw),
      );
    } on FormatException {
      return const ForegroundNotificationPolicy();
    }
  }

  DateTime? readLastForegroundNotificationAt(String profileId) {
    final raw = _readProfileScopedJsonRoot(
      _foregroundNotificationStateKey,
    )[profileId];
    if (raw is! String) return null;
    return DateTime.tryParse(raw)?.toUtc();
  }

  Future<void> saveForegroundNotificationPolicy(
    String profileId,
    ForegroundNotificationPolicy policy,
  ) => _mutate(() async {
    if (!readProfiles().any((profile) => profile.id == profileId)) {
      throw StateError('Connection no longer exists.');
    }
    final validated = ForegroundNotificationPolicy.fromJson(policy.toJson());
    final root = _readProfileScopedJsonRoot(_foregroundNotificationPolicyKey);
    root[profileId] = validated.toJson();
    if (!await _prefs.setString(
      _foregroundNotificationPolicyKey,
      jsonEncode(root),
    )) {
      throw StateError('Could not save foreground notification policy.');
    }
  });

  Future<void> saveLastForegroundNotificationAt(
    String profileId,
    DateTime deliveredAt,
  ) => _mutate(() async {
    if (!readProfiles().any((profile) => profile.id == profileId)) return;
    final root = _readProfileScopedJsonRoot(_foregroundNotificationStateKey);
    root[profileId] = deliveredAt.toUtc().toIso8601String();
    if (!await _prefs.setString(
      _foregroundNotificationStateKey,
      jsonEncode(root),
    )) {
      throw StateError('Could not save foreground notification state.');
    }
  });

  DateTime? readIncidentNotificationMaintenanceUntil(String profileId) {
    final raw = _readProfileScopedJsonRoot(
      _incidentNotificationMaintenanceKey,
    )[profileId];
    if (raw is! String) return null;
    return DateTime.tryParse(raw)?.toUtc();
  }

  Future<void> saveIncidentNotificationMaintenanceUntil(
    String profileId,
    DateTime? until,
  ) => _mutate(() async {
    if (!readProfiles().any((profile) => profile.id == profileId)) {
      throw StateError('Connection no longer exists.');
    }
    final root = _readProfileScopedJsonRoot(
      _incidentNotificationMaintenanceKey,
    );
    if (until == null) {
      root.remove(profileId);
    } else {
      root[profileId] = until.toUtc().toIso8601String();
    }
    final saved = root.isEmpty
        ? await _prefs.remove(_incidentNotificationMaintenanceKey)
        : await _prefs.setString(
            _incidentNotificationMaintenanceKey,
            jsonEncode(root),
          );
    if (!saved) {
      throw StateError('Could not save incident maintenance silence.');
    }
  });

  Map<String, dynamic> _readProfileScopedJsonRoot(String key) {
    final raw = _storedString(key);
    if (raw == null) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _clearProfileScopedJsonEntry(
    String key,
    String profileId,
    String label,
  ) async {
    final raw = _prefs.get(key);
    if (raw == null) return;
    Map<String, dynamic> root;
    try {
      final decoded = raw is String ? jsonDecode(raw) : null;
      if (decoded is! Map<String, dynamic>) {
        if (!await _prefs.remove(key)) {
          throw StateError('Could not clear $label.');
        }
        return;
      }
      root = Map<String, dynamic>.from(decoded);
    } catch (error) {
      if (error is StateError) rethrow;
      if (!await _prefs.remove(key)) {
        throw StateError('Could not clear $label.');
      }
      return;
    }
    if (!root.containsKey(profileId)) return;
    root.remove(profileId);
    final saved = root.isEmpty
        ? await _prefs.remove(key)
        : await _prefs.setString(key, jsonEncode(root));
    if (!saved) throw StateError('Could not clear $label.');
  }

  Future<void> _clearForegroundNotificationMetadata(String profileId) async {
    await _clearProfileScopedJsonEntry(
      _foregroundNotificationPolicyKey,
      profileId,
      'foreground notification policy',
    );
    await _clearProfileScopedJsonEntry(
      _foregroundNotificationStateKey,
      profileId,
      'foreground notification state',
    );
    await _clearProfileScopedJsonEntry(
      _incidentNotificationMaintenanceKey,
      profileId,
      'incident maintenance silence',
    );
  }

  final _pendingCountObservations = <String, Object>{};
  final _countObservations = <String, _AcknowledgedCounts>{};
  final _countObservationChanges = ValueNotifier<int>(0);
  Listenable get savedOfflineCountsChanges => _countObservationChanges;

  /// Retires only the optional review. Existing cache storage and Home
  /// behavior remain untouched even when an existing edit/test is uncertain.
  void retireSavedOfflineCounts(String id) {
    _siteFence.forgetCount(id);
    _pendingCountObservations.remove(id);
    if (_countObservations.remove(id) != null) _countObservationChanges.value++;
  }

  ConnectionProfile? _exactCountPreviewProfile(String id) {
    final raw = _storedString(_profilesKey);
    if (raw == null || raw.length > 256 * 1024) return null;
    try {
      final rows = jsonDecode(raw);
      if (rows is! List || rows.length > 2048) return null;
      ConnectionProfile? profile;
      for (final row in rows) {
        if (row is! Map<String, dynamic> || row['id'] != id) continue;
        // The normal chooser salvages one valid record from a damaged list.
        // A private preview must instead reject an ambiguous saved slot.
        if (profile != null) return null;
        profile = ConnectionProfile.fromJson(row);
        if (profile.name.trim().isEmpty ||
            profile.allowInvalidCertificates ||
            (row.containsKey('allowInvalidCertificates') &&
                row['allowInvalidCertificates'] != false) ||
            normalizePveEndpoint(profile.endpoint) != profile.endpoint) {
          return null;
        }
      }
      return profile;
    } on Object {
      return null;
    }
  }

  bool _sameCountProfile(ConnectionProfile a, ConnectionProfile b) =>
      a.id == b.id &&
      a.name == b.name &&
      a.endpoint == b.endpoint &&
      a.allowInvalidCertificates == b.allowInvalidCertificates;

  SavedOfflineCountsReview? reviewSavedOfflineCounts(
    ConnectionProfile target, {
    DateTime? now,
  }) {
    final observation = _countObservations[target.id];
    if (observation == null ||
        !_sameCountProfile(target, observation.profile)) {
      return null;
    }
    final review = SavedOfflineCountsReview._(target.id, observation.revision);
    return savedOfflineCountsReviewCurrent(review, now ?? DateTime.now())
        ? review
        : null;
  }

  bool savedOfflineCountsReviewCurrent(
    SavedOfflineCountsReview review,
    DateTime now,
  ) => _reviewedCountSnapshot(review, now) != null;

  OfflineOverview? _reviewedCountSnapshot(
    SavedOfflineCountsReview review,
    DateTime now,
  ) {
    final id = review._profileId;
    final observed = _countObservations[id];
    // A stale handle never invalidates a newer acknowledged observation.
    if (observed == null || !identical(observed.revision, review._revision)) {
      return null;
    }

    final profile = _exactCountPreviewProfile(id);
    final raw = _prefs.get(_offlineCountsKey(id));
    final elapsed = _countPreviewElapsed();
    final eligible =
        identical(_offlineCacheScopes[id], observed.configuration) &&
        confirmedOverviewConsent(id) == true &&
        !hasUnconfirmedCredentialReplacement(id) &&
        !_rejectedOfflineSnapshots.containsKey(_offlineCountsKey(id)) &&
        profile != null &&
        _sameCountProfile(profile, observed.profile) &&
        raw == observed.raw &&
        !now.isBefore(observed.lastWall) &&
        elapsed >= observed.acknowledgedAt &&
        elapsed < observed.expiresAt;
    final decoded = eligible ? _decodeOfflineOverview(raw, now) : null;
    if (decoded == null) {
      // An observed invalidation is final, even if preferences/clock later
      // look identical. This getter also runs during widget build: remove
      // just its exact witness without a re-entrant listener notification.
      _countObservations.remove(id);
      return null;
    }
    observed.lastWall = now;
    return decoded;
  }

  // The shared preference cache can look enabled during another repository's
  // pending or unconfirmed write. Legacy snapshot storage does not consume
  // this proof; only reviews and new in-memory observation witnesses do.
  bool? confirmedOverviewConsent(String id) => !_siteFence.consentConfirmed(id)
      ? null
      : switch (_prefs.get(_offlineEnabledKey(id))) {
          final bool consent => consent,
          null => false,
          _ => null,
        };

  bool siteCountReviewCurrent(SavedOfflineCountsReview review, DateTime now) =>
      identical(_siteFence.countSources[review._profileId], review._revision) &&
      savedOfflineCountsReviewCurrent(review, now);

  Duration? remainingSavedCountsTime(
    SavedOfflineCountsReview review,
    DateTime now,
  ) {
    final sample = _reviewedCountSnapshot(review, now);
    final ack = _countObservations[review._profileId];
    if (sample == null ||
        ack == null ||
        !identical(ack.revision, review._revision)) {
      return null;
    }
    final elapsed = ack.expiresAt - _countPreviewElapsed();
    final wall = sample.fetchedAt.add(OfflineOverview.maxAge).difference(now);
    final remaining = elapsed < wall ? elapsed : wall;
    return remaining > Duration.zero ? remaining : null;
  }

  Future<OfflineOverview?> readReviewedOfflineCounts(
    SavedOfflineCountsReview review, {
    required DateTime Function() now,
    required bool Function() authorize,
  }) => _mutate(() async {
    if (review._consumed) return null;
    review._consumed = true;
    if (!authorize()) return null;
    return _reviewedCountSnapshot(review, now());
  });

  bool savedCountPairRosterCurrent(ConnectionProfile a, ConnectionProfile b) {
    final raw = _storedString(_profilesKey);
    if (raw == null || raw.length > 64 * 1024) return false;
    try {
      final rows = jsonDecode(raw);
      return rows is List &&
          rows.length <= maxSavedCountPairProfiles &&
          countPairLabelsUnambiguous(
            a,
            b,
            rows.whereType<Map<String, dynamic>>().map(
              (row) => (id: row['id'], name: row['name']),
            ),
          );
    } on Object {
      return false;
    }
  }

  Future<({OfflineOverview active, OfflineOverview selected})?>
  readReviewedCountPair(
    SavedOfflineCountsReview a,
    SavedOfflineCountsReview b, {
    required DateTime Function() now,
    required bool Function() authorize,
  }) => _mutate(() async {
    if (a._profileId == b._profileId || a._consumed || b._consumed) return null;
    a._consumed = b._consumed = true;
    if (!authorize()) return null;
    final at = now();
    final left = _reviewedCountSnapshot(a, at),
        right = _reviewedCountSnapshot(b, at);
    return left == null || right == null
        ? null
        : (active: left, selected: right);
  });

  // Counts-only opt-in cache. No server names, resource IDs, endpoints,
  // credentials, task logs, raw responses, or live authorization flags.
  String _offlineEnabledKey(String id) => '$_offlineEnabledPrefix$id';
  String _offlineCountsKey(String id) => '$_offlineCountsPrefix$id';

  bool offlineOverviewEnabled(String profileId) =>
      _prefs.get(_offlineEnabledKey(profileId)) == true;

  OfflineOverview? readOfflineOverview(String profileId, {DateTime? now}) {
    final key = _offlineCountsKey(profileId);
    if (_rejectedOfflineSnapshots.containsKey(key) ||
        !offlineOverviewEnabled(profileId) ||
        !readProfiles().any((profile) => profile.id == profileId)) {
      return null;
    }
    return _decodeOfflineOverview(_prefs.get(key), now);
  }

  static OfflineOverview? _decodeOfflineOverview(Object? raw, DateTime? now) {
    if (raw is! String || raw.length > 512) return null;
    try {
      return OfflineOverview.fromJson(jsonDecode(raw), now: now);
    } catch (_) {
      return null;
    }
  }

  Future<void> setOfflineOverviewEnabled(String profileId, bool value) {
    final fence = _siteFence;
    final writes = fence.beginConsent(profileId);
    retireSavedOfflineCounts(profileId);
    return _mutate(
      () => _writeOfflineOverviewConsent(
        profileId,
        value,
        fence,
        writes,
        requireProfile: true,
      ),
    );
  }

  Future<void> _writeOfflineOverviewConsent(
    String profileId,
    bool value,
    _SiteOverviewFence fence,
    _OfflineConsentWrites? writes, {
    required bool requireProfile,
  }) async {
    var dispatched = false, acknowledged = false;
    try {
      if (requireProfile &&
          !readProfiles().any((profile) => profile.id == profileId)) {
        throw StateError('Connection no longer exists.');
      }
      writes?.dispatch();
      dispatched = true;
      if (value) {
        if (!await _prefs.setBool(_offlineEnabledKey(profileId), true)) {
          throw StateError('Could not enable offline overview.');
        }
      } else {
        // Purge data before removing consent; a failure cannot claim the
        // cached data has been erased.
        await _clearOfflineOverview(profileId);
        if (!await _prefs.remove(_offlineEnabledKey(profileId))) {
          throw StateError('Could not disable offline overview.');
        }
      }
      acknowledged = true;
    } finally {
      fence.finishConsent(
        profileId,
        writes,
        dispatched: dispatched,
        acknowledged: acknowledged,
      );
    }
  }

  Future<void> saveOfflineOverview(
    String profileId,
    OfflineOverview summary, {
    bool Function()? canWrite,
  }) {
    retireSavedOfflineCounts(profileId);
    final pending = Object();
    _pendingCountObservations[profileId] = pending;
    // Capture consent before queueing. A subsequent consent change erases
    // this exact permit, even if the optimistic value later becomes true.
    if (confirmedOverviewConsent(profileId) == true) {
      _siteFence.countSources[profileId] = pending;
    }
    return _mutate(() async {
      try {
        if (canWrite?.call() == false ||
            !offlineOverviewEnabled(profileId) ||
            !readProfiles().any((profile) => profile.id == profileId) ||
            OfflineOverview.fromJson(summary.toJson()) == null) {
          return;
        }
        final raw = jsonEncode(summary.toJson());
        if (raw.length > 512) return;
        final key = _offlineCountsKey(profileId);
        final profile = _exactCountPreviewProfile(profileId);
        final configuration = profile == null
            ? null
            : offlineCacheScope(profileId);
        await _replaceOfflineSnapshot(
          key,
          () => _prefs.setString(key, raw),
          'Could not save offline overview.',
        );
        final now = DateTime.now();
        final age = now.difference(summary.fetchedAt);
        final elapsed = _countPreviewElapsed();
        if (profile != null &&
            configuration != null &&
            identical(_pendingCountObservations[profileId], pending) &&
            identical(_offlineCacheScopes[profileId], configuration) &&
            identical(_siteFence.countSources[profileId], pending) &&
            confirmedOverviewConsent(profileId) == true &&
            canWrite?.call() != false &&
            !age.isNegative &&
            age < OfflineOverview.maxAge &&
            _prefs.get(key) == raw) {
          _countObservations[profileId] = _AcknowledgedCounts(
            profile,
            configuration,
            raw,
            now,
            elapsed,
            elapsed + (OfflineOverview.maxAge - age),
          );
          _siteFence.countSources[profileId] =
              _countObservations[profileId]!.revision;
          _countObservationChanges.value++;
        }
      } finally {
        if (identical(_siteFence.countSources[profileId], pending)) {
          _siteFence.forgetCount(profileId);
        }
        if (identical(_pendingCountObservations[profileId], pending)) {
          _pendingCountObservations.remove(profileId);
        }
      }
    });
  }

  Future<void> _clearOfflineOverview(String profileId) {
    retireSavedOfflineCounts(profileId);
    final key = _offlineCountsKey(profileId);
    return _replaceOfflineSnapshot(
      key,
      () => _prefs.remove(key),
      'Could not clear offline overview.',
    );
  }

  String _offlineInventoryEnabledKey(String id) =>
      '$_offlineInventoryEnabledPrefix$id';
  String _offlineInventoryKey(String id) => '$_offlineInventoryPrefix$id';

  bool offlineInventoryEnabled(String profileId) =>
      _prefs.get(_offlineInventoryEnabledKey(profileId)) == true;

  OfflineInventorySnapshot? readOfflineInventory(
    String profileId, {
    DateTime? now,
  }) {
    final key = _offlineInventoryKey(profileId);
    if (_rejectedOfflineSnapshots.containsKey(key) ||
        !offlineInventoryEnabled(profileId) ||
        !readProfiles().any((profile) => profile.id == profileId)) {
      return null;
    }
    return _decodeOfflineInventory(_prefs.get(key), now);
  }

  static OfflineInventorySnapshot? _decodeOfflineInventory(
    Object? raw,
    DateTime? now,
  ) {
    if (raw is! String || raw.length > maxOfflineInventorySerializedBytes) {
      return null;
    }
    try {
      return OfflineInventorySnapshot.fromJson(jsonDecode(raw), now: now);
    } catch (_) {
      return null;
    }
  }

  /// Best-effort foreground maintenance of the two existing cache namespaces.
  Future<void> pruneOfflineCaches(
    DateTime Function() clock,
  ) => _mutate(() async {
    final profileIds = readProfiles().map((profile) => profile.id).toSet();
    final now = clock();
    // Inspect the current value inside the write queue. A refresh may have
    // replaced an expired snapshot before this operation reached the queue.
    for (final key in _prefs.getKeys()) {
      final counts = key.startsWith(_offlineCountsPrefix);
      final prefix = counts ? _offlineCountsPrefix : _offlineInventoryPrefix;
      if (!key.startsWith(prefix)) continue;
      final id = key.substring(prefix.length);
      final consent = counts
          ? offlineOverviewEnabled(id)
          : offlineInventoryEnabled(id);
      if (profileIds.contains(id) && consent) {
        final raw = _prefs.get(key);
        final valid = counts
            ? _decodeOfflineOverview(raw, now) != null
            : _decodeOfflineInventory(raw, now) != null;
        if (valid) continue;
      }
      if (counts) retireSavedOfflineCounts(id);
      try {
        await _prefs.remove(key);
      } catch (_) {
        // Reads already reject unusable records. A platform write failure must
        // not block connection setup or cleanup of the other cache entries.
      }
    }
  });

  Future<void> setOfflineInventoryEnabled(String profileId, bool value) =>
      _mutate(() async {
        if (!readProfiles().any((profile) => profile.id == profileId)) {
          throw StateError('Connection no longer exists.');
        }
        if (value) {
          if (!await _prefs.setBool(
            _offlineInventoryEnabledKey(profileId),
            true,
          )) {
            throw StateError('Could not enable offline inventory.');
          }
        } else {
          await _clearOfflineInventory(profileId);
          if (!await _prefs.remove(_offlineInventoryEnabledKey(profileId))) {
            throw StateError('Could not disable offline inventory.');
          }
        }
      });

  Future<void> saveOfflineInventory(
    String profileId,
    OfflineInventorySnapshot snapshot, {
    bool Function()? canWrite,
  }) => _mutate(() async {
    if (canWrite?.call() == false ||
        !offlineInventoryEnabled(profileId) ||
        !readProfiles().any((profile) => profile.id == profileId) ||
        OfflineInventorySnapshot.fromJson(snapshot.toJson()) == null) {
      return;
    }
    final raw = jsonEncode(snapshot.toJson());
    if (raw.length > maxOfflineInventorySerializedBytes) {
      await _clearOfflineInventory(profileId);
      return;
    }
    final key = _offlineInventoryKey(profileId);
    await _replaceOfflineSnapshot(
      key,
      () => _prefs.setString(key, raw),
      'Could not save offline inventory.',
    );
  });

  Future<void> clearOfflineInventory(
    String profileId, {
    bool Function()? canWrite,
  }) => _mutate(() async {
    if (canWrite?.call() == false) return;
    await _clearOfflineInventory(profileId);
  });

  /// Claims a still-current local review once, at the front of the same queue
  /// as snapshot writes and configuration changes. Once claimed, finish both
  /// deletes even if the UI goes away, and never treat a false write as success.
  Future<OfflineCacheClearResult> clearReviewedOfflineSnapshots(
    String id, {
    required Object configuration,
    required Object? revision,
    required bool Function() authorize,
    required void Function() onDispatch,
  }) => _mutate(() async {
    if (!identical(_offlineCacheScopes[id], configuration) ||
        !identical(_manualCacheRevisions[configuration], revision) ||
        !authorize()) {
      return OfflineCacheClearResult.expired;
    }
    final rejection = Object();
    _manualCacheRevisions[configuration] = rejection;
    _rejectedOfflineSnapshots[_offlineCountsKey(id)] = rejection;
    _rejectedOfflineSnapshots[_offlineInventoryKey(id)] = rejection;
    // Serialized masks prevent a synchronous read from exposing stale data
    // if either native delete is rejected or its acknowledgement is lost.
    bool confirmed = true;
    final counts = _clearOfflineOverview(id);
    try {
      onDispatch();
    } catch (_) {
      // A view observer cannot cancel an erasure already dispatched.
      confirmed = false;
    }
    try {
      await counts;
    } catch (_) {
      confirmed = false;
    }
    try {
      await _clearOfflineInventory(id);
    } catch (_) {
      confirmed = false;
    }
    return confirmed
        ? OfflineCacheClearResult.cleared
        : OfflineCacheClearResult.unconfirmed;
  });

  /// Both erasures occupy one queue slot, ahead of any newer observation.
  Future<void> clearOfflineCaches(String profileId, {required Object scope}) {
    if (!identical(_offlineCacheScopes[profileId], scope)) {
      return Future<void>.value();
    }
    retireSavedOfflineCounts(profileId);
    // A new activation can read preferences while the write queue is busy.
    // Reject reads immediately without waiting for the serialized erasure.
    final rejection = Object();
    _rejectedOfflineSnapshots[_offlineCountsKey(profileId)] = rejection;
    _rejectedOfflineSnapshots[_offlineInventoryKey(profileId)] = rejection;
    return _mutate(() async {
      if (!identical(_offlineCacheScopes[profileId], scope)) return;
      try {
        await _clearOfflineOverview(profileId);
      } finally {
        await _clearOfflineInventory(profileId);
      }
    });
  }

  Future<void> _replaceOfflineSnapshot(
    String key,
    Future<bool> Function() replace,
    String failure,
  ) async {
    final rejection = _rejectedOfflineSnapshots[key];
    if (!await replace()) throw StateError(failure);
    if (rejection != null &&
        identical(_rejectedOfflineSnapshots[key], rejection)) {
      _rejectedOfflineSnapshots.remove(key);
    }
  }

  Future<void> _clearOfflineInventory(String profileId) {
    final key = _offlineInventoryKey(profileId);
    return _replaceOfflineSnapshot(
      key,
      () => _prefs.remove(key),
      'Could not clear offline inventory.',
    );
  }

  List<ForegroundThresholdAlertRule> readThresholdAlertRules(String profileId) {
    final raw = _storedString(_thresholdRulesKey);
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return [];
      final items = decoded[profileId];
      if (items is! List) return [];
      final rules = <ForegroundThresholdAlertRule>[];
      final ids = <String>{};
      for (final item in items) {
        if (item is! Map) continue;
        try {
          final rule = ForegroundThresholdAlertRule.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (!ids.add(rule.id)) continue;
          rules.add(rule);
          if (rules.length == maxForegroundThresholdRules) break;
        } on FormatException {
          continue;
        }
      }
      return List.unmodifiable(rules);
    } catch (_) {
      return [];
    }
  }

  Future<void> saveThresholdAlertRule(
    String profileId,
    ForegroundThresholdAlertRule rule,
  ) => _mutate(() async {
    if (!readProfiles().any((profile) => profile.id == profileId)) {
      throw StateError('Connection no longer exists.');
    }
    final validated = ForegroundThresholdAlertRule.fromJson(rule.toJson());
    final root = _readThresholdRulesRoot();
    final rules = readThresholdAlertRules(profileId).toList();
    final index = rules.indexWhere((item) => item.id == validated.id);
    if (index >= 0) {
      rules[index] = validated;
    } else {
      if (rules.length >= maxForegroundThresholdRules) {
        throw StateError('Foreground threshold rule limit reached.');
      }
      rules.add(validated);
    }
    root[profileId] = rules.map((item) => item.toJson()).toList();
    final saved = await _prefs.setString(_thresholdRulesKey, jsonEncode(root));
    if (!saved) {
      throw StateError('Could not save foreground threshold rule.');
    }
  });

  Future<void> deleteThresholdAlertRule(String profileId, String ruleId) =>
      _mutate(() async {
        if (!readProfiles().any((profile) => profile.id == profileId)) {
          throw StateError('Connection no longer exists.');
        }
        final root = _readThresholdRulesRoot();
        final rules = readThresholdAlertRules(
          profileId,
        ).where((item) => item.id != ruleId).toList();
        if (rules.isEmpty) {
          root.remove(profileId);
        } else {
          root[profileId] = rules.map((item) => item.toJson()).toList();
        }
        final saved = root.isEmpty
            ? await _prefs.remove(_thresholdRulesKey)
            : await _prefs.setString(_thresholdRulesKey, jsonEncode(root));
        if (!saved) {
          throw StateError('Could not delete foreground threshold rule.');
        }
      });

  Map<String, dynamic> _readThresholdRulesRoot() {
    final raw = _storedString(_thresholdRulesKey);
    if (raw == null) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _clearThresholdAlertRules(String profileId) async {
    final raw = _prefs.get(_thresholdRulesKey);
    if (raw == null) return;
    Map<String, dynamic> root;
    try {
      final decoded = raw is String ? jsonDecode(raw) : null;
      if (decoded is! Map<String, dynamic>) {
        final removed = await _prefs.remove(_thresholdRulesKey);
        if (!removed) {
          throw StateError('Could not clear foreground threshold rules.');
        }
        return;
      }
      root = Map<String, dynamic>.from(decoded);
    } catch (error) {
      if (error is StateError) rethrow;
      final removed = await _prefs.remove(_thresholdRulesKey);
      if (!removed) {
        throw StateError('Could not clear foreground threshold rules.');
      }
      return;
    }
    if (!root.containsKey(profileId)) return;
    root.remove(profileId);
    final saved = root.isEmpty
        ? await _prefs.remove(_thresholdRulesKey)
        : await _prefs.setString(_thresholdRulesKey, jsonEncode(root));
    if (!saved) {
      throw StateError('Could not clear foreground threshold rules.');
    }
  }

  List<IncidentHistoryEntry> readIncidentHistory(String profileId) =>
      readIncidentHistorySnapshot(profileId).entries;

  /// Preserve tolerant legacy display, but don't export aggregates if the
  /// retained source had discarded/ambiguous rows. Never store this flag.
  ({List<IncidentHistoryEntry> entries, bool usableForHandoff})
  readIncidentHistorySnapshot(String profileId) {
    const empty = <IncidentHistoryEntry>[];
    final raw = _prefs.get(_incidentHistoryKey);
    if (raw == null) return (entries: empty, usableForHandoff: true);
    if (raw is! String) return (entries: empty, usableForHandoff: false);
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return (entries: empty, usableForHandoff: false);
      }
      final items = decoded[profileId];
      if (!decoded.containsKey(profileId)) {
        return (entries: empty, usableForHandoff: true);
      }
      if (items is! List) return (entries: empty, usableForHandoff: false);
      final entries = <IncidentHistoryEntry>[];
      final ids = <String>{};
      var usable = items.length <= maxPersistedIncidentHistory;
      final comparableIds = <String>{};
      // The history writer emits UTC ISO timestamps. The legacy parser tolerates
      // timezone-less and calendar-overflow dates; keep display compatible, but
      // don't turn such a value into an authoritative UTC handoff timestamp.
      bool exactDate(Object? value, DateTime? date) =>
          value == date?.toUtc().toIso8601String();
      for (final item in items) {
        if (item is! Map) {
          usable = false;
          continue;
        }
        try {
          final entry = IncidentHistoryEntry.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (item['occurrence_id'] != entry.occurrenceId ||
              !comparableIds.add(entry.occurrenceId.toLowerCase()) ||
              !exactDate(item['first_seen'], entry.firstSeen) ||
              !exactDate(item['last_seen'], entry.lastSeen) ||
              !exactDate(item['reviewed_at'], entry.reviewedAt) ||
              !exactDate(
                item['no_longer_observed_at'],
                entry.noLongerObservedAt,
              ) ||
              !exactDate(
                item['scheduled_observed_at'],
                entry.scheduledObservedAt,
              )) {
            usable = false;
          }
          if (!ids.add(entry.occurrenceId)) continue;
          entries.add(entry);
          if (entries.length == maxPersistedIncidentHistory) break;
        } on FormatException {
          usable = false;
          continue;
        }
      }
      entries.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
      return (
        entries: List<IncidentHistoryEntry>.unmodifiable(entries),
        usableForHandoff: usable,
      );
    } catch (_) {
      return (entries: empty, usableForHandoff: false);
    }
  }

  /// Best-effort upgrade of the old raw task details, across all profiles.
  /// Runs in the same queue as history writes and connection deletions.
  Future<void> removeLegacyTaskIncidentDetails() async {
    try {
      await _mutate(() async {
        final root = _readIncidentHistoryRoot();
        var changed = false;
        for (final entries in root.values.whereType<List<dynamic>>()) {
          for (final entry in entries.whereType<Map<String, dynamic>>()) {
            if (entry['source'] == 'task' &&
                entry['detail'] != savedTaskIncidentDetail) {
              entry['detail'] = savedTaskIncidentDetail;
              changed = true;
            }
          }
        }
        if (changed) {
          await _prefs.setString(_incidentHistoryKey, jsonEncode(root));
        }
      });
    } catch (_) {
      // The read path independently hides legacy text. Retry on next launch.
    }
  }

  Future<void> saveIncidentHistory(
    String profileId,
    Iterable<IncidentHistoryEntry> entries,
  ) => _mutate(() async {
    // A queued best-effort history save must never resurrect metadata for a
    // connection that was deleted while the write was waiting.
    if (!readProfiles().any((profile) => profile.id == profileId)) return;
    final root = _readIncidentHistoryRoot();
    final validated = <IncidentHistoryEntry>[];
    final ids = <String>{};
    for (final entry in entries) {
      try {
        final item = IncidentHistoryEntry.fromJson(entry.toJson());
        if (!ids.add(item.occurrenceId)) continue;
        validated.add(item);
        if (validated.length == maxPersistedIncidentHistory) break;
      } on FormatException {
        continue;
      }
    }
    if (validated.isEmpty) {
      root.remove(profileId);
    } else {
      root[profileId] = validated.map((entry) => entry.toJson()).toList();
    }
    final saved = root.isEmpty
        ? await _prefs.remove(_incidentHistoryKey)
        : await _prefs.setString(_incidentHistoryKey, jsonEncode(root));
    if (!saved) throw StateError('Could not save incident history.');
  });

  Map<String, dynamic> _readIncidentHistoryRoot() {
    final raw = _storedString(_incidentHistoryKey);
    if (raw == null) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _clearIncidentHistory(String profileId) async {
    final raw = _prefs.get(_incidentHistoryKey);
    if (raw == null) return;
    Map<String, dynamic> root;
    try {
      final decoded = raw is String ? jsonDecode(raw) : null;
      if (decoded is! Map<String, dynamic>) {
        final removed = await _prefs.remove(_incidentHistoryKey);
        if (!removed) throw StateError('Could not clear incident history.');
        return;
      }
      root = Map<String, dynamic>.from(decoded);
    } catch (error) {
      if (error is StateError) rethrow;
      final removed = await _prefs.remove(_incidentHistoryKey);
      if (!removed) throw StateError('Could not clear incident history.');
      return;
    }
    if (!root.containsKey(profileId)) return;
    root.remove(profileId);
    final saved = root.isEmpty
        ? await _prefs.remove(_incidentHistoryKey)
        : await _prefs.setString(_incidentHistoryKey, jsonEncode(root));
    if (!saved) throw StateError('Could not clear incident history.');
  }

  String _restoreTestsKey(String id) => 'restore_tests_v1:$id';

  // SharedPreferences updates the in-memory cache before the platform write
  // succeeds. Do not display or carry forward an unacknowledged declaration.
  final _priorRestoreTests = <String, String?>{};
  // The Android vault uses asynchronous disk writes. Even an acknowledged
  // token rollback can only prove identity in this process, not on restart.
  // A null payload blocks new writes when no old identity could be proven.
  final _restoreTestsAfterTokenRollback = <String, String?>{};

  bool canEditRestoreTests(String profileId) =>
      !_restoreTestsAfterTokenRollback.containsKey(_restoreTestsKey(profileId));

  String? _savedRestoreTests(String key) => _priorRestoreTests.containsKey(key)
      ? _priorRestoreTests[key]
      : _storedString(key);

  bool _sameRestoreProfile(ConnectionProfile profile) => readProfiles().any(
    (saved) =>
        saved.id == profile.id &&
        saved.endpoint == profile.endpoint &&
        saved.allowInvalidCertificates == profile.allowInvalidCertificates,
  );

  Map<GuestBackupArchive, RestoreTestRecord> readRestoreTests(
    ConnectionProfile profile,
    Iterable<GuestBackupArchive> visibleArchives,
  ) {
    final key = _restoreTestsKey(profile.id);
    final data = _restoreTestsAfterTokenRollback.containsKey(key)
        ? _restoreTestsAfterTokenRollback[key]
        : _savedRestoreTests(key);
    if (data == null || !_sameRestoreProfile(profile)) return const {};
    final reports = decodeRestoreTests(data);
    if (reports.isEmpty) return const {};
    return {
      for (final archive in visibleArchives)
        if (reports[restoreTestKey(profile, archive)] case final report?)
          if (restoreTestDayError(report.day, archive) == null) archive: report,
    };
  }

  Future<void> saveRestoreTest(
    ConnectionProfile profile,
    GuestBackupArchive archive,
    RestoreTestRecord? report, {
    bool Function()? canWrite,
  }) => _mutate(() async {
    if (canWrite?.call() == false) return;
    if (!_sameRestoreProfile(profile)) {
      throw StateError('Connection changed or no longer exists.');
    }
    if (!canEditRestoreTests(profile.id)) {
      throw StateError('Restart VirtHelm before editing restore test reports.');
    }
    if (report != null && restoreTestDayError(report.day, archive) != null) {
      throw const FormatException('Invalid restore test date.');
    }
    final key = _restoreTestsKey(profile.id);
    final reports = decodeRestoreTests(_savedRestoreTests(key));
    final digest = restoreTestKey(profile, archive);
    reports.remove(digest);
    if (report != null) reports[digest] = report;
    if (reports.length > maxRestoreTests) reports.remove(reports.keys.first);
    await _replaceRestoreTests(
      key,
      reports.isEmpty ? null : jsonEncode(_restoreTestPayload(reports)),
    );
  });

  Map<String, Object> _restoreTestPayload(
    Map<String, RestoreTestRecord> reports,
  ) => {
    for (final entry in reports.entries)
      entry.key: {'day': entry.value.day, 'outcome': entry.value.outcome.name},
  };

  /// Mask existing reports durably before credentials or endpoint change.
  /// The envelope contains only the same bounded, validated report metadata.
  Future<String?> _quarantineRestoreTests(String key) async {
    final reports = decodeRestoreTests(_savedRestoreTests(key));
    // An unacknowledged report write may still have reached disk. Mask it
    // even when there was no prior confirmed report to restore on rollback.
    if (reports.isEmpty && !_priorRestoreTests.containsKey(key)) return null;
    final payload = _restoreTestPayload(reports);
    final previous = reports.isEmpty ? null : jsonEncode(payload);
    try {
      await _replaceRestoreTests(key, jsonEncode({'quarantined': payload}));
    } catch (_) {
      // No connection change was started. Try to restore the original
      // visibility in case the quarantine reached disk without an ACK.
      try {
        await _replaceRestoreTests(key, previous);
      } catch (_) {}
      rethrow;
    }
    return previous;
  }

  Future<void> _replaceRestoreTests(String key, String? contents) async {
    if (contents == null &&
        _prefs.get(key) == null &&
        !_priorRestoreTests.containsKey(key)) {
      return;
    }
    _priorRestoreTests.putIfAbsent(key, () => _storedString(key));
    final saved = contents == null
        ? await _prefs.remove(key)
        : await _prefs.setString(key, contents);
    if (!saved) throw StateError('Could not update local restore tests.');
    _priorRestoreTests.remove(key);
  }

  String _nodeFavoritesKey(String id) => 'node_favorites_v1:$id';

  Set<String> readNodeFavorites(String profileId) {
    final raw = _prefs.get(_nodeFavoritesKey(profileId));
    if (raw is! List) return <String>{};
    return raw.whereType<String>().where(Node.canFavoriteName).toSet();
  }

  Future<void> setNodeFavorite(
    ConnectionProfile profile,
    String name,
    bool favorite, {
    bool Function()? canWrite,
  }) => _mutate(() async {
    if (canWrite?.call() == false) return;
    if (!readProfiles().any(
      (saved) => saved.id == profile.id && saved.endpoint == profile.endpoint,
    )) {
      throw StateError('Connection changed or no longer exists.');
    }
    if (!Node.canFavoriteName(name)) {
      throw const FormatException('Invalid node.');
    }
    final favorites = readNodeFavorites(profile.id);
    final changed = favorite ? favorites.add(name) : favorites.remove(name);
    if (!changed) return;
    if (favorites.isEmpty) {
      await _clearNodeFavorites(profile.id);
    } else if (!await _prefs.setStringList(
      _nodeFavoritesKey(profile.id),
      favorites.toList()..sort(),
    )) {
      throw StateError('Could not update node favorites.');
    }
  });

  Future<void> _clearNodeFavorites(String id) async {
    final key = _nodeFavoritesKey(id);
    if (_prefs.containsKey(key) && !await _prefs.remove(key)) {
      throw StateError('Could not clear node favorites.');
    }
  }

  Set<String> readGuestFavorites(String profileId) {
    final raw = _storedString(_favoritesKey);
    if (raw == null) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return <String>{};
      final values = decoded[profileId];
      if (values is! List) return <String>{};
      return values.whereType<String>().toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> setGuestFavorite(
    String profileId,
    String guestKey,
    bool favorite,
  ) => _mutate(() async {
    if (!readProfiles().any((profile) => profile.id == profileId)) {
      throw StateError('Connection no longer exists.');
    }
    final raw = _storedString(_favoritesKey);
    final decoded = <String, dynamic>{};
    if (raw != null) {
      try {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) decoded.addAll(value);
      } catch (_) {}
    }
    final favorites = readGuestFavorites(profileId);
    if (favorite) {
      favorites.add(guestKey);
    } else {
      favorites.remove(guestKey);
    }
    if (favorites.isEmpty) {
      decoded.remove(profileId);
    } else {
      final sorted = favorites.toList()..sort();
      decoded[profileId] = sorted;
    }
    final saved = decoded.isEmpty
        ? await _prefs.remove(_favoritesKey)
        : await _prefs.setString(_favoritesKey, jsonEncode(decoded));
    if (!saved) throw StateError('Could not update guest favorites.');
  });

  static final _guestWriteStates = Expando<_GuestViewWrites>();
  _GuestViewWrites get _guestWrites =>
      _guestWriteStates[_prefs] ??= _GuestViewWrites();

  Object? get _guestRaw {
    final before = _guestWrites.beforeImport;
    return before != null ? before.$1 : _prefs.get(_guestViewsKey);
  }

  static const _maxGuestPresetRootUnits = 2 * 1024 * 1024;

  /// Transfer is stricter than the tolerant ordinary reader: never append to
  /// a malformed/over-limit roster or erase a future version's unknown scope.
  Map<String, dynamic>? _strictGuestRoot(String id) {
    final raw = _guestRaw;
    if (raw == null) return {};
    if (raw is! String || raw.length > _maxGuestPresetRootUnits) return null;
    try {
      final root = jsonDecode(raw);
      if (root is! Map<String, dynamic>) return null;
      if (!root.containsKey(id)) return root;
      final list = root[id];
      if (list is! List || list.length > maxSavedGuestViews) return null;
      final names = <String>{}, ids = <String>{};
      for (final row in list) {
        if (row is! Map<String, dynamic>) return null;
        final view = SavedGuestView.fromJson(row);
        final canonical = view.toJson();
        // Legacy views may have arbitrary display labels. Never render an
        // unsafe or indistinguishable choice in the transfer picker.
        final name = PortableGuestFilter.localNameKey(view.name);
        if (name == null ||
            row.entries.any(
              (e) =>
                  !canonical.containsKey(e.key) || canonical[e.key] != e.value,
            ) ||
            !ids.add(view.id) ||
            !names.add(name)) {
          return null;
        }
      }
      return root;
    } on FormatException {
      return null;
    }
  }

  bool guestPresetDestinationCurrent(ConnectionProfile profile) {
    final raw = _storedString(_profilesKey);
    final alias = savedCountsLabelKey(profile.name, selected: true);
    if (raw == null ||
        raw.length > 64 * 1024 ||
        alias == null ||
        alias.isEmpty) {
      return false;
    }
    try {
      final rows = jsonDecode(raw);
      if (rows is! List || rows.length > maxSavedCountPairProfiles) {
        return false;
      }
      var exact = 0;
      for (final row in rows) {
        if (row is! Map<String, dynamic> ||
            row['name'] is! String ||
            row['id'] is! String) {
          return false;
        }
        if (row['id'] == profile.id) {
          if (++exact != 1 ||
              !mapEquals(
                ConnectionProfile.fromJson(row).toJson(),
                profile.toJson(),
              )) {
            return false;
          }
        } else {
          final other = savedCountsLabelKey(row['name'] as String);
          if (other == null || other == alias) return false;
        }
      }
      return exact == 1;
    } on Object {
      return false;
    }
  }

  Object? portableGuestRevision(String id) {
    final writes = _guestWrites;
    if (writes.pending != 0 ||
        writes.uncertain ||
        _strictGuestRoot(id) == null) {
      return null;
    }
    final raw = _guestRaw as String?;
    if (raw != writes.observedRaw) {
      writes.revision = Object();
      writes.observedRaw = raw;
    }
    return (writes.revision, id);
  }

  /// Invalidate open previews immediately on queueing. Preserve normal saved
  /// view upserts; only the explicit import path below is add-only.
  Future<T> _scheduleGuestWrite<T>(
    Future<T> Function(Object ticket) work, {
    bool inRepositoryQueue = false,
  }) {
    final gate = _guestWrites, ticket = Object();
    gate.revision = ticket;
    gate.pending++;
    Future<T> run() => gate.serialize(() => work(ticket));
    return (inRepositoryQueue ? run() : _mutate(run)).whenComplete(
      () => gate.pending--,
    );
  }

  Future<bool> appendPortableGuestFilter({
    required String profileId,
    required Object reviewedRevision,
    required PortableGuestFilter filter,
    required String localName,
    required bool Function() authorize,
  }) {
    if (!authorize() || portableGuestRevision(profileId) != reviewedRevision) {
      return Future.value(false);
    }
    final labelKey = PortableGuestFilter.localNameKey(localName);
    if (labelKey == null) return Future.value(false);
    final view = filter.localView(localName);
    final approvedRaw = _guestRaw;
    return _scheduleGuestWrite((ticket) async {
      if (!identical(_guestWrites.revision, ticket) ||
          _guestRaw != approvedRaw ||
          _guestWrites.uncertain ||
          !authorize() ||
          !readProfiles().any((p) => p.id == profileId)) {
        return false;
      }
      final root = _strictGuestRoot(profileId);
      if (root == null) return false;
      final rows = (root[profileId] as List?) ?? [];
      if (rows.length >= maxSavedGuestViews ||
          rows.any(
            (row) =>
                row['id'] == view.id ||
                savedCountsLabelKey(row['name'] as String) == labelKey,
          )) {
        return false;
      }
      root[profileId] = [...rows, view.toJson()];
      final encoded = jsonEncode(root);
      if (encoded.length > _maxGuestPresetRootUnits) return false;
      _guestWrites.beforeImport = (_guestRaw as String?,);
      try {
        if (await _writeGuestPreference(
          () => _prefs.setString(_guestViewsKey, encoded),
        )) {
          return true;
        }
      } catch (_) {
        // No retry: the platform may already have written the value.
      }
      // Legacy SharedPreferences writes optimistically. Keep the previous
      // acknowledged guest roster pinned rather than globally reloading and
      // risking loss of an unrelated write's cached value. Only another
      // acknowledged ordinary guest write (or a fresh process) may recover.
      return false;
    });
  }

  Future<bool> _writeGuestPreference(Future<bool> Function() write) async {
    _guestWrites.uncertain = true;
    final confirmed = await write();
    if (confirmed) {
      _guestWrites.uncertain = false;
      _guestWrites.beforeImport = null;
    }
    return confirmed;
  }

  List<SavedGuestView> readGuestViews(String profileId) {
    final raw = _guestRaw;
    if (raw is! String) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return [];
      final items = decoded[profileId];
      if (items is! List) return [];
      final views = <SavedGuestView>[];
      final ids = <String>{};
      final names = <String>{};
      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        try {
          final view = SavedGuestView.fromJson(item);
          final normalizedName = view.name.toLowerCase();
          if (!ids.add(view.id) || !names.add(normalizedName)) continue;
          views.add(view);
          if (views.length == maxSavedGuestViews) break;
        } on FormatException {
          continue;
        }
      }
      return List.unmodifiable(views);
    } catch (_) {
      return [];
    }
  }

  Future<void> saveGuestView(String profileId, SavedGuestView view) =>
      _scheduleGuestWrite((_) async {
        if (!readProfiles().any((profile) => profile.id == profileId)) {
          throw StateError('Connection no longer exists.');
        }
        final validated = SavedGuestView.fromJson(view.toJson());
        final root = _readGuestViewsRoot();
        final views = readGuestViews(profileId).toList();
        final idIndex = views.indexWhere((item) => item.id == validated.id);
        final nameIndex = views.indexWhere(
          (item) => item.name.toLowerCase() == validated.name.toLowerCase(),
        );
        if (idIndex >= 0 && nameIndex >= 0 && idIndex != nameIndex) {
          throw StateError('A saved view already uses this name.');
        }
        final index = idIndex >= 0 ? idIndex : nameIndex;
        final replacement = index >= 0 && idIndex < 0
            ? validated.withId(views[index].id)
            : validated;
        if (index >= 0) {
          views[index] = replacement;
        } else {
          if (views.length >= maxSavedGuestViews) {
            throw StateError('Saved view limit reached.');
          }
          views.add(replacement);
        }
        root[profileId] = views.map((item) => item.toJson()).toList();
        final saved = await _writeGuestPreference(
          () => _prefs.setString(_guestViewsKey, jsonEncode(root)),
        );
        if (!saved) throw StateError('Could not save guest view.');
      });

  Future<void> deleteGuestView(String profileId, String viewId) =>
      _scheduleGuestWrite((_) async {
        if (!readProfiles().any((profile) => profile.id == profileId)) {
          throw StateError('Connection no longer exists.');
        }
        final root = _readGuestViewsRoot();
        final views = readGuestViews(
          profileId,
        ).where((item) => item.id != viewId).toList();
        if (views.isEmpty) {
          root.remove(profileId);
        } else {
          root[profileId] = views.map((item) => item.toJson()).toList();
        }
        final saved = root.isEmpty
            ? await _writeGuestPreference(() => _prefs.remove(_guestViewsKey))
            : await _writeGuestPreference(
                () => _prefs.setString(_guestViewsKey, jsonEncode(root)),
              );
        if (!saved) throw StateError('Could not delete guest view.');
      });

  Map<String, dynamic> _readGuestViewsRoot() {
    final raw = _guestRaw;
    if (raw is! String) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _clearGuestViews(String profileId) =>
      _scheduleGuestWrite((_) async {
        final raw = _guestRaw;
        if (raw == null) return;
        Map<String, dynamic> root;
        try {
          final decoded = raw is String ? jsonDecode(raw) : null;
          if (decoded is! Map<String, dynamic>) {
            final removed = await _writeGuestPreference(
              () => _prefs.remove(_guestViewsKey),
            );
            if (!removed) throw StateError('Could not clear guest views.');
            return;
          }
          root = decoded;
        } catch (error) {
          if (error is StateError) rethrow;
          final removed = await _writeGuestPreference(
            () => _prefs.remove(_guestViewsKey),
          );
          if (!removed) throw StateError('Could not clear guest views.');
          return;
        }
        if (!root.containsKey(profileId)) return;
        root.remove(profileId);
        final saved = root.isEmpty
            ? await _writeGuestPreference(() => _prefs.remove(_guestViewsKey))
            : await _writeGuestPreference(
                () => _prefs.setString(_guestViewsKey, jsonEncode(root)),
              );
        if (!saved) throw StateError('Could not clear guest views.');
      }, inRepositoryQueue: true);

  Future<void> _clearGuestFavorites(String profileId) async {
    final raw = _prefs.get(_favoritesKey);
    if (raw == null) return;
    try {
      final decoded = raw is String ? jsonDecode(raw) : null;
      if (decoded is! Map<String, dynamic>) {
        final removed = await _prefs.remove(_favoritesKey);
        if (!removed) throw StateError('Could not clear guest favorites.');
        return;
      }
      if (!decoded.containsKey(profileId)) return;
      decoded.remove(profileId);
      final saved = decoded.isEmpty
          ? await _prefs.remove(_favoritesKey)
          : await _prefs.setString(_favoritesKey, jsonEncode(decoded));
      if (!saved) throw StateError('Could not clear guest favorites.');
    } catch (error) {
      if (error is StateError) rethrow;
      final removed = await _prefs.remove(_favoritesKey);
      if (!removed) throw StateError('Could not clear guest favorites.');
    }
  }

  // Ephemeral only. No new preference keys or platform calls.
  static final _siteOverviewFences = Expando<_SiteOverviewFence>();
  _SiteOverviewFence get _siteFence =>
      _siteOverviewFences[_prefs] ??= _SiteOverviewFence();
  Object? get stableSiteOverviewRevision =>
      _siteFence.renaming || _siteFence.uncertainRename
      ? null
      : _siteFence.ready;
  bool get siteRenameUnconfirmed => _siteFence.uncertainRename;
  bool get canEditProfileMetadata =>
      !_siteFence.renaming && !siteRenameUnconfirmed;

  /// Reserve before a user-driven Add/Edit/Remove preflight: it can touch a
  /// scheduler, credential, session or gateway before the repository write.
  /// Do not reorder those operations, and do not serialize other ordinary
  /// commands; simply exclude a concurrent whole-roster rename.
  Future<T> guardProfileEdit<T>(Future<T> Function() run) async {
    final gate = _siteFence;
    if (!canEditProfileMetadata) {
      throw PveFailure(
        siteRenameUnconfirmed
            ? 'Site rename not confirmed. Fully restart VirtHelm before editing saved connections.'
            : 'A local site rename is still being saved.',
      );
    }
    gate.profileIntents++;
    gate.profileChanged();
    try {
      return await run();
    } finally {
      gate.profileIntents--;
      gate.profileChanged();
    }
  }

  Object? get siteRenameRevision =>
      _siteFence.profileIntents == 0 && stableSiteOverviewRevision != null
      ? _siteFence.profileRevision
      : null;

  // Only operations affecting profile identity, active selection or metadata
  // participate. Consent, saved views and other keys keep their own protocols.
  Future<T> _profileMutation<T>(
    Future<T> Function() work, {
    bool writesMetadata = true,
  }) {
    final gate = _siteFence;
    gate.profileIntents++;
    gate.profileChanged();
    return _mutate(
      () => gate.serializeProfile(() {
        if (writesMetadata && gate.uncertainRename) {
          throw StateError(
            'Site rename not confirmed. Restart VirtHelm before editing saved connections.',
          );
        }
        return work();
      }),
    ).whenComplete(() {
      gate.profileIntents--;
      gate.profileChanged();
    });
  }

  Listenable get siteOverviewChanges => _siteFence;

  String? _siteSource;
  ConnectionSiteRoster _siteRoster = ConnectionSiteRoster.unavailable;
  ConnectionSiteRoster? get _beforeSiteWrite => _siteFence.beforeSiteWrite;
  set _beforeSiteWrite(ConnectionSiteRoster? value) =>
      _siteFence.beforeSiteWrite = value;
  String? get _unconfirmedSiteTarget => _siteFence.unconfirmedSiteTarget;
  set _unconfirmedSiteTarget(String? value) =>
      _siteFence.unconfirmedSiteTarget = value;
  Object _siteRevision = Object();
  String? _siteRevisionSource;
  Object get siteGroupRevision {
    // An ordinary one-row editor must not acquire a reusable revision from
    // the optimistic cache while any owner is still awaiting acknowledgement.
    if (_siteFence.renaming ||
        _siteFence.pending != 0 ||
        _siteFence.uncertainRename) {
      return _siteFence.profileRevision;
    }
    // The same preferences owner may be shared by more than one repository.
    // An intervening annotation/profile write must also retire our open editor.
    final raw = _storedString(_profilesKey);
    if (!identical(_siteRevisionSource, raw)) {
      _siteRevisionSource = raw;
      _siteRevision = Object();
    }
    return _siteRevision;
  }

  ConnectionSiteRoster get connectionSites {
    if (_unconfirmedSiteTarget != null ||
        _siteFence.renaming ||
        _siteFence.uncertainRename) {
      return ConnectionSiteRoster.unavailable;
    }
    final pending = _beforeSiteWrite;
    if (pending != null) return pending;
    final raw = _storedString(_profilesKey);
    if (!identical(raw, _siteSource)) {
      _siteSource = raw;
      _siteRoster = ConnectionSiteRoster.read(raw);
    }
    return _siteRoster;
  }

  Future<SiteGroupChange> changeSiteGroup(
    ConnectionProfile profile,
    String? label, {
    required Object expectedConfiguration,
    required Object expectedRevision,
    required bool Function() authorize,
  }) => _profileMutation(() async {
    if (_siteFence.uncertainRename) return SiteGroupChange.unavailable;
    if (label != null && !ConnectionSiteRoster.validLabel(label)) {
      return SiteGroupChange.invalid;
    }
    if (!authorize() ||
        !identical(expectedConfiguration, offlineCacheScope(profile.id)) ||
        !identical(expectedRevision, siteGroupRevision)) {
      return SiteGroupChange.stale;
    }
    final roster = connectionSites;
    final index = roster.indexOf(profile);
    if (index == null) return SiteGroupChange.stale;
    if (roster.groupOf(profile) == label) return SiteGroupChange.saved;
    // Patch exactly one field in the latest metadata row, within the same
    // queue as profile edits. Never rebuild neighbors or access a vault slot.
    final raw = _storedString(_profilesKey)!;
    final rows = jsonDecode(raw) as List;
    final row = rows[index] as Map<String, dynamic>;
    if (label == null) {
      row.remove(ConnectionSiteRoster.labelKey);
    } else {
      row[ConnectionSiteRoster.labelKey] = ConnectionSiteRoster.annotation(
        profile,
        label,
      );
    }
    final next = jsonEncode(rows);
    if (next.length > ConnectionSiteRoster.maxRawLength ||
        (raw.length <= 64 * 1024 && next.length > 64 * 1024)) {
      return SiteGroupChange.unavailable;
    }
    _beforeSiteWrite = roster;
    final fence = _siteFence..begin();
    bool confirmed = false;
    try {
      try {
        if (await _prefs.setString(_profilesKey, next)) {
          confirmed = true;
          return SiteGroupChange.saved;
        }
      } catch (_) {
        // A failed acknowledgement is not a failed write. Do not retry.
      }
      try {
        await _prefs.reload();
        confirmed = true;
      } catch (_) {
        // Do not paint optimistic local metadata. Reopen after app restart.
        _unconfirmedSiteTarget = profile.id;
      }
      return SiteGroupChange.unavailable;
    } finally {
      _beforeSiteWrite = null;
      _siteRevision = Object();
      fence.end(confirmed: confirmed);
    }
  }, writesMetadata: false);

  Future<SiteGroupChange> renameSiteGroup({
    required String source,
    required String destination,
    required List<ConnectionProfile> profiles,
    required ConnectionSiteRoster reviewedRoster,
    required Object revision,
    required bool Function() authorize,
  }) => _mutate(
    () => _siteFence.serializeProfile(() async {
      final gate = _siteFence, roster = connectionSites;
      if (!identical(revision, siteRenameRevision) ||
          !identical(roster, reviewedRoster) ||
          !authorize()) {
        return SiteGroupChange.stale;
      }
      final members = roster.renameMembers(source, profiles);
      if (members == null || !roster.acceptsNewGroup(destination)) {
        return SiteGroupChange.invalid;
      }
      final raw = _storedString(_profilesKey)!;
      final rows = jsonDecode(raw) as List;
      for (final p in members) {
        final row = rows[roster.indexOf(p)!] as Map<String, dynamic>;
        row[ConnectionSiteRoster.labelKey] = ConnectionSiteRoster.annotation(
          p,
          destination,
        );
      }
      final next = jsonEncode(rows);
      if (next.length > ConnectionSiteRoster.maxRawLength ||
          (raw.length <= 64 * 1024 && next.length > 64 * 1024)) {
        return SiteGroupChange.unavailable;
      }
      // Dispatch immediately after authorization, without yielding to a
      // listener that might replace a route or configuration before setString.
      gate.renaming = true;
      var confirmed = false;
      try {
        final write = _prefs.setString(_profilesKey, next);
        gate.profileChanged();
        confirmed = await write && _storedString(_profilesKey) == next;
      } catch (_) {
        // A missing acknowledgement does not establish what is on disk.
      } finally {
        if (!confirmed) gate.uncertainRename = true;
        gate.renaming = false;
        gate.profileChanged();
      }
      return confirmed ? SiteGroupChange.saved : SiteGroupChange.unavailable;
    }),
  );

  Future<void> _writeProfiles(
    List<ConnectionProfile> profiles, {
    String? dropSiteGroupFor,
    ({ConnectionProfile profile, String label})? siteRollback,
  }) async {
    // A projection can be unavailable (too many rows or an unconfirmed
    // annotation). It is NOT a declaration that every profile is ungrouped.
    final prior = ConnectionSiteRoster.preserveForProfileWrite(
      _storedString(_profilesKey),
      profiles,
    );
    final fence = _siteFence..begin();
    bool confirmed = false;
    try {
      final saved = await _prefs.setString(
        _profilesKey,
        jsonEncode([
          for (final profile in profiles)
            {
              ...profile.toJson(),
              if (profile.id != dropSiteGroupFor &&
                  profile.id != _unconfirmedSiteTarget)
                if ((identical(profile, siteRollback?.profile)
                        ? siteRollback?.label
                        : prior[profile.id])
                    case final String label)
                  ConnectionSiteRoster.labelKey:
                      ConnectionSiteRoster.annotation(profile, label),
            },
        ]),
      );
      if (!saved) throw StateError('Could not store profile metadata.');
      // A confirmed normal write has discarded the uncertain target rather
      // than promoting an optimistic choice. Unaffected annotations survived.
      _unconfirmedSiteTarget = null;
      confirmed = true;
    } finally {
      fence.end(confirmed: confirmed);
    }
  }

  Future<void> save(ConnectionProfile profile, ApiCredentials credentials) =>
      _profileMutation(() async {
        final profiles = readProfiles();
        if (profiles.any((item) => item.id == profile.id)) {
          throw StateError('Profile already exists');
        }
        final previousActive = activeId;
        try {
          await vault.store(profile.id, credentials);
          await _writeProfiles([...profiles, profile]);
          await _setActive(profile.id);
        } catch (error, stackTrace) {
          // Best-effort rollback keeps ordinary metadata and encrypted secrets
          // from becoming intentionally divergent after a partial local write.
          try {
            await _writeProfiles(profiles);
          } catch (_) {}
          try {
            await _setActive(previousActive);
          } catch (_) {}
          try {
            await vault.remove(profile.id);
          } catch (_) {}
          Error.throwWithStackTrace(error, stackTrace);
        }
      });

  Future<void> _replaceProfileIdentity({
    required String profileId,
    required List<ConnectionProfile> previousProfiles,
    required List<ConnectionProfile> nextProfiles,
    ApiCredentials? previousCredentials,
    ApiCredentials? nextCredentials,
  }) async {
    final key = _restoreTestsKey(profileId);
    final previousReports = await _quarantineRestoreTests(key);
    final tokenRollbackPending = _restoreTestsAfterTokenRollback.containsKey(
      key,
    );
    final previousSessionReports = _restoreTestsAfterTokenRollback.remove(key);
    var metadataAttempted = false;
    ({ConnectionProfile profile, String label})? previousSite;
    try {
      if (nextCredentials != null) {
        await vault.store(profileId, nextCredentials);
      }
      // Capture the validated annotation before SharedPreferences can expose
      // an optimistic replacement (which intentionally has no annotation).
      if (_unconfirmedSiteTarget != profileId) {
        final priorSites = ConnectionSiteRoster.preserveForProfileWrite(
          _storedString(_profilesKey),
          previousProfiles,
        );
        if (priorSites[profileId] case final String label) {
          previousSite = (
            profile: previousProfiles.firstWhere((p) => p.id == profileId),
            label: label,
          );
        }
      }
      metadataAttempted = true;
      await _writeProfiles(nextProfiles, dropSiteGroupFor: profileId);
    } catch (error, stackTrace) {
      var credentialsRestored = nextCredentials == null;
      if (nextCredentials != null) {
        try {
          if (previousCredentials == null) {
            await vault.remove(profileId);
          } else {
            await vault.store(profileId, previousCredentials);
          }
          credentialsRestored = true;
        } catch (_) {
          // An unacknowledged write may have left the old token intact.
          try {
            final stored = await vault.retrieve(profileId);
            credentialsRestored =
                stored?.tokenId == previousCredentials?.tokenId &&
                stored?.secret == previousCredentials?.secret;
          } catch (_) {}
        }
      }
      var metadataRestored = !metadataAttempted;
      if (metadataAttempted) {
        final siteRollback = credentialsRestored ? previousSite : null;
        if (siteRollback != null) _beforeSiteWrite = connectionSites;
        try {
          // The snapshot is only valid for the exact old profile we restore,
          // and only after the old credential slot is confirmed.
          await _writeProfiles(previousProfiles, siteRollback: siteRollback);
          metadataRestored = true;
        } catch (_) {
          // A SharedPreferences read can reflect its optimistic cache, so
          // it cannot substitute for the platform write acknowledgement.
          if (siteRollback != null) _unconfirmedSiteTarget = profileId;
        } finally {
          _beforeSiteWrite = null;
        }
      }
      final identityRestored = credentialsRestored && metadataRestored;
      if (nextCredentials != null || tokenRollbackPending) {
        // Never unmask persisted reports following a token rollback. Only
        // this process has proof of the old connection, if rollback succeeded.
        _restoreTestsAfterTokenRollback[key] = identityRestored
            ? previousSessionReports ?? previousReports
            : null;
      } else if (identityRestored && previousReports != null) {
        try {
          await _replaceRestoreTests(key, previousReports);
        } catch (_) {}
      }
      Error.throwWithStackTrace(error, stackTrace);
    }

    // If only metadata changed, an earlier token rollback is still unsettled.
    if (nextCredentials == null && tokenRollbackPending) {
      _restoreTestsAfterTokenRollback[key] = null;
    }
    try {
      await _replaceRestoreTests(key, null);
    } catch (_) {
      // The identity already committed. Quarantined reports cannot appear
      // under it, and a later local report replaces the hidden payload.
    }
  }

  void _checkOrdinaryCredentialMutation(
    String profileId,
    Object? expectedCredentialScope,
  ) {
    if (hasUnconfirmedCredentialReplacement(profileId) ||
        (expectedCredentialScope != null &&
            !identical(
              offlineCacheScope(profileId),
              expectedCredentialScope,
            ))) {
      throw StateError('Saved credential recovery must be reconciled first.');
    }
  }

  Future<void> update(
    ConnectionProfile profile,
    ApiCredentials credentials, {
    Object? expectedCredentialScope,
  }) async {
    _checkOrdinaryCredentialMutation(profile.id, expectedCredentialScope);
    retireSavedOfflineCounts(profile.id);
    return _profileMutation(() async {
      _checkOrdinaryCredentialMutation(profile.id, expectedCredentialScope);
      final profiles = readProfiles();
      final index = profiles.indexWhere((item) => item.id == profile.id);
      if (index < 0) {
        throw StateError('Connection no longer exists.');
      }
      final previousCredentials = await vault.retrieve(profile.id);
      final nextProfiles = [...profiles]..[index] = profile;
      try {
        // Even a same-endpoint token/ACL change must invalidate old offline
        // observations before the credential/profile identity is replaced.
        await _clearOfflineOverview(profile.id);
        await _clearOfflineInventory(profile.id);
        if (profiles[index].endpoint != profile.endpoint) {
          await _clearNodeFavorites(profile.id);
        }
        await _replaceProfileIdentity(
          profileId: profile.id,
          previousProfiles: profiles,
          nextProfiles: nextProfiles,
          previousCredentials: previousCredentials,
          nextCredentials: credentials,
        );
      } finally {
        // Also invalidate sessions opened while the edit was in flight,
        // even if the platform write or its rollback did not complete.
        _offlineCacheScopes.remove(profile.id);
      }
    });
  }

  bool hasUnconfirmedCredentialReplacement(String profileId) =>
      _unconfirmedCredentialReplacements.contains(profileId);

  bool _matchesReviewedCredentialIdentity(RejectedConnectionScope expected) {
    if (!identical(
      _offlineCacheScopes[expected.profileId],
      expected.securityConfiguration,
    )) {
      return false;
    }
    final profiles = readProfiles()
        .where((profile) => profile.id == expected.profileId)
        .toList(growable: false);
    return profiles.length == 1 &&
        profiles.single.endpoint == expected.endpoint &&
        profiles.single.allowInvalidCertificates ==
            expected.allowInvalidCertificates;
  }

  /// Changes only one encrypted vault slot. A permit must still be valid at
  /// the actual queued dispatch. A failed acknowledgement is never retried.
  Future<CredentialReplacementStoreOutcome> replaceRejectedCredential(
    RejectedConnectionScope reviewed,
    ApiCredentials candidate,
    CredentialReplacementPermit permit,
  ) => _profileMutation(() async {
    final id = reviewed.profileId;
    bool current() =>
        !hasUnconfirmedCredentialReplacement(id) &&
        _matchesReviewedCredentialIdentity(reviewed);
    if (!candidate.isValid || !current()) {
      return CredentialReplacementStoreOutcome.notDispatched;
    }
    try {
      // Authentication loss normally erases these records first. A failed
      // SharedPreferences remove may only have changed its in-memory cache;
      // never rotate credentials while a previous ACL's cache survives.
      await _prefs.reload();
    } catch (_) {
      return CredentialReplacementStoreOutcome.notDispatched;
    }
    if (!current() ||
        _prefs.containsKey(_offlineCountsKey(id)) ||
        _prefs.containsKey(_offlineInventoryKey(id)) ||
        !permit.consume(reviewed, candidate)) {
      return CredentialReplacementStoreOutcome.notDispatched;
    }

    // These are synchronous fences, not platform writes. Invalidate the prior
    // authorization context before any return or ambiguous platform failure.
    retireSavedOfflineCounts(id);
    _unconfirmedCredentialReplacements.add(id);
    _offlineCacheScopes.remove(id);
    try {
      await vault.store(id, candidate);
      _unconfirmedCredentialReplacements.remove(id);
      return CredentialReplacementStoreOutcome.saved;
    } catch (_) {
      try {
        final observed = await vault.retrieve(id);
        _unconfirmedCredentialReplacements.remove(id);
        return observed?.tokenId == candidate.tokenId &&
                observed?.secret == candidate.secret
            ? CredentialReplacementStoreOutcome.saved
            : CredentialReplacementStoreOutcome.notSaved;
      } catch (_) {
        return CredentialReplacementStoreOutcome.unconfirmed;
      }
    }
  }, writesMetadata: false);

  /// A separate local inspection can release an uncertain-write fence only
  /// after a trustworthy read. It neither displays nor retains the token; a
  /// caller still needs a new scoped server rejection before another review.
  Future<CredentialSlotObservation> inspectReplacementCredentialSlot(
    RejectedConnectionScope expected,
  ) => _profileMutation(() async {
    if (!_matchesReviewedCredentialIdentity(expected)) {
      return CredentialSlotObservation.stale;
    }
    try {
      final observed = await vault.retrieve(expected.profileId);
      if (!_matchesReviewedCredentialIdentity(expected)) {
        return CredentialSlotObservation.stale;
      }
      if (observed != null && !observed.isValid) {
        return CredentialSlotObservation.unavailable;
      }
      if (_unconfirmedCredentialReplacements.remove(expected.profileId)) {
        // No earlier rejection/review may be repurposed after the independent
        // read. The controller must obtain a fresh authenticated observation.
        _offlineCacheScopes.remove(expected.profileId);
      }
      return observed == null
          ? CredentialSlotObservation.missing
          : CredentialSlotObservation.present;
    } catch (_) {
      return CredentialSlotObservation.unavailable;
    }
  }, writesMetadata: false);

  /// User edits invalidate offline observations without rewriting an
  /// unchanged token.
  Future<void> updateConfigurationMetadata(
    ConnectionProfile profile, {
    Object? expectedCredentialScope,
  }) async {
    _checkOrdinaryCredentialMutation(profile.id, expectedCredentialScope);
    retireSavedOfflineCounts(profile.id);
    return _profileMutation(() async {
      _checkOrdinaryCredentialMutation(profile.id, expectedCredentialScope);
      final profiles = readProfiles();
      final index = profiles.indexWhere((item) => item.id == profile.id);
      if (index < 0) throw StateError('Connection no longer exists.');
      try {
        await _clearOfflineOverview(profile.id);
        await _clearOfflineInventory(profile.id);
        final previous = profiles[index];
        final nextProfiles = [...profiles]..[index] = profile;
        if (previous.endpoint != profile.endpoint) {
          await _clearNodeFavorites(profile.id);
        }
        if (previous.endpoint != profile.endpoint ||
            previous.allowInvalidCertificates !=
                profile.allowInvalidCertificates) {
          await _replaceProfileIdentity(
            profileId: profile.id,
            previousProfiles: profiles,
            nextProfiles: nextProfiles,
          );
        } else {
          await _writeProfiles(nextProfiles);
        }
      } finally {
        _offlineCacheScopes.remove(profile.id);
      }
    });
  }

  Future<void> updateMetadata(
    ConnectionProfile profile, {
    Object? expectedCredentialScope,
  }) async {
    _checkOrdinaryCredentialMutation(profile.id, expectedCredentialScope);
    return _profileMutation(() async {
      _checkOrdinaryCredentialMutation(profile.id, expectedCredentialScope);
      final profiles = readProfiles();
      final index = profiles.indexWhere((item) => item.id == profile.id);
      if (index < 0) {
        throw StateError('Connection no longer exists.');
      }
      final nextProfiles = [...profiles]..[index] = profile;
      await _writeProfiles(nextProfiles);
    });
  }

  Future<void> setActive(String? id) =>
      _profileMutation(() => _setActive(id), writesMetadata: false);

  Future<void> _setActive(String? id) async {
    final saved = id == null
        ? await _prefs.remove(_activeKey)
        : await _prefs.setString(_activeKey, id);
    if (!saved) throw StateError('Could not update the active profile.');
  }

  Future<void> delete(String id, {Object? expectedCredentialScope}) async {
    _checkOrdinaryCredentialMutation(id, expectedCredentialScope);
    retireSavedOfflineCounts(id);
    return _profileMutation(() async {
      _checkOrdinaryCredentialMutation(id, expectedCredentialScope);
      final remaining = readProfiles()
          .where((profile) => profile.id != id)
          .toList();
      // Delete the encrypted token first; failure stops profile removal.
      try {
        await vault.remove(id);
        await _writeProfiles(remaining);
      } finally {
        _offlineCacheScopes.remove(id);
      }
      // Favorites contain no credentials and are secondary metadata. Once the
      // token and profile metadata are gone, stale favorite cleanup must not
      // turn a successful security-sensitive deletion into a reported failure.
      try {
        await _clearGuestFavorites(id);
      } catch (_) {}
      final reportsKey = _restoreTestsKey(id);
      _restoreTestsAfterTokenRollback.remove(reportsKey);
      try {
        await _replaceRestoreTests(reportsKey, null);
      } catch (_) {}
      try {
        await _clearNodeFavorites(id);
      } catch (_) {}
      try {
        await _clearGuestViews(id);
      } catch (_) {}
      try {
        await _clearThresholdAlertRules(id);
      } catch (_) {}
      try {
        await _clearIncidentHistory(id);
      } catch (_) {}
      try {
        await _clearForegroundNotificationMetadata(id);
      } catch (_) {}
      try {
        final fence = _siteFence;
        await _writeOfflineOverviewConsent(
          id,
          false,
          fence,
          fence.beginConsent(id),
          requireProfile: false,
        );
      } catch (_) {}
      try {
        await _clearOfflineInventory(id);
        await _prefs.remove(_offlineInventoryEnabledKey(id));
      } catch (_) {}
      if (activeId == id) {
        await _setActive(remaining.isEmpty ? null : remaining.first.id);
      }
    });
  }
}

enum OfflineCacheClearResult { expired, cleared, unconfirmed }

/// Opaque local review. No endpoint, cache bytes or counts are exposed to the
/// route before the operator explicitly consumes this review.
class SavedOfflineCountsReview {
  SavedOfflineCountsReview._(this._profileId, this._revision);

  final String _profileId;
  final Object _revision;
  bool _consumed = false;
}

class _AcknowledgedCounts {
  _AcknowledgedCounts(
    this.profile,
    this.configuration,
    this.raw,
    this.lastWall,
    this.acknowledgedAt,
    this.expiresAt,
  );

  final ConnectionProfile profile;
  final Object configuration;
  final String raw;
  final Duration acknowledgedAt, expiresAt;
  DateTime lastWall;
  final revision = Object();
}
