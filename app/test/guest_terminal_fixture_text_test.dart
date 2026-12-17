import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_terminal_fixture_text.dart';

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  test('valid UTF-8 and CRLF survive every possible fragment boundary', () {
    const input = 'synthetic\r\nCafé 日本語 😀\npoint';
    final bytes = _bytes(input);
    for (var split = 0; split <= bytes.length; split++) {
      final reader = GuestTerminalFixtureText();
      expect(reader.add(Uint8List.sublistView(bytes, 0, split)), isTrue);
      expect(reader.text, isNull);
      expect(reader.add(Uint8List.sublistView(bytes, split)), isTrue);
      expect(reader.finish(), isTrue);
      expect(reader.text, 'synthetic\nCafé 日本語 😀\npoint');
      expect(reader.add(_bytes('unapproved tail')), isFalse);
      expect(reader.finish(), isFalse);
      expect(reader.text, 'synthetic\nCafé 日本語 😀\npoint');
    }
  });

  test('terminal codes and nonprinting Unicode are literal visible labels', () {
    final reader = GuestTerminalFixtureText();
    const input =
        '\uFEFFA\t\x00\x1B[31mX\x07\x7F\u009B\u00A0\u034F\u202E\u2066'
        '\u200D\uFEFF\u2028\u2029\uFE0F💡\rZ\r';
    final bytes = _bytes(input);
    for (final byte in bytes) {
      expect(reader.add(Uint8List.fromList([byte])), isTrue);
    }
    expect(reader.finish(), isTrue);
    expect(
      reader.text,
      '[U+FEFF]A[U+0009][U+0000][U+001B][31mX[U+0007][U+007F][U+009B][U+00A0]'
      '[U+034F][U+202E][U+2066][U+200D][U+FEFF][U+2028][U+2029][U+FE0F]💡'
      '[U+000D]Z[U+000D]',
    );
  });

  test('invalid and truncated UTF-8 fail closed without exposing a prefix', () {
    for (final bytes in [
      [0xc0, 0xaf],
      [0xed, 0xa0, 0x80],
      [0xf4, 0x90, 0x80, 0x80],
      [0xe2, 0x28, 0xa1],
      [0x80],
    ]) {
      final reader = GuestTerminalFixtureText();
      expect(reader.add(_bytes('prefix')), isTrue);
      expect(reader.add(Uint8List.fromList(bytes)), isFalse);
      expect(reader.text, isNull);
      expect(reader.add(_bytes('retry')), isFalse);
    }
    final incomplete = GuestTerminalFixtureText();
    expect(incomplete.add(_bytes('prefix')), isTrue);
    expect(incomplete.add(Uint8List.fromList([0xf0, 0x9f])), isTrue);
    expect(incomplete.finish(), isFalse);
    expect(incomplete.text, isNull);
  });

  test(
    'chunk, overall byte, line and visible-character limits fail closed',
    () {
      for (final bytes in [
        Uint8List(1025),
        _bytes('a' * 161),
        _bytes('a' * 153 + '\x1b'),
        _bytes('line\n' * 32),
      ]) {
        final reader = GuestTerminalFixtureText();
        expect(reader.add(bytes), isFalse);
        expect(reader.finish(), isFalse);
        expect(reader.text, isNull);
      }
      final total = GuestTerminalFixtureText();
      final line = _bytes('😀' * 160 + '\n');
      for (var i = 0; i < 25; i++) {
        expect(total.add(line), isTrue);
      }
      expect(total.add(line), isFalse); // 16,666 > 16 KiB; only 27 lines.
      expect(total.finish(), isFalse);
      expect(total.text, isNull);

      final exact = GuestTerminalFixtureText();
      expect(exact.add(_bytes('a' * 160)), isTrue);
      expect(exact.finish(), isTrue);
      expect(exact.text!.length, 160);
    },
  );

  test(
    'clear is idempotent and never reopens a complete or pending reader',
    () {
      final complete = GuestTerminalFixtureText();
      expect(complete.add(_bytes('fresh')), isTrue);
      expect(complete.finish(), isTrue);
      expect(complete.text, 'fresh');
      complete.close();
      complete.close();
      expect(complete.text, isNull);
      expect(complete.add(_bytes('replacement')), isFalse);
      final pending = GuestTerminalFixtureText();
      expect(pending.add(_bytes('unpublished\r')), isTrue);
      pending.close();
      expect(pending.finish(), isFalse);
      expect(pending.text, isNull);
    },
  );
}
