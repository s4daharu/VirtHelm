import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/ui/components.dart';

Widget _chart({
  List<double> values = const [0.25, 0.50, 0.75],
  List<DateTime>? timestamps,
  ValueNotifier<bool>? scope,
  String timeframe = 'Hour',
  double scale = 1,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: SparklineCard(
        title: 'CPU average',
        icon: Icons.memory,
        values: values,
        timestamps: timestamps,
        summary: 'CPU history',
        timeframeLabel: timeframe,
        tableScope: scope == null
            ? null
            : (changes: scope, isCurrent: () => scope.value),
      ),
    ),
  ),
);

final _timestamps = [
  DateTime.utc(2026, 12, 5, 10, 10),
  DateTime.utc(2026, 12, 5, 10, 25),
  DateTime.utc(2026, 12, 5, 10, 53),
];

void main() {
  testWidgets('touch and keyboard inspect the exact original timed sample', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_chart(timestamps: _timestamps, scale: 2));
    final plot = find.byKey(const ValueKey('sparkline-plot-CPU average'));
    await tester.tapAt(tester.getCenter(plot));
    await tester.pumpAndSettle();
    expect(find.text('50.0% • 2026-12-05 10:25 UTC'), findsOneWidget);

    final next = find.byTooltip('Next reading');
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('75.0% • 2026-12-05 10:53 UTC'), findsOneWidget);

    final previous = find.byTooltip('Previous reading');
    await tester.tap(previous);
    await tester.pumpAndSettle();
    final focus = Focus.of(
      tester.element(find.byIcon(Icons.chevron_left_rounded)),
    );
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('25.0% • 2026-12-05 10:10 UTC'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('refresh and expiry discard the selected reading', (
    tester,
  ) async {
    final scope = ValueNotifier(true);
    addTearDown(scope.dispose);
    await tester.pumpWidget(_chart(timestamps: _timestamps, scope: scope));
    final inspect = find.text('Inspect readings');
    await tester.tap(inspect);
    await tester.pumpAndSettle();
    expect(find.text('75.0% • 2026-12-05 10:53 UTC'), findsOneWidget);
    await tester.pumpWidget(
      _chart(timestamps: _timestamps, scope: scope, timeframe: 'Day'),
    );
    expect(find.textContaining('10:53 UTC'), findsNothing);
    await tester.tap(inspect);
    await tester.pumpAndSettle();

    scope.value = false;
    await tester.pumpAndSettle();
    expect(find.textContaining('UTC'), findsNothing);
    expect(inspect, findsNothing);
    expect(find.text('View data table'), findsNothing);
    scope.value = true;
    await tester.pumpAndSettle();
    expect(inspect, findsOneWidget);
    expect(find.textContaining('UTC'), findsNothing);
  });

  testWidgets('unpaired series stays passive', (tester) async {
    await tester.pumpWidget(_chart());
    await tester.tap(find.byKey(const ValueKey('sparkline-plot-CPU average')));
    await tester.pumpAndSettle();
    expect(find.text('Inspect readings'), findsNothing);
    expect(find.textContaining('UTC'), findsNothing);
  });
}
