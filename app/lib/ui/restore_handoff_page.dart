import 'dart:async';

import 'package:flutter/material.dart';

import '../core/recovery_handoff.dart';
import 'components.dart';
import 'restore_test_dialog.dart' show archiveTimestamp, reportedRestoreTest;

enum _ChecklistStep {
  destination(
    'Recheck the destination',
    'Confirm this alternate VMID is still free, check destination capacity and permissions, and make sure the source will not be replaced.',
  ),
  integrity(
    'Review backup integrity separately',
    'Look for applicable verification evidence in the backup system. Archive visibility and a prior task result do not verify its contents.',
  ),
  isolation(
    'Review isolation before any test',
    'Plan how the alternate guest will stay separate from production, including startup, network and storage dependencies.',
  ),
  outcome(
    'Separate task success from target inspection',
    'If an administrator restores externally, record the task outcome and independently inspect the expected stopped guest before any startup.',
  ),
  applications(
    'Review boot, data and application checks',
    'Before calling a recovery successful, check operating-system startup, the expected data and application health in the approved test environment.',
  );

  const _ChecklistStep(this.title, this.detail);

  final String title;
  final String detail;
}

/// A one-use local review. Covering or expiring the route discards all state.
class RestoreHandoffPage extends StatefulWidget {
  const RestoreHandoffPage({
    super.key,
    required this.handoff,
    required this.changes,
    required this.isScopeCurrent,
    this.clock,
  });

  final RecoveryHandoff handoff;
  final Listenable changes;
  final bool Function() isScopeCurrent;
  final DateTime Function()? clock;

  @override
  State<RestoreHandoffPage> createState() => _RestoreHandoffPageState();
}

class _RestoreHandoffPageState extends State<RestoreHandoffPage> {
  final _reviewed = <_ChecklistStep>{};
  Timer? _expiry;
  DateTime? _lastClock;
  bool _routeCurrent = false;
  bool _started = false;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    widget.changes.addListener(_onScopeChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeCurrent = ModalRoute.isCurrentOf(context) == true;
    if (_assess() && !_started) {
      _started = true;
      _expiry = Timer(
        widget.handoff.expiresAt.difference(_lastClock!),
        _onTimerExpired,
      );
    }
  }

  @override
  void didUpdateWidget(RestoreHandoffPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.changes, widget.changes)) {
      oldWidget.changes.removeListener(_onScopeChanged);
      widget.changes.addListener(_onScopeChanged);
      _invalidate();
    } else if (!identical(oldWidget.handoff, widget.handoff)) {
      _invalidate();
    } else {
      _assess();
    }
  }

  @override
  void dispose() {
    widget.changes.removeListener(_onScopeChanged);
    _expiry?.cancel();
    super.dispose();
  }

  bool _assess() {
    if (_expired) return false;
    final now = widget.clock?.call() ?? DateTime.now();
    final last = _lastClock;
    if (!_routeCurrent ||
        !widget.isScopeCurrent() ||
        (last != null && now.isBefore(last)) ||
        !widget.handoff.canDisplayAt(now)) {
      _invalidate();
      return false;
    }
    _lastClock = now;
    return true;
  }

  void _invalidate() {
    _expired = true;
    _reviewed.clear();
    _expiry?.cancel();
  }

  void _onScopeChanged() {
    if (!mounted || !_started || _expired) return;
    if (!_assess()) setState(() {});
  }

  void _onTimerExpired() {
    if (!mounted || _expired) return;
    setState(_invalidate);
  }

  void _markReviewed(_ChecklistStep step, bool? value) {
    if (!mounted || _expired) return;
    setState(() {
      if (!_assess()) return;
      if (value == true) {
        _reviewed.add(step);
      } else {
        _reviewed.remove(step);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final compactTitle = MediaQuery.textScalerOf(context).scale(20) >= 30;
    return Scaffold(
      appBar: AppBar(title: Text(compactTitle ? 'Handoff' : 'Restore handoff')),
      body: SafeArea(
        child: _expired
            ? const Padding(
                padding: EdgeInsets.all(16),
                child: MessageCard(
                  title: 'Handoff expired',
                  text:
                      'This checklist no longer has a current preflight. Return to Backups when you are ready.',
                ),
              )
            : _buildChecklist(context, widget.handoff),
      ),
    );
  }

  Widget _buildChecklist(BuildContext context, RecoveryHandoff handoff) {
    final created = handoff.archiveCreatedAt;
    final report = handoff.reportedTest;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        const SectionHeading(title: 'Restore review', trailing: 'READ ONLY'),
        const SizedBox(height: 8),
        Text(
          'Source VMID ${handoff.sourceVmid} → Target VMID ${handoff.targetVmid}',
        ),
        Text('${handoff.kind.label} • same node • alternate target'),
        Text('Preflight observed: ${archiveTimestamp(handoff.observedAt)}'),
        if (created != null)
          Text('Source archive created: ${archiveTimestamp(created)}')
        else
          const Text('No reliable source archive creation time was reported.'),
        const SizedBox(height: 8),
        const Text('No restore request was submitted.'),
        const Text('Not a reservation or restore authorization.'),
        const SizedBox(height: 12),
        MessageCard(
          title: 'External restore-test report',
          text: report == null
              ? 'No matching local report is available for this handoff.'
              : '${reportedRestoreTest(report)}\n'
                    'An operator report about the source archive, not a result for this destination. VirtHelm did not verify it.',
        ),
        const SizedBox(height: 14),
        const Text(
          'Mark items as reviewed only. Marks stay on this page, are not saved, and do not verify that a check passed.',
        ),
        const SizedBox(height: 8),
        for (final step in _ChecklistStep.values)
          Card(
            child: CheckboxListTile(
              title: Text(step.title),
              subtitle: Text(step.detail),
              value: _reviewed.contains(step),
              onChanged: (value) => _markReviewed(step, value),
            ),
          ),
      ],
    );
  }
}
