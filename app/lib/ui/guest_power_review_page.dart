import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/guest_list_filter.dart';
import '../core/guest_power_review_queue.dart';
import '../core/models.dart';
import 'components.dart';
import 'guest_page.dart';

String _findingLabel(GuestPowerReviewFinding finding) => switch (finding) {
  GuestPowerReviewFinding.expired => 'Blocked: review expired.',
  GuestPowerReviewFinding.ambiguousTarget =>
    'Blocked: target is not an unambiguous workload.',
  GuestPowerReviewFinding.unconfirmedNode =>
    'Blocked: node not confirmed online.',
  GuestPowerReviewFinding.unresolvedOperation =>
    'Blocked: earlier operation is pending or unresolved.',
  GuestPowerReviewFinding.unknownState => 'Blocked: guest state is unknown.',
  GuestPowerReviewFinding.incompatibleState =>
    'Blocked: reported state does not support this action.',
  GuestPowerReviewFinding.reportedMatch => 'Reported state matches.',
  GuestPowerReviewFinding.permissionIncomplete =>
    'Blocked: incomplete permission report.',
  GuestPowerReviewFinding.permissionMissing =>
    'Blocked: power permission not reported.',
  GuestPowerReviewFinding.readDenied => 'Blocked: Proxmox denied this check.',
  GuestPowerReviewFinding.readUnavailable =>
    'Blocked: could not read from Proxmox.',
  GuestPowerReviewFinding.liveStateUnknown => 'Blocked: current state unknown.',
  GuestPowerReviewFinding.stateChanged =>
    'State changed. Refresh the guest list before acting.',
  GuestPowerReviewFinding.checkedMatch =>
    'Power permission reported. State unchanged.',
};

/// Local review with an optional, read-only permission and status check.
class GuestPowerReviewPage extends StatefulWidget {
  const GuestPowerReviewPage({
    super.key,
    required this.controller,
    required this.profileId,
    required this.generation,
    required this.snapshot,
  });

  final AppController controller;
  final String profileId;
  final int generation;
  final Inventory snapshot;

  @override
  State<GuestPowerReviewPage> createState() => _GuestPowerReviewPageState();
}

class _GuestPowerReviewPageState extends State<GuestPowerReviewPage> {
  static const limit = GuestPowerReviewQueue.maxTargets;
  late final AppController _originalController;
  late final Inventory _originalSnapshot;
  late final String _originalProfile;
  late final int _originalGeneration;
  GuestPowerReviewQueue? _queue;
  final _selected = <Guest>{};
  late final _index = GuestListIndex(
    widget.snapshot.guests.where((guest) => !guest.isTemplate).toList(),
    isFavorite: (_) => false,
  );
  String _query = '';
  GuestAction _action = GuestAction.start;
  bool _review = false;
  bool _expired = false;
  bool _checking = false;
  int _attempt = 0;
  final _checks = <Guest, GuestPowerReviewFinding>{};

  bool get _sameRoute =>
      identical(widget.controller, _originalController) &&
      identical(widget.snapshot, _originalSnapshot) &&
      widget.profileId == _originalProfile &&
      widget.generation == _originalGeneration;

  bool get _valid =>
      !_expired &&
      _sameRoute &&
      identical(
        widget.snapshot,
        widget.controller.powerReviewInventory(
          profileId: widget.profileId,
          generation: widget.generation,
        ),
      );

  @override
  void initState() {
    super.initState();
    _originalController = widget.controller;
    _originalSnapshot = widget.snapshot;
    _originalProfile = widget.profileId;
    _originalGeneration = widget.generation;
    _expired = !_valid;
    _originalController.addListener(_observationChanged);
  }

  @override
  void didUpdateWidget(covariant GuestPowerReviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameRoute) _expireReview();
  }

  void _expireReview() {
    _expired = true;
    _selected.clear();
    _queue = null;
    _clearChecks();
  }

  void _observationChanged() {
    if (!_valid) {
      _expireReview();
    } else {
      _checks.removeWhere(
        (guest, _) => widget.controller.isGuestActionBlocked(guest),
      );
    }
    setState(() {});
  }

  @override
  void dispose() {
    _originalController.removeListener(_observationChanged);
    super.dispose();
  }

  GuestPowerReviewFinding _local(Guest guest) =>
      widget.controller.guestPowerReviewFinding(
        widget.snapshot,
        guest,
        _action,
        profileId: widget.profileId,
        generation: widget.generation,
      );

  void _clearChecks() {
    _attempt++;
    _checking = false;
    _checks.clear();
  }

  Future<void> _check() async {
    if (!_valid ||
        !_review ||
        _checking ||
        _queue != null ||
        !_onReviewRoute()) {
      return;
    }
    final route = ModalRoute.of(context);
    final attempt = ++_attempt;
    bool current() =>
        mounted &&
        _valid &&
        _review &&
        _queue == null &&
        attempt == _attempt &&
        route?.isCurrent != false;
    final targets = _selected.toList(growable: false);
    setState(() {
      _checking = true;
      _checks.clear();
    });
    try {
      for (final guest in targets) {
        if (!current()) return;
        if (_local(guest) != GuestPowerReviewFinding.reportedMatch) continue;
        final finding = await widget.controller.inspectGuestPower(
          widget.snapshot,
          guest,
          _action,
          profileId: widget.profileId,
          generation: widget.generation,
          stillReviewing: current,
        );
        if (!current()) return;
        if (_local(guest) == GuestPowerReviewFinding.reportedMatch) {
          setState(() => _checks[guest] = finding);
        }
      }
    } finally {
      if (mounted && _attempt == attempt) setState(() => _checking = false);
    }
  }

  GuestPowerReviewFinding _finding(Guest guest) {
    final local = _local(guest);
    return local == GuestPowerReviewFinding.reportedMatch
        ? _checks[guest] ?? local
        : local;
  }

  bool _ownsGuide(GuestPowerReviewQueue queue) =>
      mounted &&
      _valid &&
      _review &&
      queue.action == _action &&
      identical(_queue, queue);

  bool _onReviewRoute() => mounted && ModalRoute.of(context)?.isCurrent == true;

  void _startGuide(GuestPowerReviewQueue queue, int attempt) {
    if (!_onReviewRoute() ||
        !_valid ||
        !_review ||
        _checking ||
        _attempt != attempt ||
        _queue != null ||
        queue.action != _action ||
        queue.targets.length != _selected.length) {
      return;
    }
    final current = _selected.iterator;
    for (final guest in queue.targets) {
      if (!current.moveNext() || !identical(guest, current.current)) return;
    }
    setState(() {
      _attempt++;
      _queue = queue;
    });
  }

  void _recordDecision(
    GuestPowerReviewQueue queue,
    Guest guest,
    GuestPowerReviewDecision decision,
  ) {
    if (!_ownsGuide(queue) || !_onReviewRoute()) return;
    final updated = queue.record(
      currentSnapshot: widget.snapshot,
      guest: guest,
      finding: _finding(guest),
      decision: decision,
    );
    if (updated != null) setState(() => _queue = updated);
  }

  void _openGuidedGuest(GuestPowerReviewQueue queue, Guest guest) {
    bool canOpen() =>
        _ownsGuide(queue) &&
        identical(queue.current, guest) &&
        GuestPowerReviewQueue.canRecordReview(_finding(guest));
    if (!_onReviewRoute() || !canOpen()) return;
    final controller = widget.controller;
    final profile = widget.profileId;
    final generation = widget.generation;
    Widget? entry;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => entry ??= canOpen()
            ? GuestPage(
                controller: controller,
                guest: guest,
                profileId: profile,
                generation: generation,
              )
            : Scaffold(
                appBar: AppBar(title: const Text('Guest unavailable')),
                body: const Center(
                  child: Text(
                    'The original power review is no longer current.',
                  ),
                ),
              ),
      ),
    );
  }

  List<Widget> _guide(
    GuestPowerReviewQueue queue,
    Map<Guest, GuestPowerReviewFinding> findings,
  ) {
    final guest = queue.current;
    final finding = guest == null ? null : findings[guest];
    final canReview =
        finding != null && GuestPowerReviewQueue.canRecordReview(finding);
    return [
      Text('Reviewing: ${queue.action.label}'),
      Text('${queue.reviewed} reviewed · ${queue.deferred} deferred'),
      const SizedBox(height: 10),
      if (guest == null) ...[
        const SectionHeading(title: 'Review checklist finished'),
        const Text(
          'Only your review decisions were recorded. Power action execution '
          'was not tracked.',
        ),
        for (var index = 0; index < queue.targets.length; index++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${queue.targets[index].name} · '
              '${queue.decisions[index] == GuestPowerReviewDecision.reviewed ? 'Review recorded' : 'Deferred'}'
              '\n${_identity(queue.targets[index])}',
            ),
          ),
      ] else ...[
        SectionHeading(
          title: 'Workload ${queue.position + 1} of ${queue.targets.length}',
        ),
        const SizedBox(height: 6),
        Text(guest.name),
        Text(_identity(guest)),
        if (finding != null) Text(_findingLabel(finding)),
        const SizedBox(height: 8),
        Text(
          canReview
              ? 'A review is not authorization. Open the normal guest details '
                    'to use the separately guarded controls. If inventory '
                    'changes, this checklist expires.'
              : 'Resolve this finding separately or explicitly defer this '
                    'workload. No other workload opens automatically.',
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('guided-power-open'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: canReview ? () => _openGuidedGuest(queue, guest) : null,
          child: const Text('Open guest details'),
        ),
        FilledButton(
          key: const Key('guided-power-record'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: canReview
              ? () => _recordDecision(
                  queue,
                  guest,
                  GuestPowerReviewDecision.reviewed,
                )
              : null,
          child: const Text('Record review'),
        ),
        TextButton(
          key: const Key('guided-power-defer'),
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: () =>
              _recordDecision(queue, guest, GuestPowerReviewDecision.deferred),
          child: const Text('Defer workload'),
        ),
      ],
      const SizedBox(height: 8),
      TextButton(
        onPressed: () {
          if (!_ownsGuide(queue) || !_onReviewRoute()) return;
          setState(() => _queue = null);
        },
        child: const Text('End guided review'),
      ),
    ];
  }

  String _identity(Guest guest) =>
      '${guest.node} · ${guest.kind == 'qemu' ? 'VM' : 'Container'} ${guest.vmid}'
      ' · Reported ${guest.status}';

  @override
  Widget build(BuildContext context) {
    final valid = _valid;
    final queue = valid ? _queue : null;
    final attempt = _attempt;
    final availableQueue = valid && _review && queue == null
        ? GuestPowerReviewQueue.start(widget.snapshot, _action, _selected)
        : null;
    final local = <Guest, GuestPowerReviewFinding>{
      if (valid && _review)
        for (final guest in _selected) guest: _local(guest),
    };
    final eligible = local.values
        .where((f) => f == GuestPowerReviewFinding.reportedMatch)
        .length;
    final findings = {
      for (final entry in local.entries)
        entry.key: entry.value == GuestPowerReviewFinding.reportedMatch
            ? _checks[entry.key] ?? entry.value
            : entry.value,
    };
    bool blocked(Guest guest) =>
        findings[guest] != GuestPowerReviewFinding.reportedMatch &&
        findings[guest] != GuestPowerReviewFinding.checkedMatch;
    final blockers = findings.keys.where(blocked).toList();
    final matched = findings.values
        .where((f) => f == GuestPowerReviewFinding.checkedMatch)
        .length;
    final rows = valid && queue == null
        ? _review
              ? [
                  ...blockers,
                  for (final guest in _selected)
                    if (!blocked(guest)) guest,
                ]
              : _index.visible(sort: GuestSort.name, search: _query)
        : const <Guest>[];
    return Scaffold(
      appBar: AppBar(
        title: Text(
          queue != null && MediaQuery.textScalerOf(context).scale(20) < 30
              ? 'Guided power review'
              : _review
              ? 'Power review'
              : 'Review guest power',
        ),
      ),
      body: SafeArea(
        child: CustomScrollView(
          key: ValueKey((_review, queue?.position)),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!valid)
                      const MessageCard(
                        text:
                            'Review expired. Return to Guests and start a new review.',
                        tone: MessageTone.warning,
                      )
                    else ...[
                      SectionHeading(title: widget.controller.active!.name),
                      const Text('Read only. No power commands will be sent.'),
                      const SizedBox(height: 12),
                      if (queue != null)
                        ..._guide(queue, findings)
                      else if (_review) ...[
                        Text('${_action.label} · ${_selected.length} selected'),
                        if (_checks.isEmpty && !_checking) ...[
                          Text(
                            '${blockers.length} blocked · $eligible reported match${eligible == 1 ? '' : 'es'}',
                          ),
                          const Text('Permission and live status not checked.'),
                        ] else ...[
                          Text(
                            '${blockers.length} blocked · $matched matched both checks',
                          ),
                          if (_checking)
                            Text(
                              'Checking with Proxmox: ${_checks.length} of $eligible',
                            ),
                          const Text('A match does not authorize an action.'),
                        ],
                        Text('Inventory: ${widget.snapshot.fetchedAt.toUtc()}'),
                        if (eligible > 0) ...[
                          const Text(
                            'Check power permission and current state for matching guests only.',
                          ),
                          OutlinedButton(
                            onPressed: _checking ? null : _check,
                            child: Text(
                              _checks.isEmpty || _checking
                                  ? 'Check with Proxmox'
                                  : 'Check again',
                            ),
                          ),
                        ],
                        if (availableQueue != null)
                          FilledButton.tonal(
                            onPressed: _checking
                                ? null
                                : () => _startGuide(availableQueue, attempt),
                            child: const Text('Start guided review'),
                          )
                        else
                          const Text(
                            'Guided review needs exact workload identities. '
                            'Edit the selection to resolve ambiguity.',
                          ),
                        TextButton(
                          onPressed: () {
                            if (!_valid ||
                                !_review ||
                                _queue != null ||
                                !_onReviewRoute()) {
                              return;
                            }
                            setState(() {
                              _clearChecks();
                              _review = false;
                            });
                          },
                          child: const Text('Edit selection'),
                        ),
                      ] else ...[
                        DropdownButtonFormField<GuestAction>(
                          initialValue: _action,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Action to review',
                          ),
                          items: [
                            for (final action in GuestAction.values)
                              DropdownMenuItem(
                                value: action,
                                child: Text(action.label),
                              ),
                          ],
                          onChanged: (action) {
                            if (_valid &&
                                !_review &&
                                _onReviewRoute() &&
                                action != null) {
                              setState(() => _action = action);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          initialValue: _query,
                          onChanged: (value) {
                            if (_valid && !_review && _onReviewRoute()) {
                              setState(() => _query = value);
                            }
                          },
                          autocorrect: false,
                          enableSuggestions: false,
                          enableIMEPersonalizedLearning: false,
                          decoration: const InputDecoration(
                            labelText: 'Search review targets',
                            prefixIcon: Icon(Icons.search_rounded),
                          ),
                        ),
                        if (rows.isEmpty) const Text('No matching workloads.'),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              sliver: SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final guest = rows[index];
                  final selected = _selected.contains(guest);
                  return Card(
                    child: _review
                        ? ListTile(
                            title: Text(guest.name),
                            subtitle: Text(
                              '${_identity(guest)}\n'
                              '${_findingLabel(findings[guest]!)}',
                            ),
                          )
                        : CheckboxListTile(
                            title: Text(guest.name),
                            subtitle: Text(_identity(guest)),
                            value: selected,
                            onChanged: selected || _selected.length < limit
                                ? (value) {
                                    if (!_valid ||
                                        _review ||
                                        !_onReviewRoute()) {
                                      return;
                                    }
                                    setState(() {
                                      if (value == true &&
                                          _selected.length < limit) {
                                        _selected.add(guest);
                                      } else if (value == false) {
                                        _selected.remove(guest);
                                      }
                                    });
                                  }
                                : null,
                          ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: !valid || _review
          ? null
          : SafeArea(
              minimum: const EdgeInsets.all(12),
              child: FilledButton(
                onPressed: _selected.isEmpty
                    ? null
                    : () {
                        if (!_valid ||
                            _review ||
                            _selected.isEmpty ||
                            !_onReviewRoute()) {
                          return;
                        }
                        FocusScope.of(context).unfocus();
                        setState(() => _review = true);
                      },
                child: Text('Review (${_selected.length}/$limit)'),
              ),
            ),
    );
  }
}
