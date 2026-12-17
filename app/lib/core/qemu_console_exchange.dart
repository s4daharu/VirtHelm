part of 'qemu_console_attempt.dart';

/// A redacted request description, never an executable URL or credential.
/// The proxy port belongs to the upgrade parameters, not the TLS authority.
final class QemuConsoleIntent {
  QemuConsoleIntent._(this._step, this.origin, this.proxyPort);

  final QemuConsoleStep _step;
  final String origin;
  final int? proxyPort;

  bool get prepareWebSocket => proxyPort == null;
  String get method => prepareWebSocket ? 'POST' : 'GET';
  String get path {
    final target = _step._target;
    final route = prepareWebSocket ? 'vncproxy' : 'vncwebsocket';
    return '/api2/json/nodes/${target.node}/qemu/${target.vmid}/$route';
  }
}

/// Socket-free intent lifecycle. Only [begin] starts an attempt. The caller
/// must recheck on scope changes and reset on background, lock or disposal.
/// No status code here proves a verified handshake or usable console.
final class QemuConsoleExchange {
  QemuConsoleExchange(
    PveTicketAttemptGuard tickets, {
    required this._onClose,
    Duration Function()? monotonicNow,
  }) : _guard = QemuConsoleAttemptGuard(tickets, monotonicNow: monotonicNow);

  final QemuConsoleAttemptGuard _guard;
  final void Function(QemuConsoleIntent) _onClose;
  QemuConsoleIntent? _active;
  bool _upgraded = false;
  RfbFramebuffer? _framebuffer;

  QemuConsoleIntent? begin(QemuConsoleReview current) {
    if (_active != null) return null;
    final step = _guard.begin(current);
    if (step == null) return null;
    return _active = QemuConsoleIntent._(step, current.scope.origin, null);
  }

  QemuConsoleIntent? acceptProxy(
    QemuConsoleIntent intent, {
    required QemuConsoleReview current,
    required String responseOrigin,
    required int status,
    required Object? reply,
  }) {
    if (!identical(intent, _active) || !intent.prepareWebSocket) return null;
    final result = _guard.finish(
      intent._step,
      current: current,
      responseOrigin: responseOrigin,
      status: status,
      reply: reply,
    );
    if (result == QemuConsoleReply.matchedShape) {
      final port = intent._step._validatedPort!;
      // Preserve the canonical authority verbatim, including an explicit 443.
      final origin = intent.origin.replaceFirst('https://', 'wss://');
      return _active = QemuConsoleIntent._(intent._step, origin, port);
    }
    reset();
    return null;
  }

  /// This is only an observation of a secure-origin upgrade status. A real
  /// transport must separately validate TLS and the RFC 6455 handshake.
  bool acceptUpgradeShape(
    QemuConsoleIntent intent, {
    required QemuConsoleReview current,
    required String responseOrigin,
    required int status,
  }) {
    if (intent.prepareWebSocket || _upgraded || !recheck(intent, current)) {
      return false;
    }
    if (responseOrigin != intent.origin || status != 101) {
      if (responseOrigin == intent.origin && status == 401) {
        _guard._tickets.cancel(intent._step._target.ticketStep);
      }
      reset();
      return false;
    }
    return _upgraded = true;
  }

  /// A stale callback cannot release the replacement attempt.
  bool recheck(QemuConsoleIntent intent, QemuConsoleReview current) {
    if (!identical(intent, _active)) return false;
    if (!_guard._matches(intent._step, current, upgraded: _upgraded)) {
      reset();
      return false;
    }
    return true;
  }

  /// Installs post-negotiation fixture state only on the current matching
  /// upgrade. The shape-only exchange does not authenticate RFB.
  bool beginFramebuffer(
    QemuConsoleIntent intent, {
    required QemuConsoleReview current,
    required int width,
    required int height,
    required Uint8List pixelFormat,
  }) {
    if (!_recheckFramebuffer(intent, current) || _framebuffer != null) {
      return false;
    }
    _framebuffer = RfbFramebuffer.tryCreate(
      width: width,
      height: height,
      pixelFormat: pixelFormat,
    );
    if (_framebuffer != null) return true;
    reset();
    return false;
  }

  bool acceptFramebufferBytes(
    QemuConsoleIntent intent, {
    required QemuConsoleReview current,
    required Uint8List bytes,
  }) {
    if (!_recheckFramebuffer(intent, current)) return false;
    final framebuffer = _framebuffer;
    if (framebuffer == null) return false;
    if (framebuffer.add(bytes)) return true;
    reset();
    return false;
  }

  RfbFrame? framebufferFor(
    QemuConsoleIntent intent,
    QemuConsoleReview current,
  ) => _recheckFramebuffer(intent, current) ? _framebuffer?.frame : null;

  bool _recheckFramebuffer(
    QemuConsoleIntent intent,
    QemuConsoleReview current,
  ) => _upgraded && recheck(intent, current);

  void close(QemuConsoleIntent intent) {
    if (identical(intent, _active)) reset();
  }

  void reset() {
    final previous = _active;
    _active = null;
    _upgraded = false;
    _guard.reset();
    _framebuffer?.close();
    _framebuffer = null;
    if (previous != null) _onClose(previous);
  }
}
