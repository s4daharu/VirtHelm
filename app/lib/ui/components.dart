import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import 'theme.dart';

/// A readable introduction for a top-level workflow, not a fixed-height hero.
class WorkspaceIntro extends StatelessWidget {
  const WorkspaceIntro({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.eyebrow,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? eyebrow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(
                      icon,
                      size: 21,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
                if (eyebrow != null)
                  Text(
                    eyebrow!,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Semantics(
              header: true,
              child: Text(title, style: theme.textTheme.headlineSmall),
            ),
            const SizedBox(height: 4),
            Text(description, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

class ResourceIdentity extends StatelessWidget {
  const ResourceIdentity({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.status,
  });

  final IconData? icon;
  final String title;
  final String subtitle;
  final Widget status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon case final identityIcon?) ...[
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Icon(
                identityIcon,
                color: colors.onPrimaryContainer,
                size: 24,
              ),
            ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: theme.textTheme.headlineSmall),
              ),
              const SizedBox(height: 3),
              Text(subtitle, style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              status,
            ],
          ),
        ),
      ],
    );
  }
}

class SectionHeading extends StatelessWidget {
  const SectionHeading({
    super.key,
    required this.title,
    this.trailing = '',
    this.action,
  });

  final String title;
  final String trailing;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 4,
    children: [
      Semantics(
        header: true,
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontSize: 19,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      if (action != null)
        action!
      else if (trailing.isNotEmpty)
        Text(
          trailing,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            fontSize: 10,
            letterSpacing: 1,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
    ],
  );
}

enum MessageTone { neutral, warning, error, success }

/// Inline explanation card for partial data, stale state or recoverable errors.
class MessageCard extends StatelessWidget {
  const MessageCard({
    super.key,
    required this.text,
    this.title,
    this.icon,
    this.tone = MessageTone.neutral,
    this.action,
  });

  final String text;
  final String? title;
  final IconData? icon;
  final MessageTone tone;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status =
        Theme.of(context).extension<VirtHelmStatusColors>() ??
        const VirtHelmStatusColors(
          positive: Color(0xFF087A64),
          warning: Color(0xFF9A5A12),
          error: Color(0xFFB3261E),
          neutral: Color(0xFF5F6368),
        );
    final color = switch (tone) {
      MessageTone.neutral => scheme.onSurfaceVariant,
      MessageTone.warning => status.warning,
      MessageTone.error => status.error,
      MessageTone.success => status.positive,
    };
    final resolvedIcon =
        icon ??
        switch (tone) {
          MessageTone.neutral => Icons.info_outline_rounded,
          MessageTone.warning => Icons.warning_amber_rounded,
          MessageTone.error => Icons.error_outline_rounded,
          MessageTone.success => Icons.check_circle_outline_rounded,
        };
    return Card(
      color: tone == MessageTone.neutral
          ? null
          : Color.alphaBlend(color.withValues(alpha: 0.07), scheme.surface),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(resolvedIcon, size: 20, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null) ...[
                    Text(
                      title!,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                  Text(text),
                  if (action != null) ...[const SizedBox(height: 10), action!],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Label + value + usage bar used by node and guest detail screens.
class MetricBar extends StatelessWidget {
  const MetricBar({
    super.key,
    required this.label,
    required this.value,
    required this.fraction,
    this.icon,
    this.color,
  });

  final String label;
  final String value;
  final double? fraction;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = color ?? scheme.primary;
    final stacked = MediaQuery.textScalerOf(context).scale(14) >= 21;
    final valueLabel = Text(
      value,
      textAlign: stacked ? TextAlign.start : TextAlign.end,
      style: const TextStyle(
        fontWeight: FontWeight.w700,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                if (!stacked) Expanded(child: valueLabel),
              ],
            ),
            if (stacked) ...[const SizedBox(height: 4), valueLabel],
            const SizedBox(height: 9),
            UsageBar(
              fraction: fraction,
              color: accent,
              semanticsLabel: '$label $value',
            ),
          ],
        ),
      ),
    );
  }
}

class UsageBar extends StatelessWidget {
  const UsageBar({
    super.key,
    required this.fraction,
    this.color,
    this.height = 7,
    this.semanticsLabel,
  });

  final double? fraction;
  final Color? color;
  final double height;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final value = fraction?.clamp(0.0, 1.0).toDouble() ?? 0.0;
    final accent = color ?? scheme.primary;
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: LinearProgressIndicator(
        value: value,
        minHeight: height,
        backgroundColor: scheme.surfaceContainerHighest,
        color: accent,
      ),
    );
    if (semanticsLabel == null) return bar;
    return Semantics(
      label: semanticsLabel,
      value: fraction == null ? 'unavailable' : '${(value * 100).round()}%',
      child: ExcludeSemantics(child: bar),
    );
  }
}

/// Normalizes optional 0..1 fractions for chart rendering.
List<double> normalizedSamples(Iterable<double?> values) => values
    .whereType<double>()
    .where((value) => value.isFinite && value >= 0 && value <= 1)
    .toList(growable: false);

/// Latest/range text alternative shared by guest and node history cards.
String fractionRangeSummary(List<double> values) {
  if (values.isEmpty) return '';
  final latest = values.last;
  final minimum = values.reduce((left, right) => left < right ? left : right);
  final maximum = values.reduce((left, right) => left > right ? left : right);
  return 'Latest ${formatPercent(latest)} • '
      'Range ${formatPercent(minimum)}–${formatPercent(maximum)}';
}

// A timed plot uses the observed interval, not the requested window or
// sample positions. Unordered input must not be labeled as a time axis.
List<double>? _elapsedPositions(List<DateTime>? timestamps, int sampleCount) {
  if (timestamps == null ||
      timestamps.isEmpty ||
      timestamps.length != sampleCount) {
    return null;
  }
  for (var index = 1; index < timestamps.length; index++) {
    if (timestamps[index].isBefore(timestamps[index - 1])) return null;
  }
  final start = timestamps.first;
  final span = timestamps.last.difference(start).inMicroseconds;
  if (span == 0) return List.filled(sampleCount, 0.5, growable: false);
  return [
    for (final timestamp in timestamps)
      timestamp.difference(start).inMicroseconds / span,
  ];
}

int _nearestPosition(List<double> positions, double fraction) {
  var nearest = 0;
  for (var index = 1; index < positions.length; index++) {
    if ((positions[index] - fraction).abs() <
        (positions[nearest] - fraction).abs()) {
      nearest = index;
    }
  }
  return nearest;
}

/// Simple sparkline with visible axes and an accessible data-table alternative.
class SparklineCard extends StatefulWidget {
  const SparklineCard({
    super.key,
    required this.title,
    required this.icon,
    required this.values,
    required this.summary,
    this.timestamps,
    this.secondaryText,
    this.color,
    this.axisLabel = 'Usage (%)',
    this.timeframeLabel,
    this.tableScope,
  }) : assert(timestamps == null || timestamps.length == values.length);

  final String title;
  final IconData icon;
  final List<double> values;
  final String summary;
  final List<DateTime>? timestamps;
  final String? secondaryText;
  final Color? color;
  final String axisLabel;
  final String? timeframeLabel;
  final ({Listenable changes, bool Function() isCurrent})? tableScope;

  String _timestampLabel(DateTime timestamp) {
    final value = timestamp.toUtc();
    String two(int part) => part.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)} UTC';
  }

  Future<void> _showDataTable(BuildContext context) async {
    final sampleTimes = timestamps;
    final scope = tableScope;
    if (sampleTimes == null ||
        sampleTimes.length != values.length ||
        scope?.isCurrent() == false) {
      return;
    }
    var expired = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        if (scope == null) return _dataTable(sheetContext, sampleTimes);
        return ListenableBuilder(
          listenable: scope.changes,
          builder: (context, _) {
            expired = expired || !scope.isCurrent();
            if (!expired) return _dataTable(sheetContext, sampleTimes);
            return SafeArea(
              child: ListTile(
                title: const Text('History no longer available'),
                subtitle: const Text('The resource or connection changed.'),
                trailing: IconButton(
                  tooltip: 'Close data table',
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _dataTable(
    BuildContext sheetContext,
    List<DateTime> sampleTimes,
  ) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(sheetContext).height * 0.72,
      child: Column(
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              tooltip: 'Close data table',
              onPressed: () => Navigator.of(sheetContext).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
          Expanded(
            child: ListView.separated(
              key: ValueKey('sparkline-data-$title'),
              itemCount: values.length + 1,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                if (index == 0) {
                  final theme = Theme.of(context);
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SectionHeading(title: '$title data'),
                        const SizedBox(height: 4),
                        Text(
                          '${values.length} samples • $axisLabel'
                          '${timeframeLabel == null ? '' : ' • $timeframeLabel'}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  );
                }
                final sample = index - 1;
                return MergeSemantics(
                  child: ListTile(
                    title: Text(formatPercent(values[sample])),
                    subtitle: Text(_timestampLabel(sampleTimes[sample])),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );

  @override
  State<SparklineCard> createState() => _SparklineCardState();
}

class _SparklineCardState extends State<SparklineCard> {
  int? _selection;
  late bool _previouslyInspectable;

  bool get _canInspect =>
      widget.timestamps != null &&
      widget.values.isNotEmpty &&
      widget.timestamps!.length == widget.values.length &&
      widget.tableScope?.isCurrent() != false;

  @override
  void initState() {
    super.initState();
    widget.tableScope?.changes.addListener(_scopeChanged);
    _previouslyInspectable = _canInspect;
  }

  @override
  void didUpdateWidget(covariant SparklineCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tableScope?.changes, widget.tableScope?.changes)) {
      oldWidget.tableScope?.changes.removeListener(_scopeChanged);
      widget.tableScope?.changes.addListener(_scopeChanged);
      _selection = null;
    }
    _previouslyInspectable = _canInspect;
    if (!_previouslyInspectable ||
        oldWidget.tableScope?.isCurrent() == false ||
        oldWidget.title != widget.title ||
        oldWidget.axisLabel != widget.axisLabel ||
        oldWidget.timeframeLabel != widget.timeframeLabel ||
        !listEquals(oldWidget.timestamps, widget.timestamps) ||
        !listEquals(oldWidget.values, widget.values)) {
      _selection = null;
    }
  }

  @override
  void dispose() {
    widget.tableScope?.changes.removeListener(_scopeChanged);
    super.dispose();
  }

  void _scopeChanged() {
    final available = _canInspect;
    if (available == _previouslyInspectable) return;
    setState(() {
      _previouslyInspectable = available;
      if (!available) _selection = null;
    });
  }

  void _select(int index) {
    if (!_canInspect) return;
    setState(() => _selection = index.clamp(0, widget.values.length - 1));
  }

  Widget _reading(int selected) {
    final timestamp = widget._timestampLabel(widget.timestamps![selected]);
    final reading = formatPercent(widget.values[selected]);
    final description =
        '${widget.title} sample ${selected + 1} of ${widget.values.length}: '
        '$reading at $timestamp.';
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _select(selected - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _select(selected + 1),
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            label: description,
            excludeSemantics: true,
            child: Text('$reading • $timestamp'),
          ),
          Wrap(
            children: [
              IconButton(
                tooltip: 'Previous reading',
                icon: const Icon(Icons.chevron_left_rounded),
                onPressed: selected > 0 ? () => _select(selected - 1) : null,
              ),
              IconButton(
                tooltip: 'Next reading',
                icon: const Icon(Icons.chevron_right_rounded),
                onPressed: selected + 1 < widget.values.length
                    ? () => _select(selected + 1)
                    : null,
              ),
              IconButton(
                tooltip: 'Clear selected reading',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() => _selection = null),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SparklineCard(
      :title,
      :icon,
      :values,
      :summary,
      :secondaryText,
      :color,
      :axisLabel,
      :timeframeLabel,
    ) = widget;
    if (values.isEmpty) {
      return Card(
        child: ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: const Text('No usable samples in this response.'),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final accent = color ?? scheme.primary;
    final tableAvailable = _canInspect;
    final selected = tableAvailable ? _selection : null;
    final positions = _elapsedPositions(widget.timestamps, values.length);
    final plotLabel = positions == null
        ? 'Sample order'
        : 'Time • ${timeframeLabel ?? 'observed interval'}';
    final axisDescription = positions == null
        ? 'Horizontal axis is sample order.'
        : 'Horizontal axis is elapsed time. Dots show observed readings only.';
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: scheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(summary),
            if (secondaryText != null) ...[
              const SizedBox(height: 3),
              Text(secondaryText, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(axisLabel, style: Theme.of(context).textTheme.labelSmall),
                Text(plotLabel, style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
            const SizedBox(height: 8),
            Semantics(
              label:
                  '$title. $summary. '
                  '${secondaryText == null ? '' : '$secondaryText. '}'
                  '${values.length} samples. Vertical axis 0 to 100 percent. '
                  '$axisDescription',
              child: ExcludeSemantics(
                child: SizedBox(
                  height: 112,
                  width: double.infinity,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 42,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final label in const ['100%', '50%', '0%'])
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  label,
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) => GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            key: ValueKey('sparkline-plot-$title'),
                            onTapUp: tableAvailable && constraints.maxWidth > 0
                                ? (details) => _select(
                                    positions == null
                                        ? (details.localPosition.dx /
                                                  constraints.maxWidth *
                                                  (values.length - 1))
                                              .round()
                                        : _nearestPosition(
                                            positions,
                                            details.localPosition.dx /
                                                constraints.maxWidth,
                                          ),
                                  )
                                : null,
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: SparklinePainter(
                                  values: values,
                                  color: accent,
                                  selected: selected,
                                  timePositions: positions,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (selected != null) ...[
              const SizedBox(height: 8),
              _reading(selected),
            ],
            if (tableAvailable) ...[
              const SizedBox(height: 8),
              if (selected == null)
                TextButton(
                  key: ValueKey('sparkline-inspect-$title'),
                  onPressed: () => _select(values.length - 1),
                  child: const Text('Inspect readings'),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: ValueKey('sparkline-table-$title'),
                  onPressed: () => widget._showDataTable(context),
                  icon: const Icon(Icons.table_rows_outlined),
                  label: const Text('View data table'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class SparklinePainter extends CustomPainter {
  const SparklinePainter({
    required this.values,
    required this.color,
    this.selected,
    this.timePositions,
  }) : assert(timePositions == null || timePositions.length == values.length);

  final List<double> values;
  final Color color;
  final int? selected;
  final List<double>? timePositions;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty || size.width <= 0 || size.height <= 0) return;
    final gridPaint = Paint()
      ..color = color.withValues(alpha: 0.12)
      ..strokeWidth = 1;
    for (final fraction in const [0.0, 0.5, 1.0]) {
      final y = size.height * (1 - fraction);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final positions = timePositions;
    if (positions != null) {
      final pointPaint = Paint()..color = color;
      Offset point(int index) => Offset(
        size.width * positions[index],
        size.height * (1 - values[index].clamp(0.0, 1.0).toDouble()),
      );
      for (var index = 0; index < values.length; index++) {
        canvas.drawCircle(point(index), 2, pointPaint);
      }
      final sample = selected;
      if (sample != null && sample >= 0 && sample < values.length) {
        final marker = point(sample);
        canvas.drawLine(
          Offset(marker.dx, 0),
          Offset(marker.dx, size.height),
          Paint()..color = color.withValues(alpha: 0.5),
        );
        canvas.drawCircle(marker, 4, pointPaint);
      }
      return;
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (values.length == 1) {
      canvas.drawCircle(
        Offset(size.width / 2, size.height * (1 - values.single)),
        selected == 0 ? 4 : 2.5,
        paint..style = PaintingStyle.fill,
      );
      return;
    }

    final path = Path();
    for (var index = 0; index < values.length; index++) {
      final x = size.width * index / (values.length - 1);
      final y = size.height * (1 - values[index].clamp(0.0, 1.0).toDouble());
      if (index == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..color = color.withValues(alpha: 0.08)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(path, paint);
    final sample = selected;
    if (sample != null && sample >= 0 && sample < values.length) {
      final x = size.width * sample / (values.length - 1);
      final y = size.height * (1 - values[sample].clamp(0.0, 1.0).toDouble());
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()..color = color.withValues(alpha: 0.5),
      );
      canvas.drawCircle(Offset(x, y), 4, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(SparklinePainter oldDelegate) =>
      !listEquals(oldDelegate.values, values) ||
      !listEquals(oldDelegate.timePositions, timePositions) ||
      oldDelegate.color != color ||
      oldDelegate.selected != selected;
}
