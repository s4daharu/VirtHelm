import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/rfb_framebuffer.dart';

const _littleEndianTrueColor = [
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
];

typedef _Rect = ({int x, int y, int w, int h, int encoding, List<int> bgrx});

Uint8List _update(List<_Rect> rectangles) {
  final bytes = BytesBuilder();
  final count = ByteData(4)..setUint16(2, rectangles.length);
  bytes.add(count.buffer.asUint8List());
  for (final r in rectangles) {
    final header = ByteData(12)
      ..setUint16(0, r.x)
      ..setUint16(2, r.y)
      ..setUint16(4, r.w)
      ..setUint16(6, r.h)
      ..setInt32(8, r.encoding);
    bytes.add(header.buffer.asUint8List());
    bytes.add(r.bgrx);
  }
  return bytes.takeBytes();
}

_RfbFixture _fixture({int width = 3, int height = 2}) => (
  format: Uint8List.fromList(_littleEndianTrueColor),
  width: width,
  height: height,
);

typedef _RfbFixture = ({Uint8List format, int width, int height});

RfbFramebuffer? _create(_RfbFixture f) => RfbFramebuffer.tryCreate(
  width: f.width,
  height: f.height,
  pixelFormat: f.format,
);

const _firstLine = (
  x: 0,
  y: 0,
  w: 2,
  h: 1,
  encoding: 0,
  bgrx: [0x33, 0x22, 0x11, 0x88, 0x77, 0x66, 0x55, 0x44],
);
const _secondLine = (
  x: 1,
  y: 0,
  w: 2,
  h: 1,
  encoding: 0,
  bgrx: [0, 0, 255, 0, 255, 0, 0, 0],
);

void main() {
  test(
    'only accepts the reviewed true-color layout and bounded dimensions',
    () {
      for (final (w, h) in [
        (0, 1),
        (1, 0),
        (-1, 1),
        (1921, 1080),
        (1920, 1081),
      ]) {
        expect(_create(_fixture(width: w, height: h)), isNull);
      }
      final f = _fixture();
      for (final (offset, value) in [
        (0, 16),
        (1, 32),
        (2, 1),
        (3, 0),
        (5, 31),
        (10, 8),
        (11, 16),
        (12, 8),
      ]) {
        final changed = Uint8List.fromList(f.format)..[offset] = value;
        expect(_create((format: changed, width: 1, height: 1)), isNull);
      }
      expect(_create((format: Uint8List(15), width: 1, height: 1)), isNull);
      final hd = _create(_fixture(width: 1920, height: 1080))!;
      expect(hd.frame, isNull);
      hd.close();
    },
  );

  test('fragmented update publishes only after its last byte', () {
    final update = _update([_firstLine, _secondLine]);
    for (var split = 0; split < update.length; split++) {
      final surface = _create(_fixture())!;
      expect(surface.add(Uint8List.sublistView(update, 0, split)), isTrue);
      expect(surface.frame, isNull);
      expect(surface.add(Uint8List.sublistView(update, split)), isTrue);
      final frame = surface.frame!;
      expect((frame.width, frame.height), (3, 2));
      expect(frame.argbAt(0, 0), 0xff112233);
      expect(frame.argbAt(1, 0), 0xffff0000);
      expect(frame.argbAt(2, 0), 0xff0000ff);
      expect(frame.argbAt(2, 1), 0xff000000);
      expect(frame.argbAt(-1, 0), isNull);
      expect(frame.argbAt(3, 0), isNull);
      expect(frame.argbAt(0, 2), isNull);
    }
  });

  test('coalesced, bytewise and empty updates preserve a complete picture', () {
    final small = _create(_fixture())!;
    final first = _update([_firstLine]);
    for (final byte in first) {
      expect(small.add(Uint8List.fromList([byte])), isTrue);
    }
    final original = small.frame!;
    final none = _update([]);
    expect(small.add(none), isTrue);
    expect(small.frame, same(original));
    final second = _update([_secondLine]);
    final transport = Uint8List.fromList([...none, ...second, ...none]);
    expect(small.add(transport), isTrue);
    expect(small.frame!.argbAt(0, 0), 0xff112233);
    expect(small.frame!.argbAt(2, 0), 0xff0000ff);
    expect(original.argbAt(0, 0), isNull);
  });

  test('supports Raw rows at an offset and preserves surrounding pixels', () {
    final surface = _create(_fixture(width: 4, height: 3))!;
    final update = _update([
      (
        x: 1,
        y: 1,
        w: 2,
        h: 2,
        encoding: 0,
        bgrx: [1, 2, 3, 4, 5, 6, 7, 8, 11, 12, 13, 14, 15, 16, 17, 18],
      ),
    ]);
    expect(surface.add(update), isTrue);
    final frame = surface.frame!;
    expect(
      [
        frame.argbAt(1, 1),
        frame.argbAt(2, 1),
        frame.argbAt(1, 2),
        frame.argbAt(2, 2),
      ],
      [0xff030201, 0xff070605, 0xff0d0c0b, 0xff11100f],
    );
    expect(frame.argbAt(0, 1), 0xff000000);
    expect(frame.argbAt(3, 2), 0xff000000);
  });

  test(
    'fails closed for unsupported messages, geometry, encoding and limits',
    () {
      for (final bad in [
        Uint8List.fromList([2]),
        Uint8List.fromList([0, 0, 0, 65]),
        Uint8List(65537),
        for (final (x, y, w, h, encoding) in [
          (2, 1, 2, 1, 0),
          (0, 1, 1, 2, 0),
          (65535, 0, 1, 1, 0),
          (0, 0, 0, 1, 0),
          (0, 0, 1, 0, 0),
          (0, 0, 1, 1, -223),
          (0, 0, 1, 1, 1),
        ])
          _update([(x: x, y: y, w: w, h: h, encoding: encoding, bgrx: [])]),
        _update([_firstLine, _secondLine, _firstLine, _secondLine]),
      ]) {
        final surface = _create(_fixture())!;
        final good = _update([_firstLine]);
        expect(surface.add(good), isTrue);
        final old = surface.frame!;
        expect(surface.add(bad), isFalse);
        expect(surface.frame, isNull);
        expect(old.argbAt(0, 0), isNull);
        expect(surface.add(good), isFalse);
      }
    },
  );

  test('close revokes the frame even with a later partial update pending', () {
    final surface = _create(_fixture())!;
    expect(surface.add(_update([_firstLine])), isTrue);
    final current = surface.frame!;
    final second = _update([_secondLine]);
    expect(
      surface.add(Uint8List.sublistView(second, 0, second.length - 1)),
      isTrue,
    );
    expect(surface.frame, same(current));
    surface.close();
    surface.close();
    expect(surface.frame, isNull);
    expect(current.argbAt(0, 0), isNull);
    expect(
      surface.add(Uint8List.sublistView(second, second.length - 1)),
      isFalse,
    );
  });
}
