import 'package:flutter/material.dart';

import 'components.dart';
import 'watch_brief_theme.dart';

/// Keeps each standalone node route on the same flat surface as Node details.
class NodeBriefScaffold extends StatelessWidget {
  const NodeBriefScaffold({
    super.key,
    required this.appBar,
    required this.body,
  });

  final PreferredSizeWidget appBar;
  final Widget body;

  @override
  Widget build(BuildContext context) => WatchBriefTheme(
    child: Scaffold(appBar: appBar, body: body),
  );
}

/// Flat node identity: text carries the status and context, not a color wash.
class NodeBriefMasthead extends StatelessWidget {
  const NodeBriefMasthead({
    super.key,
    required this.name,
    this.label = 'Proxmox node',
    this.status,
    this.details = const [],
  });

  final String name;
  final String label;
  final Widget? status;
  final List<Widget> details;

  @override
  Widget build(BuildContext context) {
    final palette = WatchBriefPalette.of(context);
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.accent, width: 2)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              label,
              style: text.labelLarge?.copyWith(
                color: palette.muted,
                letterSpacing: 0.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Semantics(
              header: true,
              child: Text(
                name,
                style: text.headlineSmall?.copyWith(
                  color: palette.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (status case final badge?) ...[
              const SizedBox(height: 8),
              Align(alignment: AlignmentDirectional.centerStart, child: badge),
            ],
            for (final detail in details) ...[
              const SizedBox(height: 8),
              detail,
            ],
          ],
        ),
      ),
    );
  }
}

class NodeBriefLeafMasthead extends StatelessWidget {
  const NodeBriefLeafMasthead({
    super.key,
    required this.name,
    this.label = 'Proxmox node',
  });

  final String name;
  final String label;

  @override
  Widget build(BuildContext context) => NodeBriefMasthead(
    key: const Key('watch-node-leaf-masthead'),
    name: name,
    label: label,
  );
}

/// Ruled detail rows use no elevation, tint, or fixed height.
class NodeBriefRow extends StatelessWidget {
  const NodeBriefRow({
    super.key,
    this.padding = const EdgeInsets.symmetric(vertical: 12),
    required this.child,
  });

  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = WatchBriefPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.line)),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class NodeBriefMetric extends StatelessWidget {
  const NodeBriefMetric({
    super.key,
    required this.label,
    required this.value,
    this.fraction,
    this.showTrack = true,
  });

  final String label;
  final String value;
  final double? fraction;
  final bool showTrack;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = WatchBriefPalette.of(context);
    return NodeBriefRow(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: text.labelLarge?.copyWith(color: palette.muted)),
          const SizedBox(height: 2),
          Text(
            value,
            style: text.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (showTrack) ...[
            const SizedBox(height: 8),
            UsageBar(
              fraction: fraction,
              color: palette.link,
              semanticsLabel: '$label $value',
            ),
          ],
        ],
      ),
    );
  }
}
