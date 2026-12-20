import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/node_certificates.dart';

void main() {
  final at = DateTime.utc(2027, 1, 1, 12);
  int sec(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
  Map<String, Object?> row(
    String name,
    DateTime? expires, {
    DateTime? starts,
  }) => {
    'filename': name,
    if (expires != null) 'notafter': sec(expires),
    if (starts != null) 'notbefore': sec(starts),
  };
  test(
    'classify the reported end instant in a half-open window, not certificate validity',
    () {
      final edge = at.add(const Duration(days: 7));
      final c = NodeCertificates.fromRows([
        row('pve-root-ca.pem', at.subtract(const Duration(seconds: 1))),
        row('pve-ssl.pem', at),
        row('pveproxy-ssl.pem', edge, starts: at.add(const Duration(days: 1))),
      ]);
      final r = c.expiryWindow(readAt: at, days: 7)!;
      expect(r.from, at);
      expect(r.until, edge);
      expect(r.entries.map((e) => e.band), [
        CertificateEndBand.before,
        CertificateEndBand.inside,
        CertificateEndBand.later,
      ]);
      expect(r.entries.last.startsAfterRead, isTrue);
      expect(
        c.expiryWindow(readAt: at, days: 30)!.entries.last.band,
        CertificateEndBand.inside,
      );
    },
  );
  test(
    'keeps missing dates and start evidence independent, rejects malformed or incomplete coverage',
    () {
      final missing = NodeCertificates.fromRows([row('pve-ssl.pem', null)]);
      final item = missing.expiryWindow(readAt: at, days: 90)!.entries.single;
      expect(item.band, CertificateEndBand.unknown);
      expect(item.startsAfterRead, isNull);
      for (final rows in [
        <Object?>[],
        [null],
        [row('pve-ssl.pem', at), row('pve-ssl.pem', at)],
        [row('pve-ssl.pem', at, starts: at.add(const Duration(seconds: 1)))],
        [row('pve-ssl.pem', at), ...List.filled(16, null)],
        [
          row('pve-ssl.pem', at),
          {'filename': 'unknown'},
        ],
      ]) {
        expect(
          NodeCertificates.fromRows(rows).expiryWindow(readAt: at, days: 30),
          isNull,
        );
      }
      for (final d in [-1, 0, 6, 8, 91, 10000000]) {
        expect(missing.expiryWindow(readAt: at, days: d), isNull);
      }
      expect(missing.expiryWindow(readAt: at.toLocal(), days: 7), isNull);
      expect(
        missing.expiryWindow(readAt: DateTime.utc(9999, 12, 31), days: 7),
        isNull,
      );
    },
  );
}
