import 'package:flutter/material.dart';

import '../core/alert_rules.dart';
import '../core/app_controller.dart';
import '../core/background_checks.dart';
import 'components.dart';
import 'foreground_rule_evidence_page.dart';

class ForegroundThresholdAlertRulesPage extends StatefulWidget {
  const ForegroundThresholdAlertRulesPage({
    super.key,
    required this.controller,
    required this.profileId,
    required this.generation,
    this.evidenceParent,
  });

  final AppController controller;
  final String profileId;
  final int generation;
  final ForegroundRuleEvidenceOwner? evidenceParent;

  @override
  State<ForegroundThresholdAlertRulesPage> createState() =>
      _ForegroundThresholdAlertRulesPageState();
}

class _ForegroundThresholdAlertRulesPageState
    extends State<ForegroundThresholdAlertRulesPage> {
  var _evidenceOwner = ForegroundRuleEvidenceOwner();

  @override
  void didUpdateWidget(covariant ForegroundThresholdAlertRulesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller) ||
        widget.profileId != oldWidget.profileId ||
        widget.generation != oldWidget.generation ||
        !identical(widget.evidenceParent, oldWidget.evidenceParent)) {
      _evidenceOwner.dispose();
      _evidenceOwner = ForegroundRuleEvidenceOwner();
    }
  }

  @override
  void dispose() {
    _evidenceOwner.dispose();
    super.dispose();
  }

  bool get _currentSession =>
      widget.controller.active?.id == widget.profileId &&
      widget.controller.connectionGeneration == widget.generation;

  List<_ThresholdTarget> _targets() {
    final targets = <_ThresholdTarget>[];
    final inventory = widget.controller.inventory;
    if (inventory != null) {
      for (final node in inventory.nodes) {
        targets.add(
          _ThresholdTarget(
            key: 'node:${node.name}',
            label: 'Node ${node.name} • CPU',
            metric: ForegroundThresholdMetric.nodeCpu,
            node: node.name,
            displayName: node.name,
          ),
        );
      }
      for (final guest in inventory.guests) {
        targets.add(
          _ThresholdTarget(
            key: 'guest:${guest.kind}:${guest.node}:${guest.vmid}',
            label: 'Guest ${guest.name} (${guest.vmid}) on ${guest.node} • CPU',
            metric: ForegroundThresholdMetric.guestCpu,
            node: guest.node,
            displayName: '${guest.name} (${guest.vmid})',
            guestKind: guest.kind,
            guestVmid: guest.vmid,
          ),
        );
      }
    }
    for (final storage in widget.controller.storages) {
      targets.add(
        _ThresholdTarget(
          key: 'storage:${storage.node}:${storage.id}',
          label: 'Storage ${storage.id} on ${storage.node} • usage',
          metric: ForegroundThresholdMetric.storageUsage,
          node: storage.node,
          displayName: '${storage.id} on ${storage.node}',
          storageId: storage.id,
        ),
      );
    }
    targets.sort((left, right) => left.label.compareTo(right.label));
    return targets;
  }

  Future<void> _openEditor({ForegroundThresholdAlertRule? rule}) async {
    if (!_currentSession) return;
    final targets = _targets();
    if (rule != null &&
        !targets.any((target) => target.key == rule.resourceKey)) {
      targets.insert(0, _ThresholdTarget.fromRule(rule));
    }
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Refresh live inventory before adding a threshold rule.',
          ),
        ),
      );
      return;
    }
    final result = await Navigator.of(context)
        .push<ForegroundThresholdAlertRule>(
          MaterialPageRoute<ForegroundThresholdAlertRule>(
            builder: (_) => _ThresholdRuleEditorPage(
              targets: targets,
              existing: rule,
              controller: widget.controller,
              isCurrent: () => mounted && _currentSession,
            ),
          ),
        );
    if (result == null || !mounted || !_currentSession) return;
    try {
      await widget.controller.saveThresholdAlertRule(
        result,
        expectedProfileId: widget.profileId,
      );
    } on BackgroundCheckException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Rule saved, but scheduled checks were disabled because the '
            'background rule copy could not be synchronized.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the threshold rule.')),
      );
    }
  }

  Future<void> _setEnabled(
    ForegroundThresholdAlertRule rule,
    bool enabled,
  ) async {
    try {
      await widget.controller.saveThresholdAlertRule(
        rule.copyWith(enabled: enabled),
        expectedProfileId: widget.profileId,
      );
    } on BackgroundCheckException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Rule updated, but scheduled checks were disabled because the '
            'background rule copy could not be synchronized.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update the threshold rule.')),
      );
    }
  }

  Future<void> _deleteRule(ForegroundThresholdAlertRule rule) async {
    try {
      await widget.controller.deleteThresholdAlertRule(
        rule.id,
        expectedProfileId: widget.profileId,
      );
    } on BackgroundCheckException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Rule deleted, but scheduled checks were disabled because the '
            'background rule copy could not be synchronized.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete the threshold rule.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final current = _currentSession;
        final rules = current
            ? widget.controller.thresholdAlertRules
            : const <ForegroundThresholdAlertRule>[];
        return Scaffold(
          appBar: AppBar(title: const Text('Threshold rules')),
          floatingActionButton:
              current && rules.length < maxForegroundThresholdRules
              ? FloatingActionButton.extended(
                  key: const Key('add-threshold-rule'),
                  onPressed: () => _openEditor(),
                  icon: const Icon(Icons.add_alert_outlined),
                  label: const Text('Add rule'),
                )
              : null,
          body: !current
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Connection changed. Return to Incidents before editing rules.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 100),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Rules belong to this connection and use live CPU or '
                          'storage readings. Scheduled checks can also evaluate '
                          'supported rules when separately enabled for this connection.',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (rules.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(20),
                          child: Text(
                            'No foreground threshold rules yet. Add a rule '
                            'after refreshing live inventory.',
                          ),
                        ),
                      )
                    else
                      for (final rule in rules) ...[
                        Card(
                          key: Key('threshold-rule-${rule.id}'),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ListTile(
                                leading: Icon(
                                  rule.metric ==
                                          ForegroundThresholdMetric.storageUsage
                                      ? Icons.storage_outlined
                                      : Icons.speed_outlined,
                                ),
                                title: Text(rule.displayName),
                                subtitle: Text(
                                  '${rule.metric.label} • at or above '
                                  '${rule.thresholdPercent}% • '
                                  '${rule.consecutiveSamples} sample(s) • '
                                  '${_durationLabel(rule.minimumDurationSeconds, compact: true)} • '
                                  '${rule.hysteresisPercent}% hysteresis • '
                                  '${rule.severity.name}',
                                ),
                                onTap: () => _openEditor(rule: rule),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Wrap(
                                  alignment: WrapAlignment.end,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Semantics(
                                      label: 'Enable rule',
                                      child: Switch(
                                        value: rule.enabled,
                                        onChanged: (value) =>
                                            _setEnabled(rule, value),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete rule',
                                      onPressed: () => _deleteRule(rule),
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                  ],
                                ),
                              ),
                              if (widget.evidenceParent?.isCurrent != false)
                                if (widget.controller.foregroundRuleEvidence(
                                      rule,
                                      profileId: widget.profileId,
                                      generation: widget.generation,
                                    )
                                    case final report?)
                                  TextButton.icon(
                                    icon: const Icon(Icons.fact_check_outlined),
                                    label: const Text(
                                      'Explain this foreground rule',
                                    ),
                                    onPressed: () => openForegroundRuleEvidence(
                                      context,
                                      widget.controller,
                                      widget.profileId,
                                      widget.generation,
                                      report,
                                      owner: _evidenceOwner,
                                      parent: widget.evidenceParent,
                                    ),
                                  )
                                else if (rule.enabled)
                                  const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: Text(
                                      'No current foreground evaluation can be shown for this rule.',
                                    ),
                                  ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                  ],
                ),
        );
      },
    );
  }
}

class _ThresholdRuleEditorPage extends StatefulWidget {
  const _ThresholdRuleEditorPage({
    required this.targets,
    required this.existing,
    required this.controller,
    required this.isCurrent,
  });

  final AppController controller;
  final bool Function() isCurrent;
  final List<_ThresholdTarget> targets;
  final ForegroundThresholdAlertRule? existing;

  @override
  State<_ThresholdRuleEditorPage> createState() =>
      _ThresholdRuleEditorPageState();
}

class _ThresholdRuleEditorPageState extends State<_ThresholdRuleEditorPage> {
  late final Map<String, _ThresholdTarget> _byKey;
  late String _selectedKey;
  late double _threshold;
  late int _consecutiveSamples;
  late int _minimumDurationSeconds;
  late double _hysteresis;
  late ForegroundAlertSeverity _severity;

  static const _durationPresets = [0, 300, 600, 900, 1800, 3600];

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    _byKey = {for (final target in widget.targets) target.key: target};
    final existing = widget.existing;
    _selectedKey = existing != null && _byKey.containsKey(existing.resourceKey)
        ? existing.resourceKey
        : widget.targets.first.key;
    _threshold = (existing?.thresholdPercent ?? 80).toDouble();
    _consecutiveSamples = (existing?.consecutiveSamples ?? 1).clamp(1, 10);
    _minimumDurationSeconds = existing?.minimumDurationSeconds ?? 0;
    _hysteresis = (existing?.hysteresisPercent ?? 0).toDouble().clamp(
      0,
      _threshold - 1,
    );
    _severity = existing?.severity ?? ForegroundAlertSeverity.warning;
  }

  Future<void> _pickTarget() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) => !widget.isCurrent()
            ? const SafeArea(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Connection changed. Close this target picker.'),
                ),
              )
            : Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
                ),
                child: FractionallySizedBox(
                  heightFactor: 0.85,
                  child: _ThresholdTargetPicker(
                    targets: widget.targets,
                    selectedKey: _selectedKey,
                  ),
                ),
              ),
      ),
    );
    if (selected == null || !mounted || !widget.isCurrent()) return;
    setState(() => _selectedKey = selected);
  }

  void _save() {
    if (!widget.isCurrent() || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final target = _byKey[_selectedKey];
    if (target == null) return;
    final threshold = _threshold.round();
    final hysteresis = _hysteresis.round().clamp(0, threshold - 1);
    final minimumDurationSeconds = _minimumDurationSeconds;
    final existing = widget.existing;
    final rule = existing == null
        ? target.toRule(
            thresholdPercent: threshold,
            severity: _severity,
            consecutiveSamples: _consecutiveSamples,
            minimumDurationSeconds: minimumDurationSeconds,
            hysteresisPercent: hysteresis,
          )
        : ForegroundThresholdAlertRule(
            id: existing.id,
            metric: target.metric,
            node: target.node,
            displayName: target.displayName,
            thresholdPercent: threshold,
            severity: _severity,
            guestKind: target.guestKind,
            guestVmid: target.guestVmid,
            storageId: target.storageId,
            enabled: existing.enabled,
            consecutiveSamples: _consecutiveSamples,
            minimumDurationSeconds: minimumDurationSeconds,
            hysteresisPercent: hysteresis,
          );
    Navigator.pop(context, rule);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => widget.isCurrent()
        ? _buildEditor(context)
        : Scaffold(
            appBar: AppBar(title: const Text('Rule editor unavailable')),
            body: const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Connection changed. Reopen the rule to edit it.'),
              ),
            ),
          ),
  );

  Widget _buildEditor(BuildContext context) {
    final target = _byKey[_selectedKey]!;
    final clearAt = _threshold.round() - _hysteresis.round();
    final resolution = _hysteresis.round() == 0
        ? 'Resolves below $clearAt%.'
        : 'Resolves at or below $clearAt%.';
    final durations = {..._durationPresets, _minimumDurationSeconds}.toList()
      ..sort();
    final largeText = MediaQuery.textScalerOf(context).scale(12) > 16;
    final confirm = FilledButton(
      key: const Key('confirm-threshold-rule'),
      onPressed: _save,
      child: Text(_editing ? 'Save changes' : 'Add rule'),
    );
    final cancel = OutlinedButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Edit alert rule' : 'New alert rule'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 30),
        children: [
          const SectionHeading(title: 'Monitor'),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              key: const Key('threshold-rule-target'),
              leading: Icon(_targetIcon(target.metric)),
              title: const Text('Target'),
              subtitle: Text(target.label),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _pickTarget,
            ),
          ),
          const SizedBox(height: 20),
          const SectionHeading(title: 'Trigger'),
          const SizedBox(height: 8),
          Text(
            'Threshold: ${_threshold.round()}%',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Slider(
            key: const Key('threshold-rule-slider'),
            value: _threshold,
            min: 1,
            max: 100,
            divisions: 99,
            label: '${_threshold.round()}%',
            onChanged: (value) {
              setState(() {
                _threshold = value;
                if (_hysteresis >= _threshold) {
                  _hysteresis = _threshold - 1;
                }
              });
            },
          ),
          DropdownButtonFormField<int>(
            key: const Key('threshold-rule-consecutive-samples'),
            initialValue: _consecutiveSamples,
            isExpanded: true,
            itemHeight: null,
            decoration: const InputDecoration(
              labelText: 'Consecutive live samples',
            ),
            items: [
              for (var value = 1; value <= 10; value++)
                DropdownMenuItem(
                  value: value,
                  child: Text(value == 1 ? '1 sample' : '$value samples'),
                ),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() => _consecutiveSamples = value);
            },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            key: const Key('threshold-rule-minimum-duration'),
            initialValue: _minimumDurationSeconds,
            isExpanded: true,
            itemHeight: null,
            decoration: const InputDecoration(
              labelText: 'Minimum duration',
              helperText: 'Measured from the first breaching sample.',
              helperMaxLines: 3,
            ),
            items: [
              for (final seconds in durations)
                DropdownMenuItem(
                  value: seconds,
                  child: Text(_durationLabel(seconds)),
                ),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() => _minimumDurationSeconds = value);
            },
          ),
          const SizedBox(height: 20),
          const SectionHeading(title: 'Recovery'),
          const SizedBox(height: 8),
          Text(
            'Clear margin: ${_hysteresis.round()} percentage points. $resolution',
            key: const Key('threshold-clear-explanation'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Slider(
            key: const Key('threshold-rule-hysteresis-slider'),
            value: _hysteresis,
            min: 0,
            max: 20,
            divisions: 20,
            label: '${_hysteresis.round()}%',
            onChanged: (value) {
              setState(() {
                _hysteresis = value.clamp(0, _threshold - 1);
              });
            },
          ),
          const SizedBox(height: 12),
          const SectionHeading(title: 'Severity'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: const Text('Warning'),
                selected: _severity == ForegroundAlertSeverity.warning,
                onSelected: (_) =>
                    setState(() => _severity = ForegroundAlertSeverity.warning),
              ),
              ChoiceChip(
                label: const Text('Critical'),
                selected: _severity == ForegroundAlertSeverity.critical,
                onSelected: (_) => setState(
                  () => _severity = ForegroundAlertSeverity.critical,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Rule summary',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Fire ${_severity.name} when ${target.displayName} '
                    '${target.metric == ForegroundThresholdMetric.storageUsage ? 'usage' : 'CPU'} '
                    'is at or above ${_threshold.round()}% for '
                    '$_consecutiveSamples usable sample(s)'
                    '${_minimumDurationSeconds == 0 ? '' : ' spanning at least ${_durationLabel(_minimumDurationSeconds)}'}'
                    '. $resolution',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const ExpansionTile(
            title: Text('When rules run'),
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  'VirtHelm evaluates rules during live refreshes. Missing samples reset '
                  'pending confirmation but never clear a firing rule. Scheduled checks '
                  'are enabled separately and may run later than the minimum duration.',
                ),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: largeText
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [confirm, const SizedBox(height: 8), cancel],
                )
              : Row(
                  children: [
                    Expanded(child: cancel),
                    const SizedBox(width: 12),
                    Expanded(child: confirm),
                  ],
                ),
        ),
      ),
    );
  }
}

class _ThresholdTargetPicker extends StatefulWidget {
  const _ThresholdTargetPicker({
    required this.targets,
    required this.selectedKey,
  });

  final List<_ThresholdTarget> targets;
  final String selectedKey;

  @override
  State<_ThresholdTargetPicker> createState() => _ThresholdTargetPickerState();
}

class _ThresholdTargetPickerState extends State<_ThresholdTargetPicker> {
  final search = TextEditingController();
  String query = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final needle = query.trim().toLowerCase();
    final visible = widget.targets
        .where(
          (target) =>
              needle.isEmpty || target.label.toLowerCase().contains(needle),
        )
        .toList(growable: false);
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: TextField(
              key: const Key('threshold-rule-target-search'),
              controller: search,
              autofocus: true,
              onChanged: (value) => setState(() => query = value),
              decoration: const InputDecoration(
                hintText: 'Search nodes, guests, or storage',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? const Center(child: Text('No matching targets.'))
                : ListView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                    children: [
                      for (final metric in ForegroundThresholdMetric.values)
                        if (visible.any(
                          (target) => target.metric == metric,
                        )) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
                            child: Text(switch (metric) {
                              ForegroundThresholdMetric.nodeCpu => 'Nodes',
                              ForegroundThresholdMetric.guestCpu => 'Guests',
                              ForegroundThresholdMetric.storageUsage =>
                                'Storage',
                            }, style: Theme.of(context).textTheme.labelLarge),
                          ),
                          for (final target in visible.where(
                            (target) => target.metric == metric,
                          ))
                            ListTile(
                              key: ValueKey('threshold-target-${target.key}'),
                              leading: Icon(_targetIcon(target.metric)),
                              title: Text(target.label),
                              trailing: target.key == widget.selectedKey
                                  ? Icon(
                                      Icons.check_circle_rounded,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.primary,
                                    )
                                  : null,
                              onTap: () => Navigator.pop(context, target.key),
                            ),
                        ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

String _durationLabel(int seconds, {bool compact = false}) {
  if (seconds == 0) return compact ? '0 min' : 'No minimum';
  final minutes = seconds ~/ 60;
  final remainder = seconds % 60;
  if (compact) {
    return remainder == 0
        ? '$minutes min'
        : minutes == 0
        ? '$remainder s'
        : '$minutes min $remainder s';
  }
  if (remainder == 0) return '$minutes ${minutes == 1 ? 'minute' : 'minutes'}';
  final secondsLabel = '$remainder ${remainder == 1 ? 'second' : 'seconds'}';
  return minutes == 0
      ? secondsLabel
      : '$minutes ${minutes == 1 ? 'minute' : 'minutes'} $secondsLabel';
}

IconData _targetIcon(ForegroundThresholdMetric metric) => switch (metric) {
  ForegroundThresholdMetric.nodeCpu => Icons.dns_outlined,
  ForegroundThresholdMetric.guestCpu => Icons.computer_outlined,
  ForegroundThresholdMetric.storageUsage => Icons.storage_outlined,
};

class _ThresholdTarget {
  const _ThresholdTarget({
    required this.key,
    required this.label,
    required this.metric,
    required this.node,
    required this.displayName,
    this.guestKind,
    this.guestVmid,
    this.storageId,
  });

  factory _ThresholdTarget.fromRule(ForegroundThresholdAlertRule rule) =>
      _ThresholdTarget(
        key: rule.resourceKey,
        label: '${rule.displayName} • ${rule.metric.label} (saved target)',
        metric: rule.metric,
        node: rule.node,
        displayName: rule.displayName,
        guestKind: rule.guestKind,
        guestVmid: rule.guestVmid,
        storageId: rule.storageId,
      );

  final String key;
  final String label;
  final ForegroundThresholdMetric metric;
  final String node;
  final String displayName;
  final String? guestKind;
  final int? guestVmid;
  final String? storageId;

  ForegroundThresholdAlertRule toRule({
    required int thresholdPercent,
    required ForegroundAlertSeverity severity,
    required int consecutiveSamples,
    required int hysteresisPercent,
    int minimumDurationSeconds = 0,
  }) {
    return ForegroundThresholdAlertRule.create(
      metric: metric,
      node: node,
      displayName: displayName,
      thresholdPercent: thresholdPercent,
      severity: severity,
      consecutiveSamples: consecutiveSamples,
      hysteresisPercent: hysteresisPercent,
      minimumDurationSeconds: minimumDurationSeconds,
      guestKind: guestKind,
      guestVmid: guestVmid,
      storageId: storageId,
    );
  }
}
