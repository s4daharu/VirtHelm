import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'ui/qemu_console_fixture_demo.dart';

const _enabled =
    kDebugMode &&
    bool.fromEnvironment(
      'VIRTHELM_OFFLINE_CONSOLE_FIXTURE',
      defaultValue: false,
    );

void main() => runApp(
  _enabled ? const QemuConsoleFixtureDemo() : const _DisabledPreview(),
);

class _DisabledPreview extends StatelessWidget {
  const _DisabledPreview();

  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(
      body: SafeArea(
        child: Center(child: Text('Preview is disabled in this build.')),
      ),
    ),
  );
}
