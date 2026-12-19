import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/pbs_snapshot_comparison.dart' show parsePbsIncidentUtc;
import '../core/recovery_window.dart';
import 'restore_test_dialog.dart' show archiveTimestamp, reportedRestoreTest;

class RecoveryWindowRoute extends MaterialPageRoute<void> {
  RecoveryWindowRoute({required super.builder});
  bool covered = false;
  final coverChanged = ValueNotifier(false);

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null && !covered) {
      covered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isActive) coverChanged.value = true;
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    coverChanged.dispose();
    super.dispose();
  }
}

class RecoveryWindowPage extends StatefulWidget {
  const RecoveryWindowPage({
    super.key,
    required this.source,
    required this.changes,
    required this.current,
  });
  final PveRecoveryWindowSource source;
  final Listenable changes;
  final bool Function() current;
  @override
  State<RecoveryWindowPage> createState() => _RecoveryWindowPageState();
}

class _RecoveryWindowPageState extends State<RecoveryWindowPage>
    with WidgetsBindingObserver {
  bool _expired = false;
  RecoveryWindowRoute? _route;
  @override
  void initState() {
    super.initState();
    widget.changes.addListener(_check);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(_route, route)) {
      _route?.coverChanged.removeListener(_check);
      _route = route is RecoveryWindowRoute ? route : null;
      _route?.coverChanged.addListener(_check);
    }
  }

  bool get _eligible {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return !_expired &&
        _route?.isCurrent == true &&
        _route?.covered == false &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        widget.current();
  }

  void _check() {
    if (mounted && !_expired && !_eligible) setState(() => _expired = true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && !_expired) {
      setState(() => _expired = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.changes.removeListener(_check);
    _route?.coverChanged.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_eligible) _expired = true;
    return Scaffold(
      appBar: AppBar(title: const Text('Recovery window')),
      body: _expired
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Recovery window expired.'),
            )
          : _Worksheet(
              source: widget.source,
              current: () => mounted && _eligible,
            ),
    );
  }
}

class _Worksheet extends StatefulWidget {
  const _Worksheet({required this.source, required this.current});
  final PveRecoveryWindowSource source;
  final bool Function() current;
  @override
  State<_Worksheet> createState() => _WorksheetState();
}

class _WorksheetState extends State<_Worksheet> {
  final _time = TextEditingController();
  final _minutes = TextEditingController(text: '1440');
  PveRecoveryWindow? _result;
  String? _error;
  int _visible = 12;
  @override
  void dispose() {
    _time.dispose();
    _minutes.dispose();
    super.dispose();
  }

  // Never silently interpret a truncated paste as a different date/objective.
  static final _boundPaste = TextInputFormatter.withFunction(
    (_, next) => next.text.length <= 64 ? next : TextEditingValue.empty,
  );

  void _edit(String _) {
    if (_result != null || _error != null) {
      setState(() {
        _result = null;
        _error = null;
        _visible = 12;
      });
    }
  }

  void _compare() {
    if (!mounted || !widget.current()) return;
    final time = parsePbsIncidentUtc(_time.text);
    final minutes = parseRecoveryWindowMinutes(_minutes.text);
    final result = time == null || minutes == null
        ? null
        : widget.source.compare(time, minutes);
    FocusScope.of(context).unfocus();
    setState(() {
      _result = result;
      _visible = 12;
      _error = result != null
          ? null
          : time == null
          ? 'Enter a valid UTC date and time.'
          : minutes == null
          ? 'Enter 1 to 43200 whole minutes.'
          : 'Use an incident time no later than this archive observation and after 1970-01-01.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(
          'Find archives before an incident',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          'PVE guest: ${widget.source.kind.toUpperCase()} ${widget.source.vmid} on ${widget.source.node}\nStorage: ${widget.source.storage}\nArchives observed: ${archiveTimestamp(widget.source.observedAt)}',
        ),
        const SizedBox(height: 12),
        const Text(
          'Enter an incident time and how far back you want to look. Both endpoints are included. This compares reported archive creation times, not when the data inside was captured.',
        ),
        const SizedBox(height: 12),
        const Text('Use YYYY-MM-DD HH:MM in UTC, with optional seconds.'),
        TextField(
          key: const Key('recovery-window-incident'),
          controller: _time,
          onChanged: _edit,
          decoration: const InputDecoration(labelText: 'Incident time (UTC)'),
          maxLength: 19,
          inputFormatters: [_boundPaste],
          maxLengthEnforcement: MaxLengthEnforcement.none,
          enableSuggestions: false,
          autocorrect: false,
        ),
        const Text('Enter 1–43200 minutes. For example, 1440 is one day.'),
        TextField(
          key: const Key('recovery-window-minutes'),
          controller: _minutes,
          onChanged: _edit,
          decoration: const InputDecoration(labelText: 'Lookback (minutes)'),
          keyboardType: TextInputType.number,
          maxLength: 5,
          inputFormatters: [_boundPaste],
          maxLengthEnforcement: MaxLengthEnforcement.none,
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton(
            key: const Key('recovery-window-compare'),
            onPressed: _compare,
            child: const Text('Compare archives'),
          ),
        ),
        if (_error case final e?) Semantics(liveRegion: true, child: Text(e)),
        if (result != null) ...[
          const Divider(height: 28),
          Text(
            'Window start: ${archiveTimestamp(result.start)}\nIncident: ${archiveTimestamp(result.incident)}',
          ),
          Semantics(
            liveRegion: true,
            child: Text(
              result.rows.isEmpty
                  ? 'No listed archive falls in this window.'
                  : '${result.rows.length} listed archive${result.rows.length == 1 ? '' : 's'} in this window.',
            ),
          ),
          const Text(
            'Only this storage and visible listing are covered. This does not establish actual data loss, recovery readiness or whether a recovery objective was met.',
          ),
          if (result.rows.isNotEmpty)
            const Text(
              'Local reports describe external tests reported by an operator. They may postdate the incident and are not verified by VirtHelm.',
            ),
          for (final row in result.rows.take(_visible)) ...[
            const Divider(),
            Text(row.volume),
            Text(
              'Created: ${archiveTimestamp(row.created)}\nBefore incident: ${row.age.inMinutes} min ${row.age.inSeconds % 60} sec',
            ),
            Text(
              row.report == null
                  ? 'No matching local test report.'
                  : reportedRestoreTest(row.report!),
            ),
          ],
          if (result.rows.length > _visible)
            OutlinedButton(
              onPressed: () {
                if (mounted && widget.current()) setState(() => _visible += 12);
              },
              child: const Text('Show more archives'),
            ),
        ],
      ],
    );
  }
}
