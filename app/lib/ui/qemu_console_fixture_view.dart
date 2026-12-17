import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/rfb_framebuffer.dart';

typedef QemuFixtureImageDecoder =
    Future<ui.Image?> Function(RfbFrame frame, bool Function() isCurrent);

/// A display-only fixture surface. It has no route, input or network access.
final class QemuConsoleFixtureView extends StatefulWidget {
  const QemuConsoleFixtureView({super.key, required this.frame})
    : _imageDecoder = _decodeRgba;

  @visibleForTesting
  const QemuConsoleFixtureView.forTest({
    super.key,
    required this.frame,
    required this._imageDecoder,
  });

  final RfbFrame? frame;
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
  _FramePaint? _paint;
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
    _paint?.dispose();
    _paint = null;
    _failed = false;
  }

  void _startDecode() {
    final frame = _source;
    if (_busy ||
        frame == null ||
        !frame.isAvailable ||
        _paint != null ||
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
      if (image != null) _paint = _FramePaint(frame, image);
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
    final paint = _paint;
    final frame = _source;
    final status = widget.frame == null
        ? 'Waiting for frame'
        : frame == null || !frame.isAvailable
        ? 'Display cleared'
        : _failed
        ? 'Display unavailable'
        : 'Preparing display';
    final show = paint != null && frame != null && frame.isAvailable;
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
                    ? ClipRect(child: CustomPaint(painter: paint))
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

final class _FramePaint extends CustomPainter {
  _FramePaint(this._frame, this._image);

  final RfbFrame _frame;
  ui.Image? _image;

  @override
  void paint(Canvas canvas, Size size) {
    final image = _image;
    // Even if a layout triggers painting before the parent rebuilds, a
    // revoked raster can no longer be drawn.
    if (image == null || !_frame.isAvailable || size.isEmpty) return;
    final source = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(BoxFit.contain, source, size).destination;
    canvas.drawImageRect(
      image,
      Offset.zero & source,
      Alignment.center.inscribe(fitted, Offset.zero & size),
      Paint()..filterQuality = FilterQuality.none,
    );
  }

  @override
  bool shouldRepaint(_FramePaint oldDelegate) => !identical(this, oldDelegate);

  void dispose() {
    final image = _image;
    _image = null;
    image?.dispose();
  }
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
