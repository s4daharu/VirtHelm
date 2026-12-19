import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/cluster_status.dart';
import '../core/ha_status.dart';
import '../core/maintenance_plan.dart';
import '../core/models.dart';
import '../core/node_replication_review.dart';
import 'components.dart';
import 'maintenance_backup_followup.dart';
import 'node_brief.dart';
import 'replication_configuration_page.dart';

typedef _Read<T> = ({T? value, String? issue, bool denied});

/// Full-screen navigation retires a comparison even if it covers this
/// route and returns in one frame. Any overlay retires an open backup check;
/// a checklist dropdown does not retire the worksheet comparison.
class NodeMaintenanceRoute extends MaterialPageRoute<void> {
  NodeMaintenanceRoute({required super.builder});

  ValueChanged<bool>? _onCover;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) _onCover?.call(nextRoute is PageRoute<dynamic>);
    super.didChangeNext(nextRoute);
  }
}

/// The exact Node detail screen that opened a maintenance review. Replacing
/// its connection or target must also retire already-pushed descendants.
final class MaintenanceReviewOwner extends ChangeNotifier {
  bool _current = true;
  bool get isCurrent => _current;

  @override
  void dispose() {
    _current = false;
    notifyListeners();
    super.dispose();
  }
}

class NodeMaintenancePage extends StatefulWidget {
  const NodeMaintenancePage({
    super.key,
    required this.controller,
    required this.scope,
    this.owner,
  });

  final MaintenanceReviewOwner? owner;
  final AppController controller;
  final MaintenanceReviewScope scope;

  @override
  State<NodeMaintenancePage> createState() => _NodeMaintenancePageState();
}

class _NodeMaintenancePageState extends State<NodeMaintenancePage> {
  _Read<ClusterStatusObservation>? _cluster;
  _Read<HaStatusObservation>? _ha;
  DateTime? _reviewedAt;
  bool _loading = false;
  bool _expired = false;
  int _evidenceRevision = 0;
  int _draftRevision = 0;
  final _drafts = <int, MaintenanceWorkloadDraft>{};
  GuestBackupScanScope? _backupFollowup;
  bool _worksheetOpen = false;
  bool _replicationOpen = false;
  MaintenanceWorkloadDraft? _worksheetGroup;
  NodeMaintenanceRoute? _route;
  MaintenanceWorksheetBaseline? _planA;
  MaintenanceWorksheetComparison? _comparison;
  int _comparisonEpoch = 0;
  final _scroll = ScrollController();

  bool get _current =>
      !_expired &&
      widget.owner?.isCurrent != false &&
      widget.controller.maintenanceReviewScope(widget.scope.node) ==
          widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_inventoryChanged);
    if (widget.owner?.isCurrent == true) widget.owner!.addListener(_sourceLost);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final owner = route is NodeMaintenanceRoute ? route : null;
    if (!identical(_route, owner)) {
      _route?._onCover = null;
      _route = owner;
      owner?._onCover = _coverComparison;
    }
  }

  @override
  void didUpdateWidget(covariant NodeMaintenancePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedController = !identical(
      oldWidget.controller,
      widget.controller,
    );
    if (changedController) {
      oldWidget.controller.removeListener(_inventoryChanged);
      widget.controller.addListener(_inventoryChanged);
    }
    final changedOwner = !identical(oldWidget.owner, widget.owner);
    if (changedOwner) {
      oldWidget.owner?.removeListener(_sourceLost);
      if (widget.owner?.isCurrent == true) {
        widget.owner!.addListener(_sourceLost);
      }
    }
    if (changedController || changedOwner || oldWidget.scope != widget.scope) {
      _expired = false;
      _discard();
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _route?._onCover = null;
    widget.owner?.removeListener(_sourceLost);
    widget.controller.removeListener(_inventoryChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _sourceLost() {
    if (!mounted || _expired) return;
    _expired = true;
    _discard();
    // The source may be updating or unmounting on another route.
    _scheduleRepaint();
  }

  void _coverComparison(bool pageCover) {
    if (pageCover) {
      _comparisonEpoch++;
      _clearComparison();
    }
    final hadFollowup = _backupFollowup != null;
    _backupFollowup = null;
    if (hadFollowup) _draftRevision++;
    if ((pageCover && _worksheetOpen) || hadFollowup) _scheduleRepaint();
  }

  void _scheduleRepaint() {
    // Route notifications and validity checks may occur during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _clearComparison() {
    _planA = null;
    _comparison = null;
  }

  void _discard() {
    _evidenceRevision++;
    _draftRevision++;
    _backupFollowup = null;
    _cluster = null;
    _ha = null;
    _reviewedAt = null;
    _loading = false;
    _drafts.clear();
    _worksheetOpen = false;
    _worksheetGroup = null;
    _clearComparison();
  }

  void _inventoryChanged() {
    if (_expired) return;
    if (_current) {
      final scan = _backupFollowup;
      if (scan != null) _backupCurrent(scan);
      return;
    }
    setState(() {
      _expired = true;
      _discard();
    });
  }

  Future<_Read<T>> _read<T>(Future<T?> Function() read) async {
    try {
      final value = await read();
      return (
        value: value,
        issue: value == null ? 'No current observation available.' : null,
        denied: false,
      );
    } on PveFailure catch (error) {
      return (
        value: null,
        denied: error.status == 403,
        issue: error.status == 403
            ? 'Access denied for this connection.'
            : 'Could not read this observation.',
      );
    } catch (_) {
      return (
        value: null,
        issue: 'Could not read this observation.',
        denied: false,
      );
    }
  }

  Future<void> _load() async {
    if (!_current || _loading) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final requestedAt = DateTime.now();
    final request = ++_evidenceRevision;
    final session = widget.scope.session;
    final controller = widget.controller;
    bool isCurrent() => mounted && _current && request == _evidenceRevision;
    setState(() {
      _loading = true;
      _worksheetOpen = false;
      _worksheetGroup = null;
      _clearComparison();
      _cluster = null;
      _ha = null;
      _reviewedAt = requestedAt;
      _draftRevision++;
      _drafts.updateAll(
        (_, value) => (nextStep: value.nextStep, destination: null),
      );
    });
    final cluster = _read(() => controller.inspectClusterStatus(session)).then((
      result,
    ) {
      if (isCurrent()) setState(() => _cluster = result);
    });
    final ha = _read(() => controller.inspectHaStatus(session)).then((result) {
      if (isCurrent()) setState(() => _ha = result);
    });
    await Future.wait([cluster, ha]);
    if (isCurrent()) setState(() => _loading = false);
  }

  String _utcStamp(DateTime time) =>
      '${time.toUtc().toIso8601String().substring(0, 19).replaceFirst('T', ' ')} UTC';

  Widget _card(String title, List<String> lines) => NodeBriefRow(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeading(title: title),
        for (final line in lines) ...[const SizedBox(height: 6), Text(line)],
      ],
    ),
  );

  List<String> _quorum() {
    final status = _cluster?.value;
    if (status == null) return [_cluster?.issue ?? 'Not read yet.'];
    if (status.overLimit) {
      return ['Too many cluster entries to verify membership or quorum.'];
    }
    final members = status.nodes.where(
      (entry) => entry.name == widget.scope.node,
    );
    final online = members.firstOrNull?.online;
    return [
      switch (status.quorum) {
        ClusterQuorumState.quorate => 'Server reports quorum.',
        ClusterQuorumState.notQuorate => 'Server reports no quorum.',
        ClusterQuorumState.notReported => 'Quorum not reported.',
        ClusterQuorumState.conflicting => 'Conflicting quorum records.',
      },
      if (members.isEmpty)
        'This node was not reported in readable membership.'
      else
        switch (online) {
          true => 'This node was reported online in membership.',
          false => 'This node was reported offline in membership.',
          null => 'This node’s membership state was not reported.',
        },
      if (status.incomplete) 'Membership evidence is partial.',
    ];
  }

  List<String> _maintenance() {
    final status = _ha?.value;
    if (status == null) return [_ha?.issue ?? 'Not read yet.'];
    if (status.overLimit) return ['Too many HA entries to verify.'];
    final local = status.entries
        .where(
          (entry) =>
              entry.kind == HaEntryKind.localManager &&
              entry.node == widget.scope.node,
        )
        .firstOrNull;
    String flag(bool? value) => switch (value) {
      true => 'Yes',
      false => 'No',
      null => 'Not reported',
    };
    return [
      if (local == null)
        'No readable local HA manager entry for this node.'
      else ...[
        'Maintenance requested: ${flag(local.maintenanceRequested)}',
        'Maintenance request queued: ${flag(local.maintenanceQueued)}',
      ],
      if (status.omittedRows > 0 || status.truncated) 'HA evidence is partial.',
      'These flags do not confirm that maintenance has started or ended.',
    ];
  }

  String _workloadHa(Guest guest) {
    final result = _ha;
    if (result == null) {
      return _loading ? 'HA evidence: reading.' : 'HA evidence: not read.';
    }
    final status = result.value;
    if (status == null) {
      return result.denied
          ? 'HA evidence: access denied.'
          : 'HA evidence: unavailable.';
    }
    if (status.overLimit || status.truncated || status.omittedRows != 0) {
      return 'HA evidence: incomplete or conflicting.';
    }
    final entry = MaintenancePlan.exactHaService(guest, status);
    if (entry == null) {
      return 'No exact local HA service reported; HA ownership is unknown.';
    }
    return 'HA service reported here: ${entry.observedState ?? 'state unknown'}.';
  }

  Widget _select<T extends Object>({
    required Key key,
    required String label,
    required T value,
    required List<T> choices,
    required String Function(T) text,
    required ValueChanged<T>? change,
  }) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: Semantics(
      label: label,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: key,
          value: value,
          itemHeight: null,
          isExpanded: true,
          items: [
            for (final choice in choices)
              DropdownMenuItem(value: choice, child: Text(text(choice))),
          ],
          onChanged: change == null
              ? null
              : (choice) {
                  if (choice != null && choice != value) change(choice);
                },
        ),
      ),
    ),
  );

  bool _backupCurrent(GuestBackupScanScope scan) {
    if (!mounted || !identical(_backupFollowup, scan)) return false;
    if (widget.controller.maintenanceBackupReadTime(widget.scope) != null &&
        _current &&
        !widget.controller.isGuestActionBlocked(scan.guest) &&
        ModalRoute.of(context)?.isCurrent == true &&
        widget.controller.isGuestBackupScanCurrent(scan)) {
      return true;
    }
    _backupFollowup = null;
    _draftRevision++;
    _scheduleRepaint();
    return false;
  }

  void _openBackup(Guest guest, int revision, int cover) {
    if (!mounted ||
        !_current ||
        _loading ||
        _worksheetOpen ||
        _backupFollowup != null ||
        revision != _draftRevision ||
        cover != _comparisonEpoch ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final owner = widget.controller;
    final scope = widget.scope;
    final conn = scope.session.connection;
    final scan =
        owner.maintenanceBackupReadTime(scope) == null ||
            !NodeReplicationReview.hasExactNode(scope.inventory, scope.node) ||
            scope.node.toLowerCase() == 'unknown' ||
            owner.isGuestActionBlocked(guest) ||
            guest.node != scope.node ||
            guest.isTemplate ||
            (!guest.isRunning && !guest.isStopped)
        ? null
        : owner.guestBackupScanScope(
            profileId: conn.profileId,
            generation: conn.generation,
            guest: guest,
          );
    if (scan == null || !identical(scan.guest, guest)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No current, unambiguous backup storage is available for this workload. Refresh the inventory before checking again.',
          ),
        ),
      );
      return;
    }
    setState(() {
      _backupFollowup = scan;
      _draftRevision++;
    });
  }

  Widget _workloadRow(
    BuildContext context,
    Guest guest,
    List<MaintenanceDestination> candidates,
    int revision,
  ) {
    final cover = _comparisonEpoch;
    final draft = _drafts[guest.vmid];
    final step = draft?.nextStep ?? MaintenanceNextStep.notRecorded;
    final target = candidates
        .where((candidate) => candidate.node.name == draft?.destination)
        .firstOrNull;
    void change(MaintenanceNextStep next, String? node) {
      if (!mounted || !context.mounted) return;
      if (!_current) {
        _inventoryChanged();
        return;
      }
      if (revision != _draftRevision ||
          ModalRoute.of(context)?.isCurrent != true ||
          (node != null && !candidates.any((row) => row.node.name == node))) {
        return;
      }
      setState(() {
        _draftRevision++;
        if (next == MaintenanceNextStep.notRecorded) {
          _drafts.remove(guest.vmid);
        } else {
          _drafts[guest.vmid] = (nextStep: next, destination: node);
        }
      });
    }

    return Card(
      child: ExpansionTile(
        key: PageStorageKey('maintenance-workload-${guest.vmid}'),
        title: Text(guest.name),
        subtitle: Text(
          '${guest.kind == 'qemu' ? 'VM' : 'Container'} ${guest.vmid}'
          ' • ${guest.isRunning
              ? 'Running'
              : guest.isStopped
              ? 'Stopped'
              : 'State unknown'}'
          '\n${step.label}${target == null ? '' : ' • ${target.node.name}'}',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _select<MaintenanceNextStep>(
            key: Key('maintenance-next-step-${guest.vmid}'),
            label: 'Next step',
            value: step,
            choices: MaintenanceNextStep.values,
            text: (choice) => choice.label,
            change: (choice) => change(choice, null),
          ),
          if (step == MaintenanceNextStep.verifyMigration) ...[
            const SizedBox(height: 8),
            _select<String>(
              key: Key('maintenance-destination-${guest.vmid}'),
              label: 'Destination to investigate',
              value: target?.node.name ?? '',
              choices: [
                '',
                for (final candidate in candidates) candidate.node.name,
              ],
              text: (choice) =>
                  choice.isEmpty ? 'No destination noted' : choice,
              change: candidates.isEmpty
                  ? null
                  : (choice) => change(step, choice.isEmpty ? null : choice),
            ),
            if (target != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(switch (target.reportedMemory) {
                  (:final used, :final total) =>
                    'Destination memory reported: ${formatBytes(used)} used '
                        'of ${formatBytes(total)}. This does not establish headroom.',
                  null => 'Destination memory: not reported.',
                }),
              ),
            if (candidates.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'No destination is reported online in both observations.',
                ),
              ),
          ],
          const SizedBox(height: 8),
          Text(_workloadHa(guest)),
          const Text('Per-workload permissions: not checked.'),
          if (guest.isRunning || guest.isStopped)
            OutlinedButton.icon(
              key: ValueKey('maintenance-followup-${guest.vmid}'),
              onPressed: _loading
                  ? null
                  : () => _openBackup(guest, revision, cover),
              icon: const Icon(Icons.archive_outlined),
              label: const Text('Check backup storage'),
            ),
        ],
      ),
    );
  }

  List<Widget> _checklist(BuildContext context) {
    final plan = MaintenancePlan.fromObservations(
      widget.scope.inventory,
      widget.scope.node,
      cluster: _cluster?.value,
    );
    final candidates = plan.destinations
        .where((entry) => entry.canNominate)
        .toList(growable: false);
    final unconfirmed = plan.destinations
        .where((entry) => entry.membership == MaintenanceMembership.unconfirmed)
        .length;
    final inventoryNotOnline = plan.destinations
        .where(
          (entry) =>
              entry.membership == MaintenanceMembership.inventoryNotOnline,
        )
        .length;
    final membershipNotOnline = plan.destinations
        .where(
          (entry) =>
              entry.membership == MaintenanceMembership.membershipNotOnline,
        )
        .length;
    final revision = _draftRevision;
    return [
      const SizedBox(height: 14),
      const SectionHeading(title: 'Workload checklist'),
      const SizedBox(height: 6),
      const Text(
        'Note a next step for each visible workload. Nothing here verifies '
        'migration, capacity, HA, permissions, or maintenance readiness.',
      ),
      const SizedBox(height: 8),
      Text(
        '${_drafts.length} of ${plan.workloads.length} workloads have a next step.',
      ),
      if (plan.unresolvedWorkloads > 0)
        Text(
          '${plan.unresolvedWorkloads} workload rows have unresolved identities.',
        ),
      if (plan.workloads.isEmpty)
        const Text(
          'No unambiguous workloads to plan here. This does not mean the node is evacuated.',
        ),
      if (plan.workloads.isNotEmpty)
        _card('Destination observations', [
          '${candidates.length} other nodes reported online by both inventory and membership.',
          if (inventoryNotOnline > 0)
            '$inventoryNotOnline not confirmed online in inventory.',
          if (membershipNotOnline > 0)
            '$membershipNotOnline reported offline in membership.',
          if (unconfirmed > 0)
            '$unconfirmed without exact current membership evidence.',
          if (plan.unresolvedNodes > 0)
            '${plan.unresolvedNodes} node rows have unresolved identities.',
          'Nomination is only a note, not a capacity check or placement recommendation.',
        ]),
      for (final guest in plan.workloads)
        _workloadRow(context, guest, candidates, revision),
      if (_drafts.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('maintenance-clear-checklist'),
            onPressed: () {
              if (!mounted || !context.mounted) return;
              if (!_current) {
                _inventoryChanged();
                return;
              }
              if (revision != _draftRevision ||
                  ModalRoute.of(context)?.isCurrent != true) {
                return;
              }
              setState(() {
                _draftRevision++;
                _drafts.clear();
              });
            },
            child: const Text('Clear checklist'),
          ),
        ),
      const Text(
        'Notes stay on this screen. Reloading evidence clears destination '
        'nominations; closing or expiring the review clears all notes.',
      ),
    ];
  }

  void _showWorksheet(
    int revision,
    bool open, [
    MaintenanceWorkloadDraft? group,
  ]) {
    if (!mounted ||
        revision != _draftRevision ||
        !_current ||
        _loading ||
        _comparison != null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() {
      _draftRevision++; // Old menu, group, and workload callbacks cannot revive.
      _worksheetOpen = open;
      _worksheetGroup = group;
    });
  }

  bool _canChangeComparison(int revision, int epoch) =>
      mounted &&
      revision == _draftRevision &&
      epoch == _comparisonEpoch &&
      _current &&
      !_loading &&
      _worksheetOpen &&
      _worksheetGroup == null &&
      ModalRoute.of(context)?.isCurrent == true;

  List<Widget> _planActions(MaintenancePlan plan, int revision) {
    final marked = _planA;
    final epoch = _comparisonEpoch;
    return [
      if (marked == null)
        OutlinedButton(
          key: const Key('maintenance-mark-plan-a'),
          onPressed: !plan.canCompareWorksheet || _drafts.isEmpty
              ? null
              : () {
                  if (!_canChangeComparison(revision, epoch) ||
                      _planA != null) {
                    return;
                  }
                  final baseline = MaintenanceWorksheetBaseline.capture(
                    plan,
                    _drafts,
                  );
                  if (baseline == null) return;
                  setState(() {
                    _draftRevision++;
                    _planA = baseline;
                  });
                },
          child: const Text('Mark current notes as Plan A'),
        )
      else ...[
        const Text(
          'Plan A is marked. Return to the checklist to edit Plan B, '
          'then compare the two.',
        ),
        OutlinedButton(
          key: const Key('maintenance-compare-plans'),
          onPressed: () {
            if (!_canChangeComparison(revision, epoch) ||
                _comparison != null ||
                !identical(_planA, marked)) {
              return;
            }
            final comparison = marked.compare(plan, _drafts);
            if (comparison == null) return;
            setState(() {
              _draftRevision++;
              _comparison = comparison;
            });
          },
          child: const Text('Compare plans'),
        ),
        TextButton(
          key: const Key('maintenance-discard-plan-a'),
          onPressed: () {
            if (!_canChangeComparison(revision, epoch) ||
                _comparison != null ||
                !identical(_planA, marked)) {
              return;
            }
            setState(() {
              _draftRevision++;
              _clearComparison();
            });
          },
          child: const Text('Discard Plan A'),
        ),
      ],
      if (!plan.canCompareWorksheet)
        const Text('This roster cannot be used for a plan comparison.'),
    ];
  }

  static String _noteLabel(MaintenanceWorksheetNote note) {
    if (note.nextStep != MaintenanceNextStep.verifyMigration) {
      return note.nextStep.label;
    }
    if (note.destination case final node?) return 'Nominated $node';
    return note.withdrawn
        ? 'Migration follow-up: destination not confirmed'
        : 'Migration follow-up: no destination noted';
  }

  Widget _comparePlans(MaintenanceWorksheetComparison review, int revision) {
    final epoch = _comparisonEpoch;
    void back() {
      if (!_canChangeComparison(revision, epoch) ||
          !identical(_comparison, review)) {
        return;
      }
      setState(() {
        _draftRevision++;
        _comparison = null;
      });
    }

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: NodeBriefScaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: back),
          title: const Text('Compare plans'),
        ),
        body: SafeArea(
          child: ListView.builder(
            key: const Key('maintenance-plan-comparison'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            itemCount: review.rows.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return _card('Local worksheet notes', [
                  '${review.rows.length} visible workloads on ${widget.scope.node}.',
                  '${review.changed} different · ${review.same} same recorded '
                      '· ${review.unrecorded} neither noted '
                      '· ${review.unresolved} with an incomplete nomination',
                  if (review.unresolvedWorkloads > 0)
                    '${review.unresolvedWorkloads} source workload rows excluded '
                        'because their identities are unresolved.',
                  'Plan A is the marked copy. Plan B is the current checklist.',
                  'Access can hide workloads. Notes do not check fit, capacity, '
                      'permissions, or whether a move can run.',
                ]);
              }
              final row = review.rows[index - 1];
              return KeyedSubtree(
                key: ValueKey('maintenance-plan-row-${row.guest.vmid}'),
                child: _card(row.guest.name, [
                  '${row.guest.kind == 'qemu' ? 'VM' : 'Container'} ${row.guest.vmid}'
                      ' · ${row.status.label}',
                  'Plan A: ${_noteLabel(row.before)}',
                  'Plan B: ${_noteLabel(row.after)}',
                ]),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _openReplication(
    AppController owner,
    MaintenanceReviewScope scope,
    int revision,
  ) async {
    if (!mounted ||
        _replicationOpen ||
        _worksheetOpen ||
        revision != _draftRevision ||
        !identical(owner, widget.controller) ||
        widget.scope != scope ||
        !_current ||
        owner.replicationConfigurationSession != scope.session ||
        !NodeReplicationReview.hasExactNode(scope.inventory, scope.node) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _replicationOpen = true;
    try {
      await Navigator.of(context).push<void>(
        ReplicationConfigurationRoute(
          builder: (_) => ReplicationConfigurationPage(
            controller: owner,
            session: scope.session,
            maintenanceScope: scope,
          ),
        ),
      );
    } finally {
      _replicationOpen = false;
      if (mounted) setState(() => _draftRevision++);
    }
  }

  Widget _worksheet(BuildContext context, int revision) {
    final plan = MaintenancePlan.fromObservations(
      widget.scope.inventory,
      widget.scope.node,
      cluster: _cluster?.value,
    );
    final groups = plan.worksheet(_drafts);
    final selected = groups
        .where((group) => group.key == _worksheetGroup)
        .firstOrNull;
    void back() => _showWorksheet(revision, selected != null);

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: NodeBriefScaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: back),
          title: const Text('Worksheet'),
        ),
        body: SafeArea(
          child: ListView.builder(
            key: ValueKey(('maintenance-worksheet', selected?.key)),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            itemCount: 1 + (selected?.guests.length ?? groups.length),
            itemBuilder: (context, index) {
              if (index == 0 && selected == null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _card('Destination worksheet', [
                      'Source: ${widget.scope.node}. ${plan.workloads.length} visible workloads with exact identities.',
                      if (plan.unresolvedWorkloads > 0)
                        '${plan.unresolvedWorkloads} source workload rows excluded because their identities are unresolved.',
                      'Manual follow-ups only. Access may hide workloads; this is not an evacuation, placement, or capacity check.',
                      if (groups.isEmpty)
                        'No exact visible workloads to group.',
                    ]),
                    ..._planActions(plan, revision),
                  ],
                );
              }
              if (index == 0 && selected != null) {
                return _card(selected.label, [
                  '${selected.guests.length} visible workloads in this group.',
                ]);
              }
              if (selected != null) {
                final guest = selected.guests[index - 1];
                return ListTile(
                  title: Text(guest.name),
                  subtitle: Text(
                    '${guest.kind == 'qemu' ? 'VM' : 'Container'} ${guest.vmid} · ${guest.isRunning
                        ? 'Running'
                        : guest.isStopped
                        ? 'Stopped'
                        : 'State unknown'}',
                  ),
                );
              }
              final group = groups[index - 1];
              return ListTile(
                key: ValueKey(
                  group.key.destination == null
                      ? 'worksheet-step-${group.key.nextStep.name}'
                      : 'worksheet-nominated-${group.key.destination}',
                ),
                title: Text(group.label),
                subtitle: Text('${group.guests.length} visible workloads'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _showWorksheet(revision, true, group.key),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final workload = _current
        ? widget.controller.maintenanceWorkloads(widget.scope)
        : null;
    final revision = _draftRevision;
    final owner = widget.controller;
    final scope = widget.scope;
    if (_backupFollowup case final scan? when workload != null) {
      return MaintenanceBackupFollowup(
        key: ObjectKey(scan),
        controller: owner,
        source: scope,
        scan: scan,
        isCurrent: () => _backupCurrent(scan),
        back: () {
          if (!mounted ||
              !identical(_backupFollowup, scan) ||
              ModalRoute.of(context)?.isCurrent != true) {
            return;
          }
          setState(() {
            _backupFollowup = null;
            _draftRevision++;
          });
        },
      );
    }
    if (_comparison case final review? when workload != null) {
      return _comparePlans(review, revision);
    }
    if (_worksheetOpen && workload != null) {
      return _worksheet(context, revision);
    }
    Future<void> reloadCurrent() async {
      if (!mounted ||
          _worksheetOpen ||
          revision != _draftRevision ||
          !_current ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      await _load();
    }

    return NodeBriefScaffold(
      appBar: AppBar(
        title: Text(
          MediaQuery.textScalerOf(context).scale(20) >= 30
              ? 'Maintenance'
              : 'Maintenance review',
        ),
        actions: [
          IconButton(
            tooltip: 'Open destination worksheet',
            onPressed: workload == null || _loading
                ? null
                : () => _showWorksheet(revision, true),
            icon: const Icon(Icons.view_list_outlined),
          ),
          IconButton(
            tooltip: 'Reload maintenance evidence',
            onPressed: _current && !_loading
                ? () => unawaited(reloadCurrent())
                : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: reloadCurrent,
          child: ListView(
            key: const Key('maintenance-review-list'),
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (workload == null)
                const MessageCard(
                  text:
                      'This review is no longer current. Return to the node '
                      'and reopen Maintenance review after inventory is ready.',
                )
              else ...[
                NodeBriefLeafMasthead(
                  name: widget.scope.node,
                  label: 'READ ONLY',
                ),
                const SizedBox(height: 8),
                const Text(
                  'This review does not establish maintenance readiness. '
                  'Check the effect on quorum, workload evacuation and '
                  'recovery in Proxmox before taking action.',
                ),
                const SizedBox(height: 12),
                _card('Visible workloads', [
                  'Running: ${workload.running} · Stopped: ${workload.stopped} '
                      '· Other or unknown: ${workload.other}',
                  'Inventory observed ${_utcStamp(workload.observedAt)}. '
                      'Templates are excluded; access may hide workloads.',
                ]),
                if (_reviewedAt case final time?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('Cluster and HA requested ${_utcStamp(time)}.'),
                  ),
                _card(
                  'Cluster quorum and membership',
                  _loading && _cluster == null
                      ? ['Reading cluster evidence…']
                      : _quorum(),
                ),
                _card(
                  'HA maintenance flags',
                  _loading && _ha == null
                      ? ['Reading HA evidence…']
                      : _maintenance(),
                ),
                if (owner.replicationConfigurationSession == scope.session &&
                    NodeReplicationReview.hasExactNode(
                      scope.inventory,
                      scope.node,
                    ))
                  OutlinedButton.icon(
                    key: const Key('open-node-replication'),
                    onPressed: () =>
                        unawaited(_openReplication(owner, scope, revision)),
                    icon: const Icon(Icons.account_tree_outlined),
                    label: const Text('Review replication dependencies'),
                  ),
                ..._checklist(context),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
