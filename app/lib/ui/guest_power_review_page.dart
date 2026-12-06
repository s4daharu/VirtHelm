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
};

/// Local planning only: no calls to a gateway or an operation entry point.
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
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_observationChanged);
    super.dispose();
  }

  String _identity(Guest guest) =>
      '${guest.node} · ${guest.kind == 'qemu' ? 'VM' : 'Container'} ${guest.vmid}'
      ' · Reported ${guest.status}';

  @override
  Widget build(BuildContext context) {
    final valid = _valid;
    final findings = <Guest, GuestPowerReviewFinding>{
      if (valid && _review)
        for (final guest in _selected)
          guest: widget.controller.guestPowerReviewFinding(
            widget.snapshot,
            guest,
            _action,
            profileId: widget.profileId,
            generation: widget.generation,
          ),
    };
    final blocked = findings.entries
        .where((entry) => entry.value != GuestPowerReviewFinding.reportedMatch)
        .map((entry) => entry.key)
        .toList();
    final matched = findings.length - blocked.length;
    final rows = valid
        ? _review
              ? [
                  ...blocked,
                  for (final entry in findings.entries)
                    if (entry.value == GuestPowerReviewFinding.reportedMatch)
                      entry.key,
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
                      const Text(
                        'Planning only. Nothing will be sent to the server.',
                      ),
                      const SizedBox(height: 12),
                      if (_review) ...[
                        Text('${_action.label} · ${_selected.length} selected'),
                        Text(
                          '${blocked.length} blocked · $matched reported match${matched == 1 ? '' : 'es'}',
                        ),
                        const Text('Permission and live status not checked.'),
                        Text('Observed ${widget.snapshot.fetchedAt.toUtc()}'),
                        TextButton(
                          onPressed: () {
                            if (_valid) setState(() => _review = false);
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
