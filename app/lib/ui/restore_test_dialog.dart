import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/restore_test_record.dart';
import 'operation_review_dialog.dart';

String reportedRestoreTest(RestoreTestRecord report) =>
    'User-reported • ${report.day} UTC\n${report.outcome.label}';

String archiveTimestamp(DateTime created) =>
    '${created.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';

/// This edits a local report. It never starts a restore or a preflight.
class RestoreTestDialog extends StatefulWidget {
  const RestoreTestDialog({
    super.key,
    required this.archive,
    required this.connection,
    required this.initial,
    required this.changes,
    required this.isCurrent,
    required this.save,
  });

  final GuestBackupArchive archive;
  final String connection;
  final RestoreTestRecord? initial;
  final Listenable changes;
  final bool Function() isCurrent;
  final Future<void> Function(RestoreTestRecord?) save;

  @override
  State<RestoreTestDialog> createState() => _RestoreTestDialogState();
}

class _RestoreTestDialogState extends State<RestoreTestDialog> {
  late String _day = widget.initial?.day ?? '';
  late RestoreTestOutcome? _outcome = widget.initial?.outcome;
  bool _saving = false;
  bool _failed = false;
  bool _expired = false;

  Future<void> _submit(RestoreTestRecord? report) async {
    if (!mounted ||
        _saving ||
        _expired ||
        !widget.isCurrent() ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.save(report);
      if (!mounted ||
          _expired ||
          !widget.isCurrent() ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.changes,
    builder: (context, _) {
      if (!widget.isCurrent()) _expired = true;
      if (_expired) {
        return const OperationReviewExpired(
          reason: 'The guest or archive list changed. Reopen the archive.',
          dismissLabel: 'Close',
        );
      }
      final archive = widget.archive;
      final error = restoreTestDayError(_day, archive);
      final outcome = _outcome;
      return OperationReviewDialog(
        title: widget.initial == null
            ? 'Record restore test'
            : 'Edit restore test',
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('restore-test-save'),
            onPressed: _saving || error != null || outcome == null
                ? null
                : () => _submit((day: _day, outcome: outcome)),
            child: const Text('Save'),
          ),
        ],
        children: [
          const Text(
            'Report a test you performed elsewhere. VirtHelm does not run or verify it.',
          ),
          const SizedBox(height: 12),
          Text(widget.connection),
          Text(
            '${archive.kind.toUpperCase()} ${archive.vmid} on ${archive.node}',
          ),
          Text(archive.volid),
          Text('Created ${archiveTimestamp(archive.createdAt!)}'),
          const SizedBox(height: 16),
          const Text('Test date (UTC)'),
          TextFormField(
            key: const Key('restore-test-day'),
            initialValue: _day,
            enabled: !_saving,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            maxLength: 10,
            decoration: InputDecoration(
              hintText: 'YYYY-MM-DD',
              counterText: '',
              errorText: _day.isEmpty ? null : error,
              errorMaxLines: 5,
            ),
            onChanged: (text) => setState(() => _day = text),
          ),
          const SizedBox(height: 12),
          const Text('Your result'),
          RadioGroup<RestoreTestOutcome>(
            groupValue: outcome,
            onChanged: (value) => setState(() => _outcome = value),
            child: Column(
              children: [
                for (final value in RestoreTestOutcome.values)
                  RadioListTile<RestoreTestOutcome>(
                    contentPadding: EdgeInsets.zero,
                    value: value,
                    enabled: !_saving,
                    title: Text(value.label),
                  ),
              ],
            ),
          ),
          const Text(
            'Only on this device. This replaces any previous report for this archive. '
            'The last $maxRestoreTests edited reports per connection are kept.',
          ),
          if (widget.initial != null)
            TextButton(
              key: const Key('restore-test-clear'),
              onPressed: _saving ? null : () => _submit(null),
              child: const Text('Remove local report'),
            ),
          if (_failed)
            Semantics(
              liveRegion: true,
              child: Text(
                'Could not save on this device. Try again.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      );
    },
  );
}
