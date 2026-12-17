import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/rfb_framebuffer.dart';
import 'package:virthelm/core/rfb_negotiation_fixture.dart';

const _flag = bool.fromEnvironment('VIRTHELM_OFFLINE_CONSOLE_FIXTURE');
const _format = [32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0];
final _version = ascii.encode('RFB 003.008\n');
final _offer = Uint8List.fromList([..._version, 1, 2]);

Uint8List _serverInit({
  int width = 1,
  int height = 1,
  List<int> format = _format,
  List<int> name = const [],
  int? declaredLength,
}) {
  final header = Uint8List(24);
  ByteData.sublistView(header)
    ..setUint16(0, width)
    ..setUint16(2, height)
    ..setUint32(20, declaredLength ?? name.length);
  header.setRange(4, 20, format);
  return Uint8List.fromList([...header, ...name]);
}

Uint8List _raw({
  int red = 0x12,
  int green = 0x34,
  int blue = 0x56,
  int encoding = 0,
}) {
  final bytes = Uint8List(20);
  ByteData.sublistView(bytes)
    ..setUint16(2, 1)
    ..setUint16(8, 1)
    ..setUint16(10, 1)
    ..setInt32(12, encoding);
  bytes.setRange(16, 20, [blue, green, red, 0]);
  return bytes;
}

Uint8List _join(List<int> first, List<int> second) =>
    Uint8List.fromList([...first, ...second]);

final class _Harness {
  final session = RfbNegotiationSession();
  late var activeSession = session;
  bool routeCurrent = true;
  bool foreground = true;
  bool unlocked = true;
  bool authenticationCurrent = true;
  bool networkCurrent = true;
  bool scopeAvailable = true;
  Duration now = const Duration(seconds: 1);
  int callbackCount = 0;
  void Function()? onScope;
  Duration Function()? onClock;

  RfbNegotiationScope? _scope() {
    callbackCount++;
    onScope?.call();
    return scopeAvailable
        ? (
            session: activeSession,
            routeCurrent: routeCurrent,
            foreground: foreground,
            unlocked: unlocked,
            authenticationCurrent: authenticationCurrent,
            networkCurrent: networkCurrent,
          )
        : null;
  }

  Duration _elapsed() {
    callbackCount++;
    return onClock?.call() ?? now;
  }

  RfbNegotiationFixture? inspect() => RfbNegotiationFixture.inspectOffer(
    session: session,
    currentScope: _scope,
    elapsed: _elapsed,
  );

  RfbNegotiationFixture? sample() =>
      RfbNegotiationFixture.readSyntheticServerInit(
        session: session,
        currentScope: _scope,
        elapsed: _elapsed,
      );

  RfbFrame showFirstFrame(RfbNegotiationFixture fixture) {
    expect(
      fixture.accept(session, _join(_serverInit(), _raw())),
      RfbNegotiationObservation.accepted,
    );
    final frame = fixture.frameFor(session)!;
    expect(frame.argbAt(0, 0), 0xff123456);
    return frame;
  }
}

void main() {
  if (!_flag) {
    test(
      'normal builds cannot create either negotiation fixture or query scope',
      () {
        final h = _Harness();
        expect(h.inspect(), isNull);
        expect(h.sample(), isNull);
        expect(h.callbackCount, 0);
      },
    );
    return;
  }

  test(
    'every split of the exact 3.8 server offer stops before authentication',
    () {
      for (var split = 0; split <= _offer.length; split++) {
        final h = _Harness();
        final fixture = h.inspect()!;
        expect(
          fixture.accept(h.session, Uint8List.sublistView(_offer, 0, split)),
          split == _offer.length
              ? RfbNegotiationObservation.stoppedBeforeAuthentication
              : RfbNegotiationObservation.accepted,
          reason: 'prefix at byte $split',
        );
        if (split < _offer.length) {
          expect(fixture.recheck(h.session), isTrue);
          expect(
            fixture.accept(h.session, Uint8List.sublistView(_offer, split)),
            RfbNegotiationObservation.stoppedBeforeAuthentication,
            reason: 'suffix at byte $split',
          );
        }
        expect(fixture.recheck(h.session), isFalse);
        expect(fixture.frameFor(h.session), isNull);
      }
    },
  );

  for (final (name, bytes) in <(String, List<int>)>[
    ('3.3 downgrade', ascii.encode('RFB 003.003\n')),
    ('3.7 downgrade', ascii.encode('RFB 003.007\n')),
    ('future version', ascii.encode('RFB 003.009\n')),
    ('bad line ending', ascii.encode('RFB 003.008\r')),
    ('out-of-order update', _raw()),
    ('server failure', [..._version, 0, 0, 0, 0, 0]),
    ('None only', [..._version, 1, 1]),
    ('mixed with None', [..._version, 2, 2, 1]),
    ('duplicate types', [..._version, 2, 2, 2]),
    ('oversized offer', [..._version, 255]),
    ('unapproved extension', [..._version, 1, 19]),
    ('invalid security type', [..._version, 1, 0]),
    ('preempted security result', [..._offer, 0, 0, 0, 0]),
  ]) {
    test('the offer fixture retires on $name without fallback', () {
      final h = _Harness();
      final fixture = h.inspect()!;
      expect(
        fixture.accept(h.session, Uint8List.fromList(bytes)),
        RfbNegotiationObservation.rejected,
      );
      expect(fixture.recheck(h.session), isFalse);
      expect(
        fixture.accept(h.session, _offer),
        RfbNegotiationObservation.rejected,
      );
    });
  }

  test(
    'a recognized offer cannot transition into ServerInit, even with claimed success',
    () {
      final h = _Harness();
      final inspected = h.inspect()!;
      expect(
        inspected.accept(h.session, _offer),
        RfbNegotiationObservation.stoppedBeforeAuthentication,
      );
      final initAndRaw = _join(_serverInit(), _raw());
      for (final bytes in [
        _join([0, 0, 0, 0], initAndRaw),
        initAndRaw,
      ]) {
        expect(
          inspected.accept(h.session, bytes),
          RfbNegotiationObservation.rejected,
        );
        expect(inspected.frameFor(h.session), isNull);
      }

      expect(
        h.sample(),
        isNull,
        reason: 'an inspected session cannot be reused',
      );
      expect(h.inspect(), isNull);
      final synthetic = _Harness();
      final independentlyConstructedSample = synthetic.sample()!;
      expect(
        independentlyConstructedSample.accept(h.session, initAndRaw),
        RfbNegotiationObservation.ignoredForeignSession,
      );
      expect(
        independentlyConstructedSample.accept(
          synthetic.session,
          _join(_offer, initAndRaw),
        ),
        RfbNegotiationObservation.rejected,
        reason: 'the synthetic mode does not interpret an auth transcript',
      );
      expect(
        independentlyConstructedSample.frameFor(synthetic.session),
        isNull,
      );
    },
  );

  test('synthetic ServerInit and Raw survive every split and coalescing', () {
    final bytes = _join(_serverInit(name: [255, 0, 3, 1, 0]), _raw());
    for (var split = 0; split <= bytes.length; split++) {
      final h = _Harness();
      final fixture = h.sample()!;
      expect(
        fixture.accept(h.session, Uint8List.sublistView(bytes, 0, split)),
        RfbNegotiationObservation.accepted,
      );
      if (split < bytes.length) expect(fixture.frameFor(h.session), isNull);
      expect(
        fixture.accept(h.session, Uint8List.sublistView(bytes, split)),
        RfbNegotiationObservation.accepted,
      );
      final frame = fixture.frameFor(h.session)!;
      expect(frame.width, 1);
      expect(frame.height, 1);
      expect(frame.argbAt(0, 0), 0xff123456, reason: 'split at byte $split');
      fixture.retire(h.session);
      expect(frame.isAvailable, isFalse);
    }
  });

  test(
    'byte-by-byte framing skips the opaque desktop name and keeps no old frames',
    () {
      final h = _Harness();
      final fixture = h.sample()!;
      final bytes = _join(_serverInit(name: [0, 0, 0, 1, 0xfe]), _raw());
      for (final byte in bytes) {
        expect(
          fixture.accept(h.session, Uint8List.fromList([byte])),
          RfbNegotiationObservation.accepted,
        );
      }
      final first = fixture.frameFor(h.session)!;
      expect(first.argbAt(0, 0), 0xff123456);
      expect(
        fixture.accept(h.session, _join(_raw(red: 2), _raw(red: 3))),
        RfbNegotiationObservation.accepted,
      );
      expect(first.isAvailable, isFalse);
      expect(fixture.frameFor(h.session)!.argbAt(0, 0), 0xff033456);
    },
  );

  test('at a full bounded name there is still no frame until Raw input', () {
    final h = _Harness();
    final fixture = h.sample()!;
    expect(
      fixture.accept(h.session, _serverInit(name: List.filled(1024, 255))),
      RfbNegotiationObservation.accepted,
    );
    expect(fixture.frameFor(h.session), isNull);
    expect(
      fixture.accept(h.session, _raw()),
      RfbNegotiationObservation.accepted,
    );
    expect(fixture.frameFor(h.session)!.argbAt(0, 0), 0xff123456);
  });

  for (final (name, bytes) in <(String, Uint8List)>[
    ('zero width', _serverInit(width: 0)),
    ('zero height', _serverInit(height: 0)),
    ('oversized width', _serverInit(width: 1921)),
    ('oversized height', _serverInit(height: 1081)),
    ('oversized name', _serverInit(declaredLength: 1025)),
    ('maximum unsigned name', _serverInit(declaredLength: 0xffffffff)),
    ('unsupported layout', _serverInit(format: [..._format]..[2] = 1)),
    ('clipped frame first', _join(_raw(), _raw())),
    ('copy rectangle', _join(_serverInit(), _raw(encoding: 1))),
    ('desktop resize', _join(_serverInit(), _raw(encoding: -223))),
    ('clipboard type', _join(_serverInit(), [3])),
    ('oversized fragment', Uint8List(RfbFramebuffer.maxChunkBytes + 1)),
  ]) {
    test('the synthetic sample retires on $name without resync', () {
      final h = _Harness();
      final fixture = h.sample()!;
      expect(
        fixture.accept(h.session, bytes),
        RfbNegotiationObservation.rejected,
      );
      expect(fixture.recheck(h.session), isFalse);
      expect(
        fixture.accept(h.session, _join(_serverInit(), _raw())),
        RfbNegotiationObservation.rejected,
      );
      expect(fixture.frameFor(h.session), isNull);
    });
  }

  test('a later unsupported message revokes the already published frame', () {
    final h = _Harness();
    final fixture = h.sample()!;
    final captured = h.showFirstFrame(fixture);
    expect(
      fixture.accept(h.session, _raw(encoding: 1)),
      RfbNegotiationObservation.rejected,
    );
    expect(captured.isAvailable, isFalse);
    expect(captured.copyRgba(), isNull);
  });

  test(
    'foreign observations and teardown do not affect the owning session',
    () {
      final h = _Harness();
      final fixture = h.sample()!;
      final frame = h.showFirstFrame(fixture);
      final foreign = RfbNegotiationSession();
      final calls = h.callbackCount;
      expect(
        fixture.accept(foreign, Uint8List(RfbFramebuffer.maxChunkBytes + 1)),
        RfbNegotiationObservation.ignoredForeignSession,
      );
      expect(fixture.frameFor(foreign), isNull);
      expect(fixture.recheck(foreign), isFalse);
      fixture.retire(foreign);
      expect(h.callbackCount, calls);
      expect(frame.isAvailable, isTrue);
      expect(fixture.frameFor(h.session), same(frame));
    },
  );

  for (final reason in [
    'route',
    'foreground',
    'lock',
    'authentication',
    'network',
    'missing scope',
    'replaced session',
    'deadline',
    'clock regression',
  ]) {
    test('$reason irreversibly retires the fixture and revokes its frames', () {
      final h = _Harness();
      final fixture = h.sample()!;
      final frame = h.showFirstFrame(fixture);
      switch (reason) {
        case 'route':
          h.routeCurrent = false;
        case 'foreground':
          h.foreground = false;
        case 'lock':
          h.unlocked = false;
        case 'authentication':
          h.authenticationCurrent = false;
        case 'network':
          h.networkCurrent = false;
        case 'missing scope':
          h.scopeAvailable = false;
        case 'replaced session':
          h.activeSession = RfbNegotiationSession();
        case 'deadline':
          h.now += RfbNegotiationFixture.lifetime;
        case 'clock regression':
          h.now -= const Duration(microseconds: 1);
        default:
          throw StateError('unknown case');
      }
      expect(fixture.frameFor(h.session), isNull);
      expect(frame.isAvailable, isFalse);
      h.routeCurrent = h.foreground = h.unlocked = h.authenticationCurrent =
          h.networkCurrent = h.scopeAvailable = true;
      h.activeSession = h.session;
      h.now = const Duration(seconds: 1);
      expect(
        fixture.accept(h.session, _raw()),
        RfbNegotiationObservation.rejected,
      );
      expect(fixture.frameFor(h.session), isNull);
      expect(
        h.sample(),
        isNull,
        reason: 'retirement does not release ownership',
      );
    });
  }

  test(
    'an unavailable or negative initial observation cannot start a fixture',
    () {
      final h = _Harness()..scopeAvailable = false;
      expect(h.inspect(), isNull);
      expect(h.sample(), isNull);
      h.scopeAvailable = true;
      expect(h.inspect(), isNull, reason: 'initial refusal consumes the scope');
      final noClock = _Harness()..now = const Duration(microseconds: -1);
      expect(noClock.sample(), isNull);
      expect(noClock.inspect(), isNull);
    },
  );

  test('an expired partial header is not repaired by matching late bytes', () {
    final h = _Harness();
    final fixture = h.sample()!;
    final bytes = _join(_serverInit(), _raw());
    expect(
      fixture.accept(h.session, Uint8List.sublistView(bytes, 0, 19)),
      RfbNegotiationObservation.accepted,
    );
    h.now += RfbNegotiationFixture.lifetime - const Duration(microseconds: 1);
    expect(fixture.recheck(h.session), isTrue);
    h.now += const Duration(microseconds: 1);
    expect(
      fixture.accept(h.session, Uint8List.sublistView(bytes, 19)),
      RfbNegotiationObservation.rejected,
    );
    expect(fixture.frameFor(h.session), isNull);
  });

  test('sampling scope after the clock catches a clock-triggered change', () {
    final h = _Harness();
    final fixture = h.sample()!;
    final frame = h.showFirstFrame(fixture);
    h.onClock = () {
      h.authenticationCurrent = false;
      return h.now;
    };
    expect(
      fixture.accept(h.session, _raw()),
      RfbNegotiationObservation.rejected,
    );
    expect(frame.isAvailable, isFalse);
  });

  test('in-scope teardown during a check cannot be undone by valid inputs', () {
    final h = _Harness();
    final fixture = h.sample()!;
    final frame = h.showFirstFrame(fixture);
    h.onScope = () => fixture.retire(h.session);
    expect(
      fixture.accept(h.session, _raw()),
      RfbNegotiationObservation.rejected,
    );
    expect(frame.isAvailable, isFalse);
    h.onScope = null;
    expect(fixture.recheck(h.session), isFalse);
  });

  test(
    'a failing scope adapter retires and revokes rather than leaking errors',
    () {
      final h = _Harness();
      final fixture = h.sample()!;
      final frame = h.showFirstFrame(fixture);
      h.onScope = () => throw StateError('fixture scope unavailable');
      expect(fixture.recheck(h.session), isFalse);
      expect(frame.isAvailable, isFalse);
    },
  );

  test(
    'checking scope cannot reenter pixel observation for the same owner',
    () {
      final h = _Harness();
      final fixture = h.sample()!;
      final original = h.showFirstFrame(fixture);
      RfbNegotiationObservation? nested;
      h.onScope = () {
        h.onScope = null;
        nested = fixture.accept(h.session, _raw(red: 8));
      };
      expect(fixture.frameFor(h.session), same(original));
      expect(nested, RfbNegotiationObservation.rejected);
      expect(original.isAvailable, isTrue);
    },
  );
}
