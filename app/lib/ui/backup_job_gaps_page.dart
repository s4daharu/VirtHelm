import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/backup_schedule.dart';
import '../core/models.dart';
import 'backup_ledger_row.dart';
import 'backup_report_archive_links.dart';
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
  BackupReportArchiveLinks? _archiveLinks;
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
      if (_archiveLinks?.isCurrent == false) {
        setState(() => _archiveLinks = null);
      }
      return;
    }
    setState(() {
      _invalidated = true;
      _report = null;
      _archiveLinks = null;
      _query = '';
      _error = null;
      _loading = false;
    });
  }

  Future<void> _read() async {
    if (!_current || _loading) return;
    final links = BackupReportArchiveLinks.capture(
      widget.controller,
      widget.session,
    );
    setState(() {
      _loading = true;
      _report = null;
      _archiveLinks = links;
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
      _archiveLinks =
          result != null &&
              !result.truncated &&
              result.skipped == 0 &&
              identical(_archiveLinks, links) &&
              links?.isCurrent == true
          ? links
          : null;
      _error =
          error ?? (result == null ? 'No current report is available.' : null);
      _loading = false;
    });
  }

  void _openBackupComparison(
    BackupReportArchiveLinks links,
    GuestBackupScanScope scope,
  ) {
    if (!mounted ||
        !_current ||
        !identical(_archiveLinks, links) ||
        !links.isCurrent ||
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
                      const BackupBriefLead(
                        icon: Icons.rule_outlined,
                        eyebrow: 'MEMBERSHIP / READ ONLY',
                        title: 'Guests outside jobs',
                        description:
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
                        if (report.scanLimited)
                          const MessageCard(
                            text:
                                'Backup membership list is too large to verify. No guests are shown.',
                          )
                        else if (report.truncated)
                          const MessageCard(
                            text:
                                'Only rows from the first ${BackupJobGapReport.maxGuests} returned entries can be shown.',
                          ),
                        if (report.skipped > 0)
                          MessageCard(
                            text:
                                '${report.skipped} duplicate or unreadable guest entries were omitted.',
                          ),
                        if (!report.scanLimited && report.guests.isEmpty)
                          MessageCard(
                            text: report.truncated || report.skipped > 0
                                ? 'No readable guests in this response.'
                                : 'No visible guests were reported outside configured jobs.',
                          )
                        else if (!report.scanLimited) ...[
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
                      final links = _archiveLinks;
                      final scope = links?.scopeFor(guest.kind, guest.vmid);
                      return BackupLedgerRow(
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
                              : () => _openBackupComparison(links!, scope),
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
