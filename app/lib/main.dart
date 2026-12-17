import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/app_controller.dart';
import 'core/app_lock.dart';
import 'core/app_preferences.dart';
import 'core/device_connectivity.dart';
import 'core/notification_navigation.dart';
import 'core/profile_repository.dart';
import 'ui/app_lock_screen.dart';
import 'ui/connect_page.dart';
import 'ui/connections_page.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  runApp(
    VirtHelmApp(
      repository: ProfileRepository(preferences, SecureCredentialVault()),
    ),
  );
}

class VirtHelmApp extends StatefulWidget {
  const VirtHelmApp({
    super.key,
    required this.repository,
    this.incidentNavigation,
    this.appLockPlatform = const AndroidAppLock(),
    this.allowAppLockEnrollment = appLockPreview,
  });

  final ProfileRepository repository;
  final AppLockPlatform appLockPlatform;
  final bool allowAppLockEnrollment;
  final IncidentNotificationNavigation? incidentNavigation;

  @override
  State<VirtHelmApp> createState() => _VirtHelmAppState();
}

class _VirtHelmAppState extends State<VirtHelmApp> with WidgetsBindingObserver {
  late final AppController controller;
  late final AppLockController _lock;
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  bool _started = false;
  bool _visible = false;
  bool _resumed = true;
  String? _lastProfileId;
  IncidentNavigationRequest? _queuedNavigation;
  late final ValueNotifier<AppThemePreference> _themePreference;
  late final ValueNotifier<bool> _highContrast;
  late final ValueNotifier<bool> _reduceMotion;
  late final StreamSubscription<DeviceNetworkState> _networkSubscription;
  late final IncidentNotificationNavigation _incidentNavigation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _incidentNavigation =
        widget.incidentNavigation ??
        const AndroidIncidentNotificationNavigation();
    controller = AppController(
      repository: widget.repository,
      incidentNavigationTargetResolver: _incidentNavigation,
    );
    _lock = AppLockController(
      widget.appLockPlatform,
      allowEnrollment: widget.allowAppLockEnrollment,
    );
    final initial =
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    _resumed = initial == AppLifecycleState.resumed;
    _lock.lifecycle(initial);
    if (widget.appLockPlatform case final AndroidAppLock platform) {
      platform.listenForCover(_coverForResume);
    }
    _incidentNavigation.listen(_requestNavigation);
    _themePreference = ValueNotifier(controller.themePreference);
    _highContrast = ValueNotifier(controller.highContrast);
    _reduceMotion = ValueNotifier(controller.reduceMotion);
    controller.addListener(_syncVisualPreferences);
    _networkSubscription = deviceNetworkChanges().listen(
      controller.setDeviceNetworkState,
      onError: (Object _) =>
          controller.setDeviceNetworkState(DeviceNetworkState.unknown),
    );
    _lock.addListener(_syncAccess);
    unawaited(_lock.load());
  }

  Future<void> _coverForResume(bool promptWasActive) async {
    if (!mounted) return;
    // Never let a resumed surface expose an earlier grant, even if the
    // Flutter lifecycle message arrived late. The credential prompt can
    // legitimately finish just before this call.
    if (!promptWasActive && _lock.enabled && _lock.accessible) {
      _lock.profileChanged();
    }
    await WidgetsBinding.instance.endOfFrame;
  }

  void _requestNavigation(IncidentNavigationRequest request) {
    if (!mounted) return;
    if (!_visible) {
      _queuedNavigation = request;
      return;
    }
    controller.requestIncidentCenter(request);
  }

  void _syncAccess() {
    final visible = _resumed && _lock.accessible;
    if (visible == _visible) return;
    _visible = visible;
    if (!_started && visible) {
      _started = true;
      unawaited(controller.initialize());
    } else if (_started) {
      controller.setForeground(visible);
    }
    if (!visible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_visible || _messenger.currentState == null) return;
      final notice = _lock.takePolicyNotice();
      if (notice != null) {
        _messenger.currentState?.showSnackBar(SnackBar(content: Text(notice)));
      }
    });
    final queued = _queuedNavigation;
    _queuedNavigation = null;
    if (queued != null) controller.requestIncidentCenter(queued);
    unawaited(_consumePendingIncidentNavigation());
  }

  Future<void> _consumePendingIncidentNavigation() async {
    final request = await _incidentNavigation.takePendingIncidentIntent();
    if (request != null) {
      _requestNavigation(request);
    }
  }

  // Keep the MaterialApp rebuild scoped to rare theme changes. Inventory,
  // task and incident notifications rebuild only the active shell subtree.
  void _syncVisualPreferences() {
    final profileId = controller.active?.id;
    final changed = _lastProfileId != profileId;
    _lastProfileId = profileId;
    if (changed && controller.initialized) {
      _queuedNavigation = null;
      _lock.profileChanged();
    }
    if (_themePreference.value != controller.themePreference) {
      _themePreference.value = controller.themePreference;
    }
    if (_highContrast.value != controller.highContrast) {
      _highContrast.value = controller.highContrast;
    }
    if (_reduceMotion.value != controller.reduceMotion) {
      _reduceMotion.value = controller.reduceMotion;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _lock.lifecycle(state);
    _syncAccess();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.appLockPlatform case final AndroidAppLock platform) {
      platform.listenForCover(null);
    }
    _lock.removeListener(_syncAccess);
    _lock.dispose();
    controller.removeListener(_syncVisualPreferences);
    _themePreference.dispose();
    _highContrast.dispose();
    _reduceMotion.dispose();
    unawaited(_networkSubscription.cancel());
    _incidentNavigation.dispose();
    controller.dispose();
    super.dispose();
  }

  Widget _home() {
    if (!controller.initialized) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (controller.active == null) {
      if (controller.profiles.isNotEmpty) {
        return ConnectionsPage(controller: controller, chooserMode: true);
      }
      return ConnectPage(controller: controller);
    }
    return ShellPage(controller: controller);
  }

  @override
  Widget build(BuildContext context) => AppLockScope(
    lock: _lock,
    child: ListenableBuilder(
      listenable: _lock,
      builder: (context, _) {
        // Replace the root navigator entirely. No offstage private routes,
        // dialogs, keyboard focus or accessibility nodes remain behind the gate.
        if (!_lock.accessible) {
          return MaterialApp(
            key: const ValueKey('lock-gate'),
            debugShowCheckedModeBanner: false,
            theme: virthelmTheme(
              Brightness.light,
              highContrast: _highContrast.value,
            ),
            darkTheme: virthelmTheme(
              Brightness.dark,
              highContrast: _highContrast.value,
            ),
            home: AppLockScreen(lock: _lock),
          );
        }
        return _unlockedApp();
      },
    ),
  );

  Widget _unlockedApp() => ValueListenableBuilder<AppThemePreference>(
    valueListenable: _themePreference,
    builder: (context, themePreference, _) => ValueListenableBuilder<bool>(
      valueListenable: _highContrast,
      builder: (context, highContrast, _) => ValueListenableBuilder<bool>(
        valueListenable: _reduceMotion,
        builder: (context, reduceMotion, _) {
          final amoled = themePreference == AppThemePreference.amoled;
          return MaterialApp(
            title: 'VirtHelm',
            scaffoldMessengerKey: _messenger,
            debugShowCheckedModeBanner: false,
            theme: virthelmTheme(Brightness.light, highContrast: highContrast),
            darkTheme: virthelmTheme(
              Brightness.dark,
              amoled: amoled,
              highContrast: highContrast,
            ),
            highContrastTheme: virthelmTheme(
              Brightness.light,
              highContrast: true,
            ),
            highContrastDarkTheme: virthelmTheme(
              Brightness.dark,
              amoled: amoled,
              highContrast: true,
            ),
            themeAnimationDuration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 200),
            themeMode: switch (themePreference) {
              AppThemePreference.system => ThemeMode.system,
              AppThemePreference.light => ThemeMode.light,
              AppThemePreference.dark => ThemeMode.dark,
              AppThemePreference.amoled => ThemeMode.dark,
            },
            builder: (context, child) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: media.copyWith(
                  disableAnimations: media.disableAnimations || reduceMotion,
                ),
                child: child!,
              );
            },
            home: AnimatedBuilder(
              animation: controller,
              builder: (context, _) => _home(),
            ),
          );
        },
      ),
    ),
  );
}
