import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/offline_overview.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/ui/connections_page.dart';

class _Vault implements CredentialVault {
  int accesses = 0;

  @override
  Future<void> store(String id, ApiCredentials credentials) async => accesses++;

  @override
  Future<ApiCredentials?> retrieve(String id) async {
    accesses++;
    return null;
  }

  @override
  Future<void> remove(String id) async => accesses++;
}

class _LockPlatform implements AppLockPlatform {
  _LockPlatform({this.enabled = false});
  final bool enabled;
  @override
  Future<bool> readAppLock() async => enabled;

  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      enabled && action == AppLockAction.open
      ? AppLockProof.verified
      : AppLockProof.unavailable;

  @override
  Future<void> commitPolicy(AppLockAction action) =>
      throw StateError('No writes');
}

const _selected = ConnectionProfile(
  id: 'inactive',
  name: 'Inactive lab',
  endpoint: 'https://notshown.invalid:8006',
);
const _active = ConnectionProfile(
  id: 'active',
  name: 'Active lab',
  endpoint: 'https://active.invalid:8006',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProfileRepository repository;
  late AppController controller;
  late AppLockController lock;
  late _Vault vault;
  late DateTime wallClock;
  late OfflineOverview sample;
  late GlobalKey<NavigatorState> navigator;
  int gateways = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    vault = _Vault();
    repository = ProfileRepository(prefs, vault);
    const creds = ApiCredentials(tokenId: 'test@pve!app', secret: 'notvisible');
    await repository.save(_selected, creds);
    await repository.save(_active, creds);
    await repository.setOfflineOverviewEnabled(_selected.id, true);
    sample = OfflineOverview(
      fetchedAt: DateTime.now().subtract(const Duration(days: 6, hours: 23)),
      totalNodes: 3,
      onlineNodes: 1,
      totalGuests: 37,
      runningGuests: 10,
      stoppedGuests: 13,
    );
    await repository.saveOfflineOverview(_selected.id, sample);
    wallClock = sample.fetchedAt.add(
      OfflineOverview.maxAge - const Duration(seconds: 30),
    );
    navigator = GlobalKey<NavigatorState>();
    gateways = 0;
    lock = AppLockController(_LockPlatform());
    await lock.load();
    controller =
        AppController(
            repository: repository,
            gatewayFactory: (_, _) {
              gateways++;
              throw StateError('Preview must never open a gateway');
            },
            inventoryClock: () => wallClock,
          )
          ..profiles = repository.readProfiles()
          ..active = _active;
  });

  tearDown(() {
    lock.dispose();
    controller.dispose();
  });

  Future<void> openReview(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppLockScope(
        lock: lock,
        child: MaterialApp(
          navigatorKey: navigator,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: ConnectionsPage(controller: controller),
        ),
      ),
    );
    final action = find.byKey(const ValueKey('connection-actions-inactive'));
    await tester.scrollUntilVisible(
      action,
      140,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    await tester.tap(action);
    await tester.pumpAndSettle();
    final item = find.text('Preview saved counts');
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  Future<void> approve(WidgetTester tester) async {
    final button = find.text('Show saved counts');
    await tester.ensureVisible(button);
    await tester.tap(button);
    // The SharedPreferences queue was seeded by ordinary Dart async setup.
    // Let that queue deliver its completion into the widget test zone.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'explicit narrow-screen review keeps counts and local metadata private',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final before = vault.accesses;
      await openReview(tester);
      expect(find.text('37'), findsNothing);
      expect(find.text('https://notshown.invalid:8006'), findsNothing);
      await approve(tester);
      expect(
        find.text('37'),
        findsOneWidget,
        reason:
            'Visible route: ${tester.widgetList<Text>(find.byType(Text)).map((widget) => widget.data).toList()}',
      );
      expect(find.textContaining('Not live'), findsOneWidget);
      expect(find.text('https://notshown.invalid:8006'), findsNothing);
      expect(tester.takeException(), isNull);
      final close = find.text('Close');
      await tester.ensureVisible(close);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(find.text('37'), findsNothing);
      expect(controller.active?.id, _active.id);
      expect(gateways, 0);
      expect(vault.accesses, before);
    },
  );

  testWidgets('foreground cover and return never restores the payload', (
    tester,
  ) async {
    await openReview(tester);
    await approve(tester);
    expect(
      find.text('37'),
      findsOneWidget,
      reason:
          'Visible route: ${tester.widgetList<Text>(find.byType(Text)).map((widget) => widget.data).toList()}',
    );
    navigator.currentState!.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Cover')),
      ),
    );
    await tester.pumpAndSettle();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('37', skipOffstage: false), findsNothing);
    expect(find.text('Preview closed'), findsOneWidget);
    expect(find.text('Show saved counts'), findsNothing);
  });

  testWidgets('expiry and same-bytes replacement cannot restore counts', (
    tester,
  ) async {
    await openReview(tester);
    await approve(tester);
    expect(
      find.text('37'),
      findsOneWidget,
      reason:
          'Visible route: ${tester.widgetList<Text>(find.byType(Text)).map((widget) => widget.data).toList()}',
    );
    // A backwards wall-clock step cannot extend the already observed deadline.
    wallClock = wallClock.subtract(const Duration(minutes: 10));
    await tester.pump(const Duration(seconds: 31));
    expect(find.text('37'), findsNothing);
    expect(find.text('Preview closed'), findsOneWidget);
    await tester.runAsync(
      () => repository.saveOfflineOverview(_selected.id, sample),
    );
    await tester.pump();
    expect(find.text('37'), findsNothing);
  });
  testWidgets('background and resume retire the previous inspected payload', (
    tester,
  ) async {
    await openReview(tester);
    await approve(tester);
    expect(find.text('37'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('37', skipOffstage: false), findsNothing);
    expect(find.text('Preview closed'), findsOneWidget);
    expect(gateways, 0);
  });

  testWidgets(
    'known clearing retires the rendered payload without route cover',
    (tester) async {
      await openReview(tester);
      await approve(tester);
      expect(find.text('37'), findsOneWidget);
      final config = repository.offlineCacheScope(_selected.id);
      await tester.runAsync(
        () => repository.clearOfflineCaches(_selected.id, scope: config),
      );
      await tester.pumpAndSettle();
      expect(find.text('37', skipOffstage: false), findsNothing);
      expect(find.text('Preview closed'), findsOneWidget);
      expect(gateways, 0);
    },
  );
  testWidgets('privacy-lock revocation hides the payload after unlock', (
    tester,
  ) async {
    lock.dispose();
    lock = AppLockController(_LockPlatform(enabled: true));
    await lock.load();
    await lock.authenticate(AppLockAction.open);
    await openReview(tester);
    await approve(tester);
    expect(find.text('37'), findsOneWidget);
    lock.profileChanged();
    await tester.pump();
    expect(lock.accessible, isFalse);
    expect(find.text('37', skipOffstage: false), findsNothing);
    await lock.authenticate(AppLockAction.open);
    await tester.pumpAndSettle();
    expect(lock.accessible, isTrue);
    expect(find.text('37', skipOffstage: false), findsNothing);
    expect(find.text('Preview closed'), findsOneWidget);
  });
}
