import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_terminal.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_ticket_attempt.dart';
import 'package:virthelm/core/pve_ticket_reply.dart';

const _scope = (
  origin: 'https://pve.example:8006',
  username: 'operator@pve',
  profileId: 'profile-a',
  connectionGeneration: 1,
  networkEpoch: 7,
  allowsInvalidCertificates: false,
);
const _vm = Guest(
  node: 'pve-a',
  vmid: 101,
  kind: 'qemu',
  name: 'example',
  status: 'running',
);
const _ct = Guest(
  node: 'pve-a',
  vmid: 101,
  kind: 'lxc',
  name: 'example',
  status: 'running',
);

PveTicketStep _signIn(PveTicketAttemptGuard guard) {
  final step = guard.begin(_scope)!;
  expect(
    guard.finish(
      step,
      currentScope: _scope,
      responseOrigin: _scope.origin,
      status: 200,
      reply: const {
        'data': {
          'username': 'operator@pve',
          'ticket': 'PVE:operator@pve:112233AA::c3ludGhldGlj',
          'CSRFPreventionToken': '112233AA:c3ludGhldGlj',
        },
      },
    ),
    PveTicketReply.completeTicket,
  );
  return step;
}

GuestTerminalEvidence _check(
  PveTicketStep? ticket, {
  Guest? guest = _vm,
  String version = '9.2.3',
  GuestTerminalPort port = GuestTerminalPort.serial0,
  PveTicketScope scope = _scope,
  bool foregroundUnlocked = true,
  bool freshCleanInventory = true,
  Map<String, dynamic>? config = const {'serial0': 'socket'},
  Map<String, dynamic>? permissions = const {
    '/vms/101': {'VM.Console': 0},
  },
}) => GuestTerminalEvidence.inspect(
  scope: scope,
  ticket: ticket,
  guest: guest,
  version: version,
  port: port,
  foregroundUnlocked: foregroundUnlocked,
  freshCleanInventory: freshCleanInventory,
  config: config,
  permissions: permissions,
);

void main() {
  late PveTicketAttemptGuard tickets;
  late PveTicketStep step;
  late GuestTerminalFixture fixture;
  var elapsed = Duration.zero;

  setUp(() {
    elapsed = Duration.zero;
    tickets = PveTicketAttemptGuard(monotonicNow: () => elapsed);
    step = _signIn(tickets);
    fixture = GuestTerminalFixture(tickets);
  });

  bool send(
    GuestTerminalSession session,
    GuestTerminalEvidence current, [
    GuestTerminalDirection direction = GuestTerminalDirection.input,
    int length = 1,
  ]) => fixture.acceptFrame(session, current, direction, Uint8List(length));

  test('serial fixtures require the exact selected VM socket', () {
    for (final (port, key) in [
      (GuestTerminalPort.serial0, 'serial0'),
      (GuestTerminalPort.serial1, 'serial1'),
      (GuestTerminalPort.serial2, 'serial2'),
      (GuestTerminalPort.serial3, 'serial3'),
    ]) {
      expect(
        _check(step, port: port, config: {key: 'socket'}).availability,
        GuestTerminalAvailability.candidate,
      );
    }
    for (final config in [
      null,
      {'serial1': 'socket'},
      {'serial0': '/dev/ttyS0'},
      {'serial0': 'socket '},
      {'serial0': 1},
      {'vga': 'serial0'},
    ]) {
      expect(
        _check(step, config: config).availability,
        GuestTerminalAvailability.portUnavailable,
      );
    }
    expect(
      _check(step, guest: _ct).availability,
      GuestTerminalAvailability.portUnavailable,
    );
  });

  test('container modes match their device and never infer shell access', () {
    GuestTerminalAvailability check(
      Map<String, dynamic> config, [
      GuestTerminalPort port = GuestTerminalPort.lxcTty,
    ]) => _check(step, guest: _ct, port: port, config: config).availability;
    expect(
      check({'cmode': 'tty', 'tty': 1}),
      GuestTerminalAvailability.candidate,
    );
    expect(
      check({'cmode': 'tty', 'tty': 6}),
      GuestTerminalAvailability.candidate,
    );
    expect(
      check({'cmode': 'console', 'console': 1}, GuestTerminalPort.lxcConsole),
      GuestTerminalAvailability.candidate,
    );
    for (final config in [
      {'cmode': 'shell', 'console': 1, 'tty': 2},
      {'tty': 2},
      {'cmode': 'tty', 'tty': 0},
      {'cmode': 'tty', 'tty': 7},
      {'cmode': 'tty', 'tty': true},
      {'cmode': 'tty', 'tty': '1'},
      {'cmode': 'console', 'console': 0, 'tty': 2},
    ]) {
      expect(check(config), GuestTerminalAvailability.portUnavailable);
      expect(
        check(config, GuestTerminalPort.lxcConsole),
        GuestTerminalAvailability.portUnavailable,
      );
    }
    expect(
      check({'cmode': 'console', 'console': 1, 'tty': 1}),
      GuestTerminalAvailability.portUnavailable,
    );
    expect(
      _check(
        step,
        port: GuestTerminalPort.lxcTty,
        config: {'cmode': 'tty', 'tty': 2},
      ).availability,
      GuestTerminalAvailability.portUnavailable,
    );
  });

  test('non-current or non-guest targets cannot become candidates', () {
    expect(_check(null).availability, GuestTerminalAvailability.ticketRequired);
    expect(
      _check(step, foregroundUnlocked: false).availability,
      GuestTerminalAvailability.inactive,
    );
    expect(
      _check(step, freshCleanInventory: false).availability,
      GuestTerminalAvailability.guestUnavailable,
    );
    for (final guest in [
      null,
      for (final (node, vmid, kind, status, template) in [
        ('../node', 101, 'qemu', 'running', false),
        ('node_name', 101, 'qemu', 'running', false),
        ('node-', 101, 'qemu', 'running', false),
        ('pve-a', 99, 'qemu', 'running', false),
        ('pve-a', 1000000000, 'qemu', 'running', false),
        ('pve-a', 101, 'node', 'running', false),
        ('pve-a', 101, 'qemu', 'stopped', false),
        ('pve-a', 101, 'qemu', 'unknown', false),
        ('pve-a', 101, 'qemu', 'running', true),
      ])
        Guest(
          node: node,
          vmid: vmid,
          kind: kind,
          name: 'sample',
          status: status,
          isTemplate: template,
        ),
    ]) {
      expect(
        _check(step, guest: guest).availability,
        GuestTerminalAvailability.guestUnavailable,
      );
    }
  });

  test('only complete exact guest permission evidence counts', () {
    for (final permissions in <Map<String, dynamic>?>[
      null,
      {
        '/': {'VM.Console': 1},
      },
      {
        '/vms/102': {'VM.Console': 1},
      },
      {
        '/vms/101': ['VM.Console'],
      },
      {
        '/vms/101': {'VM.Console': 'yes'},
      },
      {
        '/vms/101': {'VM.Console': 1, 'invalid key': 1},
      },
      {
        '/vms/101': {
          'VM.Console': 1,
          for (var i = 0; i < 128; i++) 'VM.Test$i': 0,
        },
      },
    ]) {
      expect(
        _check(step, permissions: permissions).availability,
        GuestTerminalAvailability.permissionsUnknown,
      );
    }
    expect(
      _check(
        step,
        permissions: {
          '/vms/101': {'VM.Audit': 1, 'Sys.Console': 1},
        },
      ).availability,
      GuestTerminalAvailability.consoleDenied,
    );
  });

  test(
    'shape evidence alone does not activate a pending or foreign ticket',
    () {
      expect(fixture.begin(_check(null)), isNull);
      expect(fixture.begin(_check(_signIn(PveTicketAttemptGuard()))), isNull);
      final pending = tickets.begin(_scope)!;
      expect(fixture.begin(_check(pending)), isNull);
      expect(fixture.begin(_check(step)), isNull);
    },
  );

  test('locked or contradictory guest config cannot start a session', () {
    for (final config in [
      {'serial0': 'socket', 'lock': 'migrate'},
      {'serial0': 'socket', 'template': 1},
      {'serial0': 'socket', 'template': 'unknown'},
    ]) {
      expect(fixture.begin(_check(step, config: config)), isNull);
    }
  });

  test('unreviewed versions and changes after preflight fail closed', () {
    expect(fixture.begin(_check(step, version: '9.1.3')), isNull);
    expect(fixture.begin(_check(step, version: '9.20')), isNull);
    final reviewed = _check(step, version: '8.4.3');
    final session = fixture.begin(reviewed)!;
    expect(fixture.activate(session, _check(step)), isFalse);
    expect(fixture.activate(session, reviewed), isFalse);
  });

  test('a late event for an old login cannot cancel its replacement', () {
    final stale = _check(step);
    final oldSession = fixture.begin(stale)!;
    final newEvidence = _check(_signIn(tickets));
    expect(fixture.activate(oldSession, stale), isFalse);
    final session = fixture.begin(newEvidence)!;
    expect(fixture.activate(session, newEvidence), isTrue);
    expect(send(session, newEvidence), isTrue);
  });

  test('a session needs explicit activation and never buffers input', () {
    final evidence = _check(step);
    final session = fixture.begin(evidence)!;
    expect(send(session, evidence), isFalse);
    expect(fixture.activate(session, evidence), isTrue);
    expect(fixture.activate(session, evidence), isFalse);
    expect(send(session, evidence), isTrue);
    fixture.close(session);
    expect(send(session, evidence), isFalse);
    expect(fixture.activate(session, evidence), isFalse);
  });

  test('replacement with identical guest and account fences old callbacks', () {
    final evidence = _check(
      step,
      guest: _ct,
      port: GuestTerminalPort.lxcTty,
      config: {'cmode': 'tty', 'tty': 2},
    );
    final stale = fixture.begin(evidence)!;
    final current = fixture.begin(evidence)!;
    expect(fixture.activate(stale, evidence), isFalse);
    expect(fixture.activate(current, evidence), isTrue);
    expect(send(stale, evidence), isFalse);
    fixture.close(stale);
    expect(send(current, evidence), isTrue);
    fixture.reset();
    expect(send(current, evidence), isFalse);
  });

  test(
    'a migrated, replaced, hidden or reconfigured guest retires the session',
    () {
      final evidence = _check(step);
      for (final changed in [
        _check(
          step,
          guest: const Guest(
            node: 'pve-b',
            vmid: 101,
            kind: 'qemu',
            name: 'example',
            status: 'running',
          ),
        ),
        _check(
          step,
          guest: const Guest(
            node: 'pve-a',
            vmid: 102,
            kind: 'qemu',
            name: 'example',
            status: 'running',
          ),
          permissions: {
            '/vms/102': {'VM.Console': 1},
          },
        ),
        _check(
          step,
          guest: _ct,
          port: GuestTerminalPort.lxcConsole,
          config: {'console': 1, 'cmode': 'console'},
        ),
        _check(
          step,
          port: GuestTerminalPort.serial1,
          config: {'serial1': 'socket'},
        ),
        _check(step, guest: null),
        _check(step, permissions: null),
        _check(step, config: null),
        _check(step, freshCleanInventory: false),
        _check(step, foregroundUnlocked: false),
      ]) {
        final pending = fixture.begin(evidence)!;
        expect(fixture.activate(pending, changed), isFalse);
        expect(fixture.activate(pending, evidence), isFalse);
        final active = fixture.begin(evidence)!;
        expect(fixture.activate(active, evidence), isTrue);
        expect(send(active, changed), isFalse);
        expect(send(active, evidence), isFalse);
      }
    },
  );

  test('reconnection, ticket cancellation and local expiry fail closed', () {
    final evidence = _check(step);
    final active = fixture.begin(evidence)!;
    expect(fixture.activate(active, evidence), isTrue);
    final switched = _check(
      step,
      scope: (
        origin: _scope.origin,
        username: _scope.username,
        profileId: _scope.profileId,
        connectionGeneration: 2,
        networkEpoch: 7,
        allowsInvalidCertificates: false,
      ),
    );
    expect(send(active, switched), isFalse);
    expect(send(active, evidence), isFalse);
    expect(fixture.begin(evidence), isNull);
    final second = _check(_signIn(tickets));
    final pending = fixture.begin(second)!;
    tickets.reset();
    expect(fixture.activate(pending, second), isFalse);
    final third = _check(_signIn(tickets));
    final expiring = fixture.begin(third)!;
    expect(fixture.activate(expiring, third), isTrue);
    elapsed = const Duration(seconds: 119);
    expect(send(expiring, third), isTrue);
    elapsed = const Duration(minutes: 2);
    expect(send(expiring, third), isFalse);
  });

  test(
    'empty and oversized frames close instead of truncating or replaying',
    () {
      final evidence = _check(step);
      for (final (direction, max) in [
        (GuestTerminalDirection.input, 1024),
        (GuestTerminalDirection.output, 65536),
      ]) {
        for (final length in [0, max + 1]) {
          final session = fixture.begin(evidence)!;
          expect(fixture.activate(session, evidence), isTrue);
          expect(send(session, evidence, direction, max), isTrue);
          expect(send(session, evidence, direction, length), isFalse);
          expect(send(session, evidence), isFalse);
        }
      }
    },
  );

  test('independent input/output budgets bound a whole session', () {
    final evidence = _check(step);
    for (final direction in GuestTerminalDirection.values) {
      final session = fixture.begin(evidence)!;
      expect(fixture.activate(session, evidence), isTrue);
      for (var i = 0; i < 32; i++) {
        expect(
          send(session, evidence, GuestTerminalDirection.input, 1024),
          isTrue,
        );
      }
      for (var i = 0; i < 16; i++) {
        expect(
          send(session, evidence, GuestTerminalDirection.output, 65536),
          isTrue,
        );
      }
      expect(send(session, evidence, direction, 1), isFalse);
      expect(send(session, evidence), isFalse);
    }
  });
}
