import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/console_fixture_main.dart' as entry;
import 'package:virthelm/ui/qemu_console_fixture_demo.dart';
import 'package:virthelm/ui/qemu_console_fixture_view.dart';

const _enableFlag = bool.fromEnvironment('VIRTHELM_OFFLINE_CONSOLE_FIXTURE');
const _open = 'Open offline preview';
const _load = 'Load sample';
const _next = 'Next sample';
const _clear = 'Clear preview';
const _surface = Key('console-fixture-surface');

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label, skipOffstage: false);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _waitForImage(WidgetTester tester) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    while (find.text('Preparing display').evaluate().isNotEmpty &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 8));
      await tester.pump();
    }
  });
  await tester.pump();
  expect(find.text('Preparing display'), findsNothing);
  expect(find.text('Display unavailable'), findsNothing);
}

Future<List<int>> _leftMiddlePixel(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_surface),
  );
  final image = boundary.toImageSync();
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final x = (image.width * 0.13).floor();
    final y = (image.height * 0.55).floor();
    return data.buffer.asUint8List(4 * (y * image.width + x), 4).toList();
  } finally {
    image.dispose();
  }
}

void main() {
  testWidgets(
    'actual alternate target requires its explicit compile-time flag',
    (tester) async {
      entry.main();
      await tester.pump();
      await tester.pump();
      if (_enableFlag) {
        expect(find.text(_open), findsOneWidget);
        expect(find.byType(QemuConsoleFixtureView), findsNothing);
        await _tap(tester, _open);
        expect(find.text(_load), findsOneWidget);
      } else {
        expect(find.text('Preview is disabled in this build.'), findsOneWidget);
        expect(find.text(_open), findsNothing);
        expect(find.byType(QemuConsoleFixtureView), findsNothing);
      }
    },
  );

  testWidgets(
    'opens empty and cycles real synthetic graphics at 320dp and 200% text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(const QemuConsoleFixtureDemo());
        await tester.pumpAndSettle();
        expect(find.text(_open).hitTestable(), findsOneWidget);
        await _tap(tester, _open);
        expect(find.text('No sample loaded'), findsOneWidget);
        expect(find.text('Waiting for frame'), findsOneWidget);
        await _tap(tester, _load);
        await tester.ensureVisible(find.byKey(_surface));
        await _waitForImage(tester);

        expect(find.text('Sample 1 of 2: Color bands'), findsOneWidget);
        final viewer = find.byType(QemuConsoleFixtureView);
        final previous = tester.widget<QemuConsoleFixtureView>(viewer).frame!;
        expect(
          tester
              .getSemantics(find.bySemanticsLabel('Console preview'))
              .getSemanticsData()
              .value,
          'Synthetic guest display, 64 by 40',
        );
        await tester.runAsync(
          () async =>
              expect(await _leftMiddlePixel(tester), [0x24, 0x49, 0x69, 0xff]),
        );

        await _tap(tester, _next);
        expect(previous.isAvailable, isFalse);
        await tester.ensureVisible(find.byKey(_surface));
        await _waitForImage(tester);
        expect(find.text('Sample 2 of 2: Checkerboard'), findsOneWidget);
        await tester.runAsync(
          () async =>
              expect(await _leftMiddlePixel(tester), [0x72, 0x43, 0x81, 0xff]),
        );
        final current = tester.widget<QemuConsoleFixtureView>(viewer).frame!;
        await _tap(tester, _clear);
        expect(current.argbAt(0, 0), isNull);
        expect(find.text('No sample loaded'), findsOneWidget);
        expect(find.text(_load), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'background, a non-opaque route, and back revoke the actual frame',
    (tester) async {
      final viewer = find.byType(QemuConsoleFixtureView);
      await tester.pumpWidget(const QemuConsoleFixtureDemo());
      await _tap(tester, _open);
      await _tap(tester, _load);
      final foreground = tester.widget<QemuConsoleFixtureView>(viewer).frame!;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(foreground.isAvailable, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(tester.widget<QemuConsoleFixtureView>(viewer).frame, isNull);
      expect(find.text(_load), findsOneWidget);
      await _tap(tester, _load);
      final covered = tester.widget<QemuConsoleFixtureView>(viewer).frame!;
      final oldNext = tester
          .widget<FilledButton>(
            find.ancestor(
              of: find.text(_next),
              matching: find.byType(FilledButton),
            ),
          )
          .onPressed!;
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        nav.push<void>(
          DialogRoute<void>(
            context: nav.context,
            barrierColor: Colors.transparent,
            builder: (_) => const AlertDialog(title: Text('Fixture dialog')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(covered.argbAt(0, 0), isNull);
      nav.pop();
      await tester.pumpAndSettle();
      expect(tester.widget<QemuConsoleFixtureView>(viewer).frame, isNull);
      await _tap(tester, _load);
      final leaving = tester.widget<QemuConsoleFixtureView>(viewer).frame!;
      expect(leaving.isAvailable, isTrue);
      oldNext();
      await tester.pump();
      expect(
        tester.widget<QemuConsoleFixtureView>(viewer).frame,
        same(leaving),
      );
      final clear = tester
          .widget<OutlinedButton>(
            find.ancestor(
              of: find.text(_clear),
              matching: find.byType(OutlinedButton),
            ),
          )
          .onPressed!;
      nav.pop();
      await tester.pump();
      expect(leaving.isAvailable, isFalse);
      await tester.pumpAndSettle();
      expect(find.text(_open), findsOneWidget);
      expect(viewer, findsNothing);
      clear();
      await _tap(tester, _open);
      expect(tester.widget<QemuConsoleFixtureView>(viewer).frame, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
