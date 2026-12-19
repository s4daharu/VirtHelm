import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/ha_status.dart';
import '../core/ha_guest_locations.dart';
import '../core/models.dart';
import 'components.dart';

/// Covers revoke a pair synchronously, including dialogs pushed and popped
/// within one frame. The ordinary HA list remains available on return.
class HaStatusRoute extends MaterialPageRoute<void> {
  HaStatusRoute({required super.builder});
  VoidCallback? _onCover;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) _onCover?.call();
    super.didChangeNext(nextRoute);
  }
}

class HaStatusPage extends StatefulWidget {
  const HaStatusPage({
    super.key,
    required this.controller,
    required this.session,
  });

  final AppController controller;
  final ClusterObservationSession session;

  @override
  State<HaStatusPage> createState() => _HaStatusPageState();
}

class _HaStatusPageState extends State<HaStatusPage>
    with WidgetsBindingObserver {
  HaStatusRoute? _route;
  bool _started = false;
  Inventory? _inventory;
  DateTime? _haReadAt;
  Timer? _pairExpiry;
  HaGuestLocations? _locations;
  bool _reviewing = false;
  HaLocationRelation? _filter;

  bool get _inForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  bool get _inventoryCurrent =>
      _current &&
      _inForeground &&
      _route?.isCurrent == true &&
      _inventory != null &&
      identical(
        widget.controller.haLocationInventory(widget.session),
        _inventory,
      );

  void _discardPair() {
    _pairExpiry?.cancel();
    _pairExpiry = null;
    _inventory = null;
    _haReadAt = null;
    _locations = null;
    _reviewing = false;
    _filter = null;
  }

  void _onCover() {
    _discardPair();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _inventory != null) {
      setState(_discardPair);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final owner = route is HaStatusRoute ? route : null;
    if (!identical(owner, _route)) {
      _route?._onCover = null;
      _discardPair();
      _route = owner;
      owner?._onCover = _onCover;
    }
    if (!_started) {
      _started = true;
      unawaited(_read());
    }
  }

  HaStatusObservation? _status;
  String? _error;
  bool _loading = false;
  bool _expired = false;

  bool get _current =>
      !_expired && widget.controller.haStatusSession == widget.session;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkSession);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant HaStatusPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedController = !identical(
      oldWidget.controller,
      widget.controller,
    );
    if (changedController) {
      oldWidget.controller.removeListener(_checkSession);
      widget.controller.addListener(_checkSession);
    }
    if (changedController || oldWidget.session != widget.session) {
      _expired = true;
      _discardPair();
      _status = null;
      _error = null;
      _loading = false;
    }
  }

  @override
  void dispose() {
    _route?._onCover = null;
    _discardPair();
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_checkSession);
    super.dispose();
  }

  void _checkSession() {
    if (_expired) return;
    if (_current) {
      if (_inventory != null && !_inventoryCurrent) setState(_discardPair);
      return;
    }
    setState(() {
      _discardPair();
      _expired = true;
      _status = null;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    if (!_current || _loading || !_inForeground || _route?.isCurrent == false) {
      return;
    }
    setState(() {
      _discardPair();
      _inventory = widget.controller.haLocationInventory(widget.session);
      if (!_inventoryCurrent) _inventory = null;
      _status = null;
      _error = null;
      _loading = true;
    });
    HaStatusObservation? response;
    String? message;
    try {
      response = await widget.controller.inspectHaStatus(widget.session);
    } on PveFailure catch (error) {
      message = error.status == 403
          ? 'This token cannot read HA status. Proxmox checks Sys.Audit on /.'
          : 'Could not read HA status from Proxmox.';
    } catch (_) {
      message = 'Could not read HA status from Proxmox.';
    }
    if (!mounted || !_current) return;
    setState(() {
      if (response != null && _inventoryCurrent) {
        final window = widget.controller.haLocationReadWindow(
          widget.session,
          _inventory!,
        );
        if (window != null) {
          _locations = HaGuestLocations.compare(response, _inventory!);
          if (_locations != null) {
            _haReadAt = window.now;
            _pairExpiry = Timer(window.remaining, () {
              if (mounted) setState(_discardPair);
            });
          }
        }
      }
      if (_locations == null) _discardPair();
      _status = response;
      _error =
          message ??
          (response == null ? 'No current observation is available.' : null);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _current ? _status : null;
    final locations = _inventoryCurrent ? _locations : null;
    final reviewing = locations != null && _reviewing;
    final rows = reviewing
        ? locations.rows
              .where((row) => _filter == null || row.relation == _filter)
              .toList(growable: false)
        : const <HaGuestLocation>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('HA status'),
        actions: [
          IconButton(
            tooltip: 'Reload HA status',
            onPressed: _current && !_loading ? () => unawaited(_read()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _read,
          child: CustomScrollView(
            key: const Key('ha-status-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeading(
                        title: 'High availability',
                        trailing: 'READ ONLY',
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Reported manager and guest states may be delayed. This view does not predict failover or confirm that maintenance is safe.',
                      ),
                      const SizedBox(height: 12),
                      if (!_current)
                        const MessageCard(
                          text:
                              'The connection changed. Reopen HA status from Cluster status.',
                        )
                      else if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading HA status',
                        )
                      else if (_error != null)
                        MessageCard(text: _error!)
                      else if (status != null) ...[
                        if (status.overLimit)
                          const MessageCard(
                            text:
                                'Too many HA entries to verify. No status shown.',
                          )
                        else if (status.entries.isEmpty)
                          const MessageCard(
                            text:
                                'No readable HA manager or guest entries were returned.',
                          )
                        else
                          Text('Readable HA entries: ${status.entries.length}'),
                        if (!status.overLimit &&
                            (status.truncated || status.omittedRows > 0))
                          const Text(
                            'Partial response. Some entries were ambiguous, unreadable or outside the display limit.',
                          ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          key: const Key('ha-location-review'),
                          onPressed: locations == null
                              ? null
                              : () {
                                  if (!mounted ||
                                      !_inventoryCurrent ||
                                      !identical(locations, _locations)) {
                                    return;
                                  }
                                  setState(() {
                                    _reviewing = !_reviewing;
                                    _filter = null;
                                  });
                                },
                          child: Text(
                            reviewing
                                ? 'Close location comparison'
                                : 'Compare reported guest locations',
                          ),
                        ),
                        if (locations == null)
                          const Text(
                            'Comparison needs a complete HA response and current inventory. Reload HA status after inventory is available.',
                          ),
                        if (reviewing) ...[
                          const SizedBox(height: 12),
                          const SectionHeading(
                            title: 'Reported guest locations',
                            trailing: 'READ ONLY',
                          ),
                          Text(
                            'Inventory read: ${_utc(_inventory!.fetchedAt)}',
                          ),
                          Text('HA read completed: ${_utc(_haReadAt!)}'),
                          const Text(
                            'These are separate observations, not proof of migration, failover, or current placement. Only reported HA service rows are compared; absent guests are not classified.',
                          ),
                          if (locations.rows.isEmpty)
                            const Text('No HA service rows to compare.')
                          else
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final filter in <HaLocationRelation?>[
                                  null,
                                  ...HaLocationRelation.values,
                                ])
                                  ChoiceChip(
                                    label: Text(
                                      '${_relation(filter)} (${filter == null ? locations.rows.length : locations.rows.where((r) => r.relation == filter).length})',
                                    ),
                                    selected: filter == _filter,
                                    onSelected: (_) {
                                      if (!mounted ||
                                          !_inventoryCurrent ||
                                          !_reviewing ||
                                          !identical(locations, _locations)) {
                                        return;
                                      }
                                      setState(() => _filter = filter);
                                    },
                                  ),
                              ],
                            ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              if (reviewing)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverList.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${row.sid} · ${_relation(row.relation)}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (row.relation == HaLocationRelation.unresolved)
                              const Text(
                                'No unique, comparable pair of node reports.',
                              )
                            else ...[
                              Text('HA service node: ${row.haNode}'),
                              Text('Inventory node: ${row.inventoryNode}'),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                )
              else if (status != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverList.builder(
                    itemCount: status.entries.length,
                    itemBuilder: (context, index) =>
                        _HaEntryCard(entry: status.entries[index]),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _utc(DateTime value) => value
    .toUtc()
    .toIso8601String()
    .replaceFirst('T', ' ')
    .replaceFirst('Z', ' UTC');
String _relation(HaLocationRelation? relation) => switch (relation) {
  null => 'All',
  HaLocationRelation.different => 'Different',
  HaLocationRelation.same => 'Same',
  HaLocationRelation.unresolved => 'Cannot compare',
};

class _HaEntryCard extends StatelessWidget {
  const _HaEntryCard({required this.entry});

  final HaStatusEntry entry;

  @override
  Widget build(BuildContext context) {
    final title = switch (entry.kind) {
      HaEntryKind.coordinator => 'Cluster HA coordinator',
      HaEntryKind.localManager => 'Node HA manager',
      HaEntryKind.fencing => 'Fencing',
      HaEntryKind.service =>
        entry.guest!.startsWith('vm:')
            ? 'VM ${entry.guest!.substring(3)}'
            : 'Container ${entry.guest!.substring(3)}',
    };
    final observed =
        entry.observedState?.replaceAll('_', ' ') ?? 'Not reported';
    final label = switch (entry.kind) {
      HaEntryKind.fencing => 'Reported fencing state',
      HaEntryKind.service => 'Reported manager state',
      _ => null,
    };
    final stamp = entry.timestamp
        ?.toIso8601String()
        .replaceFirst('T', ' ')
        .replaceFirst('.000Z', ' UTC');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (entry.node case final node?) Text('Reported node: $node'),
            if (label != null) Text('$label: $observed'),
            if (entry.kind == HaEntryKind.service)
              Text(
                'Requested state: ${entry.requestedState ?? 'Not reported'}',
              ),
            if (entry.kind == HaEntryKind.localManager) ...[
              Text(switch (entry.maintenanceRequested) {
                true => 'Manual maintenance requested',
                false => 'No manual maintenance request reported',
                null => 'Manual maintenance request not reported',
              }),
              if (entry.maintenanceQueued == true)
                const Text('Maintenance change queued'),
            ],
            if (stamp != null) Text('Server timestamp: $stamp'),
          ],
        ),
      ),
    );
  }
}
