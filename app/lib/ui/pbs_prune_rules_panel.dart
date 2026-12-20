import 'package:flutter/material.dart';

import '../core/pbs_browser.dart';

/// State belongs only to the rendered job in this accepted read. The button
/// never contacts PBS or exposes a mutable policy.
class PbsPruneRulesPanel extends StatefulWidget {
  const PbsPruneRulesPanel({
    super.key,
    required this.jobId,
    required this.rules,
    required this.isCurrent,
  });
  final String jobId;
  final PbsPruneRules rules;
  final bool Function() isCurrent;

  @override
  State<PbsPruneRulesPanel> createState() => _PbsPruneRulesPanelState();
}

class _PbsPruneRulesPanelState extends State<PbsPruneRulesPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          expanded: _expanded,
          label: 'Retention rules for ${widget.jobId}',
          child: TextButton(
            onPressed: () {
              if (mounted && widget.isCurrent()) {
                setState(() => _expanded = !_expanded);
              }
            },
            child: Text(
              _expanded ? 'Hide retention rules' : 'Inspect retention rules',
            ),
          ),
        ),
        if (_expanded) ...[
          Text(
            'Reported rules for ${widget.jobId}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final field in PbsPruneField.values)
            Text('${field.label}: ${pbsPruneReading(widget.rules, field)}'),
          const SizedBox(height: 8),
          const Text(
            'These settings do not tell you which snapshots will be kept or deleted.',
          ),
        ],
      ],
    ),
  );
}

/// Local menu anchors (not routes) select two distinct jobs. Every callback
/// checks the original receipt and the selection revision before updating.
class PbsPrunePairPanel extends StatefulWidget {
  const PbsPrunePairPanel({
    super.key,
    required this.source,
    required this.store,
    required this.firstMenu,
    required this.secondMenu,
    required this.isCurrent,
  });

  final PbsPrunePairSource source;
  final String store;

  // The owning page dismisses the local overlay before handling system Back.
  final MenuController firstMenu, secondMenu;
  final bool Function() isCurrent;

  @override
  State<PbsPrunePairPanel> createState() => _PbsPrunePairPanelState();
}

class _PbsPrunePairPanelState extends State<PbsPrunePairPanel> {
  bool _open = false;
  String? _first, _second;
  int _revision = 0;

  bool _current(PbsPrunePairSource source, int revision) =>
      mounted &&
      identical(widget.source, source) &&
      revision == _revision &&
      widget.isCurrent();

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    if (source.incomplete) {
      return const Text(
        'Policy comparison unavailable: this job list is incomplete or contains ambiguous rows.',
      );
    }
    if (source.jobs.length < 2) return const SizedBox.shrink();
    final revision = _revision;
    final pair = source.compare(_first, _second);
    Widget picker(bool first) {
      final side = first ? 'A' : 'B';
      final controller = first ? widget.firstMenu : widget.secondMenu;
      final selected = first ? _first : _second;
      final other = first ? _second : _first;
      final focused =
          selected ?? source.jobs.keys.firstWhere((id) => id != other);
      return MenuAnchor(
        controller: controller,
        consumeOutsideTap: true,
        crossAxisUnconstrained: false,
        menuChildren: [
          for (final id in source.jobs.keys)
            MenuItemButton(
              key: ValueKey('pbs-policy-$side-$id'),
              closeOnActivate: false,
              autofocus: id == focused,
              onPressed: id == other
                  ? null
                  : () {
                      if (!_open ||
                          !_current(source, revision) ||
                          !controller.isOpen) {
                        return;
                      }
                      controller.close();
                      setState(() {
                        _revision++;
                        if (first) {
                          _first = id;
                        } else {
                          _second = id;
                        }
                      });
                    },
              child: Semantics(selected: selected == id, child: Text(id)),
            ),
        ],
        builder: (context, menu, child) => OutlinedButton(
          key: ValueKey('pbs-policy-picker-$side'),
          onPressed: () {
            if (!_open || !_current(source, revision)) return;
            if (menu.isOpen) {
              menu.close();
            } else {
              // A queued item from a dismissed menu cannot select from its replacement.
              setState(() => _revision++);
              menu.open();
            }
          },
          child: Text('Job $side: ${selected ?? 'Choose job'}'),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: _open,
          child: TextButton.icon(
            key: const Key('pbs-policy-pair-open'),
            onPressed: () {
              if (!_current(source, revision)) return;
              setState(() {
                _revision++;
                _open = !_open;
                _first = null;
                _second = null;
              });
            },
            icon: const Icon(Icons.compare_arrows),
            label: Text(
              _open ? 'Close policy comparison' : 'Compare two prune policies',
            ),
          ),
        ),
        if (_open) ...[
          Text(
            'Choose two different jobs from the same loaded ${widget.store} list. No additional read.',
          ),
          picker(true),
          picker(false),
          if (pair != null)
            Column(
              key: const Key('pbs-policy-pair-result'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Reported configuration',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  'Read on this device: ${source.readAt.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC',
                ),
                for (final (side, job) in [
                  ('A', pair.first),
                  ('B', pair.second),
                ]) ...[
                  Text(
                    'Job $side: ${job.id}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    'Namespace anchor: ${job.namespace.isEmpty ? 'Root namespace' : job.namespace}',
                  ),
                  Text('Schedule: ${job.rules.schedule.label}'),
                  Text('Enable status: ${job.rules.enableFlag.label}'),
                  const SizedBox(height: 8),
                ],
                for (final field in PbsPruneField.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Semantics(
                      container: true,
                      child: Text(
                        '${field.label}: ${pair.compareField(field).label}\n'
                        'A: ${pbsPruneReading(pair.first.rules, field)}\n'
                        'B: ${pbsPruneReading(pair.second.rules, field)}',
                      ),
                    ),
                  ),
                const Text(
                  'Configured values only. This does not establish effective coverage, snapshots kept or deleted, free space, or whether either job ran.',
                ),
              ],
            ),
        ],
      ],
    );
  }
}
