import 'models.dart';

typedef ReportedNodeCpu = ({DateTime timestamp, double average});

final class ConsecutiveNodeCpuReadings {
  const ConsecutiveNodeCpuReadings._(
    this.first,
    this.last,
    this.peak,
    this.count,
  );

  final ReportedNodeCpu first;
  final ReportedNodeCpu last;
  final ReportedNodeCpu peak;
  final int count;
}

/// A bounded projection of reported RRD averages, not a time-weighted
/// measure, continuous monitoring, an alert, or a diagnosis.
final class NodeCpuPressureReview {
  const NodeCpuPressureReview._({
    required this.timeframe,
    required this.readAt,
    required this.windowStart,
    required this.sequences,
    required this.standaloneHighs,
    required this.usableReadings,
    required this.unknownCpuRows,
    required this.invalidCpuRows,
    required this.duplicateRows,
    required this.invalidTimeRows,
    required this.beforeWindowRows,
    required this.malformedRows,
    required this.truncated,
    required this.aboveReviewLimit,
    required this.cadenceSeconds,
    required this.gapCount,
  });

  static const maxRows = 1500;
  static const thresholdPercent = 85;
  static const _minimumSequence = 3;

  final NodeMetricTimeframe timeframe;
  final DateTime readAt;
  final DateTime windowStart;
  final List<ConsecutiveNodeCpuReadings> sequences;
  final List<ReportedNodeCpu> standaloneHighs;
  final int usableReadings;
  final int unknownCpuRows;
  final int invalidCpuRows;
  final int duplicateRows;
  final int invalidTimeRows;
  final int beforeWindowRows;
  final int malformedRows;
  final bool truncated;
  final bool aboveReviewLimit;
  final int? cadenceSeconds;
  final int? gapCount;

  int get highReadingCount => sequences.fold(
    standaloneHighs.length,
    (n, sequence) => n + sequence.count,
  );

  factory NodeCpuPressureReview.evaluate({
    required NodeMetricSeries series,
    required NodeMetricTimeframe timeframe,
    required DateTime readAt,
  }) {
    final end = readAt.toUtc();
    // Use the finest documented retrieval grid; the same apparent coarse
    // step could otherwise be old archive data or every other newer bucket.
    // https://github.com/proxmox/pve-cluster/blob/master/src/PVE/RRD.pm#L46-L80
    final (span, step) = switch (timeframe) {
      NodeMetricTimeframe.hour => (const Duration(hours: 1), 60),
      NodeMetricTimeframe.day => (const Duration(days: 1), 60),
      NodeMetricTimeframe.week => (const Duration(days: 7), 1800),
    };
    final start = end.subtract(span);
    final capped = series.points.length > maxRows;
    final slots = <int, (int, double?)>{};
    var invalidTime = 0;
    var beforeWindow = 0;
    if (!capped) {
      for (final point in series.points) {
        final micros = point.timestamp.microsecondsSinceEpoch;
        if (micros < 0 ||
            micros % Duration.microsecondsPerSecond != 0 ||
            point.timestamp.isAfter(end)) {
          invalidTime++;
          continue;
        }
        if (point.timestamp.isBefore(start)) {
          // RRD may include a boundary bucket before the requested lookback.
          // It is outside this review, not evidence of an interior gap.
          beforeWindow++;
          continue;
        }
        final second = micros ~/ Duration.microsecondsPerSecond;
        final claims = slots[second]?.$1 ?? 0;
        slots[second] = (claims + 1, point.cpuFraction);
      }
    }
    final times = slots.keys.toList()..sort();
    final gaps = [
      for (var i = 1; i < times.length; i++) times[i] - times[i - 1],
    ];
    // A dropped or unplaceable row has no trustworthy position. Keep
    // positive individual observations, but make no claim of adjacency.
    final cadence =
        !capped &&
            !series.truncated &&
            series.malformedRecords == 0 &&
            invalidTime == 0
        ? _observedCadence(times, gaps, step)
        : null;

    var usable = 0;
    var unknownCpu = 0;
    var invalidCpu = 0;
    var duplicate = 0;
    final sequences = <ConsecutiveNodeCpuReadings>[];
    final standalone = <ReportedNodeCpu>[];
    final pending = <ReportedNodeCpu>[];
    int? previousHighSecond;

    void finishSequence() {
      if (pending.length >= _minimumSequence) {
        var peak = pending.first;
        for (final reading in pending.skip(1)) {
          if (reading.average > peak.average) peak = reading;
        }
        sequences.add(
          ConsecutiveNodeCpuReadings._(
            pending.first,
            pending.last,
            peak,
            pending.length,
          ),
        );
      } else {
        standalone.addAll(pending);
      }
      pending.clear();
      previousHighSecond = null;
    }

    for (final second in times) {
      final (count, average) = slots[second]!;
      if (count != 1) {
        duplicate += count;
        finishSequence();
        continue;
      }
      if (average == null) {
        unknownCpu++;
        finishSequence();
        continue;
      }
      if (!average.isFinite || average < 0 || average > 1) {
        invalidCpu++;
        finishSequence();
        continue;
      }
      usable++;
      if (average < thresholdPercent / 100) {
        finishSequence();
        continue;
      }
      final previous = previousHighSecond;
      if (previous == null || cadence == null || second - previous != cadence) {
        finishSequence();
      }
      pending.add((
        timestamp: DateTime.fromMillisecondsSinceEpoch(
          second * 1000,
          isUtc: true,
        ),
        average: average,
      ));
      previousHighSecond = second;
    }
    finishSequence();

    return NodeCpuPressureReview._(
      timeframe: timeframe,
      readAt: end,
      windowStart: start,
      sequences: List.unmodifiable(sequences),
      standaloneHighs: List.unmodifiable(standalone),
      usableReadings: usable,
      unknownCpuRows: unknownCpu,
      invalidCpuRows: invalidCpu,
      duplicateRows: duplicate,
      invalidTimeRows: invalidTime,
      beforeWindowRows: beforeWindow,
      malformedRows: series.malformedRecords < 0 ? 0 : series.malformedRecords,
      truncated: series.truncated,
      aboveReviewLimit: capped,
      cadenceSeconds: cadence,
      gapCount: cadence == null
          ? null
          : gaps.where((gap) => gap != cadence).length,
    );
  }

  static int? _observedCadence(List<int> times, List<int> gaps, int step) {
    if (gaps.length < 3 || times.any((second) => second % step != 0)) {
      return null;
    }
    final exact = gaps.where((gap) => gap == step).length;
    // Require repeated majority evidence on the known UTC grid. Larger gaps
    // still break a sequence; do not count missing buckets or infer their CPU.
    return exact >= 3 && exact * 2 > gaps.length ? step : null;
  }
}
