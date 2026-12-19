import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/backup_maintenance_agenda.dart';
import '../core/backup_schedule.dart';

/// A planning form for the current, already-loaded schedule index only.
class BackupMaintenancePanel extends StatefulWidget {
  const BackupMaintenancePanel({
    super.key,
    required this.inventory,
    required this.isCurrent,
  });
  final BackupScheduleInventory inventory;
  final bool Function() isCurrent;
  @override
  State<BackupMaintenancePanel> createState() => _MaintenanceState();
}

class _MaintenanceState extends State<BackupMaintenancePanel> {
  final _start = TextEditingController(), _end = TextEditingController();
  bool _open = false, _invalid = false;
  int _epoch = 0, _offset = 0;
  AgendaGroup _group = AgendaGroup.inside;
  BackupMaintenanceAgenda? _report;
  static const _pageSize = 8;
  static const _labels = {
    AgendaGroup.inside: 'Inside window',
    AgendaGroup.before: 'Before window',
    AgendaGroup.after: 'At or after end',
    AgendaGroup.disabled: 'Disabled',
    AgendaGroup.unconfirmed: 'Enablement unknown',
    AgendaGroup.unusable: 'No usable future estimate',
  };

  bool _valid(int epoch) => mounted && epoch == _epoch && widget.isCurrent();
  void _toggle(int epoch) {
    if (!_valid(epoch)) return;
    setState(() {
      _epoch++;
      _open = !_open;
      _invalid = false;
      _report = null;
      _start.clear();
      _end.clear();
    });
  }

  void _assess(int epoch) {
    if (!_valid(epoch) || !_open) return;
    final report = BackupMaintenanceAgenda.build(
      widget.inventory,
      _start.text,
      _end.text,
      now: DateTime.timestamp(),
    );
    FocusScope.of(context).unfocus();
    setState(() {
      _report = report;
      _group = AgendaGroup.inside;
      _offset = 0;
      _invalid = report == null;
    });
  }

  Widget _field(bool start, int epoch) => TextField(
    key: Key(start ? 'maintenance-start' : 'maintenance-end'),
    controller: start ? _start : _end,
    decoration: InputDecoration(
      labelText: start ? 'Start (UTC)' : 'End (UTC)',
      hintText: 'YYYY-MM-DD HH:MM',
    ),
    textDirection: TextDirection.ltr,
    textInputAction: start ? TextInputAction.next : TextInputAction.done,
    inputFormatters: [
      TextInputFormatter.withFunction(
        (oldValue, newValue) =>
            newValue.text.length <= 19 ? newValue : TextEditingValue.empty,
      ),
    ],
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    onChanged: (_) {
      if (_valid(epoch) && (_report != null || _invalid)) {
        setState(() {
          _report = null;
          _invalid = false;
        });
      }
    },
    onSubmitted: start ? null : (_) => _assess(epoch),
  );

  void _show(
    int epoch,
    BackupMaintenanceAgenda report,
    AgendaGroup group,
    int offset,
  ) {
    if (!_valid(epoch) ||
        !identical(report, _report) ||
        offset < 0 ||
        (offset > 0 && offset >= report.rows(group).length)) {
      return;
    }
    setState(() {
      _epoch++;
      _group = group;
      _offset = offset;
    });
  }

  Widget _results(BackupMaintenanceAgenda report, int epoch) {
    final rows = report.rows(_group);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Window: ${agendaUtc(report.start)} to ${agendaUtc(report.end)} UTC (end excluded).',
        ),
        Text('Reviewed at ${agendaUtc(report.inspectedAt)} UTC.'),
        if (report.incomplete)
          const Text(
            'The job list is incomplete or contains ambiguous IDs. No agenda totals or individual estimates are shown.',
          )
        else ...[
          Semantics(
            liveRegion: true,
            child: Text(
              'Inside window: ${report.rows(AgendaGroup.inside).length}',
            ),
          ),
          const Text(
            'Only the next estimated start is shown, not later repeats or active runs. Estimates already due or beyond 366 days from the read are not used. No matches do not mean the window is free.',
          ),
          for (final kind in AgendaGroup.values)
            if (report.rows(kind).isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: kind == _group
                      ? null
                      : () => _show(epoch, report, kind, 0),
                  child: Text('${_labels[kind]} (${report.rows(kind).length})'),
                ),
              ),
          if (rows.isNotEmpty) ...[
            Semantics(header: true, child: Text('${_labels[_group]} · jobs')),
            for (final row in rows.skip(_offset).take(_pageSize))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  row.time == null
                      ? row.id
                      : '${row.id} · ${agendaUtc(row.time!)} UTC',
                ),
              ),
            if (_offset > 0)
              TextButton(
                onPressed: () =>
                    _show(epoch, report, _group, _offset - _pageSize),
                child: const Text('Previous jobs'),
              ),
            if (_offset + _pageSize < rows.length)
              TextButton(
                onPressed: () =>
                    _show(epoch, report, _group, _offset + _pageSize),
                child: const Text('More jobs'),
              ),
          ],
        ],
      ],
    );
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final epoch = _epoch;
    final current = widget.isCurrent();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton(
          key: const Key('backup-maintenance-open'),
          onPressed: current ? () => _toggle(epoch) : null,
          child: Text(
            _open && current
                ? 'Close maintenance plan'
                : 'Plan a maintenance window',
          ),
        ),
        if (!current)
          const Text('Reload schedules for a fresh maintenance plan.'),
        if (current && _open) ...[
          Text(
            'PVE schedule index read ${agendaUtc(widget.inventory.fetchedAt)} UTC. Cluster job list, not a per-node forecast.',
          ),
          const Text(
            'Enter future UTC times within 90 days, up to seven days apart. The start is included and the end is excluded. Seconds are optional.',
          ),
          _field(true, epoch),
          _field(false, epoch),
          OutlinedButton(
            key: const Key('maintenance-assess'),
            onPressed: () => _assess(epoch),
            child: const Text('Review next starts'),
          ),
          if (_invalid)
            Semantics(
              liveRegion: true,
              child: const Text(
                'Use YYYY-MM-DD HH:MM[:SS] in UTC. Start and end must be in the next 90 days, with the end after the start and at most seven days later.',
              ),
            ),
          if (_report case final report?) _results(report, epoch),
        ],
      ],
    );
  }
}
