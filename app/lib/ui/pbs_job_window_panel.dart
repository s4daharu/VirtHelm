import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/pbs_job_window.dart';

/// Keep this inline: covering the secure browser route retires its session.
class PbsJobWindowPanel extends StatefulWidget {
  const PbsJobWindowPanel({
    required super.key,
    required this.source,
    required this.family,
    required this.store,
    required this.isPrune,
    required this.isCurrent,
  });
  final PbsJobWindowSource source;
  final String family, store;
  final bool isPrune;
  final bool Function() isCurrent;

  @override
  State<PbsJobWindowPanel> createState() => _PbsJobWindowPanelState();
}

class _PbsJobWindowPanelState extends State<PbsJobWindowPanel>
    with AutomaticKeepAliveClientMixin {
  final _start = TextEditingController(), _end = TextEditingController();
  bool _open = false, _invalid = false;
  int _epoch = 0, _offset = 0;
  PbsJobWindowResult? _result;
  static const _page = 12;

  @override
  bool get wantKeepAlive => _open;
  bool _current(int epoch) => mounted && _epoch == epoch && widget.isCurrent();
  void _toggle(int epoch) {
    if (!_current(epoch)) return;
    setState(() {
      _epoch++;
      _open = !_open;
      _result = null;
      _invalid = false;
      _offset = 0;
      _start.clear();
      _end.clear();
    });
    updateKeepAlive();
  }

  void _compare(int epoch) {
    if (!_current(epoch) || !_open) return;
    final result = widget.source.compare(_start.text, _end.text);
    FocusScope.of(context).unfocus();
    setState(() {
      _result = result;
      _invalid = result == null;
      _offset = 0;
    });
  }

  void _pageTo(
    int epoch,
    PbsJobWindowResult displayed,
    int expectedOffset,
    int target,
  ) {
    if (!_current(epoch) ||
        !_open ||
        !identical(_result, displayed) ||
        _offset != expectedOffset ||
        target < 0 ||
        target >= displayed.matches.length) {
      return;
    }
    setState(() => _offset = target);
  }

  String _utc(DateTime value) =>
      '${value.toIso8601String().split('.').first.replaceFirst('T', ' ')} UTC';
  Widget _field(String name, TextEditingController controller, int epoch) =>
      TextField(
        key: Key('pbs-window-${name.toLowerCase()}'),
        controller: controller,
        textDirection: TextDirection.ltr,
        textInputAction: name == 'End'
            ? TextInputAction.done
            : TextInputAction.next,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        keyboardType: TextInputType.text,
        inputFormatters: [
          TextInputFormatter.withFunction(
            (old, next) =>
                next.text.length <= 64 ? next : TextEditingValue.empty,
          ),
        ],
        decoration: InputDecoration(
          labelText: '$name (UTC)',
          hintText: 'YYYY-MM-DD HH:MM[:SS]',
        ),
        onChanged: (_) {
          if (_current(epoch) && (_invalid || _result != null)) {
            setState(() {
              _invalid = false;
              _result = null;
              _offset = 0;
            });
          }
        },
        onSubmitted: name == 'End' ? (_) => _compare(epoch) : null,
      );

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final epoch = _epoch;
    final result = _result;
    final offset = _offset;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextButton(
          key: const Key('pbs-window-open'),
          onPressed: () => _toggle(epoch),
          child: Text(
            _open
                ? 'Close maintenance-window review'
                : 'Review maintenance window',
          ),
        ),
        if (_open) ...[
          Text('${widget.family} · ${widget.store}'),
          Text(
            'Job list received: ${_utc(widget.source.acceptedAt)}. Compare the next time reported for each loaded job, regardless of search, outcome filter or list page.',
          ),
          const Text(
            'Enter UTC start and end times, up to seven days apart. Include the start; exclude the end. Seconds are optional.',
          ),
          _field('Start', _start, epoch),
          _field('End', _end, epoch),
          OutlinedButton(
            key: const Key('pbs-window-compare'),
            onPressed: () => _compare(epoch),
            child: const Text('Compare reported times'),
          ),
          if (_invalid)
            Semantics(
              liveRegion: true,
              child: const Text(
                'Enter valid UTC times after the Unix epoch. End must be later than start and no more than seven days after it.',
              ),
            ),
          if (result != null)
            Column(
              key: const Key('pbs-window-result'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'From ${_utc(result.start)} (inclusive) to ${_utc(result.end)} (exclusive)',
                ),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    'Reported next times inside: ${result.matches.length}',
                  ),
                ),
                Text(
                  'Outside: ${result.outside} · No usable next time: ${result.missing}',
                ),
                if (widget.isPrune)
                  Text(
                    'Disabled: ${result.disabled} · Scheduling unconfirmed: ${result.unconfirmed}',
                  ),
                if (widget.source.omitted)
                  const Text(
                    'Some rows were omitted. Counts cover only the usable rows from this read.',
                  ),
                const Text(
                  'Only this datastore, job type and visible permissions are represented. PBS may have changed since the read. A single next time does not predict repeats, actual starts, job duration or a free maintenance window.',
                ),
                if (result.matches.length > _page)
                  Text(
                    'Showing ${_offset + 1}–${(_offset + _page).clamp(0, result.matches.length)} of ${result.matches.length}',
                  ),
                for (final match in result.matches.skip(_offset).take(_page))
                  Text(
                    '${match.id} · ${_utc(match.time)} · ${match.time.isAfter(widget.source.acceptedAt) ? 'Later than the read' : 'Already due at the read; execution not confirmed'}',
                  ),
                if (_offset > 0)
                  TextButton(
                    onPressed: () =>
                        _pageTo(epoch, result, offset, offset - _page),
                    child: const Text('Previous times'),
                  ),
                if (_offset + _page < result.matches.length)
                  TextButton(
                    onPressed: () =>
                        _pageTo(epoch, result, offset, offset + _page),
                    child: const Text('Next times'),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}
