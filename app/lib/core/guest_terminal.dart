import 'dart:typed_data';

import 'guest_console_checks.dart';
import 'models.dart';
import 'pve_ticket_attempt.dart';

/// Explicit guest devices only. No host device, default selection or shell.
enum GuestTerminalPort {
  serial0,
  serial1,
  serial2,
  serial3,
  lxcTty,
  lxcConsole;

  bool _configured(String kind, Map<String, dynamic> config) {
    switch (this) {
      case lxcConsole:
        final enabled = config['console'];
        return kind == 'lxc' &&
            config['cmode'] == 'console' &&
            enabled is int &&
            enabled == 1;
      case lxcTty:
        final count = config['tty'];
        return kind == 'lxc' &&
            config['cmode'] == 'tty' &&
            count is int &&
            count >= 1 &&
            count <= 6;
      case serial0:
      case serial1:
      case serial2:
      case serial3:
        return kind == 'qemu' && config[name] == 'socket';
    }
  }
}

enum GuestTerminalAvailability {
  inactive,
  ticketRequired,
  guestUnavailable,
  permissionsUnknown,
  consoleDenied,
  portUnavailable,
  candidate,
}

typedef _Binding = ({
  PveTicketScope scope,
  PveTicketStep ticket,
  String version,
  String node,
  int vmid,
  String kind,
  GuestTerminalPort port,
});

/// Offline preflight only. A candidate still needs a matching completed
/// ticket attempt. Neither check proves a live login, ACL or working device.
final class GuestTerminalEvidence {
  const GuestTerminalEvidence._(this.availability, [this._binding]);

  final GuestTerminalAvailability availability;
  final _Binding? _binding;

  /// Supply the current guest's config and this user's effective permissions
  /// from the same foreground observation. No raw map or guest is retained.
  factory GuestTerminalEvidence.inspect({
    required PveTicketScope scope,
    required PveTicketStep? ticket,
    required Guest? guest,
    required String version,
    required GuestTerminalPort port,
    required bool foregroundUnlocked,
    required bool freshCleanInventory,
    required Map<String, dynamic>? config,
    required Map<String, dynamic>? permissions,
  }) {
    if (!foregroundUnlocked) {
      return const GuestTerminalEvidence._(GuestTerminalAvailability.inactive);
    }
    if (ticket == null) {
      return const GuestTerminalEvidence._(
        GuestTerminalAvailability.ticketRequired,
      );
    }
    if (!freshCleanInventory ||
        guest == null ||
        !isReviewedConsoleGuest(guest, version) ||
        (config != null &&
            (config.containsKey('lock') ||
                (config.containsKey('template') &&
                    asFlag(config['template']) != false)))) {
      return const GuestTerminalEvidence._(
        GuestTerminalAvailability.guestUnavailable,
      );
    }

    final allowed = consolePermission(guest, permissions);
    if (allowed == null) {
      return const GuestTerminalEvidence._(
        GuestTerminalAvailability.permissionsUnknown,
      );
    }
    if (!allowed) {
      return const GuestTerminalEvidence._(
        GuestTerminalAvailability.consoleDenied,
      );
    }
    if (config == null || !port._configured(guest.kind, config)) {
      return const GuestTerminalEvidence._(
        GuestTerminalAvailability.portUnavailable,
      );
    }
    return GuestTerminalEvidence._(GuestTerminalAvailability.candidate, (
      scope: scope,
      ticket: ticket,
      version: version,
      node: guest.node,
      vmid: guest.vmid,
      kind: guest.kind,
      port: port,
    ));
  }
}

/// Opaque callback owner; it carries no target, credentials or terminal data.
final class GuestTerminalSession {
  GuestTerminalSession._();
}

enum GuestTerminalDirection { input, output }

/// One synthetic guest terminal, with no sockets, commands or transcript.
/// Each observation must come from the current foreground scope. The ticket
/// guard's original monotonic deadline also limits this entire fixture.
final class GuestTerminalFixture {
  GuestTerminalFixture(this._tickets);

  final PveTicketAttemptGuard _tickets;
  GuestTerminalSession? _session;
  _Binding? _binding;
  bool _active = false;
  int _input = 0;
  int _output = 0;

  GuestTerminalSession? begin(GuestTerminalEvidence evidence) {
    reset();
    final binding = evidence._binding;
    if (binding == null ||
        !_tickets.matchesCompleteReply(binding.ticket, binding.scope)) {
      return null;
    }
    _binding = binding;
    return _session = GuestTerminalSession._();
  }

  /// Models an explicit synthetic open acknowledgment, not an authenticated
  /// terminal handshake. Until this succeeds, input and output are dropped.
  bool activate(GuestTerminalSession owned, GuestTerminalEvidence current) {
    if (!_matches(owned, current) || _active) return false;
    _active = true;
    return true;
  }

  /// Only count bytes. No copying, logging, rendering or replaying frames.
  /// Per-frame and cumulative limits are local, not PVE protocol limits.
  bool acceptFrame(
    GuestTerminalSession owned,
    GuestTerminalEvidence current,
    GuestTerminalDirection direction,
    Uint8List frame,
  ) {
    if (!_matches(owned, current) || !_active) return false;
    final length = frame.lengthInBytes;
    final input = direction == GuestTerminalDirection.input;
    if (length == 0 ||
        (input
            ? length > 1024 || _input + length > 32 * 1024
            : length > 64 * 1024 || _output + length > 1024 * 1024)) {
      reset();
      return false;
    }
    if (input) {
      _input += length;
    } else {
      _output += length;
    }
    return true;
  }

  bool _matches(GuestTerminalSession owned, GuestTerminalEvidence current) {
    if (!identical(_session, owned)) return false;
    final binding = current._binding;
    final original = _binding!;
    // Check the original step before comparing targets. Scope drift retires
    // that ticket, but a late callback cannot invalidate a replacement login.
    if (binding == null ||
        !_tickets.matchesCompleteReply(original.ticket, binding.scope) ||
        binding != original) {
      reset();
      return false;
    }
    return true;
  }

  void close(GuestTerminalSession owned) {
    if (identical(_session, owned)) reset();
  }

  /// Call on lock, background, logout, disposal and connection changes.
  void reset() {
    _session = null;
    _binding = null;
    _active = false;
    _input = _output = 0;
  }
}
