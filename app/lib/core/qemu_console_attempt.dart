import 'guest_console_checks.dart';
import 'models.dart';
import 'pve_ticket_attempt.dart';

/// A local reply shape, not an authenticated console or usable VNC ticket.
enum QemuConsoleReply {
  matchedShape,
  authenticationRequired,
  permissionDenied,
  invalid,
}

typedef _Target = ({
  PveTicketStep ticketStep,
  String version,
  String node,
  int vmid,
  String display,
});

final _display = RegExp(r'^(?:type=)?(?:std|virtio|cirrus|vmware)$');

/// Fresh observations for one guest. The caller must provide current config
/// and the ticket user's permission data, never a token profile's ACL hints.
final class QemuConsoleReview {
  QemuConsoleReview._(this.scope, this._target);

  factory QemuConsoleReview({
    required PveTicketScope scope,
    required PveTicketStep ticketStep,
    required String version,
    required Guest guest,
    required Object? vga,
    required Map<String, dynamic> permissions,
  }) {
    // A serial console can have the same proxy reply as a graphical one.
    // Require an explicit reviewed display rather than guessing from the reply.
    if (guest.kind != 'qemu' ||
        !isReviewedConsoleGuest(guest, version) ||
        vga is! String ||
        !_display.hasMatch(vga) ||
        consolePermission(guest, permissions) != true) {
      return QemuConsoleReview._(scope, null);
    }
    return QemuConsoleReview._(scope, (
      ticketStep: ticketStep,
      version: version,
      node: guest.node,
      vmid: guest.vmid,
      display: vga,
    ));
  }

  final PveTicketScope scope;
  final _Target? _target;
}

final class QemuConsoleStep {
  QemuConsoleStep._();
}

/// One local proxy attempt. No I/O, cookies, credential storage or retries.
/// Reset on lock, background, network loss, logout or disposal.
final class QemuConsoleAttemptGuard {
  QemuConsoleAttemptGuard(this._tickets, {Duration Function()? monotonicNow})
    : _now = monotonicNow ?? _stopwatchClock();

  final PveTicketAttemptGuard _tickets;
  final Duration Function() _now;
  static const _window = Duration(seconds: 10);
  _Target? _target;
  QemuConsoleStep? _active;
  Duration _started = Duration.zero;

  QemuConsoleStep? begin(QemuConsoleReview review) {
    final target = review._target;
    if (_active != null ||
        target == null ||
        !_tickets.matchesCompleteReply(target.ticketStep, review.scope)) {
      return null;
    }
    final now = _now();
    if (now.isNegative) return null;
    _started = now;
    _target = target;
    return _active = QemuConsoleStep._();
  }

  /// Null means cancelled, stale, expired or already consumed.
  QemuConsoleReply? finish(
    QemuConsoleStep step, {
    required QemuConsoleReview current,
    required String responseOrigin,
    required int status,
    required Object? reply,
  }) {
    if (!identical(step, _active)) return null;
    final target = _target!;
    final elapsed = _now() - _started;
    reset();
    if (elapsed.isNegative ||
        elapsed >= _window ||
        current._target != target ||
        responseOrigin != current.scope.origin ||
        !_tickets.matchesCompleteReply(target.ticketStep, current.scope)) {
      return null;
    }
    if (status == 401) {
      _tickets.cancel(target.ticketStep);
      return QemuConsoleReply.authenticationRequired;
    }
    if (status == 403) return QemuConsoleReply.permissionDenied;
    return status == 200 && _matchesProxy(reply, target, current.scope.username)
        ? QemuConsoleReply.matchedShape
        : QemuConsoleReply.invalid;
  }

  void cancel(QemuConsoleStep step) {
    if (identical(step, _active)) reset();
  }

  void reset() {
    _active = null;
    _target = null;
  }
}

Duration Function() _stopwatchClock() {
  final watch = Stopwatch()..start();
  return () => watch.elapsed;
}

final _upid = RegExp(
  r'^UPID:([^:]+):[0-9A-Fa-f]{8}:[0-9A-Fa-f]{8,9}:[0-9A-Fa-f]{8}:'
  r'vncproxy:(\d+):([^:]+):$',
);
final _password = RegExp(r'^[!-~]{8}$');
final _ticket = RegExp(r'PVEVNC:[0-9A-F]{8}::([A-Za-z0-9+/]+={0,2})$');

bool _matchesProxy(Object? reply, _Target target, String username) {
  if (reply is! Map || reply.length != 1) return false;
  final data = reply['data'];
  if (data is! Map || data.length != 6 || data['user'] != username) {
    return false;
  }
  final port = data['port'];
  final cert = data['cert'];
  final upid = data['upid'];
  final password = data['password'];
  final ticket = data['ticket'];
  if (port is! int ||
      port < 5900 ||
      port > 5999 ||
      cert is! String ||
      cert.length > 8192 ||
      cert.trim().isEmpty ||
      upid is! String ||
      upid.length > 256 ||
      password is! String ||
      !_password.hasMatch(password) ||
      ticket is! String ||
      ticket.length > 512 ||
      !ticket.startsWith('$password:')) {
    return false;
  }
  // Colons can occur in the password itself. Check the prefix by length.
  final envelope = _ticket.matchAsPrefix(ticket, password.length + 1);
  if (envelope == null || envelope[1]!.length % 4 != 0) return false;
  // Only the single-node case is reviewed. Do not infer the guest node
  // from the worker for a forwarded proxy.
  final worker = _upid.firstMatch(upid);
  return worker != null &&
      worker[1] == target.node &&
      worker[2] == target.vmid.toString() &&
      worker[3] == username;
}
