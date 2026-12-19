import 'dart:async';

import 'package:flutter/material.dart';

import '../core/backup_job_guest_lists.dart';
import '../core/backup_schedule.dart';
import '../core/models.dart';

class BackupJobGuestListsPanel extends StatefulWidget {
  const BackupJobGuestListsPanel({
    super.key,
    required this.inventory,
    required this.isCurrent,
    required this.read,
  });

  final BackupScheduleInventory inventory;
  final bool Function() isCurrent;
  final Future<BackupScheduleCoverage?> Function(BackupSchedule job) read;

  @override
  State<BackupJobGuestListsPanel> createState() => _GuestListsState();
}

class _GuestListsState extends State<BackupJobGuestListsPanel> {
  static const _pageSize = 8;
  int _revision = 0, _page = 0;
  bool _open = false, _reading = false;
  BackupJobGuestRead? _a, _b;
  List<GuestListEntry>? _entries;
  String? _message;

  bool _current(int rev) => mounted && _revision == rev && widget.isCurrent();

  void _clear() {
    _revision++;
    _page = 0;
    _reading = false;
    _a = null;
    _b = null;
    _entries = null;
    _message = null;
  }

  Future<void> _read(int rev, BackupSchedule job) async {
    final roster = widget.inventory;
    if (!_current(rev) ||
        !_open ||
        _reading ||
        _b != null ||
        !BackupJobGuestLists.canChoose(roster) ||
        !roster.rows.contains(job) ||
        identical(job, _a?.job)) {
      return;
    }
    final previous = _a;
    final request = ++_revision;
    setState(() {
      _reading = true;
      _message = null;
    });
    BackupScheduleCoverage? read;
    String? error;
    try {
      read = await widget.read(job);
      if (read == null || !BackupJobGuestLists.usable(read)) {
        error = 'No complete, unambiguous guest list was available.';
      }
    } on PveFailure catch (failure) {
      error = switch (failure.status) {
        403 => 'Permission to read this job’s guest list was denied.',
        404 => 'This job was not found. Reload schedules to check the list.',
        _ => 'Could not read the selected job.',
      };
    } catch (_) {
      error = 'Could not read the selected job.';
    }
    if (!_current(request) || !identical(widget.inventory, roster)) return;
    final observation = read == null || error != null
        ? null
        : (job: job, acceptedAt: DateTime.now().toUtc(), coverage: read);
    final comparison = previous != null && observation != null
        ? BackupJobGuestLists.compare(roster, previous, observation)
        : null;
    setState(() {
      _revision++;
      _reading = false;
      _page = 0;
      if (observation == null || (previous != null && comparison == null)) {
        _clear();
        _message =
            '${error ?? 'The two observations could not be matched safely.'} Read both jobs again.';
      } else if (previous == null) {
        _a = observation;
      } else {
        _b = observation;
        _entries = comparison;
      }
    });
  }

  @override
  void didUpdateWidget(covariant BackupJobGuestListsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.inventory, widget.inventory)) {
      _clear();
      _open = false;
    }
  }

  String _stamp(BackupJobGuestRead read) => read.acceptedAt
      .toIso8601String()
      .replaceFirst('T', ' ')
      .replaceFirst('Z', '');

  @override
  Widget build(BuildContext context) {
    final rev = _revision;
    final a = _a, b = _b, entries = _entries;
    final jobs = widget.inventory.rows
        .where((j) => !identical(j, a?.job))
        .toList();
    final total = entries?.length ?? jobs.length;
    final start = _page * _pageSize;
    void move(int page) {
      if (!_current(rev) || _reading || page < 0 || page * _pageSize >= total) {
        return;
      }
      setState(() {
        _revision++;
        _page = page;
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton(
          onPressed: () {
            if (!_current(rev)) return;
            setState(() {
              _clear();
              _open = !_open;
            });
          },
          child: Text(_open ? 'Close guest comparison' : 'Compare guest lists'),
        ),
        if (_open) ...[
          Text(
            'Compare two backup jobs',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text(
            'Manually read the guest list for job A, then job B. The two reads are separate and filtered by your permissions. An ID in a list does not establish disk coverage, a successful backup or recoverability.',
          ),
          if (!BackupJobGuestLists.canChoose(widget.inventory))
            const Text(
              'Two distinct jobs from a complete, unambiguous schedule list are required.',
            )
          else ...[
            if (a != null) Text('A: ${a.job.id} · Read at ${_stamp(a)} UTC'),
            if (b != null) Text('B: ${b.job.id} · Read at ${_stamp(b)} UTC'),
            if (_message case final message?)
              Semantics(liveRegion: true, child: Text(message)),
            if (_reading)
              const Text('Reading the selected job…')
            else ...[
              if (entries == null) ...[
                Text(
                  a == null
                      ? 'Choose job A to read'
                      : 'Choose a different job for B',
                ),
                for (final j in jobs.skip(start).take(_pageSize))
                  OutlinedButton(
                    onPressed: () => unawaited(_read(rev, j)),
                    child: Text('Read ${a == null ? 'A' : 'B'}: ${j.id}'),
                  ),
              ] else ...[
                Text(
                  'Both lists: ${entries.where((e) => e.where == GuestListPresence.both).length} · A only: ${entries.where((e) => e.where == GuestListPresence.onlyA).length} · B only: ${entries.where((e) => e.where == GuestListPresence.onlyB).length}',
                ),
                const Text(
                  '“Only” refers to these two returned lists, not to other jobs or hidden guests.',
                ),
                if (entries.isEmpty)
                  const Text('Neither read returned any guest entries.'),
                for (final e in entries.skip(start).take(_pageSize))
                  Text(
                    '${e.kind == 'qemu' ? 'VM' : 'CT'} ${e.id} · ${switch (e.where) {
                      GuestListPresence.both => 'Both lists',
                      GuestListPresence.onlyA => 'List A only',
                      GuestListPresence.onlyB => 'List B only',
                    }}',
                  ),
              ],
              if (total > _pageSize)
                Wrap(
                  spacing: 8,
                  children: [
                    Text(
                      'Page ${_page + 1} of ${(total + _pageSize - 1) ~/ _pageSize}',
                    ),
                    if (_page > 0)
                      TextButton(
                        onPressed: () => move(_page - 1),
                        child: const Text('Previous page'),
                      ),
                    if (start + _pageSize < total)
                      TextButton(
                        onPressed: () => move(_page + 1),
                        child: const Text('Next page'),
                      ),
                  ],
                ),
              if (a != null)
                TextButton(
                  onPressed: () {
                    if (_current(rev)) setState(_clear);
                  },
                  child: const Text('Choose jobs again'),
                ),
            ],
          ],
        ],
      ],
    );
  }
}
