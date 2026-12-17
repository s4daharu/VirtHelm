import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_ticket_attempt.dart';
import 'package:virthelm/core/pve_ticket_reply.dart';
import 'package:virthelm/core/qemu_console_attempt.dart';

const _origin = 'https://pve.example:8006';
const _user = 'operator@pve';
const PveTicketScope _scope = (
  origin: _origin,
  username: _user,
  profileId: 'a',
  connectionGeneration: 1,
  networkEpoch: 1,
  allowsInvalidCertificates: false,
);

const _password = 'AB:!?/<>';
const _ticket = '$_password:PVEVNC:112233AA::c3ludGhldGlj';
const _upid = 'UPID:pve-1:0000001A:ABCDEF123:112233AA:vncproxy:101:$_user:';
const _data = {
  'user': _user,
  'password': _password,
  'ticket': _ticket,
  'cert': 'ignored fixture certificate',
  'port': 5900,
  'upid': _upid,
};
const _reply = {'data': _data};

class _Fixture {
  Duration now = Duration.zero;
  late final tickets = PveTicketAttemptGuard(monotonicNow: () => now);
  late final guard = QemuConsoleAttemptGuard(tickets, monotonicNow: () => now);
  late PveTicketStep step = tickets.begin(_scope)!;

  void complete() {
    expect(
      tickets.finish(
        step,
        currentScope: _scope,
        responseOrigin: _origin,
        status: 200,
        reply: const {
          'data': {
            'username': _user,
            'ticket': 'PVE:$_user:112233AA::c3ludGhldGlj',
            'CSRFPreventionToken': '112233AA:c3ludGhldGlj',
          },
        },
      ),
      PveTicketReply.completeTicket,
    );
  }

  QemuConsoleReview review({
    String version = '9.2.24',
    String kind = 'qemu',
    String node = 'pve-1',
    int vmid = 101,
    String status = 'running',
    bool template = false,
    Object? vga = 'std',
    Map<String, dynamic>? permissions,
  }) => QemuConsoleReview(
    scope: _scope,
    ticketStep: step,
    version: version,
    guest: Guest(
      kind: kind,
      node: node,
      vmid: vmid,
      status: status,
      isTemplate: template,
      name: 'fixture',
    ),
    vga: vga,
    permissions:
        permissions ??
        {
          '/vms/$vmid': {'VM.Console': 0},
        },
  );

  QemuConsoleReply? finish(
    QemuConsoleStep attempt, {
    QemuConsoleReview? current,
    String origin = _origin,
    int status = 200,
    Object? reply = _reply,
  }) => guard.finish(
    attempt,
    current: current ?? review(),
    responseOrigin: origin,
    status: status,
    reply: reply,
  );
}

void main() {
  test(
    'matches only a single in-scope graphical proxy reply on both families',
    () {
      for (final version in ['8.4.10', '9.2.24']) {
        final f = _Fixture()..complete();
        final review = f.review(version: version, vga: 'type=virtio');
        final attempt = f.guard.begin(review)!;
        expect(f.guard.begin(review), isNull);
        final result = f.finish(attempt, current: review);
        expect(result, QemuConsoleReply.matchedShape);
        expect(f.finish(attempt, current: review), isNull);
        for (final value in [result, attempt, f.guard, review]) {
          for (final secret in [
            _password,
            _ticket,
            _user,
            _origin,
            _upid,
            _data['cert']!,
          ]) {
            expect(value.toString(), isNot(contains(secret.toString())));
          }
        }
      }
    },
  );

  test('no attempt before a complete reply, including a TOTP challenge', () {
    final f = _Fixture();
    expect(f.guard.begin(f.review()), isNull);
    expect(
      f.tickets.finish(
        f.step,
        currentScope: _scope,
        responseOrigin: _origin,
        status: 200,
        reply: const {
          'data': {
            'username': _user,
            'ticket': 'PVE:!tfa!{"totp"%3Atrue}:112233AA::c3ludGhldGlj',
          },
        },
      ),
      PveTicketReply.totpChallenge,
    );
    final passwordReview = f.review();
    expect(f.guard.begin(passwordReview), isNull);
    f.step = f.tickets.beginTotp(f.step, _scope)!;
    f.complete();
    expect(f.guard.begin(passwordReview), isNull);
    expect(f.finish(f.guard.begin(f.review())!), QemuConsoleReply.matchedShape);
  });

  test('fails closed for uncertain version, guest, display or exact ACL', () {
    final f = _Fixture()..complete();
    for (final review in [
      f.review(version: '9.3'),
      f.review(kind: 'lxc'),
      f.review(kind: 'node'),
      f.review(node: '../pve-1'),
      f.review(node: 'pve 1'),
      f.review(node: 'Unknown'),
      f.review(node: 'localhost'),
      f.review(vmid: 99),
      f.review(vmid: 1000000000),
      f.review(status: 'stopped'),
      f.review(template: true),
      for (final display in [
        null,
        true,
        '',
        'serial0',
        'type=serial2',
        'none',
        'std,type=serial1',
        'std,clipboard=vnc',
        'std\n',
      ])
        f.review(vga: display),
      for (final permissions in <Map<String, dynamic>>[
        {},
        {
          '/vms/102': {'VM.Console': 1},
        },
        {
          '/vms/101': {'VM.Audit': 1},
        },
        {
          '/vms/101': {'VM.Console': 'unknown'},
        },
        {
          '/vms/101': {'VM.Console': 1, 'broken': null},
        },
        {'/vms/101': 'invalid'},
        {
          '/vms/101': {
            'VM.Console': 1,
            for (var i = 0; i < 128; i++) 'Other.$i': 1,
          },
        },
      ])
        f.review(permissions: permissions),
    ]) {
      expect(f.guard.begin(review), isNull);
    }
    expect(f.guard.begin(f.review()), isNotNull);
  });

  test(
    'discards late replies after migration, lost access, or a new login',
    () {
      final f = _Fixture()..complete();
      for (final changed in [
        f.review(node: 'pve-2'),
        f.review(vmid: 102),
        f.review(kind: 'lxc'),
        f.review(version: '8.4.10'),
        f.review(vga: 'virtio'),
        f.review(status: 'stopped'),
        f.review(permissions: {}),
      ]) {
        final attempt = f.guard.begin(f.review())!;
        expect(f.finish(attempt, current: changed, status: 401), isNull);
        expect(f.finish(attempt), isNull);
      }
      final oldReview = f.review();
      final old = f.guard.begin(oldReview)!;
      f.step = f.tickets.begin(_scope)!;
      f.complete();
      expect(f.finish(old, status: 401), isNull);
      expect(f.guard.begin(oldReview), isNull);
      final current = f.guard.begin(f.review())!;
      f.tickets.reset();
      expect(f.finish(current), isNull);
      expect(f.guard.begin(f.review()), isNull);
    },
  );

  test('cancellation, reset and wrong origin cannot revoke a new attempt', () {
    final f = _Fixture()..complete();
    final old = f.guard.begin(f.review())!;
    f.guard.cancel(old);
    final active = f.guard.begin(f.review())!;
    f.guard.cancel(old);
    expect(f.finish(old, status: 401), isNull);
    expect(
      f.finish(active, origin: 'https://pve.example:443', status: 401),
      isNull,
    );
    expect(f.finish(active), isNull);
    final last = f.guard.begin(f.review())!;
    f.guard.reset();
    expect(f.finish(last), isNull);
    expect(f.finish(f.guard.begin(f.review())!), QemuConsoleReply.matchedShape);
  });

  test(
    'response must precede both deadlines and monotonic time cannot regress',
    () {
      final f = _Fixture()..complete();
      final early = f.guard.begin(f.review())!;
      f.now = const Duration(milliseconds: 9999);
      expect(f.finish(early), QemuConsoleReply.matchedShape);
      final expired = f.guard.begin(f.review())!;
      f.now += const Duration(seconds: 10);
      expect(f.finish(expired), isNull);
      f.now = const Duration(seconds: 119);
      final last = f.guard.begin(f.review())!;
      f.now = const Duration(seconds: 120);
      expect(f.finish(last), isNull);
      final other = _Fixture()..complete();
      final reversed = other.guard.begin(other.review())!;
      other.now = const Duration(microseconds: -1);
      expect(other.finish(reversed), isNull);
    },
  );

  test(
    'never accepts denial, redirects or errors even with a matching body',
    () {
      final f = _Fixture()..complete();
      for (final status in [101, 201, 302, 307, 403, 500, 401]) {
        final attempt = f.guard.begin(f.review())!;
        final expected = switch (status) {
          401 => QemuConsoleReply.authenticationRequired,
          403 => QemuConsoleReply.permissionDenied,
          _ => QemuConsoleReply.invalid,
        };
        expect(f.finish(attempt, status: status), expected);
        expect(f.finish(attempt), isNull);
      }
      expect(f.guard.begin(f.review()), isNull);
    },
  );

  test('requires bounded account, worker, port and credential shapes', () {
    final f = _Fixture()..complete();
    QemuConsoleReply? inspect(Object? reply) =>
        f.finish(f.guard.begin(f.review())!, reply: reply);
    for (final invalid in [
      null,
      [],
      {},
      {'data': null},
      {'data': []},
      {..._reply, 'errors': {}},
      {
        'data': {..._data, 'extra': true},
      },
    ]) {
      expect(inspect(invalid), QemuConsoleReply.invalid);
    }
    for (final change in <Map<String, Object?>>[
      {'user': 'operator@pam'},
      for (final port in [null, 5899, 6000, '5901', 5901.0, false])
        {'port': port},
      for (final cert in [null, '', true, 'x' * 8193]) {'cert': cert},
      for (final password in [
        null,
        'different',
        '87654321',
        'A B:!?<>',
        'AB:!/ß<>',
        'AB:!?\n<>',
      ])
        {
          'password': password,
          if (password != '87654321')
            'ticket': '$password:PVEVNC:112233AA::c3ludGhldGlj',
        },
      for (final ticket in [
        null,
        'PVEVNC:112233AA::c3ludGhldGlj',
        '$_ticket\n',
        '$_ticket&',
        _ticket.replaceFirst('PVEVNC', 'PVE'),
        _ticket + 'a' * 480,
      ])
        {'ticket': ticket},
      for (final change in [
        'pve-1',
        '0000001A',
        'ABCDEF123',
        '112233AA',
        'vncproxy',
        '101',
        _user,
      ])
        {'upid': _upid.replaceFirst(change, 'x')},
      {'upid': _upid.replaceFirst('101', '102')},
      {'upid': _upid.replaceFirst(_user, 'other@pve')},
      {'upid': '$_upid\n'},
    ]) {
      expect(
        inspect({
          'data': {..._data, ...change},
        }),
        QemuConsoleReply.invalid,
      );
    }
    expect(
      inspect({
        'data': {..._data, 'port': 5999},
      }),
      QemuConsoleReply.matchedShape,
    );
  });
}
