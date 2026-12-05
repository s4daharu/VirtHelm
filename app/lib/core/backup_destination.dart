import 'backup_schedule.dart';
import 'models.dart';

enum BackupDestinationState {
  storageNotReported,
  nodeRestrictionUnreadable,
  observationUnavailable,
  observed,
}

final class BackupDestinationRow {
  const BackupDestinationRow({
    required this.node,
    required this.enabled,
    required this.active,
    required this.backupContent,
  });

  final String node;
  final bool? enabled;
  final bool? active;
  final bool? backupContent;
}

final class BackupDestinationReport {
  const BackupDestinationReport._({
    required this.state,
    this.rows = const [],
    this.omitted = 0,
    this.incomplete = false,
  });

  static const maxDisplayedNodes = 32;
  static const maxStorageRows = 4096;
  static final _nodeId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

  final BackupDestinationState state;
  final List<BackupDestinationRow> rows;
  final int omitted;
  final bool incomplete;

  factory BackupDestinationReport.evaluate(
    BackupSchedule job, {
    required List<StoragePool>? currentStorage,
    required bool observationIncomplete,
  }) {
    final storage = job.storage;
    if (storage == null) {
      return const BackupDestinationReport._(
        state: BackupDestinationState.storageNotReported,
      );
    }
    if (job.nodeRestrictionUnreadable) {
      return const BackupDestinationReport._(
        state: BackupDestinationState.nodeRestrictionUnreadable,
      );
    }
    if (currentStorage == null) {
      return const BackupDestinationReport._(
        state: BackupDestinationState.observationUnavailable,
      );
    }
    final locations = <String, BackupDestinationRow>{};
    final ambiguous = <String>{};
    var omitted = 0;
    for (final entry in currentStorage.take(maxStorageRows)) {
      if (entry.id != storage || (job.node != null && entry.node != job.node)) {
        continue;
      }
      if (!_nodeId.hasMatch(entry.node) || ambiguous.contains(entry.node)) {
        omitted++;
      } else if (locations.remove(entry.node) != null) {
        ambiguous.add(entry.node);
        omitted += 2;
      } else {
        locations[entry.node] = BackupDestinationRow(
          node: entry.node,
          enabled: entry.enabled,
          active: entry.active,
          backupContent: entry.contentTypes.isEmpty
              ? null
              : entry.contentTypes.contains('backup'),
        );
      }
    }
    final rows = locations.values.toList()
      ..sort((a, b) => a.node.compareTo(b.node));
    if (rows.length > maxDisplayedNodes) {
      omitted += rows.length - maxDisplayedNodes;
    }
    return BackupDestinationReport._(
      state: BackupDestinationState.observed,
      rows: List.unmodifiable(rows.take(maxDisplayedNodes)),
      omitted: omitted,
      incomplete:
          observationIncomplete ||
          omitted > 0 ||
          currentStorage.length > maxStorageRows,
    );
  }
}
