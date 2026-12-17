import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/notification_navigation.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/main.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/ui/connections_page.dart';
import 'package:virthelm/ui/local_security_card.dart';
import 'package:virthelm/ui/shell.dart';

class _Bridge implements AppLockPlatform {
  bool? enabled = true;
  Completer<bool>? delayedRead;
  final calls = <AppLockAction>[];
  final commits = <AppLockAction>[];
  @override
  Future<void> commitPolicy(AppLockAction action) async {
    commits.add(action);
    enabled = action == AppLockAction.enable;
  }

  final replies = <Completer<AppLockProof>>[];

  @override
  Future<bool> readAppLock() async {
    if (delayedRead case final pending?) return pending.future;
    return enabled ?? (throw const FormatException('private error'));
  }

  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async {
    calls.add(action);
    final reply = Completer<AppLockProof>();
    replies.add(reply);
    return reply.future;
  }
}

class _Vault implements CredentialVault {
  int reads = 0;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async {
    reads++;
    return null;
  }

  @override
  Future<void> remove(String id) async {}
}

class _Navigation extends AndroidIncidentNotificationNavigation {
  int reads = 0;
  bool hasPending = true;
  late IncidentNavigationHandler deliver;
  @override
  Future<IncidentNavigationRequest?> takePendingIncidentIntent() async {
    reads++;
    return hasPending ? const IncidentNavigationRequest() : null;
  }

  @override
  void listen(IncidentNavigationHandler handler) => deliver = handler;
  @override
  void dispose() {}
}

Future<ProfileRepository> _repository(
  _Vault vault, {
  bool active = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final repo = ProfileRepository(await SharedPreferences.getInstance(), vault);
  await repo.save(
    const ConnectionProfile(
      id: 'synthetic',
      name: 'Private lab',
      endpoint: 'https://test.invalid:8006',
    ),
    const ApiCredentials(tokenId: 'test@pve!test', secret: 'synthetic'),
  );
  await repo.setActive(active ? 'synthetic' : null);
  return repo;
}

void _background(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

void _resume(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void main() {
  testWidgets(
    'delayed off policy keeps notification taps until the foreground without prompting',
    (tester) async {
      final bridge = _Bridge()..delayedRead = Completer<bool>();
      final navigation = _Navigation()..hasPending = false;
      final vault = _Vault();
      await tester.pumpWidget(
        VirtHelmApp(
          repository: await _repository(vault, active: true),
          appLockPlatform: bridge,
          incidentNavigation: navigation,
        ),
      );
      navigation.deliver(const IncidentNavigationRequest());
      _background(tester);
      bridge.delayedRead!.complete(false);
      await tester.pump();
      expect(vault.reads, 0);
      expect(navigation.reads, 0);
      _resume(tester);
      await tester.pumpAndSettle();
      expect(vault.reads, 1);
      expect(navigation.reads, 1);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        3,
      );
      _background(tester);
      navigation.deliver(const IncidentNavigationRequest());
      _resume(tester);
      await tester.pumpAndSettle();
      expect(navigation.reads, 2);
      expect(bridge.calls, isEmpty);
      expect(find.byType(AppLockScreen), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the active connection change closes the chooser and requires a new proof',
    (tester) async {
      final bridge = _Bridge();
      await tester.pumpWidget(
        VirtHelmApp(
          repository: await _repository(_Vault()),
          appLockPlatform: bridge,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unlock'));
      bridge.replies.last.complete(AppLockProof.verified);
      await tester.pumpAndSettle();
      final use = find.byKey(const ValueKey('connection-use-synthetic'));
      await tester.ensureVisible(use);
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(find.byType(ShellPage, skipOffstage: false), findsNothing);
      expect(find.text('Private lab', skipOffstage: false), findsNothing);
      await tester.tap(find.text('Unlock'));
      bridge.replies.last.complete(AppLockProof.verified);
      await tester.pumpAndSettle();
      expect(find.byType(ShellPage), findsOneWidget);
      expect(bridge.calls, [AppLockAction.open, AppLockAction.open]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'cold-start errors stay private; recovery and unlock fit at 200 percent',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final bridge = _Bridge()..enabled = null;
      final vault = _Vault();
      await tester.pumpWidget(
        VirtHelmApp(
          repository: await _repository(vault, active: true),
          appLockPlatform: bridge,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('private error'), findsNothing);
      expect(find.textContaining('Private lab'), findsNothing);
      expect(vault.reads, 0);
      bridge.enabled = true;
      final retry = find.text('Try again');
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      final unlock = find.text('Unlock');
      await tester.ensureVisible(unlock);
      await tester.tap(unlock);
      bridge.replies.last.complete(AppLockProof.unavailable);
      await tester.pumpAndSettle();
      expect(find.textContaining('Android settings'), findsOneWidget);
      expect(vault.reads, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('proof waiting for focus expires without granting later access', (
    tester,
  ) async {
    final bridge = _Bridge();
    final lock = AppLockController(bridge);
    addTearDown(lock.dispose);
    await lock.load();
    final attempt = lock.authenticate(AppLockAction.open);
    lock.lifecycle(AppLifecycleState.inactive);
    bridge.replies.last.complete(AppLockProof.verified);
    await attempt;
    await tester.pump(const Duration(seconds: 3));
    lock.lifecycle(AppLifecycleState.resumed);
    expect(lock.accessible, isFalse);
  });

  testWidgets(
    'Settings confirms opt-in, explains protection and never offers an unsafe off switch',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const channel = MethodChannel('com.s4daharu.virthelm/local_security');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'probeAvailable',
      );
      final bridge = _Bridge()..enabled = false;
      final lock = AppLockController(bridge, allowEnrollment: true);
      addTearDown(lock.dispose);
      await lock.load();
      await tester.pumpWidget(
        AppLockScope(
          lock: lock,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(children: const [LocalSecurityCard()]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('app-lock'));
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('Enable app lock?'), findsOneWidget);
      expect(bridge.calls, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(bridge.calls, isEmpty);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(bridge.calls, [AppLockAction.enable]);
      bridge.replies.last.complete(AppLockProof.verified);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      final capture = tester.widget<SwitchListTile>(
        find.byKey(const Key('local-screen-protection')),
      );
      expect(capture.onChanged, isNull);
      expect(capture.value, isTrue);
      expect(find.byKey(const Key('test-device-unlock')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cancelled enrollment shows clear feedback on returning to the app',
    (tester) async {
      final bridge = _Bridge()..enabled = false;
      await tester.pumpWidget(
        VirtHelmApp(
          repository: await _repository(_Vault()),
          appLockPlatform: bridge,
          allowAppLockEnrollment: true,
        ),
      );
      await tester.pumpAndSettle();
      final lock = AppLockScope.maybeOf(
        tester.element(find.byType(ConnectionsPage)),
      )!;
      final enrollment = lock.authenticate(AppLockAction.enable);
      await tester.pump();
      bridge.replies.last.complete(AppLockProof.cancelled);
      await enrollment;
      await tester.pumpAndSettle();
      expect(find.text('App lock was not enabled.'), findsOneWidget);
      expect(find.text('Private lab'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  test(
    'only a verified device credential can span one background round trip',
    () async {
      final bridge = _Bridge();
      final lock = AppLockController(bridge);
      addTearDown(lock.dispose);
      await lock.load();
      for (final proof in [
        AppLockProof.verified,
        AppLockProof.deviceCredential,
      ]) {
        final attempt = lock.authenticate(AppLockAction.open);
        lock.lifecycle(AppLifecycleState.hidden);
        lock.lifecycle(AppLifecycleState.paused);
        lock.lifecycle(AppLifecycleState.hidden);
        lock.lifecycle(AppLifecycleState.inactive);
        lock.lifecycle(AppLifecycleState.resumed);
        bridge.replies.last.complete(proof);
        await attempt;
        expect(lock.accessible, proof == AppLockProof.deviceCredential);
      }
      lock.profileChanged();
      final attempt = lock.authenticate(AppLockAction.open);
      for (var i = 0; i < 2; i++) {
        lock.lifecycle(AppLifecycleState.paused);
        lock.lifecycle(AppLifecycleState.resumed);
      }
      bridge.replies.last.complete(AppLockProof.deviceCredential);
      await attempt;
      expect(lock.accessible, isFalse);
    },
  );

  testWidgets(
    'a timed-out or switched-profile proof cannot commit enrollment',
    (tester) async {
      final bridge = _Bridge()..enabled = false;
      final lock = AppLockController(bridge, allowEnrollment: true);
      addTearDown(lock.dispose);
      await lock.load();
      final attempt = lock.authenticate(AppLockAction.enable);
      await tester.pump(const Duration(minutes: 3));
      await attempt;
      bridge.replies.last.complete(AppLockProof.verified);
      await tester.pump();
      expect(bridge.commits, isEmpty);
      final changed = lock.authenticate(AppLockAction.enable);
      lock.profileChanged();
      bridge.replies.last.complete(AppLockProof.verified);
      await changed;
      expect(bridge.commits, isEmpty);
    },
  );
  test(
    'lock is opt-in, native policy is authoritative even outside preview',
    () async {
      final bridge = _Bridge()..enabled = false;
      final lock = AppLockController(bridge, allowEnrollment: false);
      addTearDown(lock.dispose);
      expect(lock.accessible, isFalse);
      await lock.load();
      expect(lock.accessible, isTrue);
      await lock.authenticate(AppLockAction.enable);
      expect(bridge.calls, isEmpty);
      bridge.enabled = true;
      final restart = AppLockController(bridge, allowEnrollment: false);
      addTearDown(restart.dispose);
      await restart.load();
      expect(restart.accessible, isFalse);
      final unlock = restart.authenticate(AppLockAction.open);
      expect(restart.accessible, isFalse);
      bridge.replies.single.complete(AppLockProof.verified);
      await unlock;
      expect(restart.accessible, isTrue);
    },
  );

  test(
    'both enrollment and removal require their own successful proof',
    () async {
      final bridge = _Bridge()..enabled = false;
      final lock = AppLockController(bridge, allowEnrollment: true);
      addTearDown(lock.dispose);
      await lock.load();
      final enable = lock.authenticate(AppLockAction.enable);
      expect(lock.accessible, isFalse);
      bridge.replies.last.complete(AppLockProof.verified);
      await enable;
      expect(lock.enabled, isTrue);
      expect(lock.accessible, isTrue);
      final cancelled = lock.authenticate(AppLockAction.disable);
      bridge.replies.last.complete(AppLockProof.cancelled);
      await cancelled;
      expect(lock.enabled, isTrue);
      expect(lock.accessible, isFalse);
      await lock.authenticate(AppLockAction.disable);
      expect(bridge.calls, [AppLockAction.enable, AppLockAction.disable]);
      final unlock = lock.authenticate(AppLockAction.open);
      bridge.replies.last.complete(AppLockProof.verified);
      await unlock;
      final disable = lock.authenticate(AppLockAction.disable);
      bridge.replies.last.complete(AppLockProof.verified);
      await disable;
      expect(lock.enabled, isFalse);
      expect(lock.accessible, isTrue);
    },
  );

  test(
    'a resume alone cannot unlock; stale or duplicated proof cannot grant access',
    () async {
      final bridge = _Bridge();
      final lock = AppLockController(bridge);
      addTearDown(lock.dispose);
      await lock.load();
      final first = lock.authenticate(AppLockAction.open);
      await lock.authenticate(AppLockAction.open);
      expect(bridge.calls, hasLength(1));
      lock.lifecycle(AppLifecycleState.inactive);
      lock.lifecycle(AppLifecycleState.resumed);
      expect(lock.accessible, isFalse);
      lock.profileChanged();
      bridge.replies.single.complete(AppLockProof.verified);
      await first;
      expect(lock.accessible, isFalse);
      final second = lock.authenticate(AppLockAction.open);
      lock.lifecycle(AppLifecycleState.inactive);
      bridge.replies.last.complete(AppLockProof.verified);
      await second;
      expect(lock.accessible, isFalse);
      lock.lifecycle(AppLifecycleState.resumed);
      expect(lock.accessible, isTrue);
      lock.lifecycle(AppLifecycleState.paused);
      lock.lifecycle(AppLifecycleState.resumed);
      expect(lock.accessible, isFalse);
      final third = lock.authenticate(AppLockAction.open);
      lock.lifecycle(AppLifecycleState.paused);
      bridge.replies.last.complete(AppLockProof.verified);
      await third;
      lock.lifecycle(AppLifecycleState.resumed);
      expect(lock.accessible, isFalse);
    },
  );

  test('read errors and unavailable native proof never fail open', () async {
    final bridge = _Bridge()..enabled = null;
    final lock = AppLockController(bridge);
    addTearDown(lock.dispose);
    await lock.load();
    expect(lock.accessible, isFalse);
    expect(lock.message, isNot(contains('private error')));
    await lock.authenticate(AppLockAction.open);
    expect(bridge.calls, isEmpty);
    bridge.enabled = true;
    await lock.load();
    final result = lock.authenticate(AppLockAction.open);
    bridge.replies.last.complete(AppLockProof.unavailable);
    await result;
    expect(lock.accessible, isFalse);
    expect(lock.enabled, isTrue);
  });

  testWidgets(
    'security state loads before credentials or notification routing',
    (tester) async {
      final vault = _Vault();
      final bridge = _Bridge();
      final navigation = _Navigation();
      await tester.pumpWidget(
        VirtHelmApp(
          repository: await _repository(vault, active: true),
          appLockPlatform: bridge,
          incidentNavigation: navigation,
        ),
      );
      await tester.pumpAndSettle();
      expect(vault.reads, 0);
      expect(navigation.reads, 0);
      expect(find.text('Private lab'), findsNothing);
      expect(find.byType(AppLockScreen), findsOneWidget);
      navigation.deliver(const IncidentNavigationRequest());
      await tester.pumpAndSettle();
      expect(vault.reads, 0);
      await tester.tap(find.text('Unlock'));
      await tester.pump();
      bridge.replies.single.complete(AppLockProof.cancelled);
      await tester.pumpAndSettle();
      expect(vault.reads, 0);
      await tester.tap(find.text('Unlock'));
      bridge.replies.last.complete(AppLockProof.verified);
      await tester.pumpAndSettle();
      expect(vault.reads, 1);
      expect(navigation.reads, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'resume discards private routes and dialogs before showing the lock',
    (tester) async {
      final bridge = _Bridge();
      final navigation = _Navigation();
      await tester.pumpWidget(
        VirtHelmApp(
          repository: await _repository(_Vault()),
          appLockPlatform: bridge,
          incidentNavigation: navigation,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unlock'));
      bridge.replies.last.complete(AppLockProof.verified);
      await tester.pumpAndSettle();
      expect(find.text('Private lab'), findsOneWidget);
      final context = tester.element(find.byType(ConnectionsPage));
      unawaited(
        showDialog<void>(
          context: context,
          builder: (context) =>
              const AlertDialog(title: Text('Private confirmation')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Private confirmation'), findsOneWidget);
      _background(tester);
      _resume(tester);
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(find.text('Private lab', skipOffstage: false), findsNothing);
      expect(
        find.text('Private confirmation', skipOffstage: false),
        findsNothing,
      );
      expect(navigation.reads, 1);
      await tester.tap(find.text('Unlock'));
      bridge.replies.last.complete(AppLockProof.verified);
      await tester.pumpAndSettle();
      expect(find.text('Private lab'), findsOneWidget);
      expect(find.text('Private confirmation'), findsNothing);
      expect(navigation.reads, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('native policy must be a boolean and proof must be exact', (
    tester,
  ) async {
    const channel = MethodChannel('com.s4daharu.virthelm/local_security');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const platform = AndroidAppLock();
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    await expectLater(platform.readAppLock(), throwsFormatException);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'verifyAppLock');
      expect(call.arguments, {'action': 'open'});
      return 'unknown';
    });
    expect(
      await platform.verifyAppLock(AppLockAction.open),
      AppLockProof.unavailable,
    );
  });
}
