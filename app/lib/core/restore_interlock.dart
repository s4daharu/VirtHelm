import 'dart:convert';

import 'package:crypto/crypto.dart';

/// A trusted caller must supply the same opaque cluster token across profiles,
/// aliases and reconnects, and a unique session token per verified connection.
/// The interlock only compares these tokens; it does not verify a cluster.
typedef RestoreInterlockScope = ({String clusterToken, String sessionToken});

/// The caller's exact plan fingerprint binds the archive, guest kind, node and
/// target storage. The claim itself deliberately excludes those details.
typedef RestoreInterlockPlan = ({
  int sourceVmid,
  int targetVmid,
  String fingerprint,
});

/// Sequence and readiness must come from an independent observation source.
/// The interlock does not turn a caller's number into transport attestation.
typedef RestoreInterlockObservation = ({
  RestoreInterlockScope scope,
  RestoreInterlockPlan plan,
  int sequence,
  bool ready,
});

typedef RestoreInterlockCheckpoint = ({
  String domain,
  int revision,
  String sha256,
});

/// Independent monotonic authority for this ledger, never reconstructed from
/// its primary image. Missing authority or unresolved persistence is null.
abstract interface class RestoreInterlockAnchor {
  Future<RestoreInterlockCheckpoint?> readTrustedCheckpoint();
}

/// Rejected means definitely not committed. Unknown is not a retry signal.
enum RestoreInterlockCommit { rejected, unknown, durable }

/// Required adapter contract, not a supplied persistence implementation.
/// Compare the current trusted checkpoint and primary atomically with respect
/// to all writers. A durable acknowledgement requires the exact next image and
/// independently anchored checkpoint to survive restart. A partial or
/// unresolved write must fence subsequent opens until its outcome is known:
/// never present an earlier checkpoint and image as a healthy empty ledger.
abstract interface class RestoreInterlockStore {
  Future<String?> readImage();

  Future<RestoreInterlockCommit> compareAndCommit({
    required RestoreInterlockCheckpoint expected,
    required RestoreInterlockCheckpoint next,
    required String image,
  });
}

/// The only permitted result of a synchronous local inert observation.
enum RestoreInterlockInertMark { noted }

enum RestoreInterlockResult {
  denied,
  storageUnavailable,
  targetAlreadyHeld,
  capacityExhausted,
  commitUnacknowledged,
  heldWithoutDispatch,
  inertBoundaryInvoked,
  inertBoundaryThrew,
}

/// Owner-scoped, one-use and in-memory only. Never serializable or restorable.
final class RestoreInterlockConfirmation {
  RestoreInterlockConfirmation._(this._owner, this._review, this._started)
    : _lastElapsed = _started;

  final RestoreInterlock _owner;
  final RestoreInterlockObservation _review;
  final Duration _started;
  Duration _lastElapsed;
  bool _used = false;
}

typedef _AnchoredLedger = ({
  RestoreInterlockCheckpoint checkpoint,
  List<String> claims,
});

/// Disabled coordinator for offline restore interlock acceptance. There is no
/// app entry point, verifier, persistence adapter, driver, cleanup, or replay.
final class RestoreInterlock {
  RestoreInterlock({
    required this._domain,
    required List<int> key,
    required this._anchor,
    required this._store,
    required this._currentScope,
    required this._elapsed,
    required this._readFreshObservation,
  }) : _hmac = _makeHmac(key);

  static const reviewWindow = Duration(seconds: 30);
  static const _schema = 1;
  static const _maxClaims = 32;
  static const _maxImageLength = 4096;
  static final _opaqueToken = RegExp(r'^[a-f0-9]{64}$');

  final String _domain;
  final Hmac? _hmac;
  final RestoreInterlockAnchor _anchor;
  final RestoreInterlockStore _store;
  final RestoreInterlockScope? Function() _currentScope;
  final Duration Function() _elapsed;
  final Future<RestoreInterlockObservation?> Function(RestoreInterlockPlan)
  _readFreshObservation;
  bool _closed = false;
  bool _storageUncertain = false;

  bool get _open => !_closed && !_storageUncertain;

  RestoreInterlockConfirmation? confirm(
    RestoreInterlockObservation review, {
    required String typedVmid,
  }) {
    if (!_open ||
        !_validObservation(review) ||
        typedVmid != review.plan.targetVmid.toString()) {
      return null;
    }
    try {
      final now = _elapsed();
      final scope = _currentScope();
      if (!_open || scope != review.scope || now.isNegative) return null;
      return RestoreInterlockConfirmation._(this, review, now);
    } on Object {
      return null;
    }
  }

  /// The callback marks one synchronous local test event. Its concrete return
  /// type excludes async callbacks. It must not schedule work, contact a server,
  /// or perform any operational side effect.
  /// Never consumes a foreign confirmation or recovers one from storage.
  Future<RestoreInterlockResult> attempt(
    RestoreInterlockConfirmation confirmation, {
    required RestoreInterlockInertMark Function() noteInertBoundary,
  }) async {
    if (!identical(confirmation._owner, this) || confirmation._used) {
      return RestoreInterlockResult.denied;
    }
    // Acquire ownership synchronously, before callbacks or the first await.
    confirmation._used = true;
    if (!_current(confirmation)) return RestoreInterlockResult.denied;
    final review = confirmation._review;
    final fresh = await _fresh(confirmation, after: review.sequence);
    if (fresh == null || !_current(confirmation)) {
      return RestoreInterlockResult.denied;
    }

    final previous = await _load();
    if (previous == null) return RestoreInterlockResult.storageUnavailable;
    if (!_current(confirmation)) return RestoreInterlockResult.denied;
    final reservation = _digest(
      'claim',
      jsonEncode([_domain, review.scope.clusterToken, review.plan.targetVmid]),
    );
    if (previous.claims.contains(reservation)) {
      return RestoreInterlockResult.targetAlreadyHeld;
    }
    if (previous.claims.length >= _maxClaims) {
      return RestoreInterlockResult.capacityExhausted;
    }

    final revision = previous.checkpoint.revision + 1;
    final claims = [...previous.claims, reservation]..sort();
    final nextImage = _encode(revision, claims);
    final next = (domain: _domain, revision: revision, sha256: _sha(nextImage));
    final acknowledgement = await _commit(previous.checkpoint, next, nextImage);
    if (acknowledgement != RestoreInterlockCommit.durable) {
      if (acknowledgement == RestoreInterlockCommit.unknown) {
        _storageUncertain = true;
      }
      return RestoreInterlockResult.commitUnacknowledged;
    }

    if (!_current(confirmation)) {
      return RestoreInterlockResult.heldWithoutDispatch;
    }
    final late = await _fresh(confirmation, after: fresh.sequence);
    if (late == null || !_current(confirmation)) {
      return RestoreInterlockResult.heldWithoutDispatch;
    }
    final anchored = await _load();
    if (anchored == null) {
      _storageUncertain = true;
      return RestoreInterlockResult.heldWithoutDispatch;
    }
    if (anchored.checkpoint != next) {
      // An independent writer can append another claim before our read-back.
      // That is not corruption, but never authorizes this callback.
      if (anchored.checkpoint.revision <= next.revision ||
          !anchored.claims.contains(reservation)) {
        _storageUncertain = true;
      }
      return RestoreInterlockResult.heldWithoutDispatch;
    }
    if (!_current(confirmation)) {
      return RestoreInterlockResult.heldWithoutDispatch;
    }

    // No awaits or accessors remain between the last scope guard and callback.
    try {
      return switch (noteInertBoundary()) {
        RestoreInterlockInertMark.noted =>
          RestoreInterlockResult.inertBoundaryInvoked,
      };
    } on Object {
      return RestoreInterlockResult.inertBoundaryThrew;
    }
  }

  /// Invalidates outstanding confirmations without clearing any durable hold.
  void close() => _closed = true;

  bool _current(RestoreInterlockConfirmation confirmation) {
    if (!_open) return false;
    try {
      final now = _elapsed();
      final scope = _currentScope();
      if (!_open ||
          scope != confirmation._review.scope ||
          now < confirmation._lastElapsed ||
          now - confirmation._started >= reviewWindow) {
        return false;
      }
      confirmation._lastElapsed = now;
      return true;
    } on Object {
      return false;
    }
  }

  Future<RestoreInterlockObservation?> _fresh(
    RestoreInterlockConfirmation confirmation, {
    required int after,
  }) async {
    try {
      final review = confirmation._review;
      final evidence = await _readFreshObservation(review.plan);
      return evidence != null &&
              evidence.scope == review.scope &&
              evidence.plan == review.plan &&
              evidence.sequence > after &&
              _validObservation(evidence)
          ? evidence
          : null;
    } on Object {
      return null;
    }
  }

  Future<RestoreInterlockCommit> _commit(
    RestoreInterlockCheckpoint previous,
    RestoreInterlockCheckpoint next,
    String image,
  ) async {
    try {
      return await _store.compareAndCommit(
        expected: previous,
        next: next,
        image: image,
      );
    } on Object {
      return RestoreInterlockCommit.unknown;
    }
  }

  Future<_AnchoredLedger?> _load() async {
    if (!_isToken(_domain) || _hmac == null) return null;
    try {
      final checkpoint = await _anchor.readTrustedCheckpoint();
      if (checkpoint == null ||
          checkpoint.domain != _domain ||
          checkpoint.revision < 0 ||
          checkpoint.revision > _maxClaims ||
          !_isToken(checkpoint.sha256)) {
        return null;
      }
      final image = await _store.readImage();
      if (image == null ||
          image.length > _maxImageLength ||
          _sha(image) != checkpoint.sha256) {
        return null;
      }
      final root = jsonDecode(image);
      if (root is! List ||
          root.length != 5 ||
          root[0] is! int ||
          root[0] != _schema ||
          root[1] != _domain ||
          root[2] is! int ||
          root[2] != checkpoint.revision ||
          root[3] != _keyCheck ||
          root[4] is! List) {
        return null;
      }
      final rows = root[4] as List;
      if (rows.length != checkpoint.revision) return null;
      final claims = <String>[];
      for (final row in rows) {
        if (row is! String ||
            !_isToken(row) ||
            (claims.isNotEmpty && claims.last.compareTo(row) >= 0)) {
          return null;
        }
        claims.add(row);
      }
      // Reject ambiguous encodings even if the trusted point pins the bytes.
      if (_encode(checkpoint.revision, claims) != image) return null;
      return (checkpoint: checkpoint, claims: claims);
    } on Object {
      return null;
    }
  }

  static bool _validObservation(RestoreInterlockObservation observation) {
    final plan = observation.plan;
    return observation.ready &&
        observation.sequence >= 0 &&
        observation.sequence <= 0x7fffffff &&
        _isToken(observation.scope.clusterToken) &&
        _isToken(observation.scope.sessionToken) &&
        _validVmid(plan.sourceVmid) &&
        _validVmid(plan.targetVmid) &&
        plan.sourceVmid != plan.targetVmid &&
        _isToken(plan.fingerprint);
  }

  static bool _validVmid(int vmid) => vmid >= 100 && vmid <= 999999999;
  static bool _isToken(String value) =>
      value.length == 64 && _opaqueToken.hasMatch(value);

  static Hmac? _makeHmac(List<int> key) =>
      key.length == 32 && key.every((byte) => byte >= 0 && byte <= 255)
      ? Hmac(sha256, List<int>.unmodifiable(key))
      : null;

  static String _sha(String image) =>
      sha256.convert(utf8.encode(image)).toString();

  String _digest(String purpose, String value) => _hmac!
      .convert(utf8.encode('virthelm-restore-interlock-v1/$purpose\n$value'))
      .toString();

  String get _keyCheck => _digest('keycheck', _domain);

  String _encode(int revision, List<String> claims) =>
      jsonEncode([_schema, _domain, revision, _keyCheck, claims]);
}
