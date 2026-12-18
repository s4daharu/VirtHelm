import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_cpu_pressure.dart';

final _readAt = DateTime.utc(2026, 12, 18, 10);
final _first = _readAt.subtract(const Duration(minutes: 10));

NodeMetricPoint _point(int minute, double? cpu) => NodeMetricPoint(
  timestamp: _first.add(Duration(minutes: minute)),
  cpuFraction: cpu,
);

NodeCpuPressureReview _review(
  List<NodeMetricPoint> points, {
  bool truncated = false,
  int malformed = 0,
}) => NodeCpuPressureReview.evaluate(
  series: NodeMetricSeries(
    points: points,
    malformedRecords: malformed,
    truncated: truncated,
  ),
  timeframe: NodeMetricTimeframe.hour,
  readAt: _readAt,
);

void main() {
  test('every other canonical Hour slot is not a consecutive sequence', () {
    final report = _review([for (var i = 0; i < 4; i++) _point(i * 2, .94)]);
    expect(report.cadenceSeconds, isNull);
    expect(report.sequences, isEmpty);
    expect(report.standaloneHighs, hasLength(4));
  });

  test('regular but off-grid Hour samples remain available individually', () {
    final report = _review([
      for (var i = 0; i < 4; i++)
        NodeMetricPoint(
          timestamp: _point(i, 0).timestamp.add(const Duration(seconds: 1)),
          cpuFraction: .94,
        ),
    ]);
    expect(report.cadenceSeconds, isNull);
    expect(report.sequences, isEmpty);
    expect(report.standaloneHighs, hasLength(4));
  });

  for (final (timeframe, currentStep, coarseStep) in [
    (NodeMetricTimeframe.day, 60, 1800),
    (NodeMetricTimeframe.week, 1800, 10800),
  ]) {
    test(
      'supports the finest known ${timeframe.apiValue} grid, not older coarse spacing',
      () {
        NodeCpuPressureReview revised(int seconds) =>
            NodeCpuPressureReview.evaluate(
              series: NodeMetricSeries(
                points: [
                  for (var i = 4; i >= 1; i--)
                    NodeMetricPoint(
                      timestamp: _readAt.subtract(
                        Duration(seconds: i * seconds),
                      ),
                      cpuFraction: .95,
                    ),
                ],
              ),
              timeframe: timeframe,
              readAt: _readAt,
            );
        expect(revised(currentStep).sequences.single.count, 4);
        final coarse = revised(coarseStep);
        expect(coarse.sequences, isEmpty);
        expect(coarse.standaloneHighs, hasLength(4));
      },
    );
  }

  test('three evenly spaced highs alone do not establish a cadence', () {
    final report = _review([_point(0, .94), _point(1, .92), _point(2, .96)]);
    expect(report.cadenceSeconds, isNull);
    expect(report.sequences, isEmpty);
    expect(report.standaloneHighs, hasLength(3));
  });

  test(
    'groups consecutive reported averages without joining across unknown or wider intervals',
    () {
      final report = _review([
        _point(0, .85),
        _point(1, .91),
        _point(2, .95),
        _point(3, null),
        _point(4, .97),
        _point(5, .99),
        _point(6, .89),
        _point(8, .93),
        _point(9, .98),
        _point(10, 0),
      ]);
      expect(report.cadenceSeconds, 60);
      expect(report.gapCount, 1);
      expect(report.unknownCpuRows, 1);
      expect(report.usableReadings, 9);
      expect(report.highReadingCount, 8);
      expect(
        report.sequences.map(
          (group) => (
            group.count,
            group.first.timestamp,
            group.last.timestamp,
            group.peak.average,
          ),
        ),
        [
          (
            3,
            DateTime.utc(2026, 12, 18, 9, 50),
            DateTime.utc(2026, 12, 18, 9, 52),
            .95,
          ),
          (
            3,
            DateTime.utc(2026, 12, 18, 9, 54),
            DateTime.utc(2026, 12, 18, 9, 56),
            .99,
          ),
        ],
      );
      expect(report.standaloneHighs.map((reading) => reading.timestamp), [
        DateTime.utc(2026, 12, 18, 9, 58),
        DateTime.utc(2026, 12, 18, 9, 59),
      ]);
    },
  );

  test(
    'duplicates at one UTC instant dispute both rows; zero is still a usable measurement',
    () {
      final report = _review([
        _point(6, 0),
        _point(0, .89),
        _point(1, .9),
        NodeMetricPoint(
          timestamp: _point(1, 0).timestamp.toLocal(),
          cpuFraction: .99,
        ),
        _point(2, .92),
        _point(3, double.nan),
        _point(4, .95),
        _point(5, null),
      ]);
      expect(report.duplicateRows, 2);
      expect(report.invalidCpuRows, 1);
      expect(report.unknownCpuRows, 1);
      expect(report.usableReadings, 4);
      expect(report.highReadingCount, 3);
      expect(report.sequences, isEmpty);
    },
  );

  test(
    'known below-cutoff zero breaks the sequence, and partial source never groups',
    () {
      final rows = [
        _point(0, .99),
        _point(1, .88),
        _point(2, 0),
        _point(3, .9),
        _point(4, .9),
        _point(5, .9),
      ];
      expect(
        _review(rows).sequences.single.first.timestamp,
        DateTime.utc(2026, 12, 18, 9, 53),
      );
      for (final report in [
        _review(rows, truncated: true),
        _review(rows, malformed: 1),
      ]) {
        expect(report.sequences, isEmpty);
        expect(report.cadenceSeconds, isNull);
        expect(report.standaloneHighs, hasLength(5));
      }
    },
  );

  test(
    'a unique reliable cadence is needed, not just three ordinally adjacent rows',
    () {
      final report = _review([
        _point(0, .9),
        _point(1, .9),
        _point(3, .9),
        _point(5, .95),
        _point(7, .97),
      ]);
      expect(report.cadenceSeconds, isNull);
      expect(report.gapCount, isNull);
      expect(report.sequences, isEmpty);
      expect(report.standaloneHighs, hasLength(5));
    },
  );

  test('only exact timestamps in the fixed lookback can supply evidence', () {
    final inclusiveStart = _readAt.subtract(const Duration(hours: 1));
    final report = _review([
      NodeMetricPoint(
        timestamp: inclusiveStart.subtract(const Duration(seconds: 1)),
        cpuFraction: .99,
      ),
      NodeMetricPoint(timestamp: inclusiveStart, cpuFraction: .87),
      _point(8, .84999),
      _point(9, .91),
      _point(10, .94),
      _point(11, 1),
      NodeMetricPoint(
        timestamp: _readAt.subtract(const Duration(milliseconds: 1)),
        cpuFraction: .99,
      ),
      _point(1, -0.1),
      _point(2, 1.1),
    ]);
    expect(report.beforeWindowRows, 1);
    expect(report.invalidTimeRows, 2);
    expect(report.invalidCpuRows, 2);
    expect(report.usableReadings, 4);
    expect(report.highReadingCount, 3);
    expect(report.standaloneHighs.first.timestamp, inclusiveStart);
    expect(report.standaloneHighs.last.timestamp, _readAt);
    expect(report.sequences, isEmpty);
  });

  test(
    'an oversized response cannot supply plausible findings from a subset',
    () {
      final report = _review(List.filled(1501, _point(0, .98)));
      expect(report.aboveReviewLimit, isTrue);
      expect(report.usableReadings, 0);
      expect(report.highReadingCount, 0);
      expect(report.sequences, isEmpty);
      expect(report.standaloneHighs, isEmpty);
    },
  );
}
