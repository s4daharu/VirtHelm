import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pve_ticket_attempt.dart';
import 'package:virthelm/core/pve_ticket_reply.dart';

PveTicketScope _scope({
  String origin = 'https://pve.example:8006',
  String username = 'operator@pve',
  String profileId = 'a',
  int generation = 1,
  int networkEpoch = 1,
  bool allowsInvalidCertificates = false,
}) => (
  origin: origin,
  username: username,
  profileId: profileId,
  connectionGeneration: generation,
  networkEpoch: networkEpoch,
  allowsInvalidCertificates: allowsInvalidCertificates,
);

const _full = {
  'data': {
    'username': 'operator@pve',
    'ticket': 'PVE:operator@pve:112233AA::c3ludGhldGlj',
    'CSRFPreventionToken': '112233AA:c3ludGhldGlj',
  },
};
const _challenge = {
  'data': {
    'username': 'operator@pve',
    'ticket': 'PVE:!tfa!{"totp"%3Atrue}:112233AA::c3ludGhldGlj',
  },
};

PveTicketReply? _finish(
  PveTicketAttemptGuard guard,
  PveTicketStep step, {
  PveTicketScope? scope,
  String origin = 'https://pve.example:8006',
  int status = 200,
  Object? reply = _full,
}) => guard.finish(
  step,
  currentScope: scope ?? _scope(),
  responseOrigin: origin,
  status: status,
  reply: reply,
);

void main() {
  test('only the step that completed the ticket reply can be matched', () {
    final guard = PveTicketAttemptGuard();
    final password = guard.begin(_scope())!;
    expect(guard.matchesCompleteReply(password, _scope()), isFalse);
    _finish(guard, password, reply: _challenge);
    expect(guard.matchesCompleteReply(password, _scope()), isFalse);
    final totp = guard.beginTotp(password, _scope())!;
    expect(guard.matchesCompleteReply(totp, _scope()), isFalse);
    _finish(guard, totp);
    expect(guard.matchesCompleteReply(password, _scope()), isFalse);
    expect(guard.matchesCompleteReply(totp, _scope()), isTrue);
    expect(_finish(guard, totp, status: 401), isNull);
    expect(guard.beginTotp(totp, _scope()), isNull);
    expect(guard.matchesCompleteReply(totp, _scope()), isTrue);
    guard.cancel(password);
    expect(guard.matchesCompleteReply(totp, _scope()), isFalse);
  });

  test('completion remains scoped, replaceable and locally bounded', () {
    var now = Duration.zero;
    final guard = PveTicketAttemptGuard(monotonicNow: () => now);
    PveTicketStep signIn() {
      final step = guard.begin(_scope())!;
      expect(_finish(guard, step), PveTicketReply.completeTicket);
      return step;
    }

    final rejected = guard.begin(_scope())!;
    _finish(guard, rejected, status: 403);
    expect(guard.matchesCompleteReply(rejected, _scope()), isFalse);
    final old = signIn();
    final current = signIn();
    expect(guard.matchesCompleteReply(old, _scope()), isFalse);
    expect(guard.matchesCompleteReply(current, _scope()), isTrue);
    expect(guard.matchesCompleteReply(current, _scope(generation: 2)), isFalse);
    expect(guard.matchesCompleteReply(current, _scope()), isFalse);
    final cancelled = signIn();
    guard.reset();
    expect(guard.matchesCompleteReply(cancelled, _scope()), isFalse);
    final expired = signIn();
    now = const Duration(minutes: 2);
    expect(guard.matchesCompleteReply(expired, _scope()), isFalse);
  });

  test(
    'password reply is consumed once and TOTP requires an explicit step',
    () {
      final guard = PveTicketAttemptGuard();
      final password = guard.begin(_scope())!;
      expect(guard.beginTotp(password, _scope()), isNull);
      expect(
        _finish(guard, password, reply: _challenge),
        PveTicketReply.totpChallenge,
      );
      expect(_finish(guard, password), isNull);
      final totp = guard.beginTotp(password, _scope())!;
      expect(guard.beginTotp(password, _scope()), isNull);
      expect(_finish(guard, password), isNull);
      expect(_finish(guard, totp), PveTicketReply.completeTicket);
      expect(_finish(guard, totp), isNull);
    },
  );

  test('same-scope replacement and cancellation fence late replies', () {
    final guard = PveTicketAttemptGuard();
    final old = guard.begin(_scope())!;
    final active = guard.begin(_scope())!;
    expect(_finish(guard, old, reply: _challenge), isNull);
    guard.cancel(old);
    expect(_finish(guard, active), PveTicketReply.completeTicket);
    final cancelled = guard.begin(_scope())!;
    guard.reset();
    expect(_finish(guard, cancelled), isNull);
    final password = guard.begin(_scope())!;
    _finish(guard, password, reply: _challenge);
    final totp = guard.beginTotp(password, _scope())!;
    guard.cancel(password);
    expect(_finish(guard, totp), isNull);
  });

  test(
    'profile, origin, account, generation and network drift retire a step',
    () {
      for (final changed in [
        _scope(profileId: 'b'),
        _scope(origin: 'https://pve.example:443'),
        _scope(username: 'operator@pam'),
        _scope(generation: 2),
        _scope(networkEpoch: 2),
        _scope(allowsInvalidCertificates: true),
      ]) {
        final guard = PveTicketAttemptGuard();
        final step = guard.begin(_scope())!;
        expect(_finish(guard, step, scope: changed), isNull);
        expect(_finish(guard, step), isNull);
      }
    },
  );

  test('rejects wrong response origin, redirects and TLS exceptions', () {
    final guard = PveTicketAttemptGuard();
    expect(guard.begin(_scope(allowsInvalidCertificates: true)), isNull);
    expect(guard.begin(_scope(origin: 'http://pve.example:8006')), isNull);
    expect(guard.begin(_scope(origin: 'https://pve.example:8006/')), isNull);
    final step = guard.begin(_scope())!;
    expect(_finish(guard, step, origin: 'https://other.example:8006'), isNull);
    expect(_finish(guard, step), isNull);
    for (final status in [302, 401, 403, 500]) {
      final next = guard.begin(_scope())!;
      expect(_finish(guard, next, status: status), PveTicketReply.invalid);
      expect(_finish(guard, next), isNull);
    }
  });

  test(
    'deadline is shared across both steps and a clock regression retires',
    () {
      var now = Duration.zero;
      final guard = PveTicketAttemptGuard(monotonicNow: () => now);
      final password = guard.begin(_scope())!;
      now = const Duration(seconds: 110);
      _finish(guard, password, reply: _challenge);
      final totp = guard.beginTotp(password, _scope())!;
      now = const Duration(minutes: 2);
      expect(_finish(guard, totp), isNull);
      final fresh = guard.begin(_scope())!;
      now = const Duration(seconds: 119);
      expect(_finish(guard, fresh), isNull);
      now = const Duration(seconds: 121);
      expect(_finish(guard, fresh), isNull);
    },
  );

  test('a second challenge cannot rearm the TOTP step', () {
    final guard = PveTicketAttemptGuard();
    final password = guard.begin(_scope())!;
    _finish(guard, password, reply: _challenge);
    final totp = guard.beginTotp(password, _scope())!;
    expect(_finish(guard, totp, reply: _challenge), PveTicketReply.invalid);
    expect(guard.beginTotp(password, _scope()), isNull);
    expect(_finish(guard, totp), isNull);
  });
}
