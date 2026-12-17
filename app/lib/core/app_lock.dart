import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const appLockPreview = bool.fromEnvironment('VIRTHELM_APP_LOCK_PREVIEW');

enum AppLockProof { verified, deviceCredential, cancelled, unavailable }

enum AppLockAction { open, enable, disable }

abstract interface class AppLockPlatform {
  Future<bool> readAppLock();

  /// Policy changes are committed by Android, never by an unverified Dart setter.
  Future<AppLockProof> verifyAppLock(AppLockAction action);
  Future<void> commitPolicy(AppLockAction action);
}

final class AndroidAppLock implements AppLockPlatform {
  const AndroidAppLock();

  static const _channel = MethodChannel('com.s4daharu.virthelm/local_security');

  @override
  Future<bool> readAppLock() async =>
      (await _channel.invokeMethod<bool>('appLockEnabled')) ??
      (throw const FormatException('Missing app lock state.'));

  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      switch (await _channel.invokeMethod<String>('verifyAppLock', {
        'action': action.name,
      })) {
        'verified' => AppLockProof.verified,
        'deviceCredential' => AppLockProof.deviceCredential,
        'cancelled' => AppLockProof.cancelled,
        _ => AppLockProof.unavailable,
      };

  @override
  Future<void> commitPolicy(AppLockAction action) async {
    final committed = await _channel.invokeMethod<bool>('commitAppLock', {
      'action': action.name,
    });
    if (committed != true) throw const FormatException('Policy not saved.');
  }

  // On Android a locked app can briefly show the previously rendered surface
  // after a resume. Keep a native curtain over it until Flutter has replaced
  // its navigator. Android checks the lifecycle sequence before removing it.
  void listenForCover(Future<void> Function(bool)? onCover) {
    _channel.setMethodCallHandler(
      onCover == null
          ? null
          : (call) async {
              if (call.method != 'coverForResume') return false;
              await onCover(call.arguments == true);
              return true;
            },
    );
  }
}

/// Device-local UI privacy, independent of remote authentication and scheduled
/// checks. Only the enrollment policy survives restart; never an unlock grant.
final class AppLockController extends ChangeNotifier {
  AppLockController(this._platform, {this.allowEnrollment = appLockPreview});

  final AppLockPlatform _platform;
  final bool allowEnrollment;
  bool _disposed = false;
  bool? _enabled;
  bool _busy = false;
  bool _granted = false;
  int _profileRevision = 0;
  int _backgroundRevision = 0;
  bool _background = false;
  AppLifecycleState _state = AppLifecycleState.resumed;
  Timer? _awaitingFocus;
  String? _message;
  String? _policyNotice;

  String? takePolicyNotice() {
    final notice = _policyNotice;
    _policyNotice = null;
    return notice;
  }

  bool get enabled => _enabled == true;
  bool get policyKnown => _enabled != null;
  bool get busy => _busy;
  String? get message => _message;
  bool get accessible =>
      !_disposed &&
      !_busy &&
      (_enabled == false ||
          (enabled && _granted && _state == AppLifecycleState.resumed));

  Future<bool?> _read() async {
    try {
      return await _platform.readAppLock().timeout(const Duration(seconds: 5));
    } catch (_) {
      return null;
    }
  }

  Future<void> load() async {
    if (_disposed || _busy || policyKnown) return;
    _busy = true;
    notifyListeners();
    final policy = await _read();
    if (_disposed) return;
    _enabled = policy;
    _busy = false;
    _message = policy == null ? 'Could not check app lock. Try again.' : null;
    notifyListeners();
  }

  void _revoke() {
    _granted = false;
    _awaitingFocus?.cancel();
    _awaitingFocus = null;
  }

  void profileChanged() {
    if (_disposed) return;
    _profileRevision++;
    _revoke();
    if (enabled) notifyListeners();
  }

  void lifecycle(AppLifecycleState state) {
    if (_disposed || _state == state) return;
    _state = state;
    if (state == AppLifecycleState.detached) {
      _profileRevision++;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (!_background) _backgroundRevision++;
      _background = true;
    }
    if (state == AppLifecycleState.resumed) _background = false;
    if (state != AppLifecycleState.resumed) {
      _revoke();
    } else if (_awaitingFocus?.isActive == true) {
      _revoke();
      _granted = true;
    }
    if (enabled || _busy) notifyListeners();
  }

  Future<void> authenticate(AppLockAction action) async {
    if (_disposed ||
        _busy ||
        !policyKnown ||
        _state != AppLifecycleState.resumed) {
      return;
    }
    switch (action) {
      case AppLockAction.open:
        if (!enabled || accessible) return;
      case AppLockAction.enable:
        if (enabled || !allowEnrollment) return;
      case AppLockAction.disable:
        if (!enabled || !accessible) return;
    }
    final revision = _profileRevision;
    final background = _backgroundRevision;
    _revoke();
    _busy = true;
    _message = null;
    notifyListeners();
    var proof = AppLockProof.unavailable;
    try {
      proof = await _platform
          .verifyAppLock(action)
          .timeout(const Duration(minutes: 2));
    } catch (_) {
      // The prompt or policy write may have failed. Recheck the native policy
      // even when the method reply was lost; never infer a successful unlock.
    }
    if (_disposed) return;
    final expected = action != AppLockAction.disable;
    // BiometricPrompt may launch a separate credential activity. A real,
    // Keystore-verified device credential may survive that one round trip;
    // an ordinary biometric callback cannot survive a background transition.
    final freshProof =
        revision == _profileRevision &&
        (_state == AppLifecycleState.resumed ||
            _state == AppLifecycleState.inactive) &&
        ((proof == AppLockProof.verified &&
                background == _backgroundRevision) ||
            (proof == AppLockProof.deviceCredential &&
                _backgroundRevision - background <= 1));
    final proofBackground = _backgroundRevision;
    var accepted = freshProof;
    if (freshProof && action != AppLockAction.open) {
      try {
        await _platform
            .commitPolicy(action)
            .timeout(const Duration(seconds: 5));
      } catch (_) {
        accepted = false;
      }
    }
    if (_disposed) return;
    final policy = action == AppLockAction.open ? _enabled : await _read();
    if (_disposed) return;
    _enabled = policy;
    _busy = false;
    if (action != AppLockAction.open) {
      _policyNotice = switch (policy) {
        null => 'Check your app lock setting in Security & privacy.',
        true => 'App lock is enabled.',
        false when action == AppLockAction.enable =>
          'App lock was not enabled.',
        false => 'App lock is disabled.',
      };
    }
    if (policy == null) {
      _message = 'Could not check app lock. Try again.';
    } else if (accepted &&
        revision == _profileRevision &&
        proofBackground == _backgroundRevision &&
        policy == expected) {
      if (_state == AppLifecycleState.resumed) {
        _granted = true;
      } else if (_state == AppLifecycleState.inactive) {
        // The Android prompt can return its proof just before focus returns.
        // Do not grant on a later pause/background transition or stale resume.
        _awaitingFocus = Timer(const Duration(seconds: 2), _revoke);
      }
    } else {
      _message = proof == AppLockProof.cancelled
          ? 'Unlock cancelled.'
          : 'Android could not verify this request. Try again.';
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _revoke();
    super.dispose();
  }
}
