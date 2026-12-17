import 'models.dart';
import 'pve_ticket_reply.dart';

typedef PveTicketScope = ({
  String origin,
  String username,
  String profileId,
  int connectionGeneration,
  int networkEpoch,
  bool allowsInvalidCertificates,
});

/// Opaque identity of exactly one password or TOTP request, with no secrets.
final class PveTicketStep {
  PveTicketStep._(this._attempt);
  final Object _attempt;
}

enum _Phase { password, challenge, totp, complete }

/// Socket-free guard for a future foreground PVE ticket transport.
///
/// The caller must provide live scope from the controller and actual response
/// origin/status from a strict-TLS, redirect-free transport. The guard neither
/// verifies TLS nor grants an authenticated session.
final class PveTicketAttemptGuard {
  PveTicketAttemptGuard({Duration Function()? monotonicNow})
    : _now = monotonicNow ?? _stopwatchClock();

  static const _attemptWindow = Duration(minutes: 2);
  final Duration Function() _now;
  PveTicketScope? _scope;
  PveTicketStep? _step;
  _Phase? _phase;
  Duration _started = Duration.zero;
  Duration _lastChecked = Duration.zero;

  static Duration Function() _stopwatchClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  PveTicketStep? begin(PveTicketScope scope) {
    reset();
    if (scope.allowsInvalidCertificates ||
        scope.profileId.isEmpty ||
        scope.connectionGeneration < 0 ||
        scope.networkEpoch < 0 ||
        !isSupportedPveTicketUsername(scope.username)) {
      return null;
    }
    try {
      if (normalizePveEndpoint(scope.origin) != scope.origin) return null;
    } on FormatException {
      return null;
    }
    final now = _now();
    if (now.isNegative) return null;
    _started = _lastChecked = now;
    _scope = scope;
    _phase = _Phase.password;
    return _step = PveTicketStep._(Object());
  }

  PveTicketStep? beginTotp(
    PveTicketStep password,
    PveTicketScope currentScope,
  ) {
    if (_phase != _Phase.challenge || !_matches(password, currentScope)) {
      return null;
    }
    _phase = _Phase.totp;
    return _step = PveTicketStep._(password._attempt);
  }

  /// Returns null for expired, stale or already-consumed replies.
  PveTicketReply? finish(
    PveTicketStep step, {
    required PveTicketScope currentScope,
    required String responseOrigin,
    required int status,
    required Object? reply,
  }) {
    if (_phase == _Phase.challenge ||
        _phase == _Phase.complete ||
        !_matches(step, currentScope)) {
      return null;
    }
    if (responseOrigin != currentScope.origin) {
      reset();
      return null;
    }
    final result = status == 200
        ? inspectPveTicketReply(reply, expectedUsername: currentScope.username)
        : PveTicketReply.invalid;
    if (_phase == _Phase.password && result == PveTicketReply.totpChallenge) {
      _phase = _Phase.challenge;
      return result;
    }
    if (result == PveTicketReply.completeTicket) {
      _phase = _Phase.complete;
      return result;
    }
    reset();
    return result == PveTicketReply.totpChallenge
        ? PveTicketReply.invalid
        : result;
  }

  /// Matches only the final step of a complete reply in the original window.
  /// This is shape/lifecycle evidence, never a login session or ACL grant.
  bool matchesCompleteReply(PveTicketStep step, PveTicketScope currentScope) =>
      _phase == _Phase.complete && _matches(step, currentScope);

  /// Cancels only the attempt that owns this step, even after its TOTP step.
  void cancel(PveTicketStep ownedStep) {
    if (identical(_step?._attempt, ownedStep._attempt)) reset();
  }

  /// Call on background, disposal and connection-boundary changes.
  void reset() {
    _scope = null;
    _step = null;
    _phase = null;
  }

  bool _matches(PveTicketStep step, PveTicketScope currentScope) {
    if (!identical(step, _step)) return false;
    final now = _now();
    if (_scope != currentScope ||
        now < _lastChecked ||
        now - _started >= _attemptWindow) {
      reset();
      return false;
    }
    _lastChecked = now;
    return true;
  }
}
