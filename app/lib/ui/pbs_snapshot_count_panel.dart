import 'package:flutter/material.dart';

import '../core/pbs_browser.dart' show PbsSnapshotCounts;

class PbsSnapshotCountPanel extends StatefulWidget {
  const PbsSnapshotCountPanel({
    required super.key,
    required this.counts,
    required this.isCurrent,
  });

  final PbsSnapshotCounts counts;
  final bool Function() isCurrent;

  @override
  State<PbsSnapshotCountPanel> createState() => _PbsSnapshotCountPanelState();
}

class _PbsSnapshotCountPanelState extends State<PbsSnapshotCountPanel>
    with AutomaticKeepAliveClientMixin {
  bool _expanded = false;
  int _revision = 0;

  @override
  bool get wantKeepAlive => _expanded;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final revision = _revision;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextButton(
          key: const Key('pbs-snapshot-counts-open'),
          onPressed: () {
            if (!mounted || _revision != revision || !widget.isCurrent()) {
              return;
            }
            setState(() {
              _revision++;
              _expanded = !_expanded;
            });
            updateKeepAlive();
          },
          child: Text(
            _expanded
                ? 'Close snapshot counts'
                : 'Compare reported snapshot counts',
          ),
        ),
        if (_expanded)
          Column(
            key: const Key('pbs-snapshot-counts-result'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Separate reads of this datastore, namespace and backup group.',
              ),
              Text('Group list reported: ${widget.counts.groupReported}'),
              Text('Snapshot rows returned: ${widget.counts.returnedRows}'),
              Text(
                widget.counts.groupReported == widget.counts.returnedRows
                    ? 'The reported counts match.'
                    : 'The reported counts differ.',
              ),
              const Text(
                'The snapshot count includes rows off page and ignores app filters. PBS permissions may limit what each read returns. These counts do not establish completeness or show that backups went missing.',
              ),
            ],
          ),
      ],
    );
  }
}
