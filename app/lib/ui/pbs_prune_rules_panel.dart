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

  String _reading(PbsPruneField field) {
    final fields = widget.rules.fields;
    if (!fields.containsKey(field)) return 'Not reported';
    final value = fields[field];
    if (value == null) return 'Could not confirm';
    if (value == 0) {
      return field == PbsPruneField.depth
          ? '0 (starting namespace only)'
          : 'Reported 0 (outside valid range)';
    }
    return '$value';
  }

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
            Text('${field.label}: ${_reading(field)}'),
          const SizedBox(height: 8),
          const Text(
            'These settings do not tell you which snapshots will be kept or deleted.',
          ),
        ],
      ],
    ),
  );
}
