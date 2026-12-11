import 'dart:convert';

/// Shape of a PVE JSON ticket reply, not proof of authentication or permission.
enum PveTicketReply {
  invalid,
  completeTicket,
  totpChallenge,
  unsupportedChallenge,
}

final _username = RegExp(r'[A-Za-z0-9_.+-]+@[A-Za-z0-9_.-]+');
final _envelope = RegExp(
  r'PVE:([^:\s\x00-\x1F\x7F]+):[A-F0-9]{8}::[A-Za-z0-9+/]+={0,2}',
);
final _csrf = RegExp(r'[A-F0-9]{8}:[A-Za-z0-9+/]+={0,2}');

bool _matchesWhole(RegExp pattern, String text) =>
    pattern.matchAsPrefix(text)?.end == text.length;

/// The conservative username subset accepted by the local ticket contract.
bool isSupportedPveTicketUsername(String username) =>
    username.length <= 64 && _matchesWhole(_username, username);

/// Classifies a decoded /api2/json/access/ticket reply without retaining secrets.
///
/// A future transport must first verify HTTPS origin, HTTP status and the
/// active attempt. The server, not this parser, validates the ticket signature
/// and expiry. An unsupported or first-factor reply can never mint a session.
PveTicketReply inspectPveTicketReply(
  Object? response, {
  required String expectedUsername,
}) {
  const invalid = PveTicketReply.invalid;
  if (!isSupportedPveTicketUsername(expectedUsername) ||
      response is! Map ||
      response['errors'] != null) {
    return invalid;
  }
  final data = response['data'];
  if (data is! Map || data['username'] != expectedUsername) return invalid;
  final ticket = data['ticket'];
  if (ticket is! String || ticket.length > 8192) return invalid;
  final match = _envelope.matchAsPrefix(ticket);
  if (match == null || match.end != ticket.length) return invalid;
  try {
    final payload = Uri.decodeComponent(match.group(1)!);
    if (payload.startsWith('!tfa!')) {
      if (data.containsKey('NeedTFA')) {
        final flag = data['NeedTFA'];
        if (flag != true && !(flag is int && flag == 1)) return invalid;
      }
      final challenge = jsonDecode(payload.substring('!tfa!'.length));
      if (challenge is! Map<String, dynamic>) return invalid;
      final totp = challenge['totp'];
      if (challenge.containsKey('totp') && totp is! bool) return invalid;
      return totp == true
          ? PveTicketReply.totpChallenge
          : PveTicketReply.unsupportedChallenge;
    }
    if (data.containsKey('NeedTFA') || payload != expectedUsername) {
      return invalid;
    }
    final csrf = data['CSRFPreventionToken'];
    return csrf is String && csrf.length <= 256 && _matchesWhole(_csrf, csrf)
        ? PveTicketReply.completeTicket
        : invalid;
  } on FormatException {
    // Decoding errors may embed input; never propagate or log them.
    return invalid;
  } on ArgumentError {
    return invalid;
  }
}
