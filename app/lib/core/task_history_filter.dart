import 'models.dart';

/// Local, read-only filters for the currently loaded server task snapshot.
enum ServerTaskStateFilter { all, running, succeeded, failed, unknown }

typedef TaskStartWindow = ({DateTime start, DateTime end});
typedef TaskHistorySelection = ({
  List<RecentServerTask> visible,
  Map<String, int> counts,
});

enum TaskStartPeriod {
  all('Any time', null),
  hour('Past hour', Duration(hours: 1)),
  day('Past 24 hours', Duration(days: 1)),
  week('Past 7 days', Duration(days: 7));

  const TaskStartPeriod(this.label, this.duration);
  final String label;
  final Duration? duration;

  TaskStartWindow? endingAt(DateTime end) {
    final span = duration;
    return span == null ? null : (start: end.subtract(span), end: end);
  }
}

/// A null actor can mean the server did not provide one, independently of
/// whether filtering by actor is enabled.
typedef TaskActorFilter = ({bool applied, String? actor});

const anyTaskActor = (applied: false, actor: null);
const unknownTaskActor = (applied: true, actor: null);

/// One transient index for the current connection's visible server task list.
class TaskHistoryIndex {
  TaskHistoryIndex(Iterable<RecentServerTask> tasks) {
    final nodeNames = <String>{};
    final actorNames = <String>{};
    final operationLabels = <String, String>{};
    for (final task in tasks) {
      final row = _TaskSearchRow(task);
      _rows.add(row);
      if (task.operation.isNotEmpty) {
        operationLabels[task.operation] = task.operationLabel;
      }
      _counts.update(row.state, (count) => count + 1, ifAbsent: () => 1);
      if (task.node.isNotEmpty) nodeNames.add(task.node);
      final actor = task.actor;
      if (actor == null) {
        _hasUnknownActor = true;
      } else {
        actorNames.add(actor);
      }
    }
    nodes = List.unmodifiable(nodeNames.toList()..sort());
    actors = List.unmodifiable(actorNames.toList()..sort());
    final orderedOperations = operationLabels.entries.toList()
      ..sort((a, b) {
        final byLabel = a.value.toLowerCase().compareTo(b.value.toLowerCase());
        return byLabel != 0 ? byLabel : a.key.compareTo(b.key);
      });
    operations = Map.unmodifiable(Map.fromEntries(orderedOperations));
  }

  final _rows = <_TaskSearchRow>[];
  final _counts = <String, int>{};
  late final List<String> nodes;
  late final List<String> actors;
  late final Map<String, String> operations;
  bool _hasUnknownActor = false;
  bool get hasUnknownActor => _hasUnknownActor;
  Object? _key;
  TaskHistorySelection? _selection;

  int count(ServerTaskStateFilter state) => state == ServerTaskStateFilter.all
      ? _rows.length
      : _counts[state.name] ?? 0;

  List<RecentServerTask> visible({
    String search = '',
    String node = '',
    String? operation,
    ServerTaskStateFilter status = ServerTaskStateFilter.all,
    TaskActorFilter actor = anyTaskActor,
    TaskStartWindow? startWindow,
  }) => refine(
    search: search,
    node: node,
    operation: operation,
    status: status,
    actor: actor,
    startWindow: startWindow,
  ).visible;

  /// Counts each state after every filter except state; the selected state
  /// narrows only the displayed rows.
  TaskHistorySelection refine({
    String search = '',
    String node = '',
    String? operation,
    ServerTaskStateFilter status = ServerTaskStateFilter.all,
    TaskActorFilter actor = anyTaskActor,
    TaskStartWindow? startWindow,
  }) {
    final needle = search.trim().toLowerCase();
    final key = (needle, node, status, actor, startWindow, operation);
    if (_key == key) return _selection!;
    final counts = <String, int>{};
    final visible = <RecentServerTask>[];
    for (final row in _rows) {
      if ((node.isEmpty || row.task.node == node) &&
          (operation == null || row.task.operation == operation) &&
          (!actor.applied || row.task.actor == actor.actor) &&
          _matchesStart(row.task.startedAt, startWindow) &&
          (needle.isEmpty ||
              row.searchFields.any((value) => value.contains(needle)))) {
        counts.update(row.state, (count) => count + 1, ifAbsent: () => 1);
        if (status == ServerTaskStateFilter.all || row.state == status.name) {
          visible.add(row.task);
        }
      }
    }
    _key = key;
    return _selection = (
      visible: List.unmodifiable(visible),
      counts: Map.unmodifiable(counts),
    );
  }
}

bool _matchesStart(DateTime? startedAt, TaskStartWindow? window) =>
    window == null ||
    (startedAt != null &&
        !startedAt.isBefore(window.start) &&
        !startedAt.isAfter(window.end));

class _TaskSearchRow {
  _TaskSearchRow(this.task) : state = task.stateLabel;
  final RecentServerTask task;
  final String state;

  // Build search strings only if this row is actually searched. No indexing
  // of logs or data outside the already-loaded task snapshot.
  late final List<String> searchFields = [
    task.operation.toLowerCase(),
    task.operationLabel.toLowerCase(),
    task.node.toLowerCase(),
    if (task.resourceId case final id?) id.toLowerCase(),
    task.upid.toLowerCase(),
    if (task.actor case final actor?) actor.toLowerCase(),
  ];
}
