import 'dart:math';
import 'dart:typed_data';

import 'rfb_framebuffer.dart';

/// Opaque, one-use identity for a caller's synthetic observation scope.
final class RfbNegotiationSession {
  bool _claimed = false;
}

/// These are caller observations, not proof of transport authentication.
typedef RfbNegotiationScope = ({
  RfbNegotiationSession session,
  bool routeCurrent,
  bool foreground,
  bool unlocked,
  bool authenticationCurrent,
  bool networkCurrent,
});

enum RfbNegotiationObservation {
  accepted,
  ignoredForeignSession,
  rejected,
  stoppedBeforeAuthentication,
}

enum _Phase { version, offerCount, offerType, serverInit, name, raw, retired }

/// Incremental, default-off harness for two **separate** RFC 6143 boundaries.
/// Accepts only inert tested bytes and never produces protocol output. No
/// production route or exchange constructs this fixture.
final class RfbNegotiationFixture {
  RfbNegotiationFixture._(
    this._session,
    this._currentScope,
    this._elapsed,
    this._phase,
  );

  static const _enabled = bool.fromEnvironment(
    'VIRTHELM_OFFLINE_CONSOLE_FIXTURE',
  );
  static const lifetime = Duration(seconds: 10);
  static const _maxNameBytes = 1024;
  static const _initialHeaderBytes = 24;
  static const _version = 'RFB 003.008\n';
  static const _vncOfferShape = 2;

  final RfbNegotiationSession _session;
  final RfbNegotiationScope? Function() _currentScope;
  final Duration Function() _elapsed;
  final _header = Uint8List(_initialHeaderBytes);
  _Phase _phase;
  Duration? _started;
  Duration _lastElapsed = Duration.zero;
  int _held = 0;
  int _nameRemaining = 0;
  bool _checkingScope = false;
  RfbFramebuffer? _framebuffer;

  /// Inspects the exact 3.8 banner and one known offer shape; all paths stop
  /// before selection, challenge, SecurityResult or authenticated state.
  static RfbNegotiationFixture? inspectOffer({
    required RfbNegotiationSession session,
    required RfbNegotiationScope? Function() currentScope,
    required Duration Function() elapsed,
  }) => _open(session, currentScope, elapsed, _Phase.version);

  /// Independently starts a synthetic post-security parser. This is never a
  /// continuation of offer inspection, nor evidence of authenticated state.
  static RfbNegotiationFixture? readSyntheticServerInit({
    required RfbNegotiationSession session,
    required RfbNegotiationScope? Function() currentScope,
    required Duration Function() elapsed,
  }) => _open(session, currentScope, elapsed, _Phase.serverInit);

  static RfbNegotiationFixture? _open(
    RfbNegotiationSession session,
    RfbNegotiationScope? Function() currentScope,
    Duration Function() elapsed,
    _Phase phase,
  ) {
    if (!_enabled || session._claimed) return null;
    // Burn ownership before consulting callbacks, including a failed start.
    session._claimed = true;
    final fixture = RfbNegotiationFixture._(
      session,
      currentScope,
      elapsed,
      phase,
    );
    return fixture._isCurrent() ? fixture : null;
  }

  /// Recheck on owner scope changes. Byte input and frame access also recheck;
  /// there is no autonomous timer, route subscription or network watcher.
  bool recheck(RfbNegotiationSession session) =>
      identical(session, _session) && _isCurrent();

  RfbFrame? frameFor(RfbNegotiationSession session) =>
      recheck(session) && _phase == _Phase.raw ? _framebuffer?.frame : null;

  /// Explicit owner teardown, including stream end. Foreign callbacks never
  /// inspect or retire the active scope.
  void retire(RfbNegotiationSession session) {
    if (identical(session, _session)) _retire();
  }

  RfbNegotiationObservation accept(
    RfbNegotiationSession session,
    Uint8List bytes,
  ) {
    if (!identical(session, _session)) {
      return RfbNegotiationObservation.ignoredForeignSession;
    }
    if (!_isCurrent()) return RfbNegotiationObservation.rejected;
    if (bytes.length > RfbFramebuffer.maxChunkBytes) return _reject();

    var offset = 0;
    while (offset < bytes.length) {
      switch (_phase) {
        case _Phase.version:
          if (bytes[offset++] != _version.codeUnitAt(_held++)) return _reject();
          if (_held == _version.length) {
            _held = 0;
            _phase = _Phase.offerCount;
          }
        case _Phase.offerCount:
          // Only the solitary RFC type-2 shape is classified as recognizable.
          // Reject zero, multi-type offers, None and all extensions.
          if (bytes[offset++] != 1) return _reject();
          _phase = _Phase.offerType;
        case _Phase.offerType:
          if (bytes[offset++] != _vncOfferShape || offset != bytes.length) {
            return _reject();
          }
          _retire();
          return RfbNegotiationObservation.stoppedBeforeAuthentication;
        case _Phase.serverInit:
          final size = min(_header.length - _held, bytes.length - offset);
          _header.setRange(_held, _held + size, bytes, offset);
          _held += size;
          offset += size;
          if (_held == _header.length && !_acceptServerInit()) return _reject();
        case _Phase.name:
          // Never buffer, decode or expose the desktop name.
          final skip = min(_nameRemaining, bytes.length - offset);
          _nameRemaining -= skip;
          offset += skip;
          if (_nameRemaining == 0) _phase = _Phase.raw;
        case _Phase.raw:
          final remainder = Uint8List.sublistView(bytes, offset);
          return _framebuffer!.add(remainder)
              ? RfbNegotiationObservation.accepted
              : _reject();
        case _Phase.retired:
          return RfbNegotiationObservation.rejected;
      }
    }
    return RfbNegotiationObservation.accepted;
  }

  bool _acceptServerInit() {
    final fields = ByteData.sublistView(_header);
    final nameLength = fields.getUint32(20);
    if (nameLength > _maxNameBytes) return false;
    final decoder = RfbFramebuffer.tryCreate(
      width: fields.getUint16(0),
      height: fields.getUint16(2),
      pixelFormat: Uint8List.sublistView(_header, 4, 20),
    );
    if (decoder == null) return false;
    _framebuffer = decoder;
    _header.fillRange(0, _header.length, 0);
    _held = 0;
    _nameRemaining = nameLength;
    _phase = nameLength == 0 ? _Phase.raw : _Phase.name;
    return true;
  }

  bool _isCurrent() {
    if (_phase == _Phase.retired || _checkingScope) return false;
    _checkingScope = true;
    try {
      final now = _elapsed();
      final scope = _currentScope();
      final started = _started ?? now;
      if (_phase != _Phase.retired &&
          !now.isNegative &&
          now >= _lastElapsed &&
          now - started < lifetime &&
          scope != null &&
          identical(scope.session, _session) &&
          scope.routeCurrent &&
          scope.foreground &&
          scope.unlocked &&
          scope.authenticationCurrent &&
          scope.networkCurrent) {
        _started = started;
        _lastElapsed = now;
        return true;
      }
    } on Object {
      // A broken trusted observation source is unavailable, not current.
    } finally {
      _checkingScope = false;
    }
    _retire();
    return false;
  }

  RfbNegotiationObservation _reject() {
    _retire();
    return RfbNegotiationObservation.rejected;
  }

  void _retire() {
    if (_phase == _Phase.retired) return;
    _phase = _Phase.retired;
    _header.fillRange(0, _header.length, 0);
    _held = 0;
    _nameRemaining = 0;
    _framebuffer?.close();
    _framebuffer = null;
  }
}
