import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/rfb_framebuffer.dart';

typedef QemuFixtureImageDecoder =
    Future<ui.Image?> Function(RfbFrame frame, bool Function() isCurrent);

enum QemuFixturePan {
  left('Pan left', Icons.arrow_back),
  right('Pan right', Icons.arrow_forward),
  up('Pan up', Icons.arrow_upward),
  down('Pan down', Icons.arrow_downward);

  const QemuFixturePan(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _ViewportAnchor {
  start,
  center,
  end;

  double get alignment => index - 1.0;
  _ViewportAnchor step(int delta) =>
      values[(index + delta).clamp(0, values.length - 1)];
}

/// A display transform only; it does not change or copy the framebuffer.
@immutable
final class QemuFixtureViewport {
  const QemuFixtureViewport.fit()
    : this._(false, _ViewportAnchor.center, _ViewportAnchor.center);

  const QemuFixtureViewport.zoom()
    : this._(true, _ViewportAnchor.center, _ViewportAnchor.center);

  const QemuFixtureViewport._(this.zoomed, this._horizontal, this._vertical);

  final bool zoomed;
  final _ViewportAnchor _horizontal;
  final _ViewportAnchor _vertical;

  bool canPan(QemuFixturePan direction) =>
      zoomed &&
      switch (direction) {
        QemuFixturePan.left => _horizontal != _ViewportAnchor.start,
        QemuFixturePan.right => _horizontal != _ViewportAnchor.end,
        QemuFixturePan.up => _vertical != _ViewportAnchor.start,
        QemuFixturePan.down => _vertical != _ViewportAnchor.end,
      };

  QemuFixtureViewport pan(QemuFixturePan direction) {
    if (!canPan(direction)) return this;
    final (horizontal, vertical) = switch (direction) {
      QemuFixturePan.left => (_horizontal.step(-1), _vertical),
      QemuFixturePan.right => (_horizontal.step(1), _vertical),
      QemuFixturePan.up => (_horizontal, _vertical.step(-1)),
      QemuFixturePan.down => (_horizontal, _vertical.step(1)),
    };
    return QemuFixtureViewport._(true, horizontal, vertical);
  }

  String get description {
    if (!zoomed) return 'Fit to display.';
    final horizontal = switch (_horizontal) {
      _ViewportAnchor.start => 'left',
      _ViewportAnchor.center => null,
      _ViewportAnchor.end => 'right',
    };
    final vertical = switch (_vertical) {
      _ViewportAnchor.start => 'top',
      _ViewportAnchor.center => null,
      _ViewportAnchor.end => 'bottom',
    };
    final position = [?vertical, ?horizontal].join(' ');
    return '2× zoom. View: ${position.isEmpty ? 'center' : position}.';
  }

  Rect _destination(Size image, Size viewport) {
    final fitted = applyBoxFit(BoxFit.contain, image, viewport).destination;
    if (!zoomed) {
      return Alignment.center.inscribe(fitted, Offset.zero & viewport);
    }
    final scaled = fitted * 2;
    // A small axis remains centered. Pan never exposes an empty edge of an
    // overflowing axis.
    return Alignment(
      scaled.width > viewport.width ? _horizontal.alignment : 0,
      scaled.height > viewport.height ? _vertical.alignment : 0,
    ).inscribe(scaled, Offset.zero & viewport);
  }
}

/// A display-only fixture surface. It has no route, input or network access.
final class QemuConsoleFixtureView extends StatefulWidget {
  const QemuConsoleFixtureView({
    super.key,
    required this.frame,
    this.viewport = const QemuFixtureViewport.fit(),
    this.emptyStatus = 'Waiting for frame',
  }) : _imageDecoder = _decodeRgba;

  @visibleForTesting
  const QemuConsoleFixtureView.forTest({
    super.key,
    required this.frame,
    required this._imageDecoder,
    this.viewport = const QemuFixtureViewport.fit(),
    this.emptyStatus = 'Waiting for frame',
  });

  final RfbFrame? frame;
  final QemuFixtureViewport viewport;
  final String emptyStatus;
  final QemuFixtureImageDecoder _imageDecoder;

  @override
  State<QemuConsoleFixtureView> createState() => _QemuConsoleFixtureViewState();
}

class _QemuConsoleFixtureViewState extends State<QemuConsoleFixtureView>
    with WidgetsBindingObserver {
  RfbFrame? _source;
  final _retired = Expando<bool>();
  VoidCallback? _listenCancel;
  Object _request = Object();
  _FrameRaster? _raster;
  bool _busy = false;
  bool _failed = false;
  bool _routeEnabled = false;
  bool _foreground = false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    binding.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeEnabled =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    _sync();
  }

  @override
  void didUpdateWidget(QemuConsoleFixtureView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    setState(() {
      _foreground = foreground;
      _sync();
    });
  }

  void _sync() {
    final input = widget.frame;
    final canView = _foreground && _routeEnabled;
    if (!canView && input != null) _retired[input] = true;
    final next =
        canView && input != null && input.isAvailable && _retired[input] != true
        ? input
        : null;
    final previous = _source;
    if (identical(previous, next)) return;
    // Retiring the handle does not keep its pixels alive.
    if (previous != null) _retired[previous] = true;
    _clear();
    _source = next;
    if (next == null) return;

    _listenCancel = next.onRevoked(() {
      if (mounted && identical(_source, next)) setState(_clear);
    });
    _startDecode();
  }

  void _clear() {
    _listenCancel?.call();
    _listenCancel = null;
    _source = null;
    _request = Object();
    _raster?.dispose();
    _raster = null;
    _failed = false;
  }

  void _startDecode() {
    final frame = _source;
    if (_busy ||
        frame == null ||
        !frame.isAvailable ||
        _raster != null ||
        _failed) {
      return;
    }
    _busy = true;
    unawaited(_load(frame, _request));
  }

  Future<void> _load(RfbFrame frame, Object request) async {
    bool current() =>
        mounted && identical(request, _request) && frame.isAvailable;

    ui.Image? image;
    try {
      image = await widget._imageDecoder(frame, current);
    } on Object {
      // Engine diagnostics are not needed in a display and may include data.
    }
    _busy = false;
    if (!current()) {
      image?.dispose();
      if (mounted) _startDecode();
      return;
    }
    setState(() {
      _failed = image == null;
      if (image != null) _raster = _FrameRaster(frame, image);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final raster = _raster;
    final frame = _source;
    final status = widget.frame == null
        ? widget.emptyStatus
        : frame == null || !frame.isAvailable
        ? 'Display cleared'
        : _failed
        ? 'Display unavailable'
        : 'Preparing display';
    final show = raster != null && frame != null && frame.isAvailable;
    return Semantics(
      container: true,
      label: 'Console preview',
      value: show
          ? 'Synthetic guest display, ${frame.width} by ${frame.height}'
          : status,
      image: show,
      child: ExcludeSemantics(
        child: ColoredBox(
          color: Colors.black,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : 320.0;
              final height = constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : width * 0.75;
              return SizedBox(
                width: width,
                height: height,
                child: show
                    ? ClipRect(
                        child: CustomPaint(
                          painter: _FramePaint(raster, widget.viewport),
                        ),
                      )
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            status,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
              );
            },
          ),
        ),
      ),
    );
  }
}

final class _FrameRaster {
  _FrameRaster(this.frame, this.image);

  final RfbFrame frame;
  ui.Image? image;

  void dispose() {
    final released = image;
    image = null;
    released?.dispose();
  }
}

final class _FramePaint extends CustomPainter {
  _FramePaint(this.raster, this.viewport);

  final _FrameRaster raster;
  final QemuFixtureViewport viewport;

  @override
  void paint(Canvas canvas, Size size) {
    final image = raster.image;
    // Even if a layout triggers painting before the parent rebuilds, a
    // revoked raster can no longer be drawn.
    if (image == null || !raster.frame.isAvailable || size.isEmpty) return;
    final source = Size(image.width.toDouble(), image.height.toDouble());
    canvas.drawImageRect(
      image,
      Offset.zero & source,
      viewport._destination(source, size),
      Paint()..filterQuality = FilterQuality.none,
    );
  }

  @override
  bool shouldRepaint(_FramePaint oldDelegate) =>
      !identical(raster, oldDelegate.raster) ||
      !identical(viewport, oldDelegate.viewport);
}

Future<ui.Image?> _decodeRgba(RfbFrame frame, bool Function() isCurrent) async {
  if (!isCurrent()) return null;
  final rgba = frame.copyRgba();
  if (rgba == null) return null;
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
    } finally {
      rgba.fillRange(0, rgba.length, 0);
    }
    if (!isCurrent()) return null;
    descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: frame.width,
      height: frame.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    codec = await descriptor.instantiateCodec();
    if (!isCurrent()) return null;
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
