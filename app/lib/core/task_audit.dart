import 'models.dart';

typedef TaskIdentity = ({String node, String upid});

final _hex = RegExp(r'^[0-9a-fA-F]+$');

/// A task identity must agree with the exact node encoded in its full UPID.
TaskIdentity? taskIdentity(String node, String upid) {
  if (node.isEmpty ||
      node != node.trim() ||
      upid.length > 512 ||
      upid != upid.trim()) {
    return null;
  }
  final parts = upid.split(':');
  if (parts.length != 9 ||
      parts[0] != 'UPID' ||
      parts[1] != node ||
      !parts.skip(2).take(3).every(_hex.hasMatch) ||
      parts[5].trim().isEmpty ||
      parts[7].trim().isEmpty ||
      parts[8].isNotEmpty) {
    return null;
  }
  return (node: node, upid: upid);
}

/// A successful HA worker queued a request; it did not prove guest placement.
bool isHaMigrationWorker(String node, String upid) =>
    taskIdentity(node, upid) != null && upid.split(':')[5] == 'hamigrate';

Map<TaskIdentity, T?> _unique<T>(
  Iterable<T> rows,
  TaskIdentity? Function(T) identify,
) {
  final index = <TaskIdentity, T?>{};
  for (final row in rows) {
    final key = identify(row);
    if (key != null) index[key] = index.containsKey(key) ? null : row;
  }
  return index;
}

/// A transient join over one connection generation's already visible tasks.
/// Neither snapshot proves that a task is absent or that it caused an incident.
class TaskAuditIndex {
  TaskAuditIndex(
    Iterable<TrackedTask> session,
    Iterable<RecentServerTask> history,
  ) : _session = _unique(session, (row) => taskIdentity(row.node, row.upid)),
      _history = _unique(history, (row) => taskIdentity(row.node, row.upid));

  final Map<TaskIdentity, TrackedTask?> _session;
  final Map<TaskIdentity, RecentServerTask?> _history;

  ({TrackedTask? session, RecentServerTask? history}) evidenceFor(
    String node,
    String upid,
  ) {
    final key = taskIdentity(node, upid);
    return (session: _session[key], history: _history[key]);
  }

  bool hasMatch(String node, String upid) {
    final key = taskIdentity(node, upid);
    return _session[key] != null && _history[key] != null;
  }
}
