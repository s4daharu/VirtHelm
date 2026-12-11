import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pve_ticket_reply.dart';

const _user = 'operator@pve';
const _ticket = 'PVE:operator@pve:112233AA::c3ludGhldGlj';
const _csrf = '112233AA:c3ludGhldGlj';
const _challenge = 'PVE:!tfa!{"totp"%3Atrue}:112233AA::c3ludGhldGlj';

Map<String, Object?> _reply(
  String ticket, {
  Object? username = _user,
  Object? csrf = _csrf,
  Map<String, Object?> extra = const {},
}) => {
  'data': {
    'username': username,
    'ticket': ticket,
    'CSRFPreventionToken': csrf,
    ...extra,
  },
};

PveTicketReply _inspect(Object? response) =>
    inspectPveTicketReply(response, expectedUsername: _user);

void main() {
  test('identifies a complete ticket with matching realms and CSRF', () {
    expect(_inspect(_reply(_ticket)), PveTicketReply.completeTicket);
    expect(
      _inspect(_reply(_ticket, username: 'operator@pam')),
      PveTicketReply.invalid,
    );
    expect(
      _inspect(_reply(_ticket.replaceFirst('operator@pve', 'other@pve'))),
      PveTicketReply.invalid,
    );
  });

  test('first factor and its CSRF value are not a complete ticket', () {
    for (final extra in <Map<String, Object?>>[
      {},
      {'NeedTFA': 1},
    ]) {
      expect(
        _inspect(_reply(_challenge, extra: extra)),
        PveTicketReply.totpChallenge,
      );
    }
    expect(
      _inspect(_reply(_ticket, extra: {'NeedTFA': 1})),
      PveTicketReply.invalid,
    );
  });

  test('unsupported factors are not offered as TOTP or full access', () {
    final webAuthn = _challenge.replaceFirst('"totp"', '"webauthn"');
    expect(_inspect(_reply(webAuthn)), PveTicketReply.unsupportedChallenge);
    expect(
      _inspect(_reply(_challenge.replaceFirst('true', '"true"'))),
      PveTicketReply.invalid,
    );
    expect(
      _inspect(_reply(_challenge.replaceFirst('true', 'false'))),
      PveTicketReply.unsupportedChallenge,
    );
  });

  test('rejects malformed, oversized and header-unsafe replies', () {
    for (final reply in [
      null,
      {
        'data': [1],
      },
      _reply(_ticket, csrf: null),
      _reply(_ticket, csrf: '112233AA:ed\r\nCookie: injected'),
      _reply('$_ticket\n'),
      _reply(_ticket.replaceFirst('operator', 'op;erator')),
      _reply(_challenge.replaceFirst('%3A', '%XY')),
      _reply(_challenge.replaceFirst('{"totp"%3Atrue}', 'x' * 8192)),
      _reply(_ticket, extra: {'NeedTFA': null}),
      _reply(_ticket, extra: {'NeedTFA': '0'}),
    ]) {
      expect(_inspect(reply), PveTicketReply.invalid);
    }
  });

  test('does not return credential material to its caller', () {
    final outcome = _inspect(_reply(_ticket));
    expect(outcome.toString(), isNot(contains(_ticket)));
    expect(outcome.toString(), isNot(contains(_csrf)));
    expect(outcome.toString(), isNot(contains(_user)));
  });
}
