import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/foreground_rule_evidence.dart';
import 'app_lock_screen.dart';

/// Retires descendants of a source widget even if its old controller remains
/// live. A replacement must supply a new owner, never reactivate this one.
final class ForegroundRuleEvidenceOwner extends ChangeNotifier {
  bool _current = true;
  bool get isCurrent => _current;

  @override
  void dispose() {
    _current = false;
    notifyListeners();
    super.dispose();
  }
}

void openForegroundRuleEvidence(
  BuildContext context,
  AppController controller,
  String profileId,
  int generation,
  ForegroundRuleEvidence captured, {
  required ForegroundRuleEvidenceOwner owner,
  ForegroundRuleEvidenceOwner? parent,
}) {
  if (ModalRoute.of(context)?.isCurrent != true ||
      AppLockScope.maybeOf(context)?.accessible == false) {
    return;
  }
  bool current() => identical(
    controller.foregroundRuleEvidence(
      captured.rule,
      profileId: profileId,
      generation: generation,
    ),
    captured,
  );
  final owners = [owner, ?parent];
  if (owners.every((owner) => owner.isCurrent) && current()) {
    Navigator.of(
      context,
    ).push<void>(_EvidenceRoute(controller, current, captured, owners));
  }
}

final class _EvidenceRoute extends MaterialPageRoute<void> {
  _EvidenceRoute(
    AppController controller,
    bool Function() current,
    ForegroundRuleEvidence evidence,
    List<ForegroundRuleEvidenceOwner> owners,
  ) : super(
        builder: (_) =>
            _RuleEvidencePage(controller, current, evidence, owners),
      );
  bool covered = false;
  final cover = ValueNotifier(false);
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null && !covered) {
      covered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isActive) cover.value = true;
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    cover.dispose();
    super.dispose();
  }
}

class _RuleEvidencePage extends StatefulWidget {
  const _RuleEvidencePage(
    this.controller,
    this.current,
    this.evidence,
    this.owners,
  );
  final AppController controller;
  final bool Function() current;
  final ForegroundRuleEvidence evidence;
  final List<ForegroundRuleEvidenceOwner> owners;
  @override
  State<_RuleEvidencePage> createState() => _RuleEvidenceState();
}

class _RuleEvidenceState extends State<_RuleEvidencePage>
    with WidgetsBindingObserver {
  bool retired = false;
  _EvidenceRoute? route;
  AppLockController? lock;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_validate);
    for (final owner in widget.owners) {
      if (owner.isCurrent) owner.addListener(_ownerRetired);
    }
  }

  void _ownerRetired() {
    if (!mounted || retired) return;
    // Owner replacement can occur during an underlying route's build.
    // Immediately fail closed; queue the visible redraw outside that build.
    retired = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = ModalRoute.of(context);
    if (route == null && r is _EvidenceRoute) {
      route = r;
      r.cover.addListener(_validate);
    }
    final next = AppLockScope.maybeOf(context);
    if (!identical(next, lock)) {
      if (lock != null) retired = true;
      lock?.removeListener(_validate);
      lock = next;
      lock?.addListener(_validate);
    }
    if (!identical(r, route) || !_available) retired = true;
  }

  bool get _available =>
      route?.covered == false &&
      lock?.accessible != false &&
      widget.owners.every((owner) => owner.isCurrent) &&
      widget.current();
  void _validate() {
    if (!_available) _retire();
  }

  void _retire() {
    if (mounted && !retired) setState(() => retired = true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _retire();
  }

  @override
  void dispose() {
    route?.cover.removeListener(_validate);
    lock?.removeListener(_validate);
    widget.controller.removeListener(_validate);
    for (final owner in widget.owners) {
      owner.removeListener(_ownerRetired);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.evidence;
    final r = e.rule;
    final (title, explanation) = switch (e.decision) {
      RuleSampleDecision.missing => (
        'No usable sample',
        'The engine had no usable reading for this rule. This is not a low reading or an all-clear.',
      ),
      RuleSampleDecision.below => (
        'Below the trigger',
        'This usable reading was below the configured trigger threshold.',
      ),
      RuleSampleDecision.pending => (
        'Waiting for confirmation',
        'The reading met the trigger threshold, but the sample count or minimum time between observations was not yet sufficient.',
      ),
      RuleSampleDecision.triggered => (
        'Threshold confirmed',
        'This reading completed the configured confirmation requirements.',
      ),
      RuleSampleDecision.active => (
        'Previously confirmed; still active',
        'The current reading did not meet the clearing condition.',
      ),
      RuleSampleDecision.retainedMissing => (
        'Retained without a usable sample',
        'There was no usable reading. The engine kept the earlier occurrence unresolved; it did not confirm another breach.',
      ),
      RuleSampleDecision.cleared => (
        'Cleared on this reading',
        'The engine cleared the earlier occurrence when this reading met the clearing condition.',
      ),
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Foreground rule evidence',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: retired || !_available
          ? const Padding(
              padding: EdgeInsets.all(20),
              child: Text('Observation unavailable'),
            )
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(title, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(explanation),
                const Divider(),
                Text('Rule: ${r.displayName}'),
                Text('Exact target: ${r.resourceKey}'),
                Text('Inventory observed (UTC): ${e.at.toIso8601String()}'),
                if (e.fraction case final value?)
                  Text(
                    'Reading: approximately ${(value * 100).toStringAsFixed(2)}%',
                  ),
                Text(
                  'Trigger: at or above ${r.thresholdPercent}%. Clear: ${r.hysteresisPercent == 0 ? 'below' : 'at or below'} ${r.thresholdPercent - r.hysteresisPercent}%.',
                ),
                Text(
                  'Requires ${r.consecutiveSamples} distinct sample time(s) and ${r.minimumDurationSeconds} second(s) from first to confirming sample.',
                ),
                if (e.count case final count?)
                  Text(
                    'Confirmation count: $count of ${r.consecutiveSamples} (capped at the requirement).',
                  ),
                if (e.since case final since?)
                  Text(
                    'First confirming sample (UTC): ${since.toIso8601String()}. Observed span: ${e.at.difference(since).inSeconds} second(s).',
                  ),
                if (e.trigger case final trigger?)
                  Text('Original trigger (UTC): ${trigger.toIso8601String()}'),
                const Divider(),
                const Text(
                  'Only this foreground evaluation is shown. Samples do not establish continuous usage. No scheduled-check or notification delivery result is inferred.',
                ),
              ],
            ),
    );
  }
}
