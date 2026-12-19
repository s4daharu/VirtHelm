import 'models.dart';
import 'node_services.dart';

typedef ServiceObservation = ({
  String node,
  DateTime at,
  NodeServices services,
});

/// Only like-for-like allowlisted values establish a change. Missing values
/// (including future provider values) are evidence gaps, never a transition.
final class ServiceChange {
  const ServiceChange(this.id, this.before, this.after);
  final String id;
  final NodeService? before, after;
  bool get paired => before != null && after != null;
  bool get activityKnown =>
      paired &&
      before!.activity != NodeServiceActivity.unknown &&
      after!.activity != NodeServiceActivity.unknown;
  bool get activityChanged =>
      activityKnown && before!.activity != after!.activity;
  bool get executionKnown =>
      paired && before!.execution != null && after!.execution != null;
  bool get executionChanged =>
      executionKnown && before!.execution != after!.execution;
  bool get bootKnown =>
      paired && before!.unitState != null && after!.unitState != null;
  bool get bootChanged => bootKnown && before!.unitState != after!.unitState;
  bool get failureTransition =>
      activityChanged &&
      (before!.activity == NodeServiceActivity.failed ||
          after!.activity == NodeServiceActivity.failed);
  bool get changed => activityChanged || executionChanged || bootChanged;
  int get _priority => failureTransition
      ? (after!.activity == NodeServiceActivity.failed ? 0 : 1)
      : paired
      ? 2
      : 3;
}

final class ServiceChanges {
  const ServiceChanges._(
    this.beforeAt,
    this.afterAt,
    this.rows,
    this.incompleteUnits,
  );
  final DateTime beforeAt, afterAt;
  final List<ServiceChange> rows;

  /// Number of matched units missing at least one comparable field.
  final int incompleteUnits;

  static ServiceChanges? between(
    ServiceObservation before,
    ServiceObservation after,
  ) {
    if (before.node != after.node ||
        !Node.isExactTargetName(before.node) ||
        !after.at.isAfter(before.at) ||
        before.services.partial ||
        after.services.partial ||
        before.services.overLimit ||
        after.services.overLimit) {
      return null;
    }
    final a = {for (final r in before.services.rows) r.id: r};
    final b = {for (final r in after.services.rows) r.id: r};
    var incomplete = 0;
    final changes = <ServiceChange>[];
    for (final key in {...a.keys, ...b.keys}) {
      final row = ServiceChange(key, a[key], b[key]);
      if (row.paired &&
          (!row.activityKnown || !row.executionKnown || !row.bootKnown)) {
        incomplete++;
      }
      if (!row.paired || row.changed) changes.add(row);
    }
    changes.sort((x, y) {
      final order = x._priority.compareTo(y._priority);
      return order == 0 ? x.id.compareTo(y.id) : order;
    });
    return ServiceChanges._(
      before.at,
      after.at,
      List.unmodifiable(changes),
      incomplete,
    );
  }
}
