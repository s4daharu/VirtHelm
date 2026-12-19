import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_lock.dart';
import 'package:virthelm/ui/app_lock_screen.dart';
import 'package:virthelm/core/incident_center.dart';
import 'package:virthelm/core/incident_history.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/incident_center_tab.dart';

const _profile = ConnectionProfile(
  id: 'fixture',
  name: 'private-profile',
  endpoint: 'https://example.invalid',
);
const _creds = ApiCredentials(tokenId: 'fixture@pve!test', secret: 'fixture');

class _Vault extends Fake implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => _creds;
  @override
  Future<void> store(String id, ApiCredentials c) async {}
}

class _Lock extends Fake implements AppLockPlatform {
  @override
  Future<bool> readAppLock() async => true;
  @override
  Future<AppLockProof> verifyAppLock(AppLockAction action) async =>
      AppLockProof.verified;
}

class _Gateway extends Fake implements PveGateway {
  int reads = 0;
  @override
  Future<String> version() async {
    reads++;
    return '9.2';
  }

  @override
  Future<Inventory> inventory() async {
    reads++;
    return Inventory.fromResources([
      {'type': 'node', 'node': 'example', 'status': 'online'},
    ]);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    reads++;
    return ReadCollection(values: []);
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    reads++;
    return ReadCollection(values: []);
  }

  @override
  void close() {}
}

void main() {
  final entry = find.byKey(const Key('history-shift-handoff'));
  final copy = find.byKey(const Key('history-shift-copy'));
  final navigator = GlobalKey<NavigatorState>();
  late AppController app;
  late _Gateway api;
  late List<String> copied;
  late AppLockController lock;
  var ownsHistory = true;
  Future<void> reveal(WidgetTester t, Finder target) async {
    for (var i = 0; i < 60 && target.hitTestable().evaluate().isEmpty; i++) {
      final dy = target.evaluate().isNotEmpty && t.getCenter(target).dy < 0
          ? 180.0
          : -180.0;
      await t.drag(find.byType(Scrollable).first, Offset(0, dy));
      await t.pumpAndSettle();
    }
    expect(target.hitTestable(), findsOneWidget);
  }

  Future<void> init(WidgetTester t, {bool narrow = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = narrow ? const Size(320, 840) : const Size(700, 1400);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({});
    final repo = ProfileRepository(
      await SharedPreferences.getInstance(),
      _Vault(),
    );
    await repo.save(_profile, _creds);
    api = _Gateway();
    app = AppController(repository: repo, gatewayFactory: (_, _) => api);
    await app.activate(_profile);
    addTearDown(app.dispose);
    final now = DateTime.now().toUtc();
    IncidentHistoryEntry row(String id, String text) => IncidentHistoryEntry(
      occurrenceId: id,
      fingerprint: 'private-fingerprint',
      severity: CockpitIncidentSeverity.warning,
      source: CockpitIncidentSource.rule,
      title: text,
      detail: 'private-detail',
      firstSeen: now.subtract(const Duration(hours: 2)),
      lastSeen: now.subtract(const Duration(hours: 1)),
    );
    app.incidentHistory = [
      row('id-private1', 'private-filter'),
      row('id-private2', 'other'),
    ];
    copied = [];
    ownsHistory = true;
    lock = AppLockController(_Lock());
    await lock.load();
    await lock.authenticate(AppLockAction.open);
    addTearDown(lock.dispose);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
          child: AppLockScope(lock: lock, child: child!),
        ),
        home: AnimatedBuilder(
          animation: app,
          builder: (_, _) => Scaffold(
            body: IncidentCenterTab(
              controller: app,
              ownsHistory: () => ownsHistory,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final tab = find.byKey(const Key('incident-history-view'));
    await reveal(t, tab);
    await t.tap(tab);
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await reveal(t, target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets(
    'History preview copies only displayed matching aggregate on explicit tap at 320dp/200%',
    (t) async {
      await init(t, narrow: true);
      final reads = api.reads;
      final search = find.byKey(const Key('incident-search'));
      await reveal(t, search);
      await t.enterText(search, 'private-filter');
      t.testTextInput.hide();
      await t.pumpAndSettle();
      await tap(t, entry);
      final reportFinder = find.byKey(const Key('history-shift-text'));
      if (reportFinder.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          reportFinder,
          180,
          scrollable: find.byType(Scrollable).first,
        );
      }
      final report = t
          .widget<Text>(find.byKey(const Key('history-shift-text')))
          .data!;
      expect(report, contains('1 of 2 retained occurrences'));
      expect(report, contains('text filter applied'));
      expect(report, isNot(contains('private')));
      expect(copied, isEmpty);
      await tap(t, copy);
      expect(copied, [report]);
      expect(api.reads, reads);
      expect(t.takeException(), isNull);
      app.setForeground(false);
    },
  );
  testWidgets(
    'held Prepare cannot open after a filter is changed and restored',
    (t) async {
      await init(t);
      final prepare = t.widget<OutlinedButton>(entry).onPressed!;
      final changed = t
          .widget<TextField>(find.byKey(const Key('incident-search')))
          .onChanged!;
      changed('private-filter');
      changed('');
      prepare();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('history-shift-text')), findsNothing);
      expect(copied, isEmpty);
      app.setForeground(false);
    },
  );
  for (final change in [
    'cover',
    'history',
    'profile',
    'foreground',
    'elapsed',
    'lock and unlock',
    'source ownership',
  ]) {
    testWidgets('held copy cannot export after $change', (t) async {
      await init(t);
      await tap(t, entry);
      await t.ensureVisible(copy);
      final held = t.widget<FilledButton>(copy).onPressed!;
      switch (change) {
        case 'cover':
          final nav = navigator.currentState!;
          nav.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
          nav.pop();
        case 'history':
          app.incidentHistory = List.of(app.incidentHistory);
        case 'profile':
          app.active = const ConnectionProfile(
            id: 'new',
            name: 'other',
            endpoint: 'https://example.invalid',
          );
        case 'foreground':
          app.setForeground(false);
        case 'lock and unlock':
          lock.profileChanged();
          await lock.authenticate(AppLockAction.open);
        case 'source ownership':
          ownsHistory = false;
        case 'elapsed':
          await t.pump(const Duration(minutes: 5));
      }
      held();
      await t.pump();
      expect(copied, isEmpty);
      app.setForeground(false);
    });
  }
}
