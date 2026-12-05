import 'dart:async';

import 'package:flutter/material.dart';

import '../core/local_security.dart';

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

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const Key('local-screen-protection'),
          title: const Text('Screen capture protection'),
          subtitle: Text(
            _loading
                ? 'Checking Android setting…'
                : _protected == null
                ? 'Android setting unavailable'
                : 'Blocks screenshots and recent-app previews.',
          ),
          value: _protected ?? false,
          onChanged: _loading || _protected == null || _busy ? null : _toggle,
        ),
        if (_canProbe)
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
        if (_feedback case final message?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Semantics(liveRegion: true, child: Text(message)),
          ),
      ],
    ),
  );
}
