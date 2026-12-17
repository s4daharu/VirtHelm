import 'models.dart';

typedef RejectedConnectionScope = ({
  String profileId,
  String endpoint,
  bool allowInvalidCertificates,
  Object securityConfiguration,
  int generation,
  int networkEpoch,
  int authEpoch,
  int foregroundEpoch,
});

enum ReplacementOutcome {
  invalidInput,
  insecureOriginNotConfirmed,
  checking,
  rejected,
  denied,
  unavailable,
  storageUnavailable,
  storageNotSaved,
  expired,
  saved,
  storageUnconfirmed,
}

enum CredentialReplacementStoreOutcome {
  notDispatched,
  saved,
  notSaved,
  unconfirmed,
}

enum CredentialSlotObservation { present, missing, unavailable, stale }

typedef CredentialRecoveryReads = ({
  Future<String> Function() version,
  Future<void> Function() inventory,
  void Function() close,
});

/// Classifies only a status observed by an authenticated PVE operation.
bool isObservedCredentialRejection(int? status) => status == 401;

/// No constructor is exposed to the route or repository. The storage
/// adapter must consume exactly once, immediately before dispatch inside
/// its serialized local queue, with no asynchronous gap between the two.
final class CredentialReplacementPermit {
  CredentialReplacementPermit._(this._authorizes);

  bool Function(RejectedConnectionScope, ApiCredentials)? _authorizes;
  bool _dispatched = false;

  bool get dispatched => _dispatched;

  bool consume(RejectedConnectionScope target, ApiCredentials credentials) {
    final authorizes = _authorizes;
    if (_dispatched || authorizes == null || !authorizes(target, credentials)) {
      return false;
    }
    _retire();
    _dispatched = true;
    return true;
  }

  void _retire() => _authorizes = null;
}

/// One credential-only review bound to a single active saved configuration.
/// The coordinator retains no candidate after the async operation completes.
/// It has no client mutation capability and cannot retry a vault write.
final class RejectedConnectionRecovery {
  RejectedConnectionRecovery({
    required RejectedConnectionScope scope,
    required RejectedConnectionScope? Function() currentScope,
    required CredentialRecoveryReads Function(
      RejectedConnectionScope,
      ApiCredentials,
    )
    open,
    required Future<CredentialReplacementStoreOutcome> Function(
      RejectedConnectionScope,
      ApiCredentials,
      CredentialReplacementPermit,
    )
    store,
  }) : this._(scope, currentScope, open, store);

  RejectedConnectionRecovery._(
    this.scope,
    this._currentScope,
    this._open,
    this._store,
  );

  final RejectedConnectionScope scope;
  final RejectedConnectionScope? Function() _currentScope;
  final CredentialRecoveryReads Function(
    RejectedConnectionScope,
    ApiCredentials,
  )
  _open;
  final Future<CredentialReplacementStoreOutcome> Function(
    RejectedConnectionScope,
    ApiCredentials,
    CredentialReplacementPermit,
  )
  _store;
  bool _retired = false;
  bool _busy = false;
  void Function()? _closeActive;

  bool get retired => _retired;

  void retire() {
    _retired = true;
    try {
      _releaseReads();
    } catch (_) {
      // A cleanup failure cannot restore a retired review.
    }
  }

  void _releaseReads() {
    final close = _closeActive;
    _closeActive = null;
    close?.call();
  }

  bool _matchesCurrent() {
    if (_retired) return false;
    try {
      final current = _currentScope();
      return current != null &&
          identical(
            current.securityConfiguration,
            scope.securityConfiguration,
          ) &&
          current == scope;
    } catch (_) {
      return false;
    }
  }

  bool _validOrigin() {
    try {
      return scope.profileId.isNotEmpty &&
          normalizePveEndpoint(scope.endpoint) == scope.endpoint;
    } on FormatException {
      return false;
    }
  }

  Future<ReplacementOutcome> replace(
    ApiCredentials candidate, {
    required bool acceptsSavedInsecureOrigin,
  }) async {
    if (!_matchesCurrent() || !_validOrigin()) {
      retire();
      return ReplacementOutcome.expired;
    }
    if (_busy) return ReplacementOutcome.checking;
    if (!candidate.isValid) return ReplacementOutcome.invalidInput;
    if (scope.allowInvalidCertificates && !acceptsSavedInsecureOrigin) {
      return ReplacementOutcome.insecureOriginNotConfirmed;
    }
    _busy = true;
    try {
      try {
        final reads = _open(scope, candidate);
        _closeActive = reads.close;
        try {
          if (!_matchesCurrent()) return ReplacementOutcome.expired;
          final version = await reads.version();
          if (!_matchesCurrent()) return ReplacementOutcome.expired;
          normalizeServerVersion(version);
          await reads.inventory();
        } finally {
          _releaseReads();
        }
      } catch (failure) {
        if (!_matchesCurrent()) return ReplacementOutcome.expired;
        return switch (failure) {
          PveFailure(status: 401) => ReplacementOutcome.rejected,
          PveFailure(status: 403) => ReplacementOutcome.denied,
          _ => ReplacementOutcome.unavailable,
        };
      }
      if (!_matchesCurrent()) return ReplacementOutcome.expired;
      final permit = CredentialReplacementPermit._(
        (target, credentials) =>
            target == scope &&
            identical(
              target.securityConfiguration,
              scope.securityConfiguration,
            ) &&
            identical(credentials, candidate) &&
            _matchesCurrent(),
      );
      CredentialReplacementStoreOutcome result;
      try {
        result = await _store(scope, candidate, permit);
      } catch (_) {
        result = CredentialReplacementStoreOutcome.unconfirmed;
      } finally {
        permit._retire();
      }
      if (!permit.dispatched) {
        return _matchesCurrent()
            ? ReplacementOutcome.storageUnavailable
            : ReplacementOutcome.expired;
      }
      // Route loss suppresses feedback, not the truth of an already
      // dispatched platform call. The adapter must resolve its acknowledgement
      // before allowing another review for this saved configuration.
      retire();
      return switch (result) {
        CredentialReplacementStoreOutcome.saved => ReplacementOutcome.saved,
        CredentialReplacementStoreOutcome.notSaved =>
          ReplacementOutcome.storageNotSaved,
        _ => ReplacementOutcome.storageUnconfirmed,
      };
    } finally {
      _busy = false;
    }
  }
}
