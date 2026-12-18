import 'package:flutter/material.dart';

import '../core/pbs_snapshot_contents.dart';
import 'backup_ledger_row.dart';

enum PbsEncryptionFilter { all, encrypted, uncertain }

/// One opt-in view on the same already accepted snapshot observations.
class PbsEncryptionReviewPanel extends StatelessWidget {
  const PbsEncryptionReviewPanel({
    super.key,
    required this.open,
    required this.reportedEncrypted,
    required this.uncertain,
    required this.withheld,
    required this.partial,
    required this.filter,
    required this.onToggle,
    required this.onFilter,
  });

  final bool open;
  final int reportedEncrypted;
  final int uncertain;
  final int withheld;
  final bool partial;
  final PbsEncryptionFilter filter;
  final VoidCallback onToggle;
  final ValueChanged<PbsEncryptionFilter> onFilter;

  @override
  Widget build(BuildContext context) => BackupLedgerRow(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            key: const Key('pbs-open-encryption-review'),
            onPressed: onToggle,
            child: Text(
              open ? 'Close encryption review' : 'Review reported encryption',
            ),
          ),
        ),
        if (open) ...[
          const SizedBox(height: 6),
          Text(
            reportedEncrypted == 1
                ? '1 loaded snapshot reports encryption.'
                : '$reportedEncrypted loaded snapshots report encryption.',
          ),
          Text(
            uncertain == 1
                ? '1 loaded snapshot has uncertain entry evidence.'
                : '$uncertain loaded snapshots have uncertain entry evidence.',
          ),
          if (withheld > 0)
            Text(
              'Snapshots withheld from this review because of ambiguous or '
              'unusable timestamps: $withheld.',
            ),
          if (partial)
            const Text(
              'Partial snapshot list. Other snapshots may be missing.',
            ),
          const SizedBox(height: 6),
          const Text(
            'A snapshot can appear in both counts. This review does not establish '
            'that any snapshot is unencrypted or can be recovered.',
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final choice in PbsEncryptionFilter.values)
                ChoiceChip(
                  key: ValueKey('pbs-encryption-filter-${choice.name}'),
                  label: Text(switch (choice) {
                    PbsEncryptionFilter.all => 'All loaded dates',
                    PbsEncryptionFilter.encrypted => 'Encryption reported',
                    PbsEncryptionFilter.uncertain => 'Uncertain evidence',
                  }),
                  selected: filter == choice,
                  onSelected: (selected) {
                    if (selected) onFilter(choice);
                  },
                ),
            ],
          ),
        ],
      ],
    ),
  );
}

class PbsEncryptionReading extends StatelessWidget {
  const PbsEncryptionReading({super.key, required this.contents});

  final PbsSnapshotContents contents;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(6, 0, 6, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (contents.cryptModes.isEmpty)
          const Text('No usable entry modes reported.')
        else
          for (final mode in PbsCryptMode.values)
            if (contents.modeCount(mode) > 0)
              Text(
                '${switch (mode) {
                  PbsCryptMode.encrypted => 'Reported encrypted entries',
                  PbsCryptMode.signedOnly => 'Reported signed-only entries',
                  PbsCryptMode.neither => 'Entries explicitly reported as neither',
                  PbsCryptMode.notReported => 'Entries without a reported mode',
                  PbsCryptMode.unrecognized => 'Entries with an unrecognized mode',
                  PbsCryptMode.noUsableSize => 'Entries without a usable reported size',
                }}: ${contents.modeCount(mode)}',
              ),
        if (contents.encryptionUncertain)
          const Text('Some entry evidence is unavailable or uncertain.'),
      ],
    ),
  );
}
