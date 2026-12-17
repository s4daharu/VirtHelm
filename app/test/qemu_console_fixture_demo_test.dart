import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/console_fixture_main.dart' as entry;
import 'package:virthelm/ui/qemu_console_fixture_demo.dart';
import 'package:virthelm/ui/qemu_console_fixture_view.dart';

const _enableFlag = bool.fromEnvironment('VIRTHELM_OFFLINE_CONSOLE_FIXTURE');
const _open = 'Open offline preview';
const _load = 'Load sample';
const _next = 'Next sample';
const _clear = 'Clear preview';
const _zoom = 'Zoom to 2×';
const _fit = 'Fit display';
const _interrupt = 'Simulate interruption';
const _restart = 'Restart sample';
const _surface = Key('console-fixture-surface');

Future<void> _reveal(WidgetTester tester, Finder control) async {
  if (control.evaluate().isEmpty) {
    await tester.scrollUntilVisible(control, 80);
  }
  await tester.ensureVisible(control);
  await tester.pump();
  expect(control.hitTestable(), findsOneWidget);
}

Future<void> _tap(WidgetTester tester, String label) async {
  final control = find.text(label, skipOffstage: false);
  await _reveal(tester, control);
  await tester.tap(control);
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

Future<List<int>> _pixel(
  WidgetTester tester, {
  double xFraction = 0.13,
  double yFraction = 0.55,
}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_surface),
  );
  final image = boundary.toImageSync();
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final x = (image.width * xFraction).floor();
    final y = (image.height * yFraction).floor();
    return data.buffer.asUint8List(4 * (y * image.width + x), 4).toList();
  } finally {
    image.dispose();
  }
}

Future<void> _expectCenterPixel(WidgetTester tester, List<int> rgba) async {
  await tester.ensureVisible(find.byKey(_surface));
  await tester.pump();
  await tester.runAsync(
    () async =>
        expect(await _pixel(tester, xFraction: 0.5, yFraction: 0.5), rgba),
  );
}

Finder _pan(String label) => find.descendant(
  of: find.byTooltip(label),
  matching: find.byType(IconButton),
);

Future<void> _tapPan(WidgetTester tester, String label) async {
  final control = _pan(label);
  await _reveal(tester, control);
  await tester.tap(control);
  await tester.pumpAndSettle();
}

Future<void> _activatePanWithKeyboard(WidgetTester tester, String label) async {
  final control = _pan(label);
  await _reveal(tester, control);
  final button = tester.element(control);
  for (var i = 0; i < 12; i++) {
    var focused = false;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
      focused = identical(e, button);
      return !focused;
    });
    if (focused) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      return;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
  }
  fail('Tab traversal never reached "$label".');
}

VoidCallback _action(WidgetTester tester, String label) => tester
    .widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
          (widget) => widget is ButtonStyleButton,
        ),
      ),
    )
    .onPressed!;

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
          () async => expect(await _pixel(tester), [0x24, 0x49, 0x69, 0xff]),
        );

        await _tap(tester, _next);
        expect(previous.isAvailable, isFalse);
        await tester.ensureVisible(find.byKey(_surface));
        await _waitForImage(tester);
        expect(find.text('Sample 2 of 2: Checkerboard'), findsOneWidget);
        await tester.runAsync(
          () async => expect(await _pixel(tester), [0x72, 0x43, 0x81, 0xff]),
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

  testWidgets('fit and labeled pan controls move only local pixels', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(const QemuConsoleFixtureDemo());
      await _tap(tester, _open);
      expect(find.text(_zoom), findsNothing);
      await _tap(tester, _load);
      await _waitForImage(tester);
      final viewer = find.byType(QemuConsoleFixtureView);
      final frame = tester.widget<QemuConsoleFixtureView>(viewer).frame!;
      final rasterOwner = tester.state(viewer);

      await tester.runAsync(
        () async => expect(
          await _pixel(tester, xFraction: 0.5, yFraction: 0.04),
          [0, 0, 0, 255], // Fit letterboxes above the source.
        ),
      );
      await _tap(tester, _zoom);
      await _reveal(tester, find.text(_fit));
      expect(find.text(_fit), findsOneWidget);
      await _reveal(tester, _pan('Pan left'));
      final left = find.bySemanticsLabel('Pan left');
      expect(left, findsOneWidget);
      expect(
        tester
            .getSemantics(left)
            .getSemanticsData()
            .hasAction(ui.SemanticsAction.tap),
        isTrue,
      );
      expect(find.bySemanticsLabel('Pan up'), findsOneWidget);

      await _tapPan(tester, 'Pan left');
      expect(tester.widget<IconButton>(_pan('Pan left')).onPressed, isNull);
      await _expectCenterPixel(tester, [0x24, 0x49, 0x69, 0xff]);

      await _activatePanWithKeyboard(tester, 'Pan right');
      await _expectCenterPixel(tester, [0x49, 0xa7, 0xae, 0xff]);
      await _tapPan(tester, 'Pan right');
      expect(tester.widget<IconButton>(_pan('Pan right')).onPressed, isNull);
      await _expectCenterPixel(tester, [0xe9, 0xdf, 0xaa, 0xff]);

      expect(tester.widget<QemuConsoleFixtureView>(viewer).frame, same(frame));
      expect(frame.isAvailable, isTrue);

      tester.view.physicalSize = const Size(720, 320);
      await tester.pumpAndSettle();
      final resized = tester.getSize(find.byKey(_surface));
      expect(resized.aspectRatio, closeTo(4 / 3, 0.001));
      expect(resized.height, lessThan(225));
      await _expectCenterPixel(tester, [0xe9, 0xdf, 0xaa, 0xff]);
      await _tap(tester, _fit);
      expect(find.byTooltip('Pan left'), findsNothing);
      await _expectCenterPixel(tester, [0x49, 0xa7, 0xae, 0xff]);
      expect(tester.state(viewer), same(rasterOwner));
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('zoom is retired with the sample and after foreground loss', (
    tester,
  ) async {
    final viewer = find.byType(QemuConsoleFixtureView);
    await tester.pumpWidget(const QemuConsoleFixtureDemo());
    await _tap(tester, _open);
    await _tap(tester, _load);
    await _tap(tester, _zoom);
    final oldPan = tester.widget<IconButton>(_pan('Pan right')).onPressed!;
    final first = tester.widget<QemuConsoleFixtureView>(viewer).frame!;

    await _tap(tester, _next);
    expect(first.isAvailable, isFalse);
    expect(
      tester.widget<QemuConsoleFixtureView>(viewer).viewport.zoomed,
      isFalse,
    );
    oldPan();
    await tester.pump();
    expect(
      tester.widget<QemuConsoleFixtureView>(viewer).viewport.zoomed,
      isFalse,
    );

    await _tap(tester, _zoom);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(_load), findsOneWidget);
    expect(find.text(_fit), findsNothing);
    await _tap(tester, _load);
    expect(
      tester.widget<QemuConsoleFixtureView>(viewer).viewport.zoomed,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'interruption clears pixels and only explicit restart replaces them',
    (tester) async {
      final viewer = find.byType(QemuConsoleFixtureView);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(const QemuConsoleFixtureDemo());
        await _tap(tester, _open);
        expect(find.text(_interrupt), findsNothing);
        await _tap(tester, _load);
        await _tap(tester, _next);
        await _tap(tester, _zoom);
        await _waitForImage(tester);
        await _expectCenterPixel(tester, [0x21, 0x37, 0x43, 0xff]);
        final previous = tester.widget<QemuConsoleFixtureView>(viewer).frame!;
        final staleInterrupt = _action(tester, _interrupt);
        final staleNext = _action(tester, _next);
        await _tap(tester, _interrupt);
        expect(previous.copyRgba(), isNull);
        expect(tester.widget<QemuConsoleFixtureView>(viewer).frame, isNull);
        expect(
          tester
              .getSemantics(find.bySemanticsLabel('Console preview'))
              .getSemanticsData()
              .value,
          'Display cleared',
        );
        expect(find.textContaining('Sample interrupted.'), findsOneWidget);
        await tester.ensureVisible(find.byKey(_surface));
        await tester.pump();
        await tester.runAsync(
          () async =>
              expect(await _pixel(tester, yFraction: 0.72), [0, 0, 0, 0xff]),
        );
        staleInterrupt();
        staleNext();
        await tester.pump(const Duration(seconds: 30));
        expect(find.text(_restart), findsOneWidget);
        expect(tester.widget<QemuConsoleFixtureView>(viewer).frame, isNull);

        final consumedRestart = _action(tester, _restart);
        await _tap(tester, _restart);
        await _waitForImage(tester);
        final fresh = tester.widget<QemuConsoleFixtureView>(viewer).frame!;
        expect(fresh, isNot(same(previous)));
        expect(find.text('Sample 2 of 2: Checkerboard'), findsOneWidget);
        expect(
          tester.widget<QemuConsoleFixtureView>(viewer).viewport.zoomed,
          isFalse,
        );
        await _expectCenterPixel(tester, [0x21, 0x37, 0x43, 0xff]);

        consumedRestart();
        staleInterrupt();
        staleNext();
        await tester.pump();
        expect(
          tester.widget<QemuConsoleFixtureView>(viewer).frame,
          same(fresh),
        );
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'interrupted recovery is abandoned on clear, cover, background and Back',
    (tester) async {
      final viewer = find.byType(QemuConsoleFixtureView);
      await tester.pumpWidget(const QemuConsoleFixtureDemo());
      await _tap(tester, _open);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));

      Future<VoidCallback> interrupt() async {
        await _tap(tester, _load);
        await _tap(tester, _interrupt);
        return _action(tester, _restart);
      }

      Future<void> expectAbandoned(VoidCallback oldRestart) async {
        oldRestart();
        await tester.pumpAndSettle();
        expect(find.text(_restart), findsNothing);
        expect(find.text(_load), findsOneWidget);
        expect(tester.widget<QemuConsoleFixtureView>(viewer).frame, isNull);
      }

      final cleared = await interrupt();
      await _tap(tester, _clear);
      await expectAbandoned(cleared);

      final covered = await interrupt();
      unawaited(
        nav.push<void>(
          DialogRoute<void>(
            context: nav.context,
            barrierColor: Colors.transparent,
            builder: (_) => const AlertDialog(title: Text('Fixture dialog')),
          ),
        ),
      );
      covered(); // The queued action cannot run before Flutter paints the cover.
      await tester.pumpAndSettle();
      expect(tester.widget<QemuConsoleFixtureView>(viewer).frame, isNull);
      nav.pop();
      await tester.pumpAndSettle();
      await expectAbandoned(covered);

      final foreground = await interrupt();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await expectAbandoned(foreground);

      final popped = await interrupt();
      nav.pop();
      await tester.pumpAndSettle();
      popped();
      await _tap(tester, _open);
      await expectAbandoned(popped);
      expect(tester.takeException(), isNull);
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
