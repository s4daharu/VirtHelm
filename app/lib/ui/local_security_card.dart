import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_lock.dart';
import '../core/local_security.dart';
import 'app_lock_screen.dart';
import 'settings_ledger.dart';

class LocalSecurityCard extends StatefulWidget {
  const LocalSecurityCard({
    super.key,
    this.platform = const AndroidLocalSecurity(),
  });

  final LocalSecurityPlatform platform;

  @override
  State<LocalSecurityCard> createState() => _LocalSecurityCardState();
}

class _LocalSecurityCardState extends State<LocalSecurityCard> {
  bool? _protected;
  bool _canProbe = false;
  bool _loading = true;
  bool _busy = false;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final results = await Future.wait<bool?>([
      widget.platform.screenProtected().then<bool?>(
        (value) => value,
        onError: (_) => null,
      ),
      widget.platform.probeAvailable().then<bool?>(
        (value) => value,
        onError: (_) => false,
      ),
    ]);
    if (!mounted) return;
    setState(() {
      _protected = results[0];
      _canProbe = results[1] == true;
      _loading = false;
    });
  }

  Future<void> _toggle(bool enabled) async {
    if (_busy || _protected == null) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    bool? confirmed;
    try {
      confirmed = await widget.platform.setScreenProtected(enabled);
    } catch (_) {
      // Do not display a preference that Android did not acknowledge.
    }
    if (!mounted) return;
    final applied = confirmed == enabled;
    setState(() {
      _busy = false;
      if (confirmed != null) _protected = confirmed;
      if (!applied) _feedback = 'Could not change screen protection.';
    });
  }

  Future<void> _test() async {
    if (_busy || !_canProbe) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    var result = DeviceUnlockTest.unavailable;
    try {
      result = await widget.platform.testDeviceUnlock();
    } catch (_) {
      // An unavailable bridge must never be treated as authentication.
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _feedback = switch (result) {
        DeviceUnlockTest.verified =>
          'Device unlock test passed. App lock is not enabled.',
        DeviceUnlockTest.cancelled => 'Device unlock test cancelled.',
        DeviceUnlockTest.unavailable =>
          'Android could not verify device unlock.',
      };
    });
  }

  Future<void> _confirmLock(AppLockController lock) async {
    if (lock.busy || _busy || !_canProbe) return;
    final enabling = !lock.enabled;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(enabling ? 'Enable app lock?' : 'Disable app lock?'),
        content: Text(
          enabling
              ? 'Use a strong biometric or Android screen lock every time you return or switch connections. Screenshots are blocked. Open screens will close. Keep a secure screen lock set to avoid losing access. Scheduled checks and notifications are separate.'
              : 'Anyone with access to your unlocked phone could open VirtHelm. Your previous screen capture setting will be restored.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Verify'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true || enabling == lock.enabled) return;
    await lock.authenticate(
      enabling ? AppLockAction.enable : AppLockAction.disable,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lock = AppLockScope.maybeOf(context);
    final locked = lock?.enabled == true;
    return SettingsRule(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (lock != null && (lock.allowEnrollment || locked))
            SwitchListTile(
              key: const Key('app-lock'),
              contentPadding: EdgeInsets.zero,
              title: const Text('App lock'),
              subtitle: Text(
                _loading
                    ? 'Checking Android support…'
                    : !_canProbe
                    ? 'Requires Android 11 or newer and a secure screen lock.'
                    : 'Verify on return and when switching connections.',
              ),
              value: locked,
              onChanged: _loading || !_canProbe || _busy || lock.busy
                  ? null
                  : (_) => _confirmLock(lock),
            ),
          SwitchListTile(
            key: const Key('local-screen-protection'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Screen capture protection'),
            subtitle: Text(
              locked
                  ? 'Always on while app lock is enabled.'
                  : _loading
                  ? 'Checking Android setting…'
                  : _protected == null
                  ? 'Android setting unavailable'
                  : 'Blocks screenshots and recent-app previews.',
            ),
            value: locked || (_protected ?? false),
            onChanged: locked || _loading || _protected == null || _busy
                ? null
                : _toggle,
          ),
          if (_canProbe && !locked)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  key: const Key('test-device-unlock'),
                  onPressed: _busy ? null : _test,
                  child: const Text('Test device unlock'),
                ),
              ),
            ),
          if (!locked && _feedback != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Semantics(liveRegion: true, child: Text(_feedback!)),
            ),
        ],
      ),
    );
  }
}
