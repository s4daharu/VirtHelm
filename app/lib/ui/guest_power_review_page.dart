import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/guest_list_filter.dart';
import '../core/models.dart';
import 'components.dart';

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
  static const limit = 10;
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

  bool get _valid =>
      !_expired &&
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
    _expired = !_valid;
    widget.controller.addListener(_observationChanged);
  }

  void _observationChanged() {
    if (!_valid) {
      _expired = true;
      _selected.clear();
      _clearChecks();
    } else {
      _checks.removeWhere(
        (guest, _) => widget.controller.isGuestActionBlocked(guest),
      );
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_observationChanged);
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
    if (!_valid || !_review || _checking) return;
    final route = ModalRoute.of(context);
    final attempt = ++_attempt;
    bool current() =>
        mounted &&
        _valid &&
        _review &&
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

  String _identity(Guest guest) =>
      '${guest.node} · ${guest.kind == 'qemu' ? 'VM' : 'Container'} ${guest.vmid}'
      ' · Reported ${guest.status}';

  @override
  Widget build(BuildContext context) {
    final valid = _valid;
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
    final rows = valid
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
        title: Text(_review ? 'Power review' : 'Review guest power'),
      ),
      body: SafeArea(
        child: CustomScrollView(
          key: ValueKey(_review),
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
                      if (_review) ...[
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
                        TextButton(
                          onPressed: () {
                            if (!_valid) return;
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
                            if (_valid && action != null) {
                              setState(() => _action = action);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          initialValue: _query,
                          onChanged: (value) => setState(() => _query = value),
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
                                    if (!_valid) return;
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
                        if (!_valid || _selected.isEmpty) return;
                        FocusScope.of(context).unfocus();
                        setState(() => _review = true);
                      },
                child: Text('Review (${_selected.length}/$limit)'),
              ),
            ),
    );
  }
}
