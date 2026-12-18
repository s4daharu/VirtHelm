part of 'pbs_browser.dart';

typedef PbsUsageBucket = ({DateTime time, double used});
typedef PbsUsageDay = ({DateTime date, int count, double low, double high});

final class PbsUsageHistory {
  const PbsUsageHistory._(
    this.usable,
    this.omitted,
    this.first,
    this.last,
    this.days,
  );

  final int usable;
  final int omitted;
  final PbsUsageBucket? first;
  final PbsUsageBucket? last;
  final List<PbsUsageDay> days;

  // PBS samples the clock separately per series. The union of the fields can
  // contain many more than 337 timestamps even for a normal one-week read.
  // Reject an oversized input whole; never summarize a truncated prefix.
  static PbsUsageHistory fromRows(Object? value, {required String store}) {
    if (value is! List) throw const PbsFailure(PbsFailureKind.invalid);
    if (value.length > 8192) throw const PbsFailure(PbsFailureKind.oversized);
    final samples = <int, double>{};
    final seen = <int>{};
    int? earliest;
    int? latest;
    for (final row in value) {
      if (row is! Map) continue;
      if (row.containsKey('store') && row['store'] != store) {
        throw const PbsFailure(PbsFailureKind.invalid);
      }
      final time = row['time'];
      if (time is! int || time < 0 || time > 253402300799) continue;
      earliest = earliest == null || time < earliest ? time : earliest;
      latest = latest == null || time > latest ? time : latest;
      if (!seen.add(time)) {
        samples.remove(time);
        continue;
      }
      final total = row['total'];
      final used = row['used'];
      if (used is! num ||
          !used.isFinite ||
          used < 0 ||
          used > _maxExactPbsInteger) {
        continue;
      }
      // Scope is enforced by the endpoint's root ACL, not by the presence
      // of a total gauge. Do not join a total at a nearby timestamp.
      if (row.containsKey('total') &&
          (total is! num ||
              !total.isFinite ||
              total <= 0 ||
              total > _maxExactPbsInteger ||
              used > total)) {
        continue;
      }
      samples[time] = used.toDouble();
    }
    if (earliest != null &&
        latest! - earliest > const Duration(days: 7, minutes: 30).inSeconds) {
      throw const PbsFailure(PbsFailureKind.invalid);
    }

    final epochs = samples.keys.toList()..sort();
    PbsUsageBucket bucket(int t) => (
      time: DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true),
      used: samples[t]!,
    );
    final days = <PbsUsageDay>[];
    for (final t in epochs) {
      final item = bucket(t);
      final date = DateTime.utc(item.time.year, item.time.month, item.time.day);
      final previous = days.lastOrNull;
      if (previous != null && previous.date == date) {
        days[days.length - 1] = (
          date: date,
          count: previous.count + 1,
          low: item.used < previous.low ? item.used : previous.low,
          high: item.used > previous.high ? item.used : previous.high,
        );
      } else {
        days.add((date: date, count: 1, low: item.used, high: item.used));
      }
    }
    return PbsUsageHistory._(
      epochs.length,
      value.length - epochs.length,
      epochs.isEmpty ? null : bucket(epochs.first),
      epochs.isEmpty ? null : bucket(epochs.last),
      List.unmodifiable(days),
    );
  }
}
