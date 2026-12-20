import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/models.dart' show formatBytes;
import '../core/pbs_browser.dart';

/// Local rendering only. The one-week response need not contain seven usable
/// days or start at midnight. Never infer its boundaries from the device clock.
class PbsUsageChart extends StatelessWidget {
  const PbsUsageChart({super.key, required this.history});

  final PbsUsageHistory history;

  static String bytes(double value) => value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();

  @override
  Widget build(BuildContext context) {
    final days = history.days;
    if (days.isEmpty) return const SizedBox.shrink();
    final first = days.first.date;
    final span = days.last.date.difference(first).inDays;
    final byDate = {for (final day in days) day.date: day};
    final peak = days.fold(0.0, (v, d) => math.max(v, d.high));
    final theme = Theme.of(context);
    final missing = <String>[];
    final rows = <TableRow>[];
    for (var i = 0; i <= span; i++) {
      final date = first.add(Duration(days: i));
      final iso = date.toIso8601String().split('T').first;
      final day = byDate[date];
      if (day == null) missing.add(iso);
      rows.add(
        TableRow(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(0, 2, 8, 2),
              child: Text(iso.substring(5), style: theme.textTheme.labelMedium),
            ),
            if (day == null)
              const SizedBox.shrink()
            else
              SizedBox(
                height: 16,
                child: CustomPaint(
                  key: ValueKey('pbs-usage-mark-$iso'),
                  painter: _DayRange(day, peak, theme.colorScheme.primary),
                ),
              ),
          ],
        ),
      );
    }

    final upper = peak < 1024
        ? '${bytes(peak)} B'
        : '${formatBytes(peak.round())} (${bytes(peak)} B)';
    final scale = peak == 0
        ? 'All reported averages are 0 B.'
        : 'Scale, left to right: 0 B to $upper.';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(scale),
          const Text(
            'UTC dates (month-day), oldest first. A bar spans the daily low '
            'and high; a dot means they match. Blank dates have no usable observations.',
          ),
          const SizedBox(height: 4),
          Semantics(
            container: true,
            image: true,
            excludeSemantics: true,
            label: [
              'Reported local filesystem usage by UTC date.',
              if (missing.isNotEmpty)
                'No usable observations on ${missing.join(', ')}.',
              'Daily values and observation counts follow.',
            ].join(' '),
            child: Table(
              textDirection: TextDirection.ltr,
              border: TableBorder(
                verticalInside: BorderSide(
                  color: theme.colorScheme.outlineVariant,
                ),
                right: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
              columnWidths: const {
                0: IntrinsicColumnWidth(),
                1: FlexColumnWidth(),
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: rows,
            ),
          ),
        ],
      ),
    );
  }
}

class _DayRange extends CustomPainter {
  const _DayRange(this.day, this.peak, this.color);

  final PbsUsageDay day;
  final double peak;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final radius = math.min(3.0, size.shortestSide / 2);
    final width = size.width - 2 * radius;
    Offset point(double value) => Offset(
      radius + (peak == 0 ? 0 : value / peak) * width,
      size.height / 2,
    );
    final brush = Paint()..color = color;
    final start = point(day.low);
    if (day.low == day.high) {
      canvas.drawCircle(start, radius, brush);
    } else {
      // End caps keep even a subpixel range distinct from an equal-value dot.
      final end = point(day.high);
      brush.strokeWidth = 2;
      canvas.drawLine(start, end, brush);
      final tick = Offset(0, radius);
      canvas.drawLine(start - tick, start + tick, brush);
      canvas.drawLine(end - tick, end + tick, brush);
    }
  }

  @override
  bool shouldRepaint(_DayRange old) =>
      day != old.day || peak != old.peak || color != old.color;
}
