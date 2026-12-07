import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/backup_schedule.dart';
import '../core/models.dart';
import 'components.dart';
import 'guest_backup_overview_page.dart';

class BackupJobGapsPage extends StatefulWidget {
  const BackupJobGapsPage({
    super.key,
    required this.controller,
    required this.session,
  });

  final AppController controller;
  final BackupScheduleSession session;

  @override
  State<BackupJobGapsPage> createState() => _BackupJobGapsPageState();
}

class _BackupJobGapsPageState extends State<BackupJobGapsPage> {
  BackupJobGapReport? _report;
  Inventory? _linkedInventory;
  List<StoragePool>? _linkedStorages;
  Map<BackupJobGapGuest, Guest> _linkedGuests = const {};
  String _query = '';
  String? _error;
  bool _loading = false;
  bool _invalidated = false;

  bool get _current =>
      !_invalidated &&
      widget.controller.backupScheduleSession == widget.session;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkSession);
    unawaited(_read());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkSession);
    super.dispose();
  }

  void _checkSession() {
    if (_invalidated || !mounted) return;
    if (_current) {
      if (_linkedGuests.isNotEmpty && !_linksCurrent) {
        setState(_clearLinks);
      }
      return;
    }
    setState(() {
      _invalidated = true;
      _report = null;
      _clearLinks();
      _query = '';
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    if (!_current || _loading) return;
    final controller = widget.controller;
    final inventory =
        controller.isInventoryFresh &&
            !controller.refreshing &&
            controller.inventoryWarning == null
        ? controller.inventory
        : null;
    setState(() {
      _loading = true;
      _report = null;
      _clearLinks();
      _query = '';
      _error = null;
    });
    BackupJobGapReport? result;
    String? error;
    try {
      result = await widget.controller.inspectBackupJobGaps(widget.session);
    } on PveFailure catch (failure) {
      error = switch (failure.status) {
        403 => 'This token cannot read backup job membership.',
        404 => 'This Proxmox server did not return the job membership report.',
        _ => 'Could not read backup job membership from Proxmox.',
      };
    } catch (_) {
      error = 'Could not read backup job membership from Proxmox.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _report = result;
      _linkedGuests = _eligibleGuests(result, inventory);
      _linkedInventory = inventory;
      _linkedStorages = controller.storages;
      _error =
          error ?? (result == null ? 'No current report is available.' : null);
      _loading = false;
    });
  }

  void _clearLinks() {
    _linkedGuests = const {};
    _linkedInventory = null;
    _linkedStorages = null;
  }

  bool get _linksCurrent {
    final controller = widget.controller;
    return _current &&
        controller.isInventoryFresh &&
        !controller.refreshing &&
        identical(controller.inventory, _linkedInventory) &&
        identical(controller.storages, _linkedStorages);
  }

  Map<BackupJobGapGuest, Guest> _eligibleGuests(
    BackupJobGapReport? report,
    Inventory? inventory,
  ) {
    final controller = widget.controller;
    if (report == null ||
        report.truncated ||
        report.skipped != 0 ||
        inventory == null ||
        !identical(controller.inventory, inventory)) {
      return const {};
    }
    final byId = <int, Guest>{};
    final duplicateIds = <int>{};
    for (final guest in inventory.guests) {
      if (byId.containsKey(guest.vmid)) duplicateIds.add(guest.vmid);
      byId[guest.vmid] = guest;
    }
    return {
      for (final row in report.guests)
        if (!duplicateIds.contains(row.vmid))
          if (byId[row.vmid] case final guest? when guest.kind == row.kind)
            row: guest,
    };
  }

  GuestBackupScanScope? _scopeFor(BackupJobGapGuest row) {
    if (!_linksCurrent) return null;
    final guest = _linkedGuests[row];
    if (guest == null) return null;
    final connection = widget.session.connection;
    return widget.controller.guestBackupScanScope(
      profileId: connection.profileId,
      generation: connection.generation,
      guest: guest,
    );
  }

  void _openBackupComparison(
    BackupJobGapGuest row,
    GuestBackupScanScope scope,
  ) {
    if (!mounted ||
        !_linksCurrent ||
        !identical(_linkedGuests[row], scope.guest) ||
        !widget.controller.isGuestBackupScanCurrent(scope)) {
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GuestBackupOverviewPage(
          controller: widget.controller,
          scope: scope,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final report = current ? _report : null;
    final visible =
        report?.guests
            .where((guest) => guest.vmid.toString().contains(_query))
            .toList() ??
        const <BackupJobGapGuest>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Job gaps'),
        actions: [
          IconButton(
            tooltip: 'Reload job gaps',
            onPressed: current && !_loading ? () => unawaited(_read()) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _read,
          child: CustomScrollView(
            key: const Key('backup-job-gap-list'),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeading(
                        title: 'Guests outside jobs',
                        trailing: 'READ ONLY',
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Disabled jobs count. Only guests your token can audit are shown. '
                        'Archive status and job success are not checked.',
                      ),
                      const SizedBox(height: 12),
                      if (!current)
                        const MessageCard(
                          text:
                              'Reopen this report from Backup schedules to see current details.',
                        )
                      else if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading backup job membership',
                        )
                      else if (_error != null)
                        MessageCard(text: _error!)
                      else if (report != null) ...[
                        if (report.truncated)
                          const MessageCard(
                            text:
                                'Only the first ${BackupJobGapReport.maxGuests} rows returned by Proxmox were checked.',
                          ),
                        if (report.skipped > 0)
                          MessageCard(
                            text:
                                '${report.skipped} duplicate or unreadable guest entries were omitted.',
                          ),
                        if (report.guests.isEmpty)
                          MessageCard(
                            text: report.truncated || report.skipped > 0
                                ? 'No readable guests in this response.'
                                : 'No visible guests were reported outside configured jobs.',
                          )
                        else ...[
                          TextField(
                            key: const Key('filter-backup-gap-vmid'),
                            keyboardType: TextInputType.number,
                            maxLength: 9,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            onChanged: (value) =>
                                setState(() => _query = value),
                            decoration: const InputDecoration(
                              labelText: 'Filter by VMID',
                              prefixIcon: Icon(Icons.search_rounded),
                              counterText: '',
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Showing ${visible.length} of ${report.guests.length} reported guests',
                          ),
                          if (visible.isEmpty)
                            const MessageCard(
                              text:
                                  'No reported guests match this VMID filter.',
                            ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              if (visible.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final guest = visible[index];
                      final scope = _scopeFor(guest);
                      return Card(
                        child: ListTile(
                          title: Text(
                            '${guest.kind == 'qemu' ? 'VM' : 'Container'} ${guest.vmid}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          subtitle: scope == null
                              ? null
                              : const Text('Check visible backups'),
                          trailing: scope == null
                              ? null
                              : const Icon(Icons.chevron_right_rounded),
                          onTap: scope == null
                              ? null
                              : () => _openBackupComparison(guest, scope),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
