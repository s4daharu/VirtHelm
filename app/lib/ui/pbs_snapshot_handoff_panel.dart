import 'package:flutter/material.dart';

class PbsSnapshotHandoffPanel extends StatefulWidget {
  const PbsSnapshotHandoffPanel({
    required super.key,
    required this.text,
    required this.isCurrent,
    required this.copyBusy,
    required this.copy,
  });

  final String text;
  final bool Function() isCurrent;
  final bool copyBusy;
  final Future<bool> Function() copy;

  @override
  State<PbsSnapshotHandoffPanel> createState() =>
      _PbsSnapshotHandoffPanelState();
}

class _PbsSnapshotHandoffPanelState extends State<PbsSnapshotHandoffPanel> {
  bool _expanded = false, _copying = false;
  int _revision = 0;
  String? _feedback;

  bool _live(int revision) =>
      mounted && revision == _revision && widget.isCurrent();

  Future<void> _copy(int revision) async {
    if (!_live(revision) || !_expanded || _copying || widget.copyBusy) return;
    setState(() {
      _copying = true;
      _feedback = null;
    });
    final success = await widget.copy();
    if (!mounted) return;
    setState(() {
      _copying = false;
      if (_live(revision) && _expanded) {
        _feedback = success ? 'Copied to clipboard.' : 'Clipboard copy failed.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final revision = _revision;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextButton(
          key: const Key('pbs-handoff-preview'),
          onPressed: () {
            if (!_live(revision)) return;
            setState(() {
              _revision++;
              _expanded = !_expanded;
              _feedback = null;
            });
          },
          child: Text(
            _expanded
                ? 'Close recovery-point handoff'
                : 'Prepare recovery-point handoff',
          ),
        ),
        if (_expanded) ...[
          const Text(
            'Review the exact text to copy. It omits identifying details. Your device may show or retain clipboard text.',
          ),
          const SizedBox(height: 8),
          Text(widget.text, key: const Key('pbs-handoff-text')),
          const SizedBox(height: 8),
          FilledButton.tonal(
            key: const Key('pbs-handoff-copy'),
            onPressed: _copying || widget.copyBusy
                ? null
                : () => _copy(revision),
            child: const Text('Copy handoff'),
          ),
          if (_feedback case final feedback?)
            Semantics(liveRegion: true, child: Text(feedback)),
        ],
      ],
    );
  }
}
