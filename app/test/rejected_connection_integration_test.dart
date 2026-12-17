import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/background_checks.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/foreground_notifications.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/offline_overview.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/core/rejected_connection_recovery.dart';
import 'package:virthelm/ui/background_checks_page.dart';
import 'package:virthelm/ui/shell.dart';

const _a = ConnectionProfile(
  id: 'a',
  name: 'A lab',
  endpoint: 'https://a.invalid:8006',
);
const _b = ConnectionProfile(
  id: 'b',
  name: 'B lab',
  endpoint: 'https://b.invalid:443',
);
const _old = ApiCredentials(tokenId: 'reader@pve!old', secret: 'prior-a');
const _other = ApiCredentials(tokenId: 'reader@pve!other', secret: 'prior-b');
const _next = ApiCredentials(
  tokenId: 'reader@pve!replacement',
  secret: 'proposed-a',
);
const _guest = Guest(
  node: 'pve1',
  vmid: 57,
  kind: 'qemu',
  name: 'Local demo',
  status: 'running',
);

Inventory _inventory() =>
    Inventory(nodes: [], guests: [_guest], fetchedAt: DateTime.now());

class _Vault implements CredentialVault {
  final values = <String, ApiCredentials>{};
  bool loseConfirmation = false;
  bool readFails = false;
  Completer<void>? storeAStarted;
  Completer<void>? storeAGate;
  Completer<void>? firstAReadStarted;
  Completer<void>? firstAReadGate;
  final writes = <String>[];
  final reads = <String>[];
  @override
  Future<ApiCredentials?> retrieve(String id) async {
    reads.add(id);
    if (id == 'a' && firstAReadGate != null) {
      final old = values[id];
      final gate = firstAReadGate!;
      firstAReadGate = null;
      firstAReadStarted!.complete();
      await gate.future;
      return old;
    }
    if (readFails && id == 'a') throw StateError('synthetic read failure');
    return values[id];
  }

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    writes.add(id);
    if (id == 'a') {
      storeAStarted?.complete();
      if (storeAGate case final gate?) await gate.future;
    }
    values[id] = credentials;
    if (loseConfirmation && id == 'a') {
      throw StateError('synthetic write acknowledgement loss');
    }
  }

  @override
  Future<void> remove(String id) async => values.remove(id);
}

class _Scheduler extends Fake implements BackgroundCheckScheduler {
  final writes = <String>[];
  bool enabled = false;
  Completer<void>? configureGate;

  @override
  Future<BackgroundCheckStatus> status(String profileId) async =>
      BackgroundCheckStatus(policy: BackgroundCheckPolicy(enabled: enabled));

  @override
  Future<void> disable(String profileId, {bool clearPolicy = false}) async {
    writes.add('disable:$profileId');
    enabled = false;
  }

  @override
  Future<void> configure(
    ConnectionProfile profile,
    ApiCredentials credentials,
    BackgroundCheckPolicy policy,
  ) async {
    writes.add('configure:${profile.id}');
    if (configureGate case final gate?) await gate.future;
    enabled = policy.enabled;
  }
}

class _Permission extends Fake implements ForegroundIncidentNotifier {
  int requests = 0;
  Completer<bool>? gate;
  @override
  Future<bool> requestPermission() async {
    requests++;
    return gate?.future ?? true;
  }
}

class _Instance extends Fake implements PveGateway {
  _Instance(this.test, this.profile, this.credentials);
  final _Fixture test;
  final ConnectionProfile profile;
  final ApiCredentials credentials;
  bool get _candidate => credentials.tokenId == _next.tokenId;
  String get _label => '${profile.id}:${_candidate ? 'new' : 'old'}';

  @override
  Future<String> version() async {
    test.calls.add('version:$_label');
    if (profile.id == 'a' && !_candidate) {
      if (test.coldVersionStatus case final status?) {
        throw PveFailure('Connection rejected', status: status);
      }
    }
    return '9.2.0';
  }

  @override
  Future<Inventory> inventory() async {
    test.calls.add('inventory:$_label');
    if (profile.id == 'a' && !_candidate) {
      if (test.aInventoryStatus case final status?) {
        throw PveFailure('Connection refused', status: status);
      }
    }
    if (_candidate) {
      if (test.candidateStart case final started? when !started.isCompleted) {
        started.complete();
      }
      if (test.candidateGate case final gate?) await gate.future;
    }
    return _inventory();
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async => ReadCollection<StoragePool>(values: []);

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async => ReadCollection<RecentServerTask>(values: []);

  @override
  Future<String> guestStatus(Guest guest) async {
    if (test.preflightStart case final started? when !started.isCompleted) {
      started.complete();
    }
    if (test.preflightGate case final gate?) await gate.future;
    return guest.status;
  }

  @override
  Future<String> submit(Guest guest, GuestAction action) async {
    test.calls.add('submit:$_label');
    throw const PveFailure('Synthetic unknown action', mayHaveExecuted: true);
  }

  @override
  void close() => test.calls.add('close:$_label');
}

class _Fixture {
  _Fixture(this.vault, this.repository);
  final _Vault vault;
  final ProfileRepository repository;
  final scheduler = _Scheduler();
  final calls = <String>[];
  late final controller = AppController(
    repository: repository,
    gatewayFactory: (profile, credentials) {
      calls.add(
        'open:${profile.id}:${credentials.tokenId == _next.tokenId ? 'new' : 'old'}',
      );
      return _Instance(this, profile, credentials);
    },
    backgroundCheckScheduler: scheduler,
  );
  int? aInventoryStatus;
  int? coldVersionStatus;
  Completer<void>? candidateStart;
  Completer<void>? candidateGate;
  Completer<void>? preflightStart;
  Completer<void>? preflightGate;

  RejectedConnectionRecovery open() {
    final scope = controller.rejectedConnectionRecoveryScope!;
    return controller.beginRejectedConnectionRecovery(scope)!;
  }

  Future<ReplacementOutcome> run(RejectedConnectionRecovery review) =>
      review.replace(_next, acceptsSavedInsecureOrigin: false);
}

Future<_Fixture> _fixture({
  int? status,
  int? cold,
  bool missing = false,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  final vault = _Vault();
  final repo = ProfileRepository(prefs, vault);
  await repo.save(_a, _old);
  await repo.save(_b, _other);
  await repo.setActive(_a.id);
  if (missing) vault.values.remove('a');
  final fixture = _Fixture(vault, repo)
    ..aInventoryStatus = status
    ..coldVersionStatus = cold;
  addTearDown(fixture.controller.dispose);
  await fixture.controller.initialize();
  fixture.vault.writes.clear();
  fixture.calls.clear();
  return fixture;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Typed current 401 rebinds only the selected token and waits for explicit fresh inventory',
    () async {
      final f = await _fixture(status: 401);
      await f.repository.setOfflineOverviewEnabled('b', true);
      await f.repository.saveOfflineOverview(
        'b',
        OfflineOverview.fromInventory(_inventory()),
      );
      final otherCache = f.repository.readOfflineOverview('b')!.toJson();
      final generation = f.controller.connectionGeneration;
      expect(await f.run(f.open()), ReplacementOutcome.saved);
      expect(f.vault.writes, ['a']);
      expect(f.vault.values, {'a': _next, 'b': _other});
      expect(f.repository.readOfflineOverview('b')!.toJson(), otherCache);
      expect(f.repository.activeId, 'a');
      expect(f.controller.active?.endpoint, _a.endpoint);
      expect(f.controller.connectionGeneration, greaterThan(generation));
      expect(f.controller.inventory, isNull);
      expect(f.controller.canRefreshManually, isTrue);
      expect(f.controller.rejectedConnectionRecoveryScope, isNull);
      expect(f.scheduler.writes, isEmpty);
      expect(
        f.calls.where(
          (call) =>
              call.startsWith('version:') || call.startsWith('inventory:'),
        ),
        ['version:a:new', 'inventory:a:new'],
      );
      await f.controller.refreshManually();
      expect(f.controller.inventory?.guests.single.vmid, _guest.vmid);
    },
  );

  test(
    'Cold version rejection can recover without generic profile activation',
    () async {
      final f = await _fixture(cold: 401);
      expect(await f.run(f.open()), ReplacementOutcome.saved);
      expect(f.vault.writes, ['a']);
      expect(f.scheduler.writes, isEmpty);
    },
  );

  test(
    'Denied inventory and a missing saved token are not a typed observed 401',
    () async {
      final f = await _fixture(status: 403);
      expect(f.controller.rejectedConnectionRecoveryScope, isNull);
      expect(f.vault.writes, isEmpty);
    },
  );

  test('A missing local token cannot be treated like a server 401', () async {
    final f = await _fixture(missing: true);
    expect(f.controller.rejectedConnectionRecoveryScope, isNull);
    expect(f.vault.writes, isEmpty);
  });

  test(
    'Profile A to B to A rejects an old late candidate instead of overwriting either slot',
    () async {
      final f = await _fixture(status: 401);
      f.candidateGate = Completer<void>();
      f.candidateStart = Completer<void>();
      final result = f.run(f.open());
      await f.candidateStart!.future;
      await f.controller.activate(_b);
      await f.controller.activate(_a);
      f.candidateGate!.complete();
      expect(await result, ReplacementOutcome.expired);
      expect(f.vault.writes, isEmpty);
      expect(f.vault.values, {'a': _old, 'b': _other});
      expect(f.controller.rejectedConnectionRecoveryScope, isNotNull);
    },
  );

  test(
    'An unknown guest action keeps its VMID hold and blocks credential recovery',
    () async {
      final f = await _fixture();
      await expectLater(
        f.controller.runAction(_guest, GuestAction.shutdown, profileId: 'a'),
        throwsA(isA<PveFailure>()),
      );
      f.aInventoryStatus = 401;
      await f.controller.refresh();
      expect(f.controller.isGuestActionBlocked(_guest), isTrue);
      expect(f.controller.rejectedConnectionRecoveryScope, isNull);
      expect(f.vault.writes, isEmpty);
    },
  );

  test(
    'An in-flight action prerequisite cannot be overtaken by a credential transition',
    () async {
      final f = await _fixture();
      f.preflightStart = Completer<void>();
      f.preflightGate = Completer<void>();
      final pending = expectLater(
        f.controller.runAction(_guest, GuestAction.shutdown, profileId: 'a'),
        throwsA(isA<PveFailure>()),
      );
      await f.preflightStart!.future;
      f.aInventoryStatus = 401;
      await f.controller.refresh();
      expect(f.controller.rejectedConnectionRecoveryScope, isNull);
      f.preflightGate!.complete();
      await pending;
      expect(f.calls.where((call) => call.startsWith('submit:')), isEmpty);
      expect(f.controller.rejectedConnectionRecoveryScope, isNotNull);
    },
  );

  test(
    'Unknown vault acknowledgement retires the old gateway with no refresh or retry',
    () async {
      final f = await _fixture(status: 401);
      f.vault.loseConfirmation = true;
      f.vault.readFails = true;
      expect(await f.run(f.open()), ReplacementOutcome.storageUnconfirmed);
      f.calls.clear();
      await f.controller.refreshManually();
      f.controller.setForeground(false);
      f.controller.setForeground(true);
      await Future<void>.delayed(Duration.zero);
      expect(f.calls, isEmpty);
      expect(f.controller.rejectedConnectionRecoveryScope, isNull);
      expect(f.controller.inventory, isNull);
      expect(f.vault.writes, ['a']);
    },
  );

  test(
    'The current route cannot send a replacement to a stale origin',
    () async {
      final f = await _fixture(cold: 401);
      const different = ConnectionProfile(
        id: 'a',
        name: 'A lab',
        endpoint: 'https://stale.invalid:8006',
      );
      await f.controller.activate(different);
      expect(
        f.repository.readProfiles().firstWhere((p) => p.id == 'a').endpoint,
        _a.endpoint,
      );
      expect(f.controller.rejectedConnectionRecoveryScope, isNull);
      expect(f.vault.writes, isEmpty);
    },
  );

  for (final operation in ['edit', 'preview', 'test', 'delete']) {
    Future<Object?> runOther(_Fixture f) async => switch (operation) {
      'edit' =>
        f.controller
            .updateConnection(
              profileId: 'a',
              name: 'Changed through ordinary edit',
              address: _a.endpoint,
            )
            .then((_) => null),
      'preview' => f.controller.verifyConnectionConfiguration(
        name: 'Ordinary review',
        address: _a.endpoint,
        existingProfileId: 'a',
      ),
      'test' => f.controller.testSavedConnection('a'),
      'delete' => f.controller.deleteProfile('a').then((_) => null),
      _ => throw StateError('unreachable'),
    };

    test(
      'A pending recovery blocks ordinary same-profile $operation',
      () async {
        final f = await _fixture(status: 401);
        f.vault.storeAStarted = Completer<void>();
        f.vault.storeAGate = Completer<void>();
        final recovery = f.run(f.open());
        await f.vault.storeAStarted!.future;
        f.aInventoryStatus = null;
        final checked = expectLater(runOther(f), throwsA(isA<PveFailure>()));
        // The ordinary action may not run a gateway/scheduler/vault even if the
        // queued replacement later acknowledges successfully.
        f.vault.storeAGate!.complete();
        await checked;
        expect(await recovery, ReplacementOutcome.saved);
        expect(f.vault.writes, ['a']);
        expect(f.vault.values['a'], _next);
        expect(f.scheduler.writes, isEmpty);
        expect(f.calls.where((call) => call == 'version:a:old'), isEmpty);
      },
    );

    test(
      'Unknown recovery blocks same-profile $operation but not another profile',
      () async {
        final f = await _fixture(status: 401);
        f.vault.loseConfirmation = true;
        f.vault.readFails = true;
        expect(await f.run(f.open()), ReplacementOutcome.storageUnconfirmed);
        f.vault.readFails = false;
        f.aInventoryStatus = null;
        f.calls.clear();
        await expectLater(runOther(f), throwsA(isA<PveFailure>()));
        expect(f.scheduler.writes, isEmpty);
        expect(f.vault.writes, ['a']);
        expect(f.calls, isEmpty);
        expect(
          (await f.controller.testSavedConnection('b')).inventoryAccessible,
          isTrue,
        );
        expect(f.vault.values['b'], _other);
      },
    );
  }

  test(
    'An older vault read cannot send the prior token after a successful recovery',
    () async {
      final f = await _fixture(status: 401);
      final release = Completer<void>();
      f.vault.firstAReadGate = release;
      f.vault.firstAReadStarted = Completer<void>();
      final check = expectLater(
        f.controller.testSavedConnection('a'),
        throwsA(isA<PveFailure>()),
      );
      await f.vault.firstAReadStarted!.future;
      expect(await f.run(f.open()), ReplacementOutcome.saved);
      release.complete();
      await check;
      expect(f.calls.where((call) => call == 'version:a:old'), isEmpty);
      expect(f.vault.values['a'], _next);
    },
  );

  test(
    'Rebound authorization waits for explicit Refresh despite resume and network bounce',
    () async {
      final f = await _fixture(status: 401);
      expect(await f.run(f.open()), ReplacementOutcome.saved);
      f.calls.clear();
      f.controller.setForeground(false);
      f.controller.setForeground(true);
      await Future<void>.delayed(Duration.zero);
      f.controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      f.controller.setDeviceNetworkState(DeviceNetworkState.available);
      await Future<void>.delayed(Duration.zero);
      expect(f.calls, isEmpty);
      expect(f.controller.isInventoryFresh, isFalse);
      expect(f.controller.taskInspectionSession, isNull);
      await f.controller.refreshManually();
      expect(f.calls, ['inventory:a:new']);
      expect(f.controller.isInventoryFresh, isTrue);
      expect(f.controller.taskInspectionSession, isNotNull);
    },
  );

  testWidgets('Home exposes a reviewed token-only action for a current 401', (
    tester,
  ) async {
    final f = await tester.runAsync(() => _fixture(status: 401));
    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: f!.controller)),
    );
    final entry = find.byKey(const Key('recover-rejected-connection'));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('Recover connection'), findsOneWidget);
    expect(find.text(_a.endpoint), findsOneWidget);
    expect(f.calls, isEmpty);
    expect(f.vault.writes, isEmpty);
  });

  testWidgets(
    'Unknown vault state blocks scheduled enable without blocking Disable',
    (tester) async {
      final f = (await tester.runAsync(() async {
        final fixture = await _fixture(status: 401);
        fixture.vault.loseConfirmation = true;
        fixture.vault.readFails = true;
        expect(
          await fixture.run(fixture.open()),
          ReplacementOutcome.storageUnconfirmed,
        );
        fixture.vault.readFails = false;
        fixture.vault.reads.clear();
        return fixture;
      }))!;
      final notifier = _Permission();
      f.scheduler.enabled = true;
      await tester.pumpWidget(
        MaterialApp(
          home: BackgroundChecksPage(
            controller: f.controller,
            profile: f.controller.active!,
            scheduler: f.scheduler,
            notifier: notifier,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Periodic scheduled checks',
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(f.scheduler.writes, ['disable:a']);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(f.scheduler.writes, ['disable:a']);
      expect(f.vault.reads, isEmpty);
      expect(notifier.requests, 0);
    },
  );

  testWidgets(
    'A scheduled credential dispatch holds off same-profile recovery',
    (tester) async {
      final f = (await tester.runAsync(() => _fixture(status: 401)))!;
      f.scheduler.configureGate = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: BackgroundChecksPage(
            controller: f.controller,
            profile: f.controller.active!,
            scheduler: f.scheduler,
            notifier: _Permission(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Periodic scheduled checks',
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pump();
      expect(f.scheduler.writes, ['configure:a']);
      expect(f.controller.rejectedConnectionRecoveryScope, isNull);
      f.scheduler.configureGate!.complete();
      await tester.pumpAndSettle();
      expect(f.controller.rejectedConnectionRecoveryScope, isNotNull);
    },
  );

  testWidgets(
    'An old scheduler permission cannot configure after profile ABA',
    (tester) async {
      final f = (await tester.runAsync(() => _fixture(status: 401)))!;
      final notifier = _Permission()..gate = Completer<bool>();
      await tester.pumpWidget(
        MaterialApp(
          home: BackgroundChecksPage(
            controller: f.controller,
            profile: f.controller.active!,
            scheduler: f.scheduler,
            notifier: notifier,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Periodic scheduled checks',
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pump();
      expect(notifier.requests, 1);
      await tester.runAsync(() async {
        await f.controller.activate(_b);
        await f.controller.activate(_a);
      });
      notifier.gate!.complete(true);
      await tester.pumpAndSettle();
      expect(f.scheduler.writes, isEmpty);
    },
  );
}
