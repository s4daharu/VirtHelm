import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/recovery_window.dart';
import '../core/restore_test_coverage.dart';
import 'components.dart';
import 'node_brief.dart';

/// Ephemeral subview on the maintenance route. Entering and paging are local:
/// only an explicit button requests the selected guest on the selected store.
class MaintenanceBackupFollowup extends StatefulWidget {
  const MaintenanceBackupFollowup({
    super.key,
    required this.controller,
    required this.source,
    required this.scan,
    required this.isCurrent,
    required this.back,
  });

  final AppController controller;
  final MaintenanceReviewScope source;
  final GuestBackupScanScope scan;
  final bool Function() isCurrent;
  final VoidCallback back;

  @override
  State<MaintenanceBackupFollowup> createState() => _FollowupState();
}

class _FollowupState extends State<MaintenanceBackupFollowup> {
  static const _pageSize = 6;
  int _offset = 0;
  int _epoch = 0;
  String? _reading;
  String? _report;

  String _stamp(DateTime t) =>
      '${t.toUtc().toIso8601String().substring(0, 19).replaceFirst('T', ' ')} UTC';

  bool _valid(int epoch) => mounted && epoch == _epoch && widget.isCurrent();

  Future<void> _read(String storage, int epoch) async {
    if (!_valid(epoch) ||
        _reading != null ||
        !widget.scan.eligibleStorageIds
            .skip(_offset)
            .take(_pageSize)
            .contains(storage)) {
      return;
    }
    final owner = widget.controller;
    final scope = widget.source;
    final conn = scope.session.connection;
    final guest = widget.scan.guest;
    if (owner.guestBackupArchiveSession(
          profileId: conn.profileId,
          generation: conn.generation,
          guest: guest,
          storage: storage,
        ) !=
        scope.session) {
      return;
    }
    final ticket = ++_epoch;
    setState(() {
      _reading = storage;
      _report = null;
    });
    String headline;
    try {
      final listing = await owner.inspectGuestBackupArchives(
        profileId: conn.profileId,
        generation: conn.generation,
        guest: guest,
        storage: storage,
      );
      if (!_valid(ticket)) return;
      final at = owner.maintenanceBackupReadTime(scope);
      if (at == null) return;
      if (listing == null || listing.storage != storage) {
        headline = 'The selected storage could not be checked.';
      } else {
        final exact = PveRecoveryWindowSource.supportsListing(listing)
            ? RestoreTestCoverage.fromListing(
                guest: guest,
                listing: listing,
                observedAt: at,
                reports: const {},
              )
            : null;
        if (exact == null) {
          headline =
              'Incomplete archive response. No newest date or absence can be established.';
        } else if (exact.newestAt case final date?) {
          headline = 'Most recent reported archive creation: ${_stamp(date)}.';
        } else {
          headline =
              'No matching archive returned by this storage for this guest.';
        }
      }
    } on PveFailure catch (error) {
      headline = error.status == 403
          ? 'Access denied. No archive conclusion is available.'
          : 'The selected storage could not be checked.';
    } catch (_) {
      headline = 'The selected storage could not be checked.';
    }
    if (!_valid(ticket)) return;
    final accepted = owner.maintenanceBackupReadTime(scope);
    if (accepted == null) return;
    setState(() {
      _reading = null;
      _report = '$storage · Response at ${_stamp(accepted)}\n$headline';
    });
  }

  void _page(int offset, int epoch) {
    if (!_valid(epoch) ||
        _reading != null ||
        offset < 0 ||
        offset >= widget.scan.eligibleStorageIds.length) {
      return;
    }
    setState(() {
      _epoch++;
      _offset = offset;
      _report = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final epoch = _epoch;
    final scan = widget.scan;
    final current = widget.isCurrent();
    final ids = scan.eligibleStorageIds;
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.back();
      },
      child: NodeBriefScaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: widget.back),
          title: const Text('Backup check'),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionHeading(
                  title: 'Pre-maintenance backup check',
                  trailing: 'READ ONLY',
                ),
                if (!current)
                  const Text(
                    'This observation expired. Return to the checklist.',
                  )
                else ...[
                  Text(
                    '${scan.guest.kind == 'qemu' ? 'VM' : 'Container'} ${scan.guest.vmid} on ${scan.guest.node}',
                  ),
                  const Text(
                    'Choose one storage to read the archives visible to this connection. This does not verify a backup, test a restore, or establish maintenance readiness.',
                  ),
                  if (scan.discoveryLimited)
                    const Text(
                      'Storage discovery is partial. Other locations may not be visible.',
                    ),
                  const SizedBox(height: 12),
                  if (_reading != null) Text('Reading $_reading…'),
                  if (_report case final result?) Text(result),
                  for (final id in ids.skip(_offset).take(_pageSize))
                    OutlinedButton(
                      key: ValueKey('maintenance-read-$id'),
                      onPressed: _reading != null
                          ? null
                          : () => _read(id, epoch),
                      child: Text('Read archives: $id'),
                    ),
                  if (ids.length > _pageSize)
                    Wrap(
                      children: [
                        TextButton(
                          onPressed: _offset == 0 || _reading != null
                              ? null
                              : () => _page(_offset - _pageSize, epoch),
                          child: const Text('Previous storage'),
                        ),
                        TextButton(
                          onPressed:
                              _offset + _pageSize >= ids.length ||
                                  _reading != null
                              ? null
                              : () => _page(_offset + _pageSize, epoch),
                          child: const Text('More storage'),
                        ),
                      ],
                    ),
                  const Text(
                    'Other storage has not been checked by this read. Returning to the checklist discards this result.',
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
