import 'package:flutter/material.dart';

import '../core/backup_policy_comparison.dart';
import '../core/backup_schedule.dart';
import 'backup_ledger_row.dart';

class BackupPolicyPanel extends StatefulWidget {
  const BackupPolicyPanel({
    super.key,
    required this.inventory,
    required this.isCurrent,
  });
  final BackupScheduleInventory inventory;
  final bool Function() isCurrent;

  @override
  State<BackupPolicyPanel> createState() => _BackupPolicyPanelState();
}

class _BackupPolicyPanelState extends State<BackupPolicyPanel> {
  BackupPolicyComparison? _report;
  BackupPolicyGroup? _selected;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      OutlinedButton(
        onPressed: () {
          if (!mounted || !widget.isCurrent()) return;
          setState(() {
            _report = _report == null
                ? BackupPolicyComparison.fromSchedules(widget.inventory)
                : null;
            _selected = null;
          });
        },
        child: Text(
          _report == null
              ? 'Compare destination policies'
              : 'Close policy comparison',
        ),
      ),
      if (_report case final report?) ...[
        Text(
          'Configured destination policies',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const Text(
          'Grouped by the exact configured storage ID, not physical backing or guest coverage. Only enabled jobs are compared. These settings do not establish effective retention or predict deletions.',
        ),
        if (report.partial)
          const Text(
            'Only accepted rows are compared. The reported schedule list is incomplete.',
          ),
        if (report.unassignedJobs != 0)
          Text(
            '${report.unassignedJobs} job(s) have no readable storage ID and are not grouped.',
          ),
        if (report.groups.isEmpty)
          const Text('No comparable storage IDs in this observation.'),
        for (final group in report.groups) ...[
          Semantics(
            expanded: identical(_selected, group),
            child: OutlinedButton(
              key: ValueKey('policy-storage-${group.storage}'),
              onPressed: () {
                if (!mounted ||
                    !widget.isCurrent() ||
                    !identical(_report, report)) {
                  return;
                }
                setState(
                  () => _selected = identical(_selected, group) ? null : group,
                );
              },
              child: Text(
                'Storage ID: ${group.storage}\n${group.overrides.length} explicit override pattern(s)',
              ),
            ),
          ),
          if (identical(_selected, group)) _PolicyDetails(group: group),
        ],
      ],
    ],
  );
}

class _PolicyDetails extends StatelessWidget {
  const _PolicyDetails({required this.group});
  final BackupPolicyGroup group;

  @override
  Widget build(BuildContext context) {
    final count = group.overrides.length;
    return BackupLedgerRow(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(group.storage, style: Theme.of(context).textTheme.titleMedium),
            Text(switch (count) {
              0 => 'No readable explicit override among enabled jobs',
              1 => '1 explicit override pattern among enabled jobs',
              _ => '$count different explicit overrides among enabled jobs',
            }),
            for (final entry in group.overrides.entries)
              Text('${entry.key}: ${entry.value.join(', ')}'),
            if (group.noOverride.isNotEmpty)
              Text(
                'No job override reported (effective policy unknown): ${group.noOverride.join(', ')}',
              ),
            if (group.unreadable.isNotEmpty)
              Text('Unreadable override: ${group.unreadable.join(', ')}'),
            if (group.disabled.isNotEmpty)
              Text('Disabled, not compared: ${group.disabled.join(', ')}'),
            if (group.unknownEnabled.isNotEmpty)
              Text(
                'Enablement unknown, not compared: ${group.unknownEnabled.join(', ')}',
              ),
            const SizedBox(height: 8),
            Text(
              'Matching next-run estimates',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const Text(
              'Only identical UTC estimates later than the schedule read are listed. Matching estimates do not establish concurrent runs.',
            ),
            if (group.equalStarts.isEmpty)
              const Text('No matching estimates in the comparable jobs.'),
            for (final entry in group.equalStarts.entries)
              Text(
                '${entry.key.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC: ${entry.value.join(', ')}',
              ),
            if (group.withoutFutureEstimate > 0)
              Text(
                '${group.withoutFutureEstimate} enabled job(s) had no usable next-run estimate after the read.',
              ),
          ],
        ),
      ),
    );
  }
}
