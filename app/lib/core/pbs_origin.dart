import 'dart:io' show InternetAddress, InternetAddressType;

final _hostLabel = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$');

Uri parsePbsOrigin(String value) {
  final raw = value.trim();
  if (raw.isEmpty ||
      raw.length > 300 ||
      RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(raw)) {
    throw const FormatException('Enter a PBS HTTPS address.');
  }
  final candidate = raw.contains('://') ? raw : 'https://$raw';
  final match = RegExp(
    r'^https://(?:\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9.-]+)(?::([0-9]{1,5}))?/?$',
    caseSensitive: false,
  ).firstMatch(candidate);
  final uri = Uri.tryParse(candidate);
  final port = int.tryParse(match?.group(1) ?? '') ?? 8007;
  if (match == null ||
      uri == null ||
      uri.host.isEmpty ||
      port < 1 ||
      port > 65535) {
    throw const FormatException(
      'Use an HTTPS origin without a path or credentials.',
    );
  }
  final host = uri.host;
  final validHost =
      !host.contains('%') &&
      (host.contains(':')
          ? InternetAddress.tryParse(host)?.type == InternetAddressType.IPv6
          : host.length <= 253 && host.split('.').every(_hostLabel.hasMatch));
  if (!validHost) {
    throw const FormatException('Enter a valid PBS hostname or IP address.');
  }
  return Uri(scheme: 'https', host: host, port: port);
}

/// Always include the effective port. Uri.toString() omits HTTPS 443, but
/// this input grammar uses 8007, not 443, when no port is written.
String formatPbsOrigin(Uri origin) {
  final host = origin.host;
  final authority = host.contains(':') ? '[$host]' : host;
  return 'https://$authority:${origin.port}';
}
