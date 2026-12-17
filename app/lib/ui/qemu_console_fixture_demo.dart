import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/rfb_framebuffer.dart';
import 'guest_terminal_fixture_view.dart';
import 'qemu_console_fixture_view.dart';

/// A standalone synthetic app. The primary application does not import it.
final class QemuConsoleFixtureDemo extends StatelessWidget {
  const QemuConsoleFixtureDemo({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Offline console preview',
    theme: ThemeData(colorSchemeSeed: const Color(0xff385d7a)),
    darkTheme: ThemeData(
      brightness: Brightness.dark,
      colorSchemeSeed: const Color(0xff385d7a),
    ),
    home: const _DemoHome(),
  );
}

class _DemoHome extends StatelessWidget {
  const _DemoHome();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Console fixture')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'A display-only preview',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const _PreviewPage()),
                ),
                child: const Text('Open offline preview'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => const GuestTerminalFixtureView(),
                  ),
                ),
                child: const Text('Open terminal preview'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Synthetic display and text samples. No connection or guest control.',
          ),
        ],
      ),
    ),
  );
}

enum _Pattern {
  bands('Color bands'),
  checkerboard('Checkerboard');

  const _Pattern(this.label);
  final String label;
}

class _PreviewPage extends StatefulWidget {
  const _PreviewPage();

  @override
  State<_PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends State<_PreviewPage>
    with WidgetsBindingObserver {
  ModalRoute<Object?>? _route;
  RfbFramebuffer? _decoder;
  _Pattern? _pattern;
  _Pattern? _interruptedPattern;
  Object _action = Object();
  QemuFixtureViewport _viewport = const QemuFixtureViewport.fit();
  bool _resumed = false;
  bool _uncovered = false;
  bool _unavailable = false;

  bool get _canPreview =>
      mounted && _resumed && _uncovered && _route?.isCurrent != false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _resumed =
        (binding.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    binding.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _uncovered =
        ModalRoute.isCurrentOf(context) == true &&
        TickerMode.valuesOf(context).enabled;
    if (!_uncovered) _drop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed) return;
    setState(() {
      _resumed = resumed;
      if (!resumed) _drop();
    });
  }

  bool _ownsAction(Object action) => _canPreview && identical(action, _action);

  void _showNext(Object action) {
    if (!_ownsAction(action)) return;
    final next =
        _interruptedPattern ??
        (_pattern == _Pattern.bands ? _Pattern.checkerboard : _Pattern.bands);
    setState(() {
      _drop();
      final decoder = _makeSample(next);
      if (decoder == null) {
        _unavailable = true;
        return;
      }
      _decoder = decoder;
      _pattern = next;
    });
  }

  void _clearIfCurrent(Object action) {
    if (_ownsAction(action)) setState(_drop);
  }

  void _interrupt(Object action) {
    final pattern = _pattern;
    if (!_ownsAction(action) ||
        pattern == null ||
        _decoder?.frame?.isAvailable != true) {
      return;
    }
    setState(() {
      _drop();
      // Retain only the choice of generated pattern, never a frame or camera.
      _interruptedPattern = pattern;
    });
  }

  void _changeViewport(Object action, QemuFixtureViewport next) {
    if (!_ownsAction(action) ||
        _decoder?.frame?.isAvailable != true ||
        identical(_viewport, next)) {
      return;
    }
    setState(() {
      _action = Object();
      _viewport = next;
    });
  }

  void _drop() {
    _action = Object();
    _viewport = const QemuFixtureViewport.fit();
    _decoder?.close();
    _decoder = null;
    _pattern = null;
    _interruptedPattern = null;
    _unavailable = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pattern = _pattern;
    final interrupted = _interruptedPattern;
    final action = _action;
    final viewport = _viewport;
    final status = pattern != null
        ? 'Sample ${pattern.index + 1} of ${_Pattern.values.length}: ${pattern.label}'
        : interrupted != null
        ? 'Sample interrupted. Restart to show ${interrupted.label} again.'
        : _unavailable
        ? 'Sample unavailable'
        : 'No sample loaded';
    return PopScope<void>(
      onPopInvokedWithResult: (popped, _) {
        if (popped && mounted) setState(_drop);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Offline preview')),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, page) => Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                // This short fixed layout should not dispose and re-decode
                // the current frame just because its controls were scrolled to.
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Synthetic display only. No guest input.'),
                      const SizedBox(height: 12),
                      Align(
                        child: ConstrainedBox(
                          // A 4:3 surface this wide uses at most three quarters
                          // of a short page's height without stretching the raster.
                          constraints: BoxConstraints(maxWidth: page.maxHeight),
                          child: AspectRatio(
                            aspectRatio: 4 / 3,
                            child: RepaintBoundary(
                              key: const Key('console-fixture-surface'),
                              child: QemuConsoleFixtureView(
                                frame: _decoder?.frame,
                                viewport: viewport,
                                emptyStatus: interrupted == null
                                    ? 'Waiting for frame'
                                    : 'Display cleared',
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Semantics(liveRegion: true, child: Text(status)),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton(
                            onPressed: _canPreview
                                ? () => _showNext(action)
                                : null,
                            child: Text(
                              interrupted != null
                                  ? 'Restart sample'
                                  : pattern == null
                                  ? 'Load sample'
                                  : 'Next sample',
                            ),
                          ),
                          if (pattern != null || interrupted != null)
                            OutlinedButton(
                              onPressed: _canPreview
                                  ? () => _clearIfCurrent(action)
                                  : null,
                              child: const Text('Clear preview'),
                            ),
                          if (pattern != null)
                            OutlinedButton(
                              onPressed: _canPreview
                                  ? () => _interrupt(action)
                                  : null,
                              child: const Text('Simulate interruption'),
                            ),
                        ],
                      ),
                      if (pattern != null) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton(
                              onPressed: _canPreview
                                  ? () => _changeViewport(
                                      action,
                                      viewport.zoomed
                                          ? const QemuFixtureViewport.fit()
                                          : const QemuFixtureViewport.zoom(),
                                    )
                                  : null,
                              child: Text(
                                viewport.zoomed ? 'Fit display' : 'Zoom to 2×',
                              ),
                            ),
                            if (viewport.zoomed)
                              for (final direction in QemuFixturePan.values)
                                Tooltip(
                                  message: direction.label,
                                  excludeFromSemantics: true,
                                  child: IconButton(
                                    constraints: const BoxConstraints.tightFor(
                                      width: 48,
                                      height: 48,
                                    ),
                                    icon: Icon(
                                      direction.icon,
                                      semanticLabel: direction.label,
                                      textDirection: TextDirection.ltr,
                                    ),
                                    onPressed:
                                        _canPreview &&
                                            viewport.canPan(direction)
                                        ? () => _changeViewport(
                                            action,
                                            viewport.pan(direction),
                                          )
                                        : null,
                                  ),
                                ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Semantics(
                          liveRegion: true,
                          child: Text(viewport.description),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

RfbFramebuffer? _makeSample(_Pattern pattern) {
  const width = 64;
  const height = 40;
  final decoder = RfbFramebuffer.tryCreate(
    width: width,
    height: height,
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
  // One Raw rectangle covering the complete synthetic image.
  final bytes = Uint8List(16 + width * height * 4);
  ByteData.sublistView(bytes)
    ..setUint16(2, 1)
    ..setUint16(8, width)
    ..setUint16(10, height);
  for (var y = 0, offset = 16; y < height; y++) {
    for (var x = 0; x < width; x++, offset += 4) {
      final rgb = switch (pattern) {
        _Pattern.bands => switch (x) {
          < 24 => 0x244969,
          < 44 => 0x49a7ae,
          _ => 0xe9dfaa,
        },
        _Pattern.checkerboard => (x ~/ 8 + y ~/ 8).isEven ? 0x213743 : 0x724381,
      };
      bytes[offset] = rgb & 0xff;
      bytes[offset + 1] = (rgb >> 8) & 0xff;
      bytes[offset + 2] = rgb >> 16;
    }
  }
  try {
    return decoder.add(bytes) ? decoder : null;
  } finally {
    bytes.fillRange(0, bytes.length, 0);
  }
}
