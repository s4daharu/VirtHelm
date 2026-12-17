import 'package:flutter/material.dart';

import '../core/app_lock.dart';

class AppLockScope extends InheritedNotifier<AppLockController> {
  const AppLockScope({
    super.key,
    required AppLockController lock,
    required super.child,
  }) : super(notifier: lock);

  static AppLockController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppLockScope>()?.notifier;
}

class AppLockScreen extends StatelessWidget {
  const AppLockScreen({super.key, required this.lock});
  final AppLockController lock;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 40),
              const SizedBox(height: 16),
              Text(
                lock.busy ? 'Checking app lock…' : 'VirtHelm locked',
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              if (lock.busy)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                )
              else ...[
                if (lock.message case final message?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(liveRegion: true, child: Text(message)),
                  ),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: lock.policyKnown
                      ? () => lock.authenticate(AppLockAction.open)
                      : lock.load,
                  child: Text(lock.policyKnown ? 'Unlock' : 'Try again'),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Use a strong biometric or your Android screen lock. If your device lock changed, set a secure screen lock in Android settings, return here and try again. This does not sign in to Proxmox.',
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
