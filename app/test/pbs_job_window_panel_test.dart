import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_job_window.dart';
import 'package:virthelm/ui/pbs_job_window_panel.dart';

void main() {
  testWidgets(
    'editing, invalid pasted times, paging and an old callback cannot revive a result',
    (tester) async {
      final source = PbsJobWindowSource([
        for (var i = 0; i < 15; i++)
          (
            id: 'job-${i.toString().padLeft(2, '0')}',
            nextAt: DateTime.utc(2099, 3, 1, 12, i),
            scheduling: null,
          ),
      ]);
      bool valid = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PbsJobWindowPanel(
                key: ObjectKey(source),
                source: source,
                family: 'Sync jobs',
                store: 'test-vault',
                isPrune: false,
                isCurrent: () => valid,
              ),
            ),
          ),
        ),
      );
      final start = find.byKey(const Key('pbs-window-start')),
          end = find.byKey(const Key('pbs-window-end'));
      final result = find.byKey(const Key('pbs-window-result'));
      final run = find.byKey(const Key('pbs-window-compare')),
          open = find.byKey(const Key('pbs-window-open'));
      await tester.tap(open);
      await tester.pumpAndSettle();
      Future<void> enter(Finder field, String s) async {
        await tester.ensureVisible(field);
        await tester.enterText(field, s);
        await tester.pumpAndSettle();
      }

      Future<void> click(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await enter(start, '2099-03-01 12:00');
      await enter(end, '2099-03-01 13:00');
      await click(run);
      expect(find.text('Showing 1–12 of 15'), findsOneWidget);
      expect(
        find.textContaining(
          'job-00 · 2099-03-01 12:00:00 UTC · Later than the read',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('job-14'), findsNothing);
      final delayedPage = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Next times'))
          .onPressed!;
      await click(find.text('Next times'));
      expect(find.text('Showing 13–15 of 15'), findsOneWidget);
      expect(find.textContaining('job-14'), findsOneWidget);
      await click(find.text('Previous times'));
      expect(find.text('Showing 1–12 of 15'), findsOneWidget);
      await enter(end, '2099-03-01 13:00${' ' * 65}');
      expect(result, findsNothing);
      await enter(end, '2099-03-01 12:14');
      await click(run);
      delayedPage();
      await tester.pumpAndSettle();
      expect(find.text('Showing 1–12 of 14'), findsOneWidget);
      await enter(end, 'invalid');
      await click(run);
      expect(result, findsNothing);
      expect(find.textContaining('Enter valid UTC times'), findsOneWidget);
      final submit = tester.widget<OutlinedButton>(run).onPressed!;
      await click(open);
      await click(open);
      expect(tester.widget<TextField>(start).controller!.text, isEmpty);
      expect(tester.widget<TextField>(end).controller!.text, isEmpty);
      await enter(start, '2099-03-01 12:00');
      await enter(end, '2099-03-01 13:00');
      submit();
      await tester.pumpAndSettle();
      expect(result, findsNothing);
      valid = false;
      await click(run);
      expect(result, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
