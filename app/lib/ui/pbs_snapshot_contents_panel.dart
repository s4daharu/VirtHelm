import 'package:flutter/material.dart';
import '../core/pbs_snapshot_contents.dart';

class PbsSnapshotContentsPanel extends StatelessWidget {
  const PbsSnapshotContentsPanel({super.key, required this.contents});
  final PbsSnapshotContents contents;
  @override
  Widget build(BuildContext context) {
    final items = contents.counts;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Reported contents',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          switch (contents.state) {
            PbsContentsState.notReported => const Text(
              'PBS did not report a file list for this snapshot.',
            ),
            PbsContentsState.unrecognized => const Text(
              'The reported file list could not be interpreted.',
            ),
            PbsContentsState.tooMany => const Text(
              'More than 128 entries were reported. No counts are shown.',
            ),
            PbsContentsState.reported
                when contents.recognized == 0 && contents.omitted == 0 =>
              const Text(
                'PBS returned an empty list. This does not establish that the backup is empty.',
              ),
            PbsContentsState.reported => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final entry in PbsContentKind.values)
                  if (items.containsKey(entry))
                    Text(
                      '${switch (entry) {
                        PbsContentKind.fixedIndex => 'Fixed indexes',
                        PbsContentKind.dynamicIndex => 'Dynamic indexes',
                        PbsContentKind.blob => 'Other blobs',
                        PbsContentKind.manifest => 'Manifest filename',
                        PbsContentKind.other => 'Other names',
                      }}: ${items[entry]}',
                    ),
                if (contents.recognized > 0)
                  Text(
                    'Entries with a reported size: ${contents.withSize} of ${contents.recognized}.',
                  ),
                if (contents.omitted > 0)
                  Text(
                    'Unusable or repeated entries omitted: ${contents.omitted}.',
                  ),
              ],
            ),
          },
          const Text(
            'File names stay private. VirtHelm does not open or verify files.',
          ),
        ],
      ),
    );
  }
}
