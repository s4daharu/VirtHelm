import 'package:flutter/material.dart';

import '../core/pbs_snapshot_days.dart';

/// Inline controls: an overlay route would correctly retire the PBS receipt.
class PbsSnapshotDaysPanel extends StatefulWidget {
  const PbsSnapshotDaysPanel({
    required super.key,
    required this.index,
    required this.isCurrent,
  });

  final PbsSnapshotDayIndex? index;
  final bool Function() isCurrent;

  @override
  State<PbsSnapshotDaysPanel> createState() => _PbsSnapshotDaysPanelState();
}

class _PbsSnapshotDaysPanelState extends State<PbsSnapshotDaysPanel>
    with AutomaticKeepAliveClientMixin {
  static const _page = 20;
  final _input = TextEditingController();
  List<PbsSnapshotDay>? _week;
  bool _open = false, _invalid = false;
  int? _selected;
  int _limit = _page, _revision = 0;

  @override
  bool get wantKeepAlive => _open;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  bool _live(int revision) =>
      mounted && revision == _revision && widget.isCurrent();

  void _resetWeek() {
    _week = null;
    _selected = null;
    _invalid = false;
    _limit = _page;
    _revision++;
  }

  void _submit(int revision) {
    if (!_live(revision) || !_open || widget.index == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _resetWeek();
      _week = widget.index!.weekStarting(_input.text);
      _invalid = _week == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final revision = _revision;
    final week = _week;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextButton(
          key: const Key('pbs-days-open'),
          onPressed: () {
            if (!_live(revision)) return;
            setState(() {
              _open = !_open;
              _resetWeek();
              _input.text = _open ? (widget.index?.suggestedStart ?? '') : '';
            });
            updateKeepAlive();
          },
          child: Text(_open ? 'Close day index' : 'Browse by UTC day'),
        ),
        if (_open && widget.index == null)
          const Text(
            key: Key('pbs-days-withheld'),
            'Daily counts withheld: the loaded snapshot list is incomplete or ambiguous.',
          )
        else if (_open) ...[
          const Text(
            'Show seven UTC dates from this group’s loaded response, regardless of list filters. Zero means no point with that date was in this response, not a missed backup.',
          ),
          TextField(
            key: const Key('pbs-days-start'),
            controller: _input,
            textDirection: TextDirection.ltr,
            maxLength: 64,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (!_live(revision) || !_open) return;
              if (_week != null || _invalid) setState(_resetWeek);
            },
            onSubmitted: (_) => _submit(revision),
            decoration: const InputDecoration(
              labelText: 'First UTC date',
              hintText: 'YYYY-MM-DD',
              counterText: '',
            ),
          ),
          if (_invalid)
            Semantics(
              liveRegion: true,
              child: const Text(
                'Enter a valid start date from 1970-01-01 through 9999-12-25.',
              ),
            ),
          OutlinedButton(
            key: const Key('pbs-days-submit'),
            onPressed: () => _submit(revision),
            child: const Text('Show seven days'),
          ),
          if (week != null)
            Column(
              key: const Key('pbs-days-week'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, day) in week.indexed) ...[
                  if (day.times.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        '${PbsSnapshotDayIndex.formatDay(day.date)} · 0 reported points',
                      ),
                    )
                  else
                    Semantics(
                      selected: _selected == i,
                      child: TextButton(
                        key: ValueKey('pbs-days-day-$i'),
                        onPressed: () {
                          if (!_live(revision) || !identical(_week, week)) {
                            return;
                          }
                          setState(() {
                            _revision++;
                            _selected = _selected == i ? null : i;
                            _limit = _page;
                          });
                        },
                        child: Text(
                          '${PbsSnapshotDayIndex.formatDay(day.date)} · ${day.times.length} reported ${day.times.length == 1 ? 'point' : 'points'}',
                        ),
                      ),
                    ),
                  if (_selected == i) ...[
                    for (final time in day.times.take(_limit))
                      Text('${time.toIso8601String().substring(11, 19)} UTC'),
                    if (_limit < day.times.length)
                      TextButton(
                        key: const Key('pbs-days-more'),
                        onPressed: () {
                          if (!_live(revision) ||
                              !identical(_week, week) ||
                              _selected != i) {
                            return;
                          }
                          setState(() {
                            _limit += _page;
                            _revision++;
                          });
                        },
                        child: const Text('Show more times'),
                      ),
                  ],
                ],
              ],
            ),
        ],
      ],
    );
  }
}
