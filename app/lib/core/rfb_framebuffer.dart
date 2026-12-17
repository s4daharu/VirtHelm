import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

/// A read-only view of the current frame. Replaced and closed views are revoked.
/// Callers do not receive the pixel buffer itself.
final class RfbFrame {
  RfbFrame._(this.width, this.height, this._pixels);

  final int width;
  final int height;
  Uint32List? _pixels;

  final _revocationListeners = <void Function()>{};

  bool get isAvailable => _pixels != null;

  /// Makes one bounded, detached copy for a raster upload. Callers own it
  /// and must discard it on revocation; it cannot change this frame.
  Uint8List? copyRgba() {
    final pixels = _pixels;
    if (pixels == null) return null;
    final rgba = Uint8List(pixels.length * 4);
    for (var i = 0, offset = 0; i < pixels.length; i++, offset += 4) {
      final argb = pixels[i];
      rgba[offset] = (argb >>> 16) & 0xff;
      rgba[offset + 1] = (argb >>> 8) & 0xff;
      rgba[offset + 2] = argb & 0xff;
      rgba[offset + 3] = argb >>> 24;
    }
    return rgba;
  }

  /// The frame becomes unreadable synchronously. Listeners are called later,
  /// outside the decoder's update, and can be detached before notification.
  void Function() onRevoked(void Function() listener) {
    final callback = Zone.current.bindCallbackGuarded(listener);
    _revocationListeners.add(callback);
    if (!isAvailable) scheduleMicrotask(_notifyRevoked);
    return () => _revocationListeners.remove(callback);
  }

  void _revoke() {
    _pixels = null;
    if (_revocationListeners.isNotEmpty) scheduleMicrotask(_notifyRevoked);
  }

  void _notifyRevoked() {
    for (final listener in _revocationListeners.toList()) {
      if (_revocationListeners.remove(listener)) listener();
    }
  }

  int? argbAt(int x, int y) => x < 0 || x >= width || y < 0 || y >= height
      ? null
      : _pixels?[y * width + x];
}

enum _RfbPhase { update, rectangle, pixels }

/// Incremental RFC 6143 FramebufferUpdate decoder for Raw encoding (0).
///
/// Accepts only the explicitly supplied 32-bit little-endian TrueColor format
/// below, after protocol/security negotiation. Does not perform negotiation,
/// send messages, open a socket, expose input, or keep a frame after close.
final class RfbFramebuffer {
  RfbFramebuffer._(this._width, this._height);

  static const maxWidth = 1920;
  static const maxHeight = 1080;
  static const maxRectangles = 64;
  static const maxChunkBytes = 64 * 1024;
  static const _opaqueBlack = 0xff000000;

  static RfbFramebuffer? tryCreate({
    required int width,
    required int height,
    required Uint8List pixelFormat,
  }) {
    if (width < 1 ||
        width > maxWidth ||
        height < 1 ||
        height > maxHeight ||
        pixelFormat.length != 16) {
      return null;
    }
    // Bits per pixel, depth, byte order, true-color; RGB maxima in network
    // order; then RGB shifts. The last three bytes are protocol padding.
    const layout = [32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0];
    for (var i = 0; i < layout.length; i++) {
      if (pixelFormat[i] != layout[i]) return null;
    }
    return RfbFramebuffer._(width, height);
  }

  final int _width;
  final int _height;
  final _partial = Uint8List(12);
  late final _header = ByteData.sublistView(_partial);
  _RfbPhase _phase = _RfbPhase.update;
  int _held = 0;
  int _rectangles = 0;
  int _pixelBudget = 0;
  int _remaining = 0;
  int _destination = 0;
  int _rowEnd = 0;
  int _rowGap = 0;
  final _dirty = <({int start, int width, int height})>[];
  Uint32List? _staging;
  RfbFrame? _frame;
  bool _closed = false;

  RfbFrame? get frame => _frame;

  /// Takes a fragment or several coalesced protocol messages. A true result
  /// may be incomplete; pixels are only published at full update boundaries.
  /// An unsupported stream retires the decoder, with no resync or fallback.
  bool add(Uint8List chunk) {
    if (_closed) return false;
    if (chunk.length > maxChunkBytes) return _reject();

    var offset = 0;
    while (offset < chunk.length) {
      if (_phase == _RfbPhase.update && _held == 0 && chunk[offset] != 0) {
        return _reject();
      }
      // Process whole pixels in-place rather than copying the whole chunk.
      if (_phase == _RfbPhase.pixels &&
          _held == 0 &&
          chunk.length - offset >= 4) {
        final count = min(_remaining, (chunk.length - offset) ~/ 4);
        _writePixels(chunk, offset, count);
        offset += 4 * count;
        continue;
      }

      final needed = _phase == _RfbPhase.rectangle ? 12 : 4;
      final amount = min(needed - _held, chunk.length - offset);
      _partial.setRange(_held, _held + amount, chunk, offset);
      offset += amount;
      _held += amount;
      if (_held < needed) continue;
      _held = 0;
      switch (_phase) {
        case _RfbPhase.update:
          // Message type 0, one padding byte, then U16 rectangle count.
          _rectangles = _header.getUint16(2);
          if (_rectangles > maxRectangles) {
            return _reject();
          }
          _pixelBudget = _width * _height;
          if (_rectangles > 0) _phase = _RfbPhase.rectangle;
        case _RfbPhase.rectangle:
          if (!_beginRectangle()) return _reject();
        case _RfbPhase.pixels:
          _writePixels(_partial, 0, 1);
      }
    }
    return true;
  }

  bool _beginRectangle() {
    final x = _header.getUint16(0);
    final y = _header.getUint16(2);
    final w = _header.getUint16(4);
    final h = _header.getUint16(6);
    final pixels = w * h;
    if (w == 0 ||
        h == 0 ||
        x + w > _width ||
        y + h > _height ||
        pixels > _pixelBudget ||
        _header.getInt32(8) != 0) {
      return false;
    }

    final area = _width * _height;
    _staging ??= Uint32List(area)..fillRange(0, area, _opaqueBlack);
    _dirty.add((start: y * _width + x, width: w, height: h));
    _pixelBudget -= pixels;
    _remaining = pixels;
    _destination = y * _width + x;
    _rowEnd = _destination + w;
    _rowGap = _width - w;
    _phase = _RfbPhase.pixels;
    return true;
  }

  void _writePixels(Uint8List data, int offset, int count) {
    final buffer = _staging!;
    final end = offset + 4 * count;
    while (offset < end) {
      buffer[_destination++] =
          _opaqueBlack |
          (data[offset + 2] << 16) |
          (data[offset + 1] << 8) |
          data[offset];
      if (_destination == _rowEnd) {
        _destination += _rowGap;
        _rowEnd += _width;
      }
      offset += 4;
    }
    _remaining -= count;
    if (_remaining != 0) return;
    if (--_rectangles != 0) {
      _phase = _RfbPhase.rectangle;
      return;
    }

    final previous = _frame;
    final back = previous?._pixels;
    previous?._revoke();
    if (back == null) {
      _staging = Uint32List.fromList(buffer);
    } else {
      // Keep both buffers in sync, touching only the changed rows. Copying a
      // whole desktop for every tiny update would make work disproportionate.
      for (final rect in _dirty) {
        var offset = rect.start;
        for (var y = 0; y < rect.height; y++) {
          back.setRange(offset, offset + rect.width, buffer, offset);
          offset += _width;
        }
      }
      _staging = back;
    }
    _dirty.clear();
    _frame = RfbFrame._(_width, _height, buffer);
    _phase = _RfbPhase.update;
  }

  /// Discards pending bytes and invalidates all previously issued frame views.
  void close() {
    if (_closed) return;
    _closed = true;
    _partial.fillRange(0, _partial.length, 0);
    final front = _frame?._pixels;
    if (front != null) front.fillRange(0, front.length, 0);
    _frame?._revoke();
    _frame = null;
    final back = _staging;
    if (back != null) back.fillRange(0, back.length, 0);
    _staging = null;
    _dirty.clear();
  }

  bool _reject() {
    close();
    return false;
  }
}
