import 'package:flutter/material.dart';

import '../core/pbs_browser.dart' show PbsVerification;
import '../core/pbs_snapshot_comparison.dart';

/// In-page editor: pushing a date-picker route would retire the PBS session.
class PbsIncidentTimePanel extends StatefulWidget {
  const PbsIncidentTimePanel({
    required super.key,
    required this.window,
    required this.partial,
    required this.isCurrent,
  });

  final PbsSnapshotPairWindow window;
  final bool partial;
  final bool Function() isCurrent;

  @override
  State<PbsIncidentTimePanel> createState() => _PbsIncidentTimePanelState();
}

class _PbsIncidentTimePanelState extends State<PbsIncidentTimePanel>
    with AutomaticKeepAliveClientMixin {
  final _text = TextEditingController();
  bool _open = false;
  bool _invalid = false;
  PbsIncidentBounds? _bounds;

  @override
  bool get wantKeepAlive => _open;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _toggle() {
    if (!mounted || !widget.isCurrent()) return;
    setState(() {
      _open = !_open;
      _invalid = false;
      _bounds = null;
      _text.clear();
    });
    updateKeepAlive();
  }

  void _find() {
    if (!mounted || !_open || !widget.isCurrent()) return;
    final cutoff = parsePbsIncidentUtc(_text.text);
    FocusScope.of(context).unfocus();
    setState(() {
      _invalid = cutoff == null;
      _bounds = cutoff == null ? null : widget.window.aroundIncident(cutoff);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextButton(
          key: const Key('pbs-incident-open'),
          onPressed: _toggle,
          child: Text(
            _open
                ? 'Close incident-time lookup'
                : 'Find points around an incident',
          ),
        ),
        if (_open) ...[
          const Text(
            'Enter a UTC date and time, for example 2026-12-05 14:30. Seconds are optional. The search uses the loaded group, regardless of the list filters.',
          ),
          TextField(
            key: const Key('pbs-incident-time'),
            controller: _text,
            textDirection: TextDirection.ltr,
            maxLength: 64,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            onChanged: (_) {
              if (mounted &&
                  widget.isCurrent() &&
                  (_invalid || _bounds != null)) {
                setState(() {
                  _invalid = false;
                  _bounds = null;
                });
              }
            },
            onSubmitted: (_) => _find(),
            decoration: const InputDecoration(
              labelText: 'Incident time (UTC)',
              hintText: 'YYYY-MM-DD HH:MM[:SS]',
              counterText: '',
            ),
          ),
          if (_invalid)
            Semantics(
              liveRegion: true,
              child: const Text(
                'Enter a valid UTC date and time, for example 2026-12-05 14:30 or 2026-12-05 14:30:25.',
              ),
            ),
          OutlinedButton(
            key: const Key('pbs-incident-submit'),
            onPressed: _find,
            child: const Text('Find nearby points'),
          ),
          if (_bounds case final bounds?)
            Column(
              key: const Key('pbs-incident-result'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text('Incident: ${_utc(bounds.incident)}'),
                ),
                if (widget.partial)
                  const Text(
                    'The response was only partially available. Omitted points could be closer.',
                  ),
                const Text(
                  'Only timestamps reported in this loaded group are compared. A nearby point is not proof of a recoverable backup.',
                ),
                _side(
                  context,
                  'At or before',
                  bounds.atOrBefore,
                  bounds.incident,
                ),
                _side(context, 'Strictly after', bounds.after, bounds.incident),
              ],
            ),
        ],
      ],
    );
  }

  String _utc(DateTime d) =>
      "${d.toUtc().toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC";

  String _elapsed(Duration d) {
    if (d == Duration.zero) return 'At the incident time';
    final value = d.abs();
    final units = [
      if (value.inDays != 0) '${value.inDays}d',
      if (value.inHours % 24 != 0) '${value.inHours % 24}h',
      if (value.inMinutes % 60 != 0) '${value.inMinutes % 60}m',
      if (value.inSeconds % 60 != 0) '${value.inSeconds % 60}s',
    ];
    return "${units.join(' ')} ${d.isNegative ? 'before' : 'after'}";
  }

  Widget _side(
    BuildContext context,
    String heading,
    PbsIncidentSlot? slot,
    DateTime cutoff,
  ) {
    final point = slot?.snapshot;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(heading, style: Theme.of(context).textTheme.titleSmall),
          if (slot == null)
            const Text('No timestamp on this side in the loaded group.')
          else ...[
            Text(
              '${_utc(slot.time)} · ${_elapsed(slot.time.difference(cutoff))}',
            ),
            if (point == null)
              const Text('Disputed timestamp. Snapshot details withheld.')
            else ...[
              Text(
                'Reported verification: ${switch (point.verification) {
                  PbsVerification.passed => 'Passed',
                  PbsVerification.failed => 'Failed',
                  PbsVerification.notReported => 'Not reported',
                  PbsVerification.unrecognized => 'Unrecognized',
                }}',
              ),
              Text(
                'Reported protection: ${switch (point.protected) {
                  true => 'On',
                  false => 'Off',
                  null => 'Not reported',
                }}',
              ),
            ],
          ],
        ],
      ),
    );
  }
}
