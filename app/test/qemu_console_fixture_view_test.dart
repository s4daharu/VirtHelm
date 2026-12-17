import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/rfb_framebuffer.dart';
import 'package:virthelm/ui/qemu_console_fixture_view.dart';

const _surfaceKey = Key('preview-surface');

RfbFramebuffer _fixture({int red = 0x11, int green = 0x22, int blue = 0x33}) {
  final decoder = RfbFramebuffer.tryCreate(
    width: 2,
    height: 1,
    pixelFormat: Uint8List.fromList([
      32,
      24,
      0,
      1,
      0,
      255,
      0,
      255,
      0,
      255,
      16,
      8,
      0,
      0,
      0,
      0,
    ]),
  )!;
  expect(
    decoder.add(
      Uint8List.fromList([
        0, 0, 0, 1, // one rectangle
        0, 0, 0, 0, 0, 2, 0, 1, 0, 0, 0, 0, // 2×1 Raw at origin
        blue, green, red, 0,
        0xd0, 0xb0, 0x90, 0,
      ]),
    ),
    isTrue,
  );
  return decoder;
}

Widget _phone(
  Widget viewer, {
  bool shown = true,
  Size size = const Size(320, 240),
}) => MaterialApp(
  home: MediaQuery(
    data: const MediaQueryData(textScaler: TextScaler.linear(2)),
    child: Scaffold(
      body: Center(
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: RepaintBoundary(
            key: _surfaceKey,
            child: TickerMode(enabled: shown, child: viewer),
          ),
        ),
      ),
    ),
  ),
);

Future<List<int>> _pixel(WidgetTester tester, int x, int y) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_surfaceKey),
  );
  final image = boundary.toImageSync();
  try {
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final offset = (y * image.width + x) * 4;
    return rgba.buffer.asUint8List(offset, 4).toList();
  } finally {
    image.dispose();
  }
}

Future<void> _waitForPaint(WidgetTester tester) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    while (find.text('Preparing display').evaluate().isNotEmpty &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 8));
      await tester.pump();
    }
  });
  await tester.pump();
}

ui.Image _nativeImage(Color color) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(2, 1);
  picture.dispose();
  return image;
}

void main() {
  testWidgets(
    'paints synthetic pixels at 320dp and clears on revoke with no parent rebuild',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final fixture = _fixture();
      await tester.pumpWidget(
        _phone(QemuConsoleFixtureView(frame: fixture.frame)),
      );
      await _waitForPaint(tester);
      final label = find.bySemanticsLabel('Console preview');
      expect(
        tester.getSemantics(label).getSemanticsData().value,
        'Synthetic guest display, 2 by 1',
      );
      await tester.runAsync(() async {
        expect(await _pixel(tester, 40, 120), [0x11, 0x22, 0x33, 0xff]);
        expect(await _pixel(tester, 220, 120), [0x90, 0xb0, 0xd0, 0xff]);
        expect(await _pixel(tester, 20, 20), [0, 0, 0, 0xff]);
      });
      fixture.close();
      // Revocation notification runs outside the decoder, then schedules a
      // paint on the next frame. The parent remains unchanged.
      await tester.pump();
      await tester.pump();
      expect(
        tester.getSemantics(label).getSemanticsData().value,
        'Display cleared',
      );
      await tester.runAsync(
        () async => expect(await _pixel(tester, 40, 120), [0, 0, 0, 0xff]),
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'one decode runs at a time; obsolete or unmounted images are disposed',
    (tester) async {
      final a = _fixture();
      final b = _fixture();
      final c = _fixture();
      final pending = <RfbFrame, Completer<ui.Image?>>{};
      Future<ui.Image?> decode(RfbFrame frame, bool Function() isCurrent) {
        expect(isCurrent(), isTrue);
        return (pending[frame] = Completer<ui.Image?>()).future;
      }

      Widget view(RfbFramebuffer f) => _phone(
        QemuConsoleFixtureView.forTest(frame: f.frame, imageDecoder: decode),
      );
      await tester.pumpWidget(view(a));
      final first = a.frame!;
      expect(pending.keys, [first]);
      await tester.pumpWidget(view(b));
      final second = b.frame!;
      await tester.pumpWidget(view(c));
      final third = c.frame!;
      expect(pending.keys, [first]);
      final late = _nativeImage(Colors.red);
      pending[first]!.complete(late);
      await tester.pump();
      expect(late.debugDisposed, isTrue);
      expect(pending.keys, [first, third]);
      expect(pending[second], isNull);
      final stale = _nativeImage(Colors.green);
      await tester.pumpWidget(const SizedBox.shrink());
      pending[third]!.complete(stale);
      await tester.pump();
      expect(stale.debugDisposed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'covered and backgrounded previews only show a fresh frame after return',
    (tester) async {
      final a = _fixture();
      final b = _fixture();
      final c = _fixture();
      final d = _fixture();
      final supplied = <ui.Image>[];
      Future<ui.Image?> decode(
        RfbFrame frame,
        bool Function() isCurrent,
      ) async {
        expect(isCurrent(), isTrue);
        final image = _nativeImage(Colors.red);
        supplied.add(image);
        return image;
      }

      Widget view(RfbFramebuffer f, {bool shown = true}) => _phone(
        QemuConsoleFixtureView.forTest(frame: f.frame, imageDecoder: decode),
        shown: shown,
      );
      await tester.pumpWidget(view(a));
      await tester.pump();
      expect(supplied.length, 1);
      expect(supplied.single.debugDisposed, isFalse);
      await tester.pumpWidget(view(a, shown: false));
      expect(supplied.single.debugDisposed, isTrue);
      await tester.pumpWidget(view(b, shown: false));
      await tester.pumpWidget(view(b));
      expect(supplied.length, 1);
      expect(find.text('Display cleared'), findsOneWidget);
      await tester.pumpWidget(view(a));
      await tester.pump();
      expect(supplied.length, 1);
      expect(find.text('Display cleared'), findsOneWidget);
      await tester.pumpWidget(view(c));
      await tester.pump();
      expect(supplied.length, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(supplied.last.debugDisposed, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(supplied.length, 2);
      expect(find.text('Display cleared'), findsOneWidget);
      await tester.pumpWidget(view(d));
      await tester.pump();
      expect(supplied.length, 3);
      expect(supplied.last.debugDisposed, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(supplied.last.debugDisposed, isTrue);
    },
  );

  testWidgets(
    'a non-opaque dialog clears the preview and dismissing it cannot restore the old raster',
    (tester) async {
      final nav = GlobalKey<NavigatorState>();
      final fixture = _fixture();
      final raster = _nativeImage(Colors.red);
      var decodes = 0;
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: Scaffold(
            body: QemuConsoleFixtureView.forTest(
              frame: fixture.frame,
              imageDecoder: (frame, current) async {
                decodes++;
                return raster;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(decodes, 1);
      expect(raster.debugDisposed, isFalse);
      unawaited(
        nav.currentState!.push<void>(
          DialogRoute<void>(
            context: nav.currentContext!,
            barrierColor: Colors.transparent,
            builder: (_) => const AlertDialog(title: Text('Fixture options')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Fixture options'), findsOneWidget);
      expect(raster.debugDisposed, isTrue);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Display cleared'), findsOneWidget);
      expect(decodes, 1);
    },
  );
}
