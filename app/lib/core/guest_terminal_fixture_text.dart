import 'dart:typed_data';

enum _TextPhase { collecting, complete, closed }

final _nonPrinting = RegExp(
  r'[\p{C}\p{Z}\p{Default_Ignorable_Code_Point}]',
  unicode: true,
);

/// A bounded, receive-only synthetic text snapshot, not a terminal emulator.
/// It publishes nothing until UTF-8 and visible-text limits are verified.
final class GuestTerminalFixtureText {
  static const maxChunkBytes = 1024;
  static const maxTotalBytes = 16 * 1024;
  static const maxLines = 32;
  static const maxColumns = 160;

  final _visible = Uint32List(maxLines * (maxColumns + 1) - 1);
  _TextPhase _phase = _TextPhase.collecting;
  int _used = 0;
  int _bytes = 0;
  int _lines = 1;
  int _columns = 0;
  int _toRead = 0;
  int _scalar = 0;
  int _minimum = 0;
  bool _carriageReturn = false;

  /// A detached display string, available only for a completed open snapshot.
  /// A display owner must drop that string when clearing, not cache it.
  String? get text => _phase == _TextPhase.complete
      ? String.fromCharCodes(Uint32List.sublistView(_visible, 0, _used))
      : null;

  bool add(Uint8List bytes) {
    if (_phase != _TextPhase.collecting) return false;
    if (bytes.length > maxChunkBytes || _bytes + bytes.length > maxTotalBytes) {
      return _reject();
    }
    _bytes += bytes.length;
    for (final byte in bytes) {
      if (!_acceptByte(byte)) return _reject();
    }
    return true;
  }

  bool finish() {
    if (_phase != _TextPhase.collecting) return false;
    if (_toRead != 0 || (_carriageReturn && !_writeLiteral(13))) {
      return _reject();
    }
    _carriageReturn = false;
    _phase = _TextPhase.complete;
    return true;
  }

  /// Zeroes mutable storage and permanently retires the reader.
  void close() {
    if (_phase == _TextPhase.closed) return;
    _phase = _TextPhase.closed;
    _visible.fillRange(0, _used, 0);
    _used = _bytes = _lines = _columns = _toRead = _scalar = _minimum = 0;
    _carriageReturn = false;
  }

  bool _reject() {
    close();
    return false;
  }

  // Streaming UTF-8 scalar validation per RFC 3629. The leading U+FEFF, if
  // present, is retained as a visible literal, not silently skipped.
  bool _acceptByte(int byte) {
    if (_toRead > 0) {
      if ((byte & 0xc0) != 0x80) return false;
      _scalar = (_scalar << 6) | (byte & 0x3f);
      if (--_toRead > 0) return true;
      final scalar = _scalar;
      final minimum = _minimum;
      _scalar = _minimum = 0;
      return scalar >= minimum &&
          scalar <= 0x10ffff &&
          !(scalar >= 0xd800 && scalar <= 0xdfff) &&
          _append(scalar);
    }
    if (byte <= 0x7f) return _append(byte);
    if (byte >= 0xc2 && byte <= 0xdf) {
      _toRead = 1;
      _minimum = 0x80;
      _scalar = byte & 0x1f;
    } else if (byte >= 0xe0 && byte <= 0xef) {
      _toRead = 2;
      _minimum = 0x800;
      _scalar = byte & 0x0f;
    } else if (byte >= 0xf0 && byte <= 0xf4) {
      _toRead = 3;
      _minimum = 0x10000;
      _scalar = byte & 0x07;
    } else {
      return false;
    }
    return true;
  }

  bool _append(int rune) {
    if (_carriageReturn) {
      _carriageReturn = false;
      if (rune == 10) return _write(rune);
      if (!_writeLiteral(13)) return false;
    }
    if (rune == 13) {
      _carriageReturn = true;
      return true;
    }
    if (rune == 10 || (rune >= 0x20 && rune <= 0x7e)) return _write(rune);
    return _nonPrinting.hasMatch(String.fromCharCode(rune))
        ? _writeLiteral(rune)
        : _write(rune);
  }

  bool _writeLiteral(int rune) {
    final hex = rune.toRadixString(16).toUpperCase().padLeft(4, '0');
    for (final character in '[U+$hex]'.codeUnits) {
      if (!_write(character)) return false;
    }
    return true;
  }

  bool _write(int rune) {
    if (rune == 10) {
      if (_lines == maxLines) return false;
      _lines++;
      _columns = 0;
    } else {
      if (_columns == maxColumns) return false;
      _columns++;
    }
    _visible[_used++] = rune;
    return true;
  }
}
