import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/console_fixture_main.dart' as entry;
import 'package:virthelm/ui/qemu_console_fixture_demo.dart';

const _flag = bool.fromEnvironment('VIRTHELM_OFFLINE_CONSOLE_FIXTURE');
const _open = 'Open terminal preview';
const _load = 'Load terminal sample';
const _next = 'Next terminal sample';
const _clear = 'Clear output';
const _empty = 'No sample loaded';
const _unicode = 'Synthetic terminal sample\nReady · Café 日本語 😀';
const _literal = '[U+001B][32m color label[U+0007]\n[U+202E]Displayed as text';

Future<void> _tap(WidgetTester tester, String label) async {
  final finder = find.text(label, skipOffstage: false);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'terminal route is only available through the debuggable alternate target',
    (tester) async {
      entry.main();
      await tester.pump();
      await tester.pumpAndSettle();
      if (!_flag) {
        expect(find.text('Preview is disabled in this build.'), findsOneWidget);
        expect(find.text(_open), findsNothing);
        return;
      }
      await _tap(tester, _open);
      expect(find.text('Terminal preview'), findsOneWidget);
      expect(find.text(_empty), findsOneWidget);
    },
  );

  testWidgets(
    'compact display reads both samples and exposes no terminal input',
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
        final accessible = find.bySemanticsLabel('Synthetic terminal output');
        expect(
          tester.getSemantics(accessible).getSemanticsData().value,
          _empty,
        );
        await _tap(tester, _load);
        expect(find.text(_unicode), findsOneWidget);
        expect(
          tester.getSemantics(accessible).getSemanticsData().value,
          _unicode,
        );
        await _tap(tester, _next);
        expect(find.text(_literal), findsOneWidget);
        expect(find.text(_unicode, skipOffstage: false), findsNothing);
        expect(
          tester.getSemantics(accessible).getSemanticsData().value,
          _literal,
        );
        expect(find.byType(EditableText), findsNothing);
        expect(find.byType(SelectableText), findsNothing);
        await _tap(tester, _clear);
        expect(find.text(_literal, skipOffstage: false), findsNothing);
        expect(
          tester.getSemantics(accessible).getSemanticsData().value,
          _empty,
        );
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('terminal output retires on background, modal cover and Back', (
    tester,
  ) async {
    await tester.pumpWidget(const QemuConsoleFixtureDemo());
    await _tap(tester, _open);
    await _tap(tester, _load);
    final oldNext = tester
        .widget<FilledButton>(
          find.ancestor(
            of: find.text(_next),
            matching: find.byType(FilledButton),
          ),
        )
        .onPressed!;
    final oldClear = tester
        .widget<OutlinedButton>(
          find.ancestor(
            of: find.text(_clear),
            matching: find.byType(OutlinedButton),
          ),
        )
        .onPressed!;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text(_unicode, skipOffstage: false), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(_empty), findsOneWidget);

    await _tap(tester, _load);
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
    expect(find.text(_unicode, skipOffstage: false), findsNothing);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text(_empty), findsOneWidget);

    await _tap(tester, _load);
    oldNext();
    oldClear();
    await tester.pump();
    expect(find.text(_unicode), findsOneWidget);
    expect(find.text(_literal), findsNothing);
    nav.pop();
    await tester.pump();
    expect(find.text(_unicode, skipOffstage: false), findsNothing);
    await tester.pumpAndSettle();
    oldNext();
    oldClear();
    await _tap(tester, _open);
    expect(find.text(_empty), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
