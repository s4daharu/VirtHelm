import 'dart:typed_data';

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
  _Fixture({this.scope = _scope});
  final PveTicketScope scope;
  Duration now = Duration.zero;
  final closed = <QemuConsoleIntent>[];
  late final exchange = QemuConsoleExchange(
    tickets,
    onClose: closed.add,
    monotonicNow: () => now,
  );

  QemuConsoleIntent? proxyReply(
    QemuConsoleIntent intent, {
    Object? reply = _reply,
    int status = 200,
  }) => exchange.acceptProxy(
    intent,
    current: review(),
    responseOrigin: scope.origin,
    status: status,
    reply: reply,
  );

  bool upgradeReply(
    QemuConsoleIntent intent, {
    QemuConsoleReview? current,
    String origin = 'wss://pve.example:8006',
    int status = 101,
  }) => exchange.acceptUpgradeShape(
    intent,
    current: current ?? review(),
    responseOrigin: origin,
    status: status,
  );

  late final tickets = PveTicketAttemptGuard(monotonicNow: () => now);
  late final guard = QemuConsoleAttemptGuard(tickets, monotonicNow: () => now);
  late PveTicketStep step = tickets.begin(scope)!;

  void complete() {
    expect(
      tickets.finish(
        step,
        currentScope: scope,
        responseOrigin: scope.origin,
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
    scope: scope,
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

Uint8List _pixelFormat() => Uint8List.fromList([
  32,
  24,
  0,
  1,
  0,
  255,
  0,
  255,
  0,
  255,
  16,
  8,
  0,
  0,
  0,
  0,
]);

Uint8List _rawPixel() => Uint8List.fromList([
  0, 0, 0, 1, // FramebufferUpdate with one rectangle.
  0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, // 1×1 Raw at origin.
  0x33, 0x22, 0x11, 0, // B, G, R, unused.
]);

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

  test('issues one origin-bound intent per stage and redacts diagnostics', () {
    final f = _Fixture()..complete();
    final exchange = f.exchange;
    final proxy = exchange.begin(f.review())!;
    expect(proxy.method, 'POST');
    expect(proxy.origin, _origin);
    expect(proxy.path, '/api2/json/nodes/pve-1/qemu/101/vncproxy');
    expect(proxy.prepareWebSocket, isTrue);
    expect(proxy.proxyPort, isNull);
    expect(exchange.begin(f.review()), isNull);
    final upgrade = f.proxyReply(
      proxy,
      reply: {
        'data': {..._data, 'port': 5999},
      },
    )!;
    expect(upgrade.method, 'GET');
    expect(upgrade.origin, 'wss://pve.example:8006');
    expect(upgrade.path, '/api2/json/nodes/pve-1/qemu/101/vncwebsocket');
    expect(upgrade.prepareWebSocket, isFalse);
    expect(upgrade.proxyPort, 5999);
    for (final intent in [proxy, upgrade]) {
      expect(intent.toString(), isNot(contains('pve')));
      expect(intent.path, isNot(contains('?')));
      expect(intent.origin, isNot(contains(_ticket)));
    }

    expect(f.proxyReply(proxy, status: 401), isNull);
    exchange.close(proxy);
    expect(f.upgradeReply(upgrade), isTrue);
    expect(f.upgradeReply(upgrade, status: 401), isFalse);
    expect(exchange.recheck(upgrade, f.review()), isTrue);
    expect(exchange.begin(f.review()), isNull);
    expect(f.closed, isEmpty);
    exchange.close(upgrade);
    exchange.close(upgrade);
    expect(f.closed, [upgrade]);
    final retry = exchange.begin(f.review())!;
    expect(retry, isNot(same(proxy)));
    expect(retry.method, 'POST');
    expect(f.upgradeReply(upgrade), isFalse);
    expect(f.proxyReply(retry), isNotNull);
  });

  test(
    'refuses redirects, wrong ports and non-upgrade replies, without replay',
    () {
      final f = _Fixture()..complete();
      for (final origin in [
        'ws://pve.example:8006',
        'wss://other.example:8006',
        'wss://pve.example:5900',
        'wss://pve.example:8006/',
      ]) {
        final upgrade = f.proxyReply(f.exchange.begin(f.review())!)!;
        expect(f.upgradeReply(upgrade, origin: origin, status: 401), isFalse);
        expect(f.closed.last, same(upgrade));
      }
      for (final status in [200, 302, 403, 500, 401]) {
        final upgrade = f.proxyReply(f.exchange.begin(f.review())!)!;
        expect(f.upgradeReply(upgrade, status: status), isFalse);
        expect(f.closed.last, same(upgrade));
        expect(f.upgradeReply(upgrade), isFalse);
      }
      expect(f.exchange.begin(f.review()), isNull);
    },
  );

  test(
    'invalid proxy replies and cancellation release the exact pending handle',
    () {
      final f = _Fixture()..complete();
      final a = f.exchange.begin(f.review())!;
      expect(f.proxyReply(a, reply: {}), isNull);
      final b = f.exchange.begin(f.review())!;
      f.exchange.reset();
      final c = f.exchange.begin(f.review())!;
      expect(f.proxyReply(b, status: 401), isNull);
      expect(f.closed, [a, b]);
      final upgrade = f.proxyReply(c)!;
      f.exchange.reset();
      expect(f.upgradeReply(upgrade), isFalse);
      expect(f.closed, [a, b, upgrade]);
    },
  );

  test('a shared setup deadline never restarts after the proxy reply', () {
    final f = _Fixture()..complete();
    final a = f.exchange.begin(f.review())!;
    f.now = const Duration(seconds: 9);
    final upgrade = f.proxyReply(a)!;
    f.now = const Duration(seconds: 10);
    expect(f.upgradeReply(upgrade), isFalse);
    expect(f.closed, [upgrade]);
    final next = f.proxyReply(f.exchange.begin(f.review())!)!;
    expect(f.upgradeReply(next), isTrue);
    f.now = const Duration(seconds: 25);
    expect(f.exchange.recheck(next, f.review()), isTrue);
    f.now = const Duration(minutes: 2);
    expect(f.exchange.recheck(next, f.review()), isFalse);
    expect(f.closed, [upgrade, next]);
  });

  test('current guest and ticket scope are required through teardown', () {
    final f = _Fixture()..complete();
    final a = f.exchange.begin(f.review())!;
    expect(f.exchange.recheck(a, f.review(permissions: {})), isFalse);
    final b = f.proxyReply(f.exchange.begin(f.review())!)!;
    expect(f.upgradeReply(b, current: f.review(vmid: 102)), isFalse);
    final c = f.proxyReply(f.exchange.begin(f.review())!)!;
    expect(f.upgradeReply(c), isTrue);
    f.tickets.reset();
    expect(f.exchange.recheck(c, f.review()), isFalse);
    expect(f.closed, [a, b, c]);
  });

  test('keeps explicit HTTPS port 443 and IPv6 authority on upgrade', () {
    final f = _Fixture(
      scope: (
        origin: 'https://[2001:db8::1]:443',
        username: _user,
        profileId: 'a',
        connectionGeneration: 1,
        networkEpoch: 1,
        allowsInvalidCertificates: false,
      ),
    )..complete();
    final proxy = f.exchange.begin(f.review())!;
    expect(proxy.origin, 'https://[2001:db8::1]:443');
    final upgrade = f.proxyReply(proxy)!;
    expect(upgrade.origin, 'wss://[2001:db8::1]:443');
    expect(f.upgradeReply(upgrade, origin: upgrade.origin), isTrue);
  });

  test('a setup-clock regression retires the pending upgrade', () {
    final f = _Fixture()..complete();
    var clock = Duration.zero;
    final exchange = QemuConsoleExchange(
      f.tickets,
      onClose: f.closed.add,
      monotonicNow: () => clock,
    );
    final proxy = exchange.begin(f.review())!;
    clock = const Duration(seconds: 4);
    final upgrade = exchange.acceptProxy(
      proxy,
      current: f.review(),
      responseOrigin: _origin,
      status: 200,
      reply: _reply,
    )!;
    clock = const Duration(seconds: 3);
    expect(exchange.recheck(upgrade, f.review()), isFalse);
    expect(f.closed, [upgrade]);
  });

  test(
    'Raw graphics stay blank until one reviewed exchange publishes a whole frame',
    () {
      final f = _Fixture()..complete();
      final exchange = f.exchange;
      bool start(QemuConsoleIntent i) => exchange.beginFramebuffer(
        i,
        current: f.review(),
        width: 1,
        height: 1,
        pixelFormat: _pixelFormat(),
      );
      final post = exchange.begin(f.review())!;
      expect(start(post), isFalse);
      final upgrade = f.proxyReply(post)!;
      expect(start(upgrade), isFalse);
      expect(exchange.framebufferFor(upgrade, f.review()), isNull);
      expect(f.upgradeReply(upgrade), isTrue);
      expect(start(upgrade), isTrue);
      expect(start(upgrade), isFalse);

      final update = _rawPixel();
      expect(
        exchange.acceptFramebufferBytes(
          upgrade,
          current: f.review(),
          bytes: Uint8List.sublistView(update, 0, 19),
        ),
        isTrue,
      );
      expect(exchange.framebufferFor(upgrade, f.review()), isNull);
      expect(
        exchange.acceptFramebufferBytes(
          upgrade,
          current: f.review(),
          bytes: Uint8List.sublistView(update, 19),
        ),
        isTrue,
      );
      final visible = exchange.framebufferFor(upgrade, f.review())!;
      expect(visible.argbAt(0, 0), 0xff112233);
      expect(exchange.framebufferFor(post, f.review()), isNull);
      expect(exchange.framebufferFor(upgrade, f.review(vmid: 102)), isNull);
      expect(visible.argbAt(0, 0), isNull);
      expect(f.closed, [upgrade]);
    },
  );

  test(
    'invalid display data retires its handle without poisoning explicit reconnect',
    () {
      final f = _Fixture()..complete();
      final exchange = f.exchange;
      QemuConsoleIntent open() {
        final post = exchange.begin(f.review())!;
        expect(post.prepareWebSocket, isTrue);
        final upgrade = f.proxyReply(post)!;
        expect(f.upgradeReply(upgrade), isTrue);
        return upgrade;
      }

      bool start(QemuConsoleIntent i, {int width = 1}) =>
          exchange.beginFramebuffer(
            i,
            current: f.review(),
            width: width,
            height: 1,
            pixelFormat: _pixelFormat(),
          );
      bool bytes(QemuConsoleIntent i, Uint8List b) =>
          exchange.acceptFramebufferBytes(i, current: f.review(), bytes: b);

      final oversized = open();
      expect(start(oversized, width: 1921), isFalse);
      expect(f.closed, [oversized]);
      final unsupported = open();
      expect(start(unsupported), isTrue);
      expect(bytes(unsupported, _rawPixel()), isTrue);
      final old = exchange.framebufferFor(unsupported, f.review())!;
      expect(bytes(unsupported, Uint8List.fromList([2])), isFalse);
      expect(old.argbAt(0, 0), isNull);
      expect(f.closed, [oversized, unsupported]);

      final replacement = open();
      expect(start(replacement), isTrue);
      expect(bytes(unsupported, _rawPixel()), isFalse);
      exchange.close(unsupported);
      expect(exchange.framebufferFor(replacement, f.review()), isNull);
      expect(bytes(replacement, _rawPixel()), isTrue);
      final current = exchange.framebufferFor(replacement, f.review())!;
      exchange.reset();
      expect(current.argbAt(0, 0), isNull);
      expect(f.closed, [oversized, unsupported, replacement]);
      expect(bytes(replacement, _rawPixel()), isFalse);
    },
  );

  test('session evidence expiry clears pixels and any unfinished update', () {
    final f = _Fixture()..complete();
    final x = f.exchange;
    final upgrade = f.proxyReply(x.begin(f.review())!)!;
    expect(f.upgradeReply(upgrade), isTrue);
    expect(
      x.beginFramebuffer(
        upgrade,
        current: f.review(),
        width: 1,
        height: 1,
        pixelFormat: _pixelFormat(),
      ),
      isTrue,
    );
    expect(
      x.acceptFramebufferBytes(
        upgrade,
        current: f.review(),
        bytes: _rawPixel(),
      ),
      isTrue,
    );
    final visible = x.framebufferFor(upgrade, f.review())!;
    f.now = const Duration(minutes: 2);
    expect(
      x.acceptFramebufferBytes(
        upgrade,
        current: f.review(),
        bytes: Uint8List.fromList([0]),
      ),
      isFalse,
    );
    expect(visible.argbAt(0, 0), isNull);
    expect(f.closed, [upgrade]);
  });
}
