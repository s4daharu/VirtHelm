import 'models.dart';
import 'task_insights.dart';
import 'task_log_find.dart';

/// Local, nonportable evidence for an explicitly inspected page. The indices
/// refer only to [page.rows], never a later fetch of the same task or offset.
final class TaskClueReview {
  const TaskClueReview._(this.page, this.byFamily);

  final TaskLogFindPage page;
  final Map<TaskLogClue, List<int>> byFamily;

  // New review only. Do not present an invisible/disguised exit (e.g.
  // "OK" plus a zero-width mark) as meaningful evidence, or an unsafe
  // neighboring line as readable context. Keep the worker's 500-unit bound;
  // Find's shorter query entry limit does not apply to exits or source text.
  static final _unsafeDisplay = RegExp(
    r'[\p{Default_Ignorable_Code_Point}\p{Cc}\p{Cs}\p{Zl}\p{Zp}]',
    unicode: true,
  );

  static TaskClueReview? fromInspection(
    TaskInspection inspection, {
    required int pageStart,
    required bool haRequest,
  }) {
    final exit = inspection.status?.exitStatus;
    if (observeTaskWorker(inspection, haRequest: haRequest) !=
            TaskWorkerObservation.stoppedNonOk ||
        exit == null ||
        _unsafeDisplay.hasMatch(exit)) {
      return null;
    }
    // Find may search a safe subset of an incomplete page. Clue review must
    // never do that: gaps, ambiguous numbers or shortened text withhold it.
    final page = TaskLogFindPage.fromInspection(inspection, pageStart);
    if (page == null ||
        page.partial ||
        page.rows.any((row) => _unsafeDisplay.hasMatch(row.text))) {
      return null;
    }
    final families = <TaskLogClue, List<int>>{};
    for (var i = 0; i < page.rows.length; i++) {
      for (final clue in recognizedTaskLogClues(page.rows[i].text)) {
        (families[clue] ??= []).add(i);
      }
    }
    if (families.isEmpty) return null;
    return TaskClueReview._(
      page,
      Map.unmodifiable({
        for (final entry in families.entries)
          entry.key: List<int>.unmodifiable(entry.value),
      }),
    );
  }
}
