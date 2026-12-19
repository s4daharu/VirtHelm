import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/task_log_find.dart';
import 'theme.dart';
import 'watch_brief_theme.dart';

/// The source revokes this on a new read/owner/session. A second route above
/// the review also revokes it, even when pushed and popped in the same frame.
final class TaskLogFindLease extends ChangeNotifier {
  TaskLogFindLease(this._page, this._ownerCurrent);
  TaskLogFindPage? _page;
  bool Function()? _ownerCurrent;
  bool _disposed = false;
  TaskLogFindPage? get current =>
      _page != null && _ownerCurrent?.call() == true ? _page : null;

  void retire() {
    if (_page == null) return;
    _page = null;
    _ownerCurrent = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    _ownerCurrent = null;
    _page = null;
    super.dispose();
  }
}

void openTaskLogFind(BuildContext context, TaskLogFindLease lease) {
  Navigator.of(context).push<void>(_FindRoute(lease));
}

final class _FindRoute extends MaterialPageRoute<void> {
  _FindRoute(this.lease) : super(builder: (_) => _FindPage(lease));
  final TaskLogFindLease lease;
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) lease.retire();
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    lease.dispose();
    super.dispose();
  }
}

class _FindPage extends StatelessWidget {
  const _FindPage(this.lease);
  final TaskLogFindLease lease;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: lease,
    builder: (context, _) {
      final route = ModalRoute.of(context);
      final page = route?.isCurrent == true ? lease.current : null;
      return WatchBriefTheme(
        child: Scaffold(
          appBar: AppBar(title: const Text('Find in log')),
          body: page == null
              ? const EmptyState(
                  icon: Icons.link_off_rounded,
                  title: 'Log search expired.',
                  body:
                      'Go back and reopen Find from the current task log page.',
                )
              : _SearchBody(
                  page: page,
                  maySearch: () =>
                      route?.isCurrent == true &&
                      identical(lease.current, page),
                ),
        ),
      );
    },
  );
}

class _SearchBody extends StatefulWidget {
  const _SearchBody({required this.page, required this.maySearch});
  final TaskLogFindPage page;
  final bool Function() maySearch;
  @override
  State<_SearchBody> createState() => _SearchBodyState();
}

class _SearchBodyState extends State<_SearchBody> {
  final _input = TextEditingController();
  var _matches = <int>[];
  var _selected = 0;
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _query(String text) {
    if (!mounted || !widget.maySearch()) return;
    setState(() {
      _matches = widget.page.matching(text);
      _selected = 0;
    });
  }

  void _move(int delta) {
    final next = _selected + delta;
    if (!mounted ||
        !widget.maySearch() ||
        next < 0 ||
        next >= _matches.length) {
      return;
    }
    setState(() => _selected = next);
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final index = _matches.isEmpty ? null : _matches[_selected];
    final theme = Theme.of(context);
    return SingleChildScrollView(
      key: const Key('task-log-find-scroll'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (page.rows.isEmpty)
            const Text('No reliable lines to search on this loaded page.')
          else ...[
            TextField(
              key: const Key('task-log-find-input'),
              controller: _input,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              inputFormatters: [
                TextInputFormatter.withFunction(
                  (old, next) =>
                      TaskLogFindPage.acceptsQuery(next.text) ? next : old,
                ),
              ],
              decoration: const InputDecoration(
                labelText: 'Find literal text',
                helperText: 'Case-sensitive. Up to 256 UTF-16 units.',
                helperMaxLines: 3,
              ),
              onChanged: _query,
            ),
            const SizedBox(height: 12),
            const Text(
              'Only this loaded page is searched. Match exact text, including case.',
            ),
            if (page.partial)
              const Text(
                'Partial page: omitted, invalid or shortened text is not searchable.',
              ),
            if (page.atVisitLimit)
              const Text(
                'This is the last page allowed in this visit, not necessarily the end of the log.',
              ),
            const SizedBox(height: 12),
            if (_input.text.isNotEmpty)
              Semantics(
                liveRegion: true,
                child: Text(
                  index == null
                      ? (page.partial
                            ? 'No match in the searchable text on this partial page.'
                            : 'No match on this loaded page.')
                      : 'Matching line ${_selected + 1} of ${_matches.length}',
                ),
              ),
            if (index != null) ...[
              Wrap(
                children: [
                  IconButton(
                    tooltip: 'Previous matching line',
                    onPressed: _selected > 0 ? () => _move(-1) : null,
                    icon: const Icon(Icons.arrow_upward),
                  ),
                  IconButton(
                    tooltip: 'Next matching line',
                    onPressed: _selected + 1 < _matches.length
                        ? () => _move(1)
                        : null,
                    icon: const Icon(Icons.arrow_downward),
                  ),
                ],
              ),
              const Divider(),
              const Text('Match and adjacent displayed rows'),
              for (var i = index - 1; i <= index + 1; i++)
                if (i >= 0 && i < page.rows.length)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Reported line ${page.rows[i].number}${i == index ? ' · match' : ''}',
                          style: i == index
                              ? theme.textTheme.titleMedium
                              : theme.textTheme.labelMedium,
                        ),
                        Text(page.rows[i].text),
                      ],
                    ),
                  ),
            ],
          ],
        ],
      ),
    );
  }
}
