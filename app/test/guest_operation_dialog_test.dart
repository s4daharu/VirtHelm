import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/restore_archive_config.dart';
import 'package:virthelm/core/restore_test_record.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/snapshot_action_dialog.dart';

import 'support/recovery_navigation.dart';

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

const _secondBackup = StoragePool(
  node: 'pve1',
  id: 'pbs-secondary',
  type: 'pbs',
  enabled: true,
  active: true,
  contentTypes: ['backup'],
);

const _additionalRestoreStorage = StoragePool(
  node: 'pve1',
  id: 'ssd-2',
  type: 'lvmthin',
  enabled: true,
  active: true,
  contentTypes: ['images'],
);

class _Controller extends AppController {
  _Controller(ProfileRepository repository) : super(repository: repository);

  int generation = 0;
  @override
  int get connectionGeneration => generation;

  bool blockActions = false;
  @override
  bool isGuestActionBlocked(Guest guest) => blockActions;

  ForegroundReadSession? powerSession;

  @override
  ForegroundReadSession? get taskInspectionSession => powerSession;

  Completer<void>? powerGate;
  final submittedPower = <(Guest, GuestAction, String)>[];

  @override
  Future<void> runAction(
    Guest guest,
    GuestAction action, {
    required String profileId,
  }) async {
    submittedPower.add((guest, action, profileId));
    final gate = powerGate;
    if (gate != null) await gate.future;
  }

  final reservedRestoreVmids = <int>{};

  @override
  bool isProvisioningTargetBlocked(String kind, String node, int vmid) =>
      reservedRestoreVmids.contains(vmid) ||
      super.isProvisioningTargetBlocked(kind, node, vmid);

  Completer<GuestRestorePlanPreflight?>? restoreGate;
  bool Function()? restoreReviewIsCurrent;
  final restoreRequests = <GuestRestorePlanRequest>[];
  bool canReadArchiveConfig = false;
  int archiveConfigReads = 0;
  Future<void>? archiveConfigRetired;
  Completer<RestoreArchiveConfigEvidence?>? archiveConfigGate;

  @override
  Duration? restoreArchiveConfigRemaining(GuestRestorePlanPreflight plan) =>
      canReadArchiveConfig ? const Duration(seconds: 30) : null;

  @override
  Future<RestoreArchiveConfigEvidence?> inspectRestoreArchiveConfig(
    GuestRestorePlanPreflight plan, {
    required bool Function() isReviewCurrent,
    Future<void>? retired,
  }) async {
    if (!isReviewCurrent()) return null;
    archiveConfigReads++;
    archiveConfigRetired = retired;
    return archiveConfigGate?.future;
  }

  final archiveReads = <String>[];
  bool includeOlderArchive = false;
  GuestBackupArchiveInventory? archiveOverride;
  Completer<GuestBackupArchiveInventory?>? archiveGate;
  int migrations = 0;
  Completer<GuestMigrationPreflight?>? migrationGate;
  int migrationReads = 0;
  int migrationEpoch = 0;
  int deletions = 0;

  @override
  Future<void> runGuestDeletion(
    Guest source, {
    required String profileId,
    required int generation,
  }) async {
    deletions++;
  }

  @override
  GuestMigrationScope? guestMigrationScope({
    required String profileId,
    required int generation,
    required Guest guest,
    required String targetNode,
  }) {
    final source = guestSnapshotScope(
      profileId: profileId,
      generation: generation,
      guest: guest,
    );
    if (source == null) return null;
    return (
      source: (
        session: source.session,
        guest: source.guest,
        observation: source.observation,
        foregroundEpoch: migrationEpoch,
      ),
      targetNode: targetNode,
    );
  }

  @override
  Future<GuestMigrationPreflight?> inspectGuestMigration(
    GuestMigrationScope scope, {
    bool Function()? isOpen,
  }) async {
    migrationReads++;
    expect(scope.targetNode, 'pve2');
    expect(scope.source.guest, same(inventory!.guests.single));
    return migrationGate?.future ??
        GuestMigrationPreflight(
          running: scope.source.guest.isRunning,
          allowedNodes: const ['pve2'],
        );
  }

  @override
  Future<void> runGuestMigration(
    Guest source,
    GuestMigrationRequest request, {
    required String profileId,
    required int generation,
  }) async {
    migrations++;
  }

  final backups =
      <
        ({
          String profile,
          int generation,
          String node,
          int vmid,
          String storage,
        })
      >[];

  @override
  Future<void> runGuestBackup(
    Guest source,
    GuestBackupRequest request, {
    required String profileId,
    required int generation,
  }) async {
    backups.add((
      profile: profileId,
      generation: generation,
      node: source.node,
      vmid: source.vmid,
      storage: request.storage,
    ));
  }

  int snapshotMutations = 0;
  int snapshotCreateReads = 0;
  Completer<GuestSnapshotCreateReadiness?>? snapshotCreateGate;
  String? createdSnapshot;

  @override
  Future<GuestSnapshotCreateReadiness?> inspectGuestSnapshotCreateReadiness(
    GuestSnapshotScope scope, {
    bool Function()? isOpen,
  }) async {
    snapshotCreateReads++;
    return snapshotCreateGate?.future ??
        GuestSnapshotCreateReadiness.fromInventory(
          const GuestSnapshotInventory(
            snapshots: [GuestSnapshot(name: 'before-upgrade')],
          ),
        );
  }

  @override
  Future<void> runGuestSnapshotCreate(
    Guest source,
    GuestSnapshotCreateRequest request, {
    required String profileId,
    required int generation,
    bool Function()? isOpen,
  }) async {
    snapshotMutations++;
    createdSnapshot = request.normalized().name;
  }

  @override
  GuestSnapshotScope? guestSnapshotScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) {
    final observation = inventory;
    if (profileId != active?.id ||
        generation != connectionGeneration ||
        observation == null) {
      return null;
    }
    final guests = observation.guests.where((row) => row.vmid == guest.vmid);
    if (guests.length != 1) return null;
    return (
      session: (
        profileId: profileId,
        generation: generation,
        networkEpoch: 0,
        authEpoch: 0,
        configuration: _archiveConfiguration,
      ),
      observation: observation,
      guest: guests.single,
      foregroundEpoch: 0,
    );
  }

  @override
  Future<GuestSnapshotInventory?> inspectGuestSnapshots({
    required String profileId,
    required int generation,
    required Guest guest,
  }) async => const GuestSnapshotInventory(
    snapshots: [GuestSnapshot(name: 'before-upgrade', includesMemory: false)],
  );

  @override
  Future<void> runGuestSnapshotRollback(
    Guest source,
    GuestSnapshot snapshot, {
    required String profileId,
    required int generation,
  }) async {
    snapshotMutations++;
  }

  bool archiveAccess = true;
  int _archiveEpoch = 0;

  void setArchiveAccess(bool value) {
    archiveAccess = value;
    _archiveEpoch++;
    notifyListeners();
  }

  final Object _archiveConfiguration = Object();

  @override
  ForegroundReadSession? guestBackupArchiveSession({
    required String profileId,
    required int generation,
    required Guest guest,
    required String storage,
  }) {
    if (profileId != active?.id ||
        generation != connectionGeneration ||
        !archiveAccess) {
      return null;
    }
    return (
      foregroundEpoch: 0,
      connection: (
        profileId: profileId,
        generation: generation,
        networkEpoch: _archiveEpoch,
        authEpoch: 0,
        configuration: _archiveConfiguration,
      ),
    );
  }

  @override
  Future<GuestBackupArchiveInventory?> inspectGuestBackupArchives({
    required String profileId,
    required int generation,
    required Guest guest,
    required String storage,
  }) async {
    archiveReads.add(storage);
    final gate = archiveGate;
    if (gate != null) return gate.future;
    return archiveOverride ??
        GuestBackupArchiveInventory(
          storage: storage,
          archives: [
            GuestBackupArchive(
              node: guest.node,
              storage: storage,
              volid: '$storage:backup/vzdump-qemu-101-synthetic.vma.zst',
              kind: guest.kind,
              vmid: guest.vmid,
            ),
            if (includeOlderArchive)
              GuestBackupArchive(
                node: guest.node,
                storage: storage,
                volid: '$storage:backup/vzdump-qemu-101-older.vma.zst',
                kind: guest.kind,
                vmid: guest.vmid,
              ),
          ],
        );
  }

  @override
  Future<GuestRestorePlanPreflight?> inspectGuestRestorePlan({
    required String profileId,
    required int generation,
    required Guest guest,
    required GuestBackupArchive archive,
    required GuestRestorePlanRequest request,
    bool Function()? reviewIsCurrent,
  }) async {
    restoreRequests.add(request);
    restoreReviewIsCurrent = reviewIsCurrent;
    return restoreGate?.future;
  }
}

Future<_Controller> _openGuest(
  WidgetTester tester, {
  String kind = 'qemu',
  bool largeText = false,
  bool template = false,
  bool running = false,
  ValueNotifier<Guest?>? displayedGuest,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final controller = _Controller(ProfileRepository(prefs, _Vault()));
  addTearDown(controller.dispose);
  controller.active = const ConnectionProfile(
    id: 'a',
    name: 'Synthetic connection',
    endpoint: 'https://pve.example:8006',
    allowInvalidCertificates: true,
    lastServerVersion: '9.2.0',
  );
  controller.powerSession = (
    connection: (
      profileId: controller.active!.id,
      generation: controller.connectionGeneration,
      networkEpoch: 0,
      authEpoch: 0,
      configuration: Object(),
    ),
    foregroundEpoch: 0,
  );
  controller.inventory = Inventory.fromResources([
    {'type': 'node', 'node': 'pve1', 'status': 'online'},
    {'type': 'node', 'node': 'pve2', 'status': 'online'},
    {
      'type': kind,
      'node': 'pve1',
      'vmid': 101,
      'name': 'Web',
      'status': running ? 'running' : 'stopped',
      if (template) 'template': 1,
    },
  ]);
  controller.storages = const [
    StoragePool(
      node: 'pve1',
      id: 'backup',
      type: 'dir',
      enabled: true,
      active: true,
      contentTypes: ['backup'],
    ),
    StoragePool(
      node: 'pve1',
      id: 'local-lvm',
      type: 'lvmthin',
      enabled: true,
      active: true,
      contentTypes: ['images'],
    ),
  ];
  final initialGuest = controller.inventory!.guests.single;
  Widget page(Guest guest) => GuestPage(
    controller: controller,
    guest: guest,
    profileId: 'a',
    generation: controller.connectionGeneration,
  );
  await tester.pumpWidget(
    MaterialApp(
      builder: largeText
          ? (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            )
          : null,
      home: displayedGuest == null
          ? page(initialGuest)
          : ValueListenableBuilder<Guest?>(
              valueListenable: displayedGuest,
              builder: (_, target, _) => page(target ?? initialGuest),
            ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Finder _recoveryScroll() => find.descendant(
  of: find.byKey(const Key('guest-recovery-list')),
  matching: find.byType(Scrollable),
);

Future<void> _openDialog(WidgetTester tester, String operation) async {
  if (operation == 'migration' || operation == 'destination') {
    await tester.tap(find.byKey(const Key('guest-migrate')));
    await tester.pumpAndSettle();
    if (operation == 'destination') return;
    await tester.tap(find.byKey(const Key('guest-migration-target-pve2')));
  } else if (operation == 'delete') {
    await tester.tap(find.byKey(const Key('guest-delete')));
  } else {
    final tab = find.byKey(const Key('guest-recovery-tab')).hitTestable();
    if (tab.evaluate().isNotEmpty) {
      await tester.tap(tab);
    } else {
      await tester.tap(find.byKey(const Key('guest-sections-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('guest-section-5')));
    }
    await tester.pumpAndSettle();
    await selectRecoverySection(
      tester,
      operation == 'snapshot' ? 'snapshots' : 'backups',
    );
    final scrollable = find.descendant(
      of: find.byKey(const Key('guest-recovery-list')),
      matching: find.byType(Scrollable),
    );
    final key = operation == 'snapshot'
        ? 'guest-create-snapshot'
        : operation == 'backup'
        ? 'guest-start-backup'
        : 'guest-load-backup-archives';
    await tester.scrollUntilVisible(
      find.byKey(Key(key)),
      120,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    if (operation == 'restore') {
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('guest-plan-restore-0')),
        180,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('guest-plan-restore-0')),
      );
    }
  }
  await tester.pumpAndSettle();
}

Future<VoidCallback> _armSnapshotRollback(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('guest-recovery-tab')));
  await tester.pumpAndSettle();
  await selectRecoverySection(tester, 'snapshots');
  final scroll = find.descendant(
    of: find.byKey(const Key('guest-recovery-list')),
    matching: find.byType(Scrollable),
  );
  final load = find.byKey(const Key('guest-load-snapshots'));
  await tester.ensureVisible(load);
  await tester.tap(load);
  await tester.pumpAndSettle();
  final entry = find.byKey(const Key('guest-snapshot-before-upgrade'));
  await tester.scrollUntilVisible(entry, 140, scrollable: scroll);
  await tester.ensureVisible(entry);
  await tester.tap(entry);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('guest-snapshot-rollback-action')));
  await tester.pumpAndSettle();
  final input = find.byKey(const Key('snapshot-rollback-confirm-name'));
  await tester.ensureVisible(input);
  await tester.enterText(input, 'before-upgrade');
  await tester.pumpAndSettle();
  return tester
      .widget<FilledButton>(find.byKey(const Key('snapshot-rollback-submit')))
      .onPressed!;
}

void _coverSnapshotReview(NavigatorState navigator) {
  unawaited(
    navigator.push<void>(
      PageRouteBuilder<void>(
        opaque: false,
        pageBuilder: (_, _, _) => const Center(child: Text('Other live route')),
      ),
    ),
  );
}

final _datedArchives = GuestBackupArchiveInventory(
  storage: 'backup',
  archives: [
    for (final (name, created) in [
      ('newer', DateTime.utc(2024, 3, 1, 12)),
      ('older', DateTime.utc(2024, 2, 28, 12)),
    ])
      GuestBackupArchive(
        node: 'pve1',
        storage: 'backup',
        volid: 'backup:backup/vzdump-qemu-101-$name.vma.zst',
        kind: 'qemu',
        vmid: 101,
        createdAt: created,
      ),
  ],
);

GuestRestorePlanPreflight _checkedRestoreDestination({
  GuestBackupArchive sourceArchive = const GuestBackupArchive(
    node: 'pve1',
    storage: 'backup',
    volid: 'backup:backup/vzdump-qemu-101-synthetic.vma.zst',
    kind: 'qemu',
    vmid: 101,
  ),
}) => GuestRestorePlanPreflight(
  sourceArchive: sourceArchive,
  targetNode: 'pve1',
  targetVmid: 901,
  targetStorage: 'local-lvm',
  status: GuestRestorePlanStatus.preflightComplete,
  sourceVmBackup: RestoreSourceGrant.reported,
  sourceDatastoreAllocateSpace: RestoreSourceGrant.reported,
  sourceArchiveVisible: true,
  sourceStorageUsable: true,
  targetNodeOnline: true,
  targetVmidAvailable: true,
  targetStorageUsable: true,
  vmAllocateAvailable: true,
  datastoreAllocateSpaceAvailable: true,
  storageReadComplete: true,
);

Future<void> _enterRestoreDestination(WidgetTester tester, int vmid) async {
  final input = find.byKey(const Key('guest-restore-target-vmid'));
  await tester.ensureVisible(input);
  await tester.enterText(input, '$vmid');
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'snapshot create waits for evidence and checks names without extra reads',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _openGuest(
        tester,
        running: true,
        largeText: true,
      );
      final gate = controller.snapshotCreateGate =
          Completer<GuestSnapshotCreateReadiness?>();
      await _openDialog(tester, 'snapshot');
      final input = find.byKey(const Key('guest-snapshot-name'));
      final submit = find.byKey(const Key('guest-snapshot-create-submit'));
      expect(find.text('Checking snapshot readiness…'), findsOneWidget);
      expect(find.textContaining('not backups'), findsWidgets);
      expect(input, findsNothing);
      expect(submit, findsNothing);
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(controller.snapshotCreateReads, 1);
      gate.complete(
        GuestSnapshotCreateReadiness.fromInventory(
          const GuestSnapshotInventory(
            snapshots: [GuestSnapshot(name: 'before-upgrade')],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.textContaining('RAM'), findsOneWidget);
      await tester.ensureVisible(input);
      await tester.enterText(input, 'before-upgrade');
      await tester.pumpAndSettle();
      expect(find.textContaining('already exists'), findsOneWidget);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.enterText(input, 'fresh_snapshot');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      expect(controller.snapshotCreateReads, 1);
      expect(controller.snapshotMutations, 0);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(controller.createdSnapshot, 'fresh_snapshot');
      expect(controller.snapshotMutations, 1);
    },
  );

  testWidgets(
    'snapshot readiness cannot submit from a queued tap after inventory changes',
    (tester) async {
      final controller = await _openGuest(tester);
      await _openDialog(tester, 'snapshot');
      final input = find.byKey(const Key('guest-snapshot-name'));
      final submit = find.byKey(const Key('guest-snapshot-create-submit'));
      await tester.ensureVisible(input);
      await tester.enterText(input, 'new_snapshot');
      await tester.pumpAndSettle();
      final queued = tester.widget<FilledButton>(submit).onPressed!;
      final original = controller.inventory!;
      controller.inventory = Inventory(
        nodes: original.nodes,
        guests: original.guests,
        fetchedAt: original.fetchedAt,
      );
      queued();
      await tester.pumpAndSettle();
      expect(find.text('Confirmation expired'), findsOneWidget);
      expect(submit, findsNothing);
      expect(controller.snapshotMutations, 0);
    },
  );

  testWidgets(
    'approved snapshot does not start after the guest route is covered',
    (tester) async {
      final controller = await _openGuest(tester);
      await _openDialog(tester, 'snapshot');
      final input = find.byKey(const Key('guest-snapshot-name'));
      final submit = find.byKey(const Key('guest-snapshot-create-submit'));
      await tester.ensureVisible(input);
      await tester.enterText(input, 'new_snapshot');
      await tester.pumpAndSettle();
      final approve = tester.widget<FilledButton>(submit).onPressed!;
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));

      approve();
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Different active page')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Different active page'), findsOneWidget);
      expect(controller.snapshotMutations, 0);
    },
  );

  testWidgets(
    'recovery window compares exact PVE candidates without network or writes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 690);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _openGuest(tester, largeText: true);
      final profile = controller.active!;
      await controller.repository.save(
        profile,
        const ApiCredentials(tokenId: 'test@pve!test', secret: 'example'),
      );
      controller.archiveOverride = _datedArchives;
      await controller.repository.saveRestoreTest(
        profile,
        _datedArchives.archives.last,
        (day: '2024-03-02', outcome: RestoreTestOutcome.failed),
      );
      await _openDialog(tester, 'archives');
      await selectRecoverySection(tester, 'evidence');
      final start = find.byKey(const Key('guest-review-recovery-window'));
      await tester.scrollUntilVisible(
        start.hitTestable(),
        160,
        scrollable: _recoveryScroll(),
      );
      final queued = tester.widget<OutlinedButton>(start).onPressed!;
      await tester.tap(start);
      await tester.pumpAndSettle();
      final incident = find.byKey(const Key('recovery-window-incident'));
      final minutes = find.byKey(const Key('recovery-window-minutes'));
      final compare = find.byKey(const Key('recovery-window-compare'));
      expect(find.text('Recovery window expired.'), findsNothing);
      expect(find.text('Find archives before an incident'), findsOneWidget);
      final sheetScroll = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        incident.hitTestable(),
        140,
        scrollable: sheetScroll,
      );
      await tester.enterText(incident, '2024-03-01 12:00');
      await tester.scrollUntilVisible(
        minutes.hitTestable(),
        140,
        scrollable: sheetScroll,
      );
      await tester.enterText(minutes, '2880');
      await tester.scrollUntilVisible(
        compare.hitTestable(),
        140,
        scrollable: sheetScroll,
      );
      await tester.tap(compare);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('2 listed archives in this window.'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      final failed = find.textContaining('Restore failed');
      await tester.scrollUntilVisible(
        failed,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(failed, findsOneWidget);
      expect(find.textContaining('2024-03-02 UTC'), findsOneWidget);
      expect(find.textContaining('older.vma.zst'), findsOneWidget);
      expect(controller.archiveReads, ['backup']);
      expect(controller.restoreRequests, isEmpty);
      expect(controller.backups, isEmpty);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        nav.push<void>(MaterialPageRoute(builder: (_) => const SizedBox())),
      );
      nav.pop(); // Same-frame covers must retire the worksheet too.
      await tester.pumpAndSettle();
      expect(find.text('Recovery window expired.'), findsOneWidget);
      expect(failed, findsNothing);
      nav.pop();
      await tester.pumpAndSettle();
      queued();
      await tester.pumpAndSettle();
      expect(incident, findsNothing);
      await _openDialog(tester, 'archives');
      await selectRecoverySection(tester, 'evidence');
      await tester.scrollUntilVisible(
        start.hitTestable(),
        160,
        scrollable: _recoveryScroll(),
      );
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(find.text('Find archives before an incident'), findsOneWidget);
      controller.refreshing = true;
      controller.notifyListeners();
      controller.refreshing = false;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Recovery window expired.'), findsOneWidget);
      expect(controller.archiveReads, ['backup', 'backup']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'recovery window withholds conflicting nested volume before opening',
    (tester) async {
      final controller = await _openGuest(tester);
      controller.archiveOverride = GuestBackupArchiveInventory(
        storage: 'backup',
        archives: [
          GuestBackupArchive(
            node: 'pve1',
            vmid: 101,
            kind: 'qemu',
            storage: 'backup',
            volid: 'backup:backup/ct/999/vzdump-qemu-101-false.vma.zst',
            createdAt: DateTime.utc(2024, 3, 1),
          ),
        ],
      );
      await _openDialog(tester, 'archives');
      await selectRecoverySection(tester, 'evidence');
      final entry = find.byKey(const Key('guest-review-recovery-window'));
      await tester.scrollUntilVisible(
        entry,
        140,
        scrollable: _recoveryScroll(),
      );
      expect(tester.widget<OutlinedButton>(entry).onPressed, isNull);
      expect(
        find.text(
          'An archive identifier, size or timestamp cannot be compared unambiguously.',
        ),
        findsOneWidget,
      );
      expect(controller.archiveReads, ['backup']);
      expect(controller.restoreRequests, isEmpty);
    },
  );

  testWidgets('restore-test coverage cannot borrow an older archive report', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 690);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _openGuest(tester, largeText: true);
    final profile = controller.active!;
    await controller.repository.save(
      profile,
      const ApiCredentials(tokenId: 'test@pve!test', secret: 'example'),
    );
    controller.archiveOverride = _datedArchives;
    await controller.repository.saveRestoreTest(
      profile,
      _datedArchives.archives.last,
      (day: '2024-03-02', outcome: RestoreTestOutcome.appPassed),
    );
    await _openDialog(tester, 'archives');
    await selectRecoverySection(tester, 'evidence');
    Future<VoidCallback> openReview() async {
      final coverage = find.text('Restore-test coverage');
      await tester.scrollUntilVisible(
        coverage.hitTestable(),
        140,
        scrollable: _recoveryScroll(),
      );
      await tester.tap(coverage);
      await tester.pumpAndSettle();
      expect(
        find.text('1 of 2 listed archives have matching local reports.'),
        findsOneWidget,
      );
      expect(
        find.text('Newest listed archive: no matching local report.'),
        findsOneWidget,
      );
      final review = find.byKey(
        const Key('guest-review-archives-without-report'),
      );
      await tester.scrollUntilVisible(
        review.hitTestable(),
        140,
        scrollable: _recoveryScroll(),
      );
      final action = tester.widget<OutlinedButton>(review).onPressed!;
      await tester.tap(review);
      await tester.pumpAndSettle();
      return action;
    }

    final stale = await openReview();
    expect(
      find.text('Archives without a matching local report'),
      findsOneWidget,
    );
    final unmatched = find.textContaining('newer.vma.zst');
    await tester.scrollUntilVisible(
      unmatched,
      120,
      scrollable: _recoveryScroll(),
    );
    expect(unmatched, findsOneWidget);
    expect(find.textContaining('older.vma.zst'), findsNothing);
    expect(find.text('Plan restore'), findsNothing);
    expect(controller.archiveReads, ['backup']);
    expect(controller.restoreRequests, isEmpty);
    expect(tester.takeException(), isNull);

    controller.refreshing = true;
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('Archives without a matching local report'), findsNothing);
    controller.refreshing = false;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Archives without a matching local report'), findsNothing);
    expect(controller.archiveReads, ['backup']);
    await selectRecoverySection(tester, 'evidence');
    stale();
    await tester.pumpAndSettle();
    expect(find.text('Archives without a matching local report'), findsNothing);
    final coverage = find.text('Restore-test coverage');
    await tester.scrollUntilVisible(
      coverage.hitTestable(),
      140,
      scrollable: _recoveryScroll(),
    );
    await tester.tap(coverage);
    await tester.pumpAndSettle();
    expect(
      find.text('Refresh archives in Backups to start a new coverage review.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('guest-review-archives-without-report')),
      findsNothing,
    );
    await _openDialog(tester, 'archives');
    await selectRecoverySection(tester, 'evidence');
    stale();
    await tester.pumpAndSettle();
    final afterRefresh = await openReview();
    expect(
      find.text('Archives without a matching local report'),
      findsOneWidget,
    );

    controller.setArchiveAccess(false);
    await tester.pumpAndSettle();
    expect(find.text('Archives without a matching local report'), findsNothing);
    expect(find.textContaining('newer.vma.zst'), findsNothing);
    controller.setArchiveAccess(true);
    await tester.pumpAndSettle();
    await selectRecoverySection(tester, 'evidence');
    afterRefresh();
    await tester.pumpAndSettle();
    expect(find.text('Archives without a matching local report'), findsNothing);
    expect(controller.archiveReads, ['backup', 'backup']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('same-day restore reports do not imply a single latest result', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    final profile = controller.active!;
    await controller.repository.save(
      profile,
      const ApiCredentials(tokenId: 'test@pve!test', secret: 'example'),
    );
    controller.archiveOverride = _datedArchives;
    await controller.repository.saveRestoreTest(
      profile,
      _datedArchives.archives.first,
      (day: '2024-03-02', outcome: RestoreTestOutcome.appPassed),
    );
    await controller.repository.saveRestoreTest(
      profile,
      _datedArchives.archives.last,
      (day: '2024-03-02', outcome: RestoreTestOutcome.failed),
    );
    await _openDialog(tester, 'archives');
    await selectRecoverySection(tester, 'evidence');
    expect(find.text('Partial evidence'), findsOneWidget);
    expect(find.textContaining('2 reports on 2024-03-02 UTC'), findsOneWidget);
    expect(find.textContaining('Restore and app checks passed'), findsNothing);
    controller.setArchiveAccess(false);
    await tester.pumpAndSettle();
    expect(find.textContaining('2 reports on 2024-03-02 UTC'), findsNothing);
    expect(find.text('Not assessed'), findsOneWidget);
  });

  testWidgets(
    'future archive is not the latest backup or eligible for reporting',
    (tester) async {
      final controller = await _openGuest(tester);
      controller.archiveOverride = GuestBackupArchiveInventory(
        storage: 'backup',
        archives: [
          GuestBackupArchive(
            node: 'pve1',
            storage: 'backup',
            volid: 'backup:backup/vzdump-qemu-101-future.vma.zst',
            kind: 'qemu',
            vmid: 101,
            createdAt: DateTime.utc(2999),
          ),
        ],
      );
      await _openDialog(tester, 'archives');
      final archive = find.textContaining('future.vma.zst');
      await tester.scrollUntilVisible(
        archive,
        110,
        scrollable: _recoveryScroll(),
      );
      expect(archive, findsOneWidget);
      expect(find.textContaining('Latest •'), findsNothing);
      expect(find.textContaining('Created just now'), findsNothing);
      expect(find.byKey(const Key('restore-test-0')), findsNothing);
      await selectRecoverySection(tester, 'evidence');
      expect(find.textContaining('creation time unreliable'), findsOneWidget);
    },
  );

  testWidgets(
    'manual restore report stays local and separate from confidence',
    (tester) async {
      tester.view.physicalSize = const Size(320, 690);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _openGuest(tester, largeText: true);
      await controller.repository.save(
        controller.active!,
        const ApiCredentials(tokenId: 'test@pve!test', secret: 'example'),
      );
      controller.archiveOverride = _datedArchives;
      await _openDialog(tester, 'archives');
      final scroll = find
          .descendant(
            of: find.byKey(const Key('guest-recovery-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      final record = find.byKey(const Key('restore-test-1'));
      await tester.scrollUntilVisible(record, 180, scrollable: scroll);
      await tester.pumpAndSettle();
      await tester.tap(record);
      await tester.pumpAndSettle();
      final date = find.byKey(const Key('restore-test-day'));
      final outcome = find.text('Restore succeeded, apps not checked');
      final save = find.byKey(const Key('restore-test-save'));
      expect(find.text('Record restore test'), findsWidgets);
      expect(find.textContaining('older.vma.zst'), findsWidgets);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.ensureVisible(date);
      await tester.enterText(date, '2024-02-27');
      await tester.pumpAndSettle();
      await tester.ensureVisible(outcome);
      await tester.pumpAndSettle();
      await tester.tap(outcome);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.ensureVisible(date);
      await tester.enterText(date, '2024-03-02');
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();

      final summary = find.textContaining('User-reported • 2024-03-02 UTC');
      expect(summary, findsOneWidget);
      expect(
        find.textContaining('Restore succeeded, apps not checked'),
        findsOneWidget,
      );
      await selectRecoverySection(tester, 'evidence');
      expect(find.text('Partial evidence'), findsOneWidget);
      await tester.scrollUntilVisible(summary, 140, scrollable: scroll);
      expect(summary, findsOneWidget);
      expect(find.textContaining('older.vma.zst'), findsOneWidget);
      expect(find.textContaining('never authorizes restore'), findsOneWidget);
      expect(find.textContaining('2024-03-01 12:00:00 UTC'), findsOneWidget);
      await selectRecoverySection(tester, 'backups');
      await tester.scrollUntilVisible(record, 180, scrollable: scroll);
      await tester.pumpAndSettle();
      await tester.tap(record);
      await tester.pumpAndSettle();
      final clear = find.byKey(const Key('restore-test-clear'));
      await tester.ensureVisible(clear);
      await tester.pumpAndSettle();
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(summary, findsNothing);
      expect(controller.restoreRequests, isEmpty);
      expect(controller.backups, isEmpty);
      expect(controller.snapshotMutations, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('stale restore report editor redacts and cannot save', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    await controller.repository.save(
      controller.active!,
      const ApiCredentials(tokenId: 'test@pve!test', secret: 'example'),
    );
    controller.archiveOverride = _datedArchives;
    await _openDialog(tester, 'archives');
    final record = find.byKey(const Key('restore-test-0'));
    await tester.scrollUntilVisible(record, 110, scrollable: _recoveryScroll());
    await tester.pumpAndSettle();
    final open = tester.widget<TextButton>(record).onPressed!;
    open();
    open();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog, skipOffstage: false), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('restore-test-day')),
      '2024-03-02',
    );
    await tester.pumpAndSettle();
    final outcome = find.text('Restore failed');
    await tester.ensureVisible(outcome);
    await tester.pumpAndSettle();
    await tester.tap(outcome);
    await tester.pumpAndSettle();
    final save = find.byKey(const Key('restore-test-save'));
    final oldSave = tester.widget<FilledButton>(save).onPressed!;
    controller.setArchiveAccess(false);
    controller.setArchiveAccess(true);
    await tester.pumpAndSettle();
    expect(find.text('Confirmation expired'), findsOneWidget);
    expect(find.textContaining('newer.vma.zst'), findsNothing);
    expect(save, findsNothing);
    oldSave();
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.get('restore_tests_v1:a'), isNull);
    expect(controller.restoreRequests, isEmpty);
    expect(controller.backups, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'incomplete and undated archive lists do not offer declarations',
    (tester) async {
      final controller = await _openGuest(tester);
      await _openDialog(tester, 'archives');
      await tester.scrollUntilVisible(
        find.textContaining('synthetic.vma.zst'),
        110,
        scrollable: _recoveryScroll(),
      );
      expect(find.byKey(const Key('restore-test-0')), findsNothing);
      await selectRecoverySection(tester, 'evidence');
      expect(find.textContaining('No dated archive'), findsOneWidget);
      await selectRecoverySection(tester, 'backups');
      controller.archiveOverride = GuestBackupArchiveInventory(
        storage: 'backup',
        archives: _datedArchives.archives,
        truncated: true,
      );
      await tester.tap(find.byKey(const Key('guest-load-backup-archives')));
      await tester.pumpAndSettle();
      final archive = find.textContaining('newer.vma.zst');
      await tester.scrollUntilVisible(
        archive,
        110,
        scrollable: _recoveryScroll(),
      );
      expect(archive, findsOneWidget);
      expect(find.byKey(const Key('restore-test-0')), findsNothing);
    },
  );

  for (final operation in ['backup', 'snapshot', 'migration', 'delete']) {
    testWidgets('$operation review cancel has a labeled Android tap target', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      try {
        final controller = await _openGuest(tester, largeText: true);
        await _openDialog(tester, operation);

        final cancel = find.bySemanticsLabel('Cancel').hitTestable();
        expect(cancel, findsOneWidget);
        final target = tester.getSemantics(cancel).rect;
        expect(target.width, greaterThanOrEqualTo(48));
        expect(target.height, greaterThanOrEqualTo(48));
        await tester.tap(cancel);
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(controller.backups, isEmpty);
        expect(controller.migrations, 0);
        expect(controller.deletions, 0);
        expect(controller.snapshotMutations, 0);
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets('recovery sections stay reachable at 320dp and 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _openGuest(tester, largeText: true);
    await tester.tap(find.byKey(const Key('guest-sections-menu')));
    await tester.pumpAndSettle();
    final recovery = find.byKey(const ValueKey('guest-section-5'));
    await tester.ensureVisible(recovery);
    await tester.pumpAndSettle();
    await tester.tap(recovery);
    await tester.pumpAndSettle();

    final picker = find.byKey(const Key('guest-recovery-sections'));
    expect(tester.getSize(picker).height, greaterThanOrEqualTo(48));
    expect(find.text('Guest snapshots'), findsOneWidget);
    await selectRecoverySection(tester, 'evidence');
    expect(find.text('Not assessed'), findsOneWidget);
    expect(find.byKey(const Key('guest-create-snapshot')), findsNothing);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final evidence = find.byKey(const ValueKey('guest-recovery-evidence'));
    expect(
      tester.widget<CheckedPopupMenuItem<dynamic>>(evidence).checked,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('guest-recovery-backups')));
    await tester.pumpAndSettle();
    expect(find.text('One-off backup'), findsOneWidget);
    final list = find.byKey(const Key('guest-recovery-list'));
    final scroll = find.descendant(of: list, matching: find.byType(Scrollable));
    final load = find.byKey(const Key('guest-load-backup-archives'));
    await tester.scrollUntilVisible(load, 140, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(picker.hitTestable(), findsOneWidget);
    expect(load.hitTestable(), findsOneWidget);
    expect(controller.restoreRequests, isEmpty);
    expect(controller.backups, isEmpty);
    expect(controller.snapshotMutations, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('backup shows the target and keeps actions usable at 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _openGuest(tester, largeText: true);
    await _openDialog(tester, 'backup');

    final dialog = find.byType(AlertDialog);
    final target = find.textContaining('QEMU • VMID 101');
    final tls = find.textContaining(
      'INSECURE: server certificate verification',
    );
    final storage = find.byKey(const Key('guest-backup-storage'));
    final submit = find.byKey(const Key('guest-backup-submit'));
    expect(target.hitTestable(), findsOneWidget);
    expect(tls, findsOneWidget);
    expect(find.text('Cancel').hitTestable(), findsOneWidget);
    expect(submit.hitTestable(), findsOneWidget);
    await Scrollable.ensureVisible(tester.element(storage), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(
      find.text('Only available destination').hitTestable(),
      findsOneWidget,
    );
    expect(submit.hitTestable(), findsOneWidget);
    final checks = find.text('Safety checks');
    await Scrollable.ensureVisible(tester.element(checks), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(checks);
    await tester.pumpAndSettle();
    final permissions = find.textContaining('VM.Backup');
    expect(permissions, findsOneWidget);
    await tester.ensureVisible(permissions);
    await tester.pumpAndSettle();
    expect(submit.hitTestable(), findsOneWidget);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(controller.backups, [
      (profile: 'a', generation: 0, node: 'pve1', vmid: 101, storage: 'backup'),
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'backup requires an explicit storage choice and sends that choice once',
    (tester) async {
      final controller = await _openGuest(tester);
      controller.storages = [...controller.storages, _secondBackup];
      controller.notifyListeners();
      await tester.pumpAndSettle();
      await _openDialog(tester, 'backup');

      final submit = find.byKey(const Key('guest-backup-submit'));
      final choice = find.byKey(
        const ValueKey('guest-backup-choice-pbs-secondary'),
      );
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await Scrollable.ensureVisible(tester.element(choice), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(controller.backups, isEmpty);
      expect(tester.widget<RadioListTile<String>>(choice).selected, isTrue);
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(controller.backups.single.storage, 'pbs-secondary');
      expect(controller.backups.single.vmid, 101);
      expect(find.textContaining('Backup task submitted'), findsOneWidget);
    },
  );

  testWidgets(
    'losing reviewed storage expires the backup without reviving on recovery',
    (tester) async {
      final controller = await _openGuest(tester);
      controller.storages = [...controller.storages, _secondBackup];
      controller.notifyListeners();
      await tester.pumpAndSettle();
      await _openDialog(tester, 'backup');

      final choice = find.byKey(
        const ValueKey('guest-backup-choice-pbs-secondary'),
      );
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      final submit = find.byKey(const Key('guest-backup-submit'));
      final checkedPress = tester.widget<FilledButton>(submit).onPressed!;
      final reviewed = controller.storages;
      // A pointer click queued before the rebuild must still be refused.
      controller.storages = reviewed
          .where((item) => item.id != _secondBackup.id)
          .toList();
      checkedPress();
      await tester.pumpAndSettle();
      expect(find.text('Confirmation expired'), findsOneWidget);
      expect(find.textContaining('Available storage changed'), findsOneWidget);
      expect(choice, findsNothing);
      expect(submit, findsNothing);
      controller.storages = reviewed;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(submit, findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(controller.backups, isEmpty);
    },
  );

  testWidgets(
    'backup review expires on inventory replacement even with identical rows',
    (tester) async {
      final controller = await _openGuest(tester);
      await _openDialog(tester, 'backup');
      final snapshot = controller.inventory!;
      controller.inventory = Inventory(
        nodes: snapshot.nodes,
        guests: snapshot.guests,
        fetchedAt: snapshot.fetchedAt,
      );
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.textContaining('Guest or inventory changed'), findsOneWidget);
      expect(find.byKey(const Key('guest-backup-submit')), findsNothing);
      expect(controller.backups, isEmpty);
    },
  );

  testWidgets('power review cannot open without foreground authorization', (
    tester,
  ) async {
    final controller = await _openGuest(tester, running: true);
    final primary = find.byKey(const Key('guest-primary-action'));
    final queuedPress = tester.widget<FilledButton>(primary).onPressed!;
    controller.powerSession = null;
    // A pressed button can arrive before the disabled footer renders.
    queuedPress();
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.widget<FilledButton>(primary).onPressed, isNull);
    expect(find.text('Reconnect before using power actions.'), findsOneWidget);
    expect(controller.submittedPower, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final scenario in [
    (
      label: 'an equivalent refreshed guest',
      vmid: 101,
      kind: 'qemu',
      node: 'pve1',
      show: true,
      error: false,
    ),
    (
      label: 'a different VMID',
      vmid: 102,
      kind: 'qemu',
      node: 'pve1',
      show: false,
      error: false,
    ),
    (
      label: 'a different node',
      vmid: 101,
      kind: 'qemu',
      node: 'pve2',
      show: false,
      error: true,
    ),
    (
      label: 'a different guest kind',
      vmid: 101,
      kind: 'lxc',
      node: 'pve1',
      show: false,
      error: false,
    ),
  ]) {
    testWidgets(
      'power feedback stays scoped with ${scenario.label} on the same route',
      (tester) async {
        final displayed = ValueNotifier<Guest?>(null);
        addTearDown(displayed.dispose);
        final controller = await _openGuest(
          tester,
          running: true,
          displayedGuest: displayed,
        );
        final started = controller.inventory!.guests.single;
        final routeState = tester.state(find.byType(GuestPage));
        final gate = controller.powerGate = Completer<void>();
        await tester.tap(find.byKey(const Key('guest-primary-action')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(controller.submittedPower, [
          (started, GuestAction.shutdown, 'a'),
        ]);

        final replacement = Guest(
          node: scenario.node,
          vmid: scenario.vmid,
          kind: scenario.kind,
          name: 'Replacement observation',
          status: 'stopped',
        );
        final before = controller.inventory!;
        controller.inventory = Inventory(
          nodes: before.nodes,
          guests: [replacement],
          fetchedAt: before.fetchedAt,
        );
        displayed.value = replacement;
        controller.notifyListeners();
        await tester.pump();
        expect(tester.state(find.byType(GuestPage)), same(routeState));

        if (scenario.error) {
          gate.completeError(
            const PveFailure('Synthetic old guest power error'),
          );
        } else {
          gate.complete();
        }
        await tester.pumpAndSettle();
        expect(find.text('Replacement observation'), findsWidgets);
        expect(
          find.byType(SnackBar),
          scenario.show ? findsOneWidget : findsNothing,
        );
        if (scenario.show) {
          expect(
            find.text('Task submitted. Check Tasks for its final result.'),
            findsOneWidget,
          );
        }
        expect(controller.submittedPower, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('power approval is bound to the reviewed inventory object', (
    tester,
  ) async {
    final controller = await _openGuest(tester, running: true);
    await tester.tap(find.byKey(const Key('guest-primary-action')));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'Confirm');
    final retired = tester.widget<FilledButton>(confirm).onPressed!;
    final before = controller.inventory!;
    controller.inventory = Inventory(
      nodes: before.nodes,
      guests: before.guests,
      fetchedAt: before.fetchedAt,
    );
    expect(controller.inventory!.guests.single, same(before.guests.single));
    // The pressed-but-not-yet-dispatched callback precedes the rebuild.
    retired();
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(controller.submittedPower, isEmpty);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('old power review callbacks cannot dismiss a covering route', (
    tester,
  ) async {
    final controller = await _openGuest(tester, running: true);
    final navigator = Navigator.of(tester.element(find.byType(GuestPage)));
    final selected = controller.inventory!.guests.single;
    await tester.tap(find.byKey(const Key('guest-primary-action')));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'Confirm');
    final retiredConfirm = tester.widget<FilledButton>(confirm).onPressed!;
    final retiredCancel = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
        .onPressed!;
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) =>
              const Scaffold(body: Center(child: Text('New review'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    retiredConfirm();
    retiredCancel();
    await tester.pumpAndSettle();
    expect(find.text('New review'), findsOneWidget);
    expect(controller.submittedPower, isEmpty);

    navigator.pop();
    await tester.pumpAndSettle();
    navigator.pop(true);
    await tester.pumpAndSettle();
    expect(controller.submittedPower, isEmpty);

    await tester.tap(find.byKey(const Key('guest-primary-action')));
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(controller.submittedPower, [(selected, GuestAction.shutdown, 'a')]);
    expect(
      find.text('Task submitted. Check Tasks for its final result.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('loss of the foreground authorization retires a power review', (
    tester,
  ) async {
    final controller = await _openGuest(tester, running: true);
    final session = (
      connection: (
        profileId: 'a',
        generation: controller.connectionGeneration,
        networkEpoch: 0,
        authEpoch: 0,
        configuration: Object(),
      ),
      foregroundEpoch: 0,
    );
    controller.powerSession = session;
    await tester.tap(find.byKey(const Key('guest-primary-action')));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'Confirm');
    final retired = tester.widget<FilledButton>(confirm).onPressed!;
    controller.powerSession = null;
    retired();
    // Recover in the same frame. The refused queued callback still retires
    // this review, even though the dialog never saw the interrupted state.
    controller.powerSession = session;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(controller.submittedPower, isEmpty);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final returnedReceipt in [true, false]) {
    testWidgets(
      'late power ${returnedReceipt ? 'receipt' : 'error'} stays off a sibling page',
      (tester) async {
        final controller = await _openGuest(tester, running: true);
        final navigator = Navigator.of(tester.element(find.byType(GuestPage)));
        final gate = controller.powerGate = Completer<void>();
        await tester.tap(find.byKey(const Key('guest-primary-action')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(controller.submittedPower, hasLength(1));

        unawaited(
          navigator.push<void>(
            MaterialPageRoute<void>(
              builder: (_) =>
                  const Scaffold(body: Center(child: Text('Sibling page'))),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        if (returnedReceipt) {
          gate.complete();
        } else {
          gate.completeError(
            const PveFailure('Synthetic power result unavailable'),
          );
        }
        await tester.pumpAndSettle();
        expect(find.text('Sibling page'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(controller.submittedPower, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  // Mimic runAction's synchronous reservation and its separate POST result.
  Future<Completer<void>> startHeldPower(
    WidgetTester tester,
    _Controller controller,
  ) async {
    final gate = controller.powerGate = Completer<void>();
    await tester.tap(find.byKey(const Key('guest-primary-action')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(controller.submittedPower, hasLength(1));
    controller.blockActions = true;
    controller.notifyListeners();
    await tester.pump();
    return gate;
  }

  final followup = find.byKey(const Key('guest-power-followup'));

  for (final receipt in [false, true]) {
    testWidgets(
      'exact held power shows separate follow-up after receipt=$receipt',
      (tester) async {
        final controller = await _openGuest(tester, running: true);
        final gate = await startHeldPower(tester, controller);
        expect(followup, findsNothing);
        if (receipt) {
          gate.complete();
        } else {
          gate.completeError(
            const PveFailure('No receipt', mayHaveExecuted: true),
          );
        }
        await tester.pumpAndSettle();
        expect(followup, findsOneWidget);
        expect(
          find.textContaining(
            receipt
                ? 'A task reference was returned'
                : 'No task reference was confirmed',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('Inventory reports Running'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const Key('guest-primary-action')),
              )
              .onPressed,
          isNull,
        );

        // New observation of the *same* subject, not evidence the request caused it.
        controller.inventory = Inventory.fromResources([
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {
            'type': 'qemu',
            'node': 'pve1',
            'vmid': 101,
            'name': 'Web',
            'status': 'stopped',
          },
        ]);
        controller.notifyListeners();
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Inventory reports Stopped'),
          findsOneWidget,
        );
        expect(
          find.textContaining('does not establish what caused it'),
          findsOneWidget,
        );

        // A different operation acquiring the same VMID must not revive this one,
        // even if loss and reacquisition both happen before another frame.
        controller.blockActions = false;
        controller.notifyListeners();
        controller.blockActions = true;
        controller.notifyListeners();
        await tester.pumpAndSettle();
        expect(followup, findsNothing);
        expect(controller.submittedPower, hasLength(1));
      },
    );
  }

  for (final loss in ['cover', 'session', 'retarget', 'ambiguous inventory']) {
    testWidgets('follow-up clears permanently on $loss', (tester) async {
      final displayed = ValueNotifier<Guest?>(null);
      addTearDown(displayed.dispose);
      final controller = await _openGuest(
        tester,
        running: true,
        displayedGuest: displayed,
      );
      final gate = await startHeldPower(tester, controller);
      gate.completeError(
        const PveFailure('Not confirmed', mayHaveExecuted: true),
      );
      await tester.pumpAndSettle();
      expect(followup, findsOneWidget);
      if (loss == 'cover') {
        final nav = Navigator.of(tester.element(find.byType(GuestPage)));
        unawaited(
          nav.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Sibling')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        nav.pop();
      } else if (loss == 'session') {
        final previous = controller.powerSession;
        controller.powerSession = null;
        controller.notifyListeners();
        controller.powerSession = previous;
        controller.notifyListeners();
      } else if (loss == 'retarget') {
        displayed.value = const Guest(
          node: 'pve2',
          kind: 'lxc',
          vmid: 101,
          name: 'Other',
          status: 'running',
        );
        await tester.pumpAndSettle();
        displayed.value = null;
      } else {
        final previous = controller.inventory!;
        controller.inventory = Inventory(
          nodes: previous.nodes,
          guests: [...previous.guests, ...previous.guests],
          fetchedAt: previous.fetchedAt,
        );
        controller.notifyListeners();
        controller.inventory = previous;
        controller.notifyListeners();
      }
      await tester.pumpAndSettle();
      expect(followup, findsNothing);
      expect(controller.submittedPower, hasLength(1));
    });
  }

  testWidgets('same VMID with changed inventory name retires its follow-up', (
    tester,
  ) async {
    final controller = await _openGuest(tester, running: true);
    final gate = await startHeldPower(tester, controller);
    gate.completeError(const PveFailure('No receipt', mayHaveExecuted: true));
    await tester.pumpAndSettle();
    expect(followup, findsOneWidget);
    final previous = controller.inventory!;
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'online'},
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': 'New name',
        'status': 'stopped',
      },
    ]);
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(followup, findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('guest-primary-action')))
          .onPressed,
      isNull,
    );
    controller.inventory = previous;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(followup, findsNothing);
    expect(controller.submittedPower, hasLength(1));
  });

  for (final interruption in [
    'cover and return',
    'hold replaced',
    'known rejection',
  ]) {
    testWidgets('late response cannot bind to $interruption', (tester) async {
      final controller = await _openGuest(tester, running: true);
      final gate = await startHeldPower(tester, controller);
      if (interruption == 'cover and return') {
        final nav = Navigator.of(tester.element(find.byType(GuestPage)));
        unawaited(
          nav.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Sibling')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        nav.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      } else if (interruption == 'hold replaced') {
        controller.blockActions = false;
        controller.notifyListeners();
        controller.blockActions = true;
        controller.notifyListeners();
      }
      if (interruption == 'known rejection') {
        gate.completeError(const PveFailure('Rejected before submission'));
      } else {
        gate.complete();
      }
      await tester.pumpAndSettle();
      expect(followup, findsNothing);
      expect(controller.submittedPower, hasLength(1));
    });
  }
  testWidgets(
    'existing hold alone is not attributed to a reviewed power request',
    (tester) async {
      final controller = await _openGuest(tester, running: true);
      controller.blockActions = true;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(followup, findsNothing);
      expect(controller.submittedPower, isEmpty);
    },
  );

  testWidgets('large power footer reflows and shows each blocker once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _openGuest(tester, largeText: true, running: true);
    final notice = find.byKey(const Key('guest-action-notice'));
    final primary = find.byKey(const Key('guest-primary-action'));
    final more = find.byKey(const Key('guest-more-actions'));
    final migrate = find.byKey(const Key('guest-migrate'));
    final delete = find.byKey(const Key('guest-delete'));
    expect(find.text('Shut down'), findsOneWidget);
    expect(tester.getSize(primary).width, 288);
    expect(
      tester.getTopLeft(more).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(primary).dy),
    );
    for (final action in [primary, more, migrate, delete]) {
      expect(action.hitTestable(), findsOneWidget);
      expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
    }
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('Force stop').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    final previous = controller.inventory!;
    controller.inventory = Inventory(
      nodes: previous.nodes,
      guests: previous.guests,
      fetchedAt: previous.fetchedAt,
      malformedGuestRecords: 1,
    );
    const partial = 'One malformed record. Refresh to re-enable actions.';
    controller.inventoryWarning = partial;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text(partial), findsOneWidget);
    expect(
      find.descendant(of: notice, matching: find.text(partial)),
      findsOneWidget,
    );
    expect(tester.widget<Semantics>(notice).properties.liveRegion, isTrue);
    expect(tester.widget<FilledButton>(primary).onPressed, isNull);

    controller.blockActions = true;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    const pending = 'Operation pending or outcome uncertain. Check Tasks.';
    expect(find.text(pending), findsOneWidget);
    expect(
      find.descendant(of: notice, matching: find.text(pending)),
      findsOneWidget,
    );
    final partialDetail = find.textContaining(partial);
    final overviewScroll = find.descendant(
      of: find.byKey(const Key('guest-overview-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      partialDetail,
      120,
      scrollable: overviewScroll,
    );
    await tester.pumpAndSettle();
    expect(partialDetail, findsOneWidget);
    expect(
      tester.getRect(overviewScroll).overlaps(tester.getRect(partialDetail)),
      isTrue,
    );
    expect(tester.widget<Text>(partialDetail).maxLines, isNull);
    expect(
      find.descendant(
        of: find.byKey(const Key('guest-overview-observation')),
        matching: partialDetail,
      ),
      findsOneWidget,
    );
    expect(tester.widget<PopupMenuButton<GuestAction>>(more).enabled, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('template footer reports stale and pending clone blockers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _openGuest(
      tester,
      largeText: true,
      template: true,
    );
    final clone = find.byKey(const Key('guest-clone-template'));
    final note = find.text('Templates can be cloned, not powered on.');
    expect(note, findsOneWidget);
    expect(tester.widget<FilledButton>(clone).onPressed, isNotNull);
    expect(find.byKey(const Key('guest-primary-action')), findsNothing);

    final previous = controller.inventory!;
    controller.inventory = Inventory(
      nodes: previous.nodes,
      guests: previous.guests,
      fetchedAt: DateTime.now().subtract(const Duration(minutes: 3)),
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(
      find.text('A fresh inventory is required — actions are disabled.'),
      findsOneWidget,
    );
    expect(note, findsNothing);
    expect(tester.widget<FilledButton>(clone).onPressed, isNull);

    controller.inventory = previous;
    controller.blockActions = true;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(
      find.text('Operation pending or outcome uncertain. Check Tasks.'),
      findsOneWidget,
    );
    expect(note, findsNothing);
    expect(tester.widget<FilledButton>(clone).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  for (final operation in [
    'snapshot',
    'backup',
    'delete',
    'migration',
    'destination',
    'restore',
  ]) {
    for (final change in ['reconnect', 'profile switch', 'guest removal']) {
      testWidgets('$operation dialog redacts on $change', (tester) async {
        final controller = await _openGuest(tester);
        await _openDialog(tester, operation);
        expect(find.byType(Dialog), findsOneWidget);
        if (operation != 'destination') {
          expect(
            find.textContaining('INSECURE: server certificate verification'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Connection: Synthetic connection'),
            findsOneWidget,
          );
        }
        if (change == 'reconnect') {
          controller.generation++;
        } else if (change == 'profile switch') {
          controller.active = const ConnectionProfile(
            id: 'b',
            name: 'Other',
            endpoint: 'https://other.example:8006',
          );
        } else {
          controller.inventory = Inventory.fromResources([]);
        }
        controller.notifyListeners();
        await tester.pumpAndSettle();
        expect(find.text('Confirmation expired'), findsOneWidget);
        final dialog = find.byType(Dialog);
        expect(
          find.descendant(of: dialog, matching: find.textContaining('Web')),
          findsNothing,
        );
        expect(
          find.descendant(of: dialog, matching: find.textContaining('pve2')),
          findsNothing,
        );
        expect(
          find.descendant(of: dialog, matching: find.byType(FilledButton)),
          findsNothing,
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(controller.tasks, isEmpty);
      });
    }
  }

  for (final operation in ['snapshot', 'migration', 'delete']) {
    testWidgets(
      '$operation typed dialog cancels without disposed-controller errors',
      (tester) async {
        await _openGuest(tester);
        await _openDialog(tester, operation);
        final key = operation == 'snapshot'
            ? 'guest-snapshot-name'
            : operation == 'migration'
            ? 'guest-migration-confirmation'
            : 'guest-delete-confirmation';
        final input = find.byKey(Key(key));
        await tester.ensureVisible(input);
        await tester.pumpAndSettle();
        await tester.enterText(
          input,
          operation == 'snapshot'
              ? 'audit'
              : operation == 'migration'
              ? '101'
              : 'DELETE Web 101',
        );
        await tester.pump();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('large-text deletion starts on the warning and expires safely', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _openGuest(tester, largeText: true);
    await _openDialog(tester, 'delete');

    final dialog = find.byType(AlertDialog);
    final target = find.text('QEMU • pve1 • VMID 101');
    final warning = find.textContaining('This permanently destroys the guest');
    final input = find.byKey(const Key('guest-delete-confirmation'));
    final checkbox = find.byKey(const Key('guest-delete-backup-ack'));
    final submit = find.byKey(const Key('guest-delete-submit'));
    final cancel = find.text('Cancel');
    expect(tester.testTextInput.isVisible, isFalse);
    expect(target.hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(warning).dy,
      lessThan(tester.getTopLeft(cancel).dy),
    );
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);

    await tester.ensureVisible(input);
    await tester.pumpAndSettle();
    await tester.enterText(input, 'DELETE Web 101');
    await tester.pump();
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final acknowledgement = find.descendant(
      of: checkbox,
      matching: find.byType(Checkbox),
    );
    await Scrollable.ensureVisible(
      tester.element(acknowledgement),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    expect(acknowledgement.hitTestable(), findsOneWidget);
    await tester.tap(acknowledgement);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);

    final inventory = controller.inventory!;
    controller.inventory = Inventory(
      nodes: inventory.nodes,
      guests: inventory.guests,
      fetchedAt: DateTime.now().subtract(const Duration(minutes: 3)),
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: dialog,
        matching: find.text(
          'A fresh inventory is required — actions are disabled.',
        ),
      ),
      findsOneWidget,
    );
    expect(submit, findsNothing);
    expect(cancel.hitTestable(), findsOneWidget);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 360.0, 412.0]) {
    testWidgets('migration review stays readable and expires at ${width}dp', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 690);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _openGuest(tester, largeText: true);
      await _openDialog(tester, 'migration');

      final target = find.textContaining('pve1 → pve2');
      final impact = find.textContaining('Requests offline migration');
      final input = find.byKey(const Key('guest-migration-confirmation'));
      final submit = find.byKey(const Key('guest-migration-submit'));
      final cancel = find.text('Cancel');
      expect(tester.testTextInput.isVisible, isFalse);
      expect(target.hitTestable(), findsOneWidget);
      expect(impact.hitTestable(), findsOneWidget);
      expect(cancel.hitTestable(), findsOneWidget);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.ensureVisible(input);
      await tester.enterText(input, '101');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);

      final previous = controller.inventory!;
      controller.inventory = Inventory(
        nodes: previous.nodes,
        guests: previous.guests,
        fetchedAt: DateTime.now().subtract(const Duration(minutes: 3)),
      );
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(
        find
            .text('A fresh inventory is required — actions are disabled.')
            .hitTestable(),
        findsOneWidget,
      );
      expect(input, findsNothing);
      expect(submit, findsNothing);
      expect(cancel.hitTestable(), findsOneWidget);

      controller.inventory = previous;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Confirmation expired'), findsOneWidget);
      expect(submit, findsNothing);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(controller.migrations, 0);
      await _openDialog(tester, 'migration');
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'unsupported LXC migration explains the missing GET without attempting it',
    (tester) async {
      final controller = await _openGuest(tester, kind: 'lxc');
      controller.active = controller.active!.withServerVersion('8.4.22');
      await _openDialog(tester, 'destination');
      expect(find.textContaining('LXC migration checks'), findsOneWidget);
      expect(
        find.byKey(const Key('guest-migration-target-pve2')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('guest-migration-confirmation')),
        findsNothing,
      );
      expect(controller.migrationReads, 0);
      expect(controller.migrations, 0);
    },
  );

  for (final status in [403, 500]) {
    testWidgets(
      'migration check HTTP $status hides approval and server details',
      (tester) async {
        final controller = await _openGuest(tester);
        final gate = controller.migrationGate =
            Completer<GuestMigrationPreflight?>();
        await _openDialog(tester, 'migration');
        gate.completeError(PveFailure('server-internal-text', status: status));
        await tester.pumpAndSettle();
        expect(find.text('Checks unavailable'), findsOneWidget);
        expect(
          find.textContaining(
            status == 403 ? 'VM.Migrate' : 'Refresh and try again',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('server-internal-text'), findsNothing);
        expect(
          find.byKey(const Key('guest-migration-confirmation')),
          findsNothing,
        );
        expect(find.byKey(const Key('guest-migration-submit')), findsNothing);
        expect(controller.migrations, 0);
      },
    );
  }

  testWidgets('migration evidence is cleared when its route loses focus', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    await _openDialog(tester, 'migration');
    final input = find.byKey(const Key('guest-migration-confirmation'));
    await tester.enterText(input, '101');
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push<void>(MaterialPageRoute(builder: (_) => const SizedBox())),
    );
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Confirmation expired'), findsOneWidget);
    expect(find.textContaining('VM.Migrate reported'), findsNothing);
    expect(input, findsNothing);
    expect(controller.migrationReads, 1);
    expect(controller.migrations, 0);
  });

  testWidgets('migration checks precede typing and never restart on rebuild', (
    tester,
  ) async {
    final controller = await _openGuest(tester, running: true);
    final gate = controller.migrationGate =
        Completer<GuestMigrationPreflight?>();
    await _openDialog(tester, 'migration');
    final input = find.byKey(const Key('guest-migration-confirmation'));
    final submit = find.byKey(const Key('guest-migration-submit'));
    expect(find.text('Checking migration…'), findsOneWidget);
    expect(input, findsNothing);
    expect(submit, findsNothing);
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(controller.migrationReads, 1);
    gate.complete(
      const GuestMigrationPreflight(
        running: true,
        allowedNodes: ['pve2'],
        localDiskCount: 1,
        localResources: ['secret-host-device'],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Migration blocked'), findsOneWidget);
    expect(
      find.textContaining('Local disks: 1. Local host resources: 1.'),
      findsOneWidget,
    );
    expect(find.textContaining('secret-host-device'), findsNothing);
    expect(input, findsNothing);
    expect(submit, findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.migrations, 0);
  });

  testWidgets(
    'migration approval shows checked target and LXC downtime before submission',
    (tester) async {
      final controller = await _openGuest(tester, running: true, kind: 'lxc');
      await _openDialog(tester, 'migration');
      expect(find.textContaining('Downtime is expected'), findsOneWidget);
      expect(find.textContaining('VM.Migrate reported'), findsOneWidget);
      expect(
        find.textContaining('Proxmox lists pve2 as allowed'),
        findsOneWidget,
      );
      expect(find.textContaining('No local disks'), findsNothing);
      final input = find.byKey(const Key('guest-migration-confirmation'));
      await tester.ensureVisible(input);
      await tester.enterText(input, '101');
      await tester.pumpAndSettle();
      expect(controller.migrationReads, 1);
      expect(controller.migrations, 0);
      await tester.tap(find.byKey(const Key('guest-migration-submit')));
      await tester.pumpAndSettle();
      expect(controller.migrations, 1);
    },
  );

  testWidgets(
    'migration rechecks the exact read scope before a queued approval',
    (tester) async {
      final controller = await _openGuest(tester);
      await _openDialog(tester, 'migration');
      expect(find.textContaining('No local disks'), findsOneWidget);
      final input = find.byKey(const Key('guest-migration-confirmation'));
      await tester.enterText(input, '101');
      await tester.pumpAndSettle();
      final queued = tester
          .widget<FilledButton>(find.byKey(const Key('guest-migration-submit')))
          .onPressed!;
      controller.migrationEpoch++;
      queued();
      await tester.pumpAndSettle();
      expect(find.text('Confirmation expired'), findsOneWidget);
      expect(input, findsNothing);
      expect(controller.migrations, 0);
    },
  );

  testWidgets('late migration result cannot revive a dismissed review', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    final gate = controller.migrationGate =
        Completer<GuestMigrationPreflight?>();
    await _openDialog(tester, 'migration');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    gate.complete(
      const GuestMigrationPreflight(running: false, allowedNodes: ['pve2']),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(controller.migrations, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('migration destination chooser expires before selection', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    await _openDialog(tester, 'destination');
    final target = find.byKey(const Key('guest-migration-target-pve2'));
    expect(target, findsOneWidget);
    final previous = controller.inventory!;
    controller.inventory = Inventory(
      nodes: previous.nodes,
      guests: previous.guests,
      fetchedAt: DateTime.now(),
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(target, findsNothing);
    expect(find.text('Confirmation expired'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(controller.migrations, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changed destination invalidates a typed migration review', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    await _openDialog(tester, 'migration');
    final submit = find.byKey(const Key('guest-migration-submit'));
    await tester.enterText(
      find.byKey(const Key('guest-migration-confirmation')),
      '101',
    );
    await tester.pump();
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    final previous = controller.inventory!;
    controller.inventory = Inventory(
      nodes: previous.nodes.where((node) => node.name != 'pve2').toList(),
      guests: previous.guests,
      fetchedAt: DateTime.now(),
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Confirmation expired'), findsOneWidget);
    expect(submit, findsNothing);
    expect(controller.migrations, 0);
  });

  testWidgets('small phone snapshot sheet scrolls into a guarded rollback', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _openGuest(tester, largeText: true);
    final recovery = find.byKey(const Key('guest-recovery-tab'));
    await tester.ensureVisible(recovery);
    await tester.pumpAndSettle();
    await tester.tap(recovery);
    await tester.pumpAndSettle();
    final list = find.byKey(const Key('guest-recovery-list'));
    final scroll = find.descendant(of: list, matching: find.byType(Scrollable));
    final load = find.byKey(const Key('guest-load-snapshots'));
    await tester.scrollUntilVisible(load, 150, scrollable: scroll);
    await tester.ensureVisible(load);
    await tester.pumpAndSettle();
    await tester.tap(load);
    await tester.pumpAndSettle();
    final snapshot = find.byKey(const Key('guest-snapshot-before-upgrade'));
    Future<void> openSnapshotActions() async {
      await tester.scrollUntilVisible(snapshot, 120, scrollable: scroll);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(snapshot), alignment: .5);
      await tester.pumpAndSettle();
      expect(snapshot.hitTestable(), findsOneWidget);
      await tester.tap(snapshot);
      await tester.pumpAndSettle();
    }

    await openSnapshotActions();
    expect(tester.takeException(), isNull);
    final remove = find.byKey(const Key('guest-snapshot-delete-action'));
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    expect(remove.hitTestable(), findsOneWidget);
    final beforeChoice = controller.inventory!;
    controller.inventory = Inventory(
      nodes: beforeChoice.nodes,
      guests: beforeChoice.guests,
      fetchedAt: DateTime.now(),
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Snapshot actions expired'), findsOneWidget);
    expect(remove, findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(snapshot, findsNothing);
    await tester.scrollUntilVisible(load, -150, scrollable: scroll);
    await tester.ensureVisible(load);
    await tester.tap(load);
    await tester.pumpAndSettle();
    await openSnapshotActions();

    final rollback = find.byKey(const Key('guest-snapshot-rollback-action'));
    await Scrollable.ensureVisible(tester.element(rollback), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(rollback.hitTestable(), findsOneWidget);
    await tester.tap(rollback);
    await tester.pumpAndSettle();

    final submit = find.byKey(const Key('snapshot-rollback-submit'));
    final input = find.byKey(const Key('snapshot-rollback-confirm-name'));
    await tester.ensureVisible(input);
    await tester.enterText(input, 'before-upgrade');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    final old = controller.inventory!;
    controller.inventory = Inventory(
      nodes: old.nodes,
      guests: old.guests,
      fetchedAt: DateTime.now(),
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(
      find
          .textContaining('Inventory changed. Review the snapshot')
          .hitTestable(),
      findsOneWidget,
    );
    expect(submit, findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.snapshotMutations, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('covered snapshot approval cannot close the new route', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    final approve = await _armSnapshotRollback(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    _coverSnapshotReview(navigator);
    approve();
    await tester.pumpAndSettle();
    expect(find.text('Other live route'), findsOneWidget);
    expect(controller.snapshotMutations, 0);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Confirmation expired'), findsOneWidget);
    expect(find.byKey(const Key('snapshot-rollback-submit')), findsNothing);
  });

  testWidgets('snapshot dispatch stops if the guest page is covered', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    final approve = await _armSnapshotRollback(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    approve();
    _coverSnapshotReview(navigator);
    await tester.pumpAndSettle();
    expect(find.text('Other live route'), findsOneWidget);
    expect(controller.snapshotMutations, 0);

    navigator.pop();
    await tester.pumpAndSettle();
    final approveCurrent = await _armSnapshotRollback(tester);
    approveCurrent();
    await tester.pumpAndSettle();
    expect(controller.snapshotMutations, 1);
  });

  for (final action in GuestSnapshotAction.values) {
    for (final width in [320.0, 360.0, 412.0]) {
      testWidgets('${action.name} reviews at ${width}dp and cannot re-arm', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = await _openGuest(tester);
        final guest = controller.inventory!.guests.single;
        String? blocked;
        var confirmed = false;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(width == 412 ? 1 : 2)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    confirmed =
                        await showDialog<bool>(
                          context: context,
                          builder: (_) => GuestSnapshotActionDialog(
                            controller: controller,
                            isCurrent: () => true,
                            blockedReason: () => blocked,
                            guest: guest,
                            snapshot: const GuestSnapshot(
                              name: 'before-upgrade',
                              description:
                                  'Synthetic description for an upgrade '
                                  'with enough detail to require scrolling.',
                            ),
                            action: action,
                          ),
                        ) ??
                        false;
                  },
                  child: const Text('Review snapshot'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Review snapshot'));
        await tester.pumpAndSettle();

        final prefix = 'snapshot-${action.name}';
        final submit = find.byKey(Key('$prefix-submit'));
        final input = find.byKey(Key('$prefix-confirm-name'));
        final cancel = find.text('Cancel');
        final target = find.textContaining('Snapshot: before-upgrade');
        final warning = find.textContaining(
          action == GuestSnapshotAction.delete
              ? 'Deletion is permanent.'
              : 'Changes will be lost.',
        );
        expect(tester.testTextInput.isVisible, isFalse);
        expect(target.hitTestable(), findsOneWidget);
        expect(warning.hitTestable(), findsOneWidget);
        expect(cancel.hitTestable(), findsOneWidget);
        expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        await tester.ensureVisible(input);
        await tester.enterText(input, 'wrong-snapshot');
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        await tester.enterText(input, 'before-upgrade');
        await tester.pumpAndSettle();
        final queued = tester.widget<FilledButton>(submit).onPressed!;
        tester.widget<TextField>(input).controller!.text = 'different_snapshot';
        queued();
        await tester.pumpAndSettle();
        expect(input, findsOneWidget);
        expect(confirmed, isFalse);
        await tester.enterText(input, 'before-upgrade');
        await tester.pumpAndSettle();

        blocked = 'Refresh a clean live inventory before acting on a snapshot.';
        controller.notifyListeners();
        await tester.pumpAndSettle();
        expect(find.text(blocked).hitTestable(), findsOneWidget);
        expect(submit, findsNothing);
        expect(input, findsNothing);
        blocked = null;
        controller.notifyListeners();
        await tester.pumpAndSettle();
        expect(find.text('Confirmation expired'), findsOneWidget);
        expect(submit, findsNothing);
        expect(cancel.hitTestable(), findsOneWidget);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(confirmed, isFalse);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('empty incomplete archive reads do not imply missing backups', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    controller.archiveOverride = const GuestBackupArchiveInventory(
      storage: 'backup',
      archives: [],
      truncated: true,
    );
    await _openDialog(tester, 'archives');
    final scrollable = find.descendant(
      of: find.byKey(const Key('guest-recovery-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Archive list incomplete'),
      140,
      scrollable: scrollable,
    );
    expect(find.text('No backup archive reported'), findsNothing);
    expect(find.text('Plan restore'), findsNothing);
    await selectRecoverySection(tester, 'evidence');
    await tester.scrollUntilVisible(
      find.byKey(const Key('guest-backup-validation-headline')),
      140,
      scrollable: scrollable,
    );
    expect(find.text('Incomplete evidence'), findsOneWidget);
    expect(find.text('Insufficient evidence'), findsNothing);
    expect(controller.restoreRequests, isEmpty);
  });

  for (final (
        scenario,
        hasArchive,
        ignoredRows,
        truncated,
        scanLimited,
        headline,
      )
      in [
        (
          'complete empty list',
          false,
          0,
          false,
          false,
          'Insufficient evidence',
        ),
        ('unusable rows', false, 2, false, false, 'Incomplete evidence'),
        ('scan limit', false, 0, true, true, 'Incomplete evidence'),
        ('usable partial list', true, 1, true, false, 'Partial evidence'),
      ]) {
    testWidgets('backup evidence explains $scenario', (tester) async {
      final controller = await _openGuest(tester);
      controller.archiveOverride = GuestBackupArchiveInventory(
        storage: 'backup',
        archives: hasArchive ? [_datedArchives.archives.first] : [],
        ignoredRecords: ignoredRows,
        truncated: truncated,
        scanLimited: scanLimited,
      );
      await _openDialog(tester, 'archives');
      await selectRecoverySection(tester, 'evidence');
      expect(find.text(headline), findsOneWidget);
      final details = find.widgetWithText(
        ListTile,
        'Archive visibility and identity',
      );
      final text = (tester.widget<ListTile>(details).subtitle! as Text).data!;
      expect(text, contains('Selected storage: backup'));
      expect(
        text,
        matches(
          r'Archive list checked: \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} UTC',
        ),
      );
      expect(
        text.contains('No matching backup archive is currently visible.'),
        !hasArchive && ignoredRows == 0 && !truncated,
      );
      expect(
        text.contains('A matching backup may have been omitted.'),
        !hasArchive && (ignoredRows > 0 || truncated),
      );
      expect(
        text.contains('Additional matching archives may have been omitted.'),
        hasArchive,
      );
      expect(text.contains('unusable archive'), ignoredRows > 0);
      expect(
        text.contains('Response was truncated locally.'),
        truncated && !scanLimited,
      );
      expect(
        text.contains('Response exceeded the local archive scan limit.'),
        scanLimited,
      );
      expect(controller.archiveReads, ['backup']);
      expect(controller.restoreRequests, isEmpty);
      expect(controller.backups, isEmpty);
    });
  }

  testWidgets(
    'backup evidence shortcut preserves storage without reading again',
    (tester) async {
      tester.view.physicalSize = const Size(320, 690);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _openGuest(tester, largeText: true);
      await _openDialog(tester, 'archives');
      final storage = find.byKey(const Key('guest-backup-archive-storage'));
      final scroll = find.descendant(
        of: find.byKey(const Key('guest-recovery-list')),
        matching: find.byType(Scrollable),
      );

      controller.storages = [...controller.storages, _secondBackup];
      controller.notifyListeners();
      await tester.pumpAndSettle();
      await tester.ensureVisible(storage);
      await tester.tap(storage);
      await tester.pumpAndSettle();
      await tester.tap(find.text('pbs-secondary').hitTestable().last);
      await tester.pumpAndSettle();
      final load = find.byKey(const Key('guest-load-backup-archives'));
      await tester.ensureVisible(load);
      await tester.tap(load);
      await tester.pumpAndSettle();
      expect(controller.archiveReads, ['backup', 'pbs-secondary']);

      await selectRecoverySection(tester, 'evidence');
      final shortcut = find.byKey(
        const Key('guest-backup-evidence-open-backups'),
      );
      await tester.scrollUntilVisible(
        shortcut.hitTestable(),
        120,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(shortcut.hitTestable(), findsOneWidget);
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(storage, 120, scrollable: scroll);
      expect(
        tester.widget<DropdownButton<String>>(storage).value,
        'pbs-secondary',
      );
      expect(controller.archiveReads, ['backup', 'pbs-secondary']);

      await selectRecoverySection(tester, 'evidence');
      final details = find.widgetWithText(
        ListTile,
        'Archive visibility and identity',
      );
      await tester.scrollUntilVisible(details, 120, scrollable: scroll);
      final text = (tester.widget<ListTile>(details).subtitle! as Text).data!;
      expect(text, contains('Selected storage: pbs-secondary'));
      expect(text, contains('Archive list checked: '));
      expect(tester.takeException(), isNull);
      for (final access in [false, true]) {
        controller.setArchiveAccess(access);
        await tester.pumpAndSettle();
        expect(
          (tester.widget<ListTile>(details).subtitle! as Text).data,
          isNot(contains('Archive list checked: ')),
        );
        expect(find.text('Not assessed'), findsOneWidget);
      }
      expect(controller.archiveReads, ['backup', 'pbs-secondary']);
      expect(controller.restoreRequests, isEmpty);
      expect(controller.backups, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('recovery-point history compares dated archives on one storage', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 690);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _openGuest(tester, largeText: true);
    final older = DateTime.utc(2024, 3, 1);
    final middle = DateTime.utc(2024, 3, 2, 12);
    final newest = DateTime.utc(2024, 3, 5);
    controller.archiveOverride = GuestBackupArchiveInventory(
      storage: 'backup',
      archives: [
        for (final (suffix, date) in [
          ('newest', newest),
          ('oldest', older),
          ('middle', middle),
          ('same-date-copy', newest),
          ('missing-date', null),
        ])
          GuestBackupArchive(
            node: 'pve1',
            storage: 'backup',
            volid: 'backup:backup/vzdump-qemu-101-$suffix.vma.zst',
            kind: 'qemu',
            vmid: 101,
            createdAt: date,
          ),
      ],
      truncated: true,
    );
    await _openDialog(tester, 'archives');
    final scroll = find.descendant(
      of: find.byKey(const Key('guest-recovery-list')),
      matching: find.byType(Scrollable),
    );
    final history = find.text('Recovery-point history');
    await tester.scrollUntilVisible(
      history.hitTestable(),
      110,
      scrollable: scroll,
    );
    await tester.pumpAndSettle();
    expect(history.hitTestable(), findsOneWidget);
    await tester.tap(history);
    await tester.pumpAndSettle();
    final gap = find.text('Longest observed gap: 2d 12h');
    await tester.scrollUntilVisible(gap.hitTestable(), 110, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(find.text('3 distinct dated points'), findsOneWidget);
    expect(
      find.text('Oldest dated point: 2024-03-01 00:00:00 UTC'),
      findsOneWidget,
    );
    expect(
      find.text('Newest dated point: 2024-03-05 00:00:00 UTC'),
      findsOneWidget,
    );
    expect(find.text('From 2024-03-02 12:00:00 UTC'), findsOneWidget);
    expect(find.text('To 2024-03-05 00:00:00 UTC'), findsOneWidget);
    expect(find.text('Volumes without a usable date: 1'), findsOneWidget);
    expect(
      find.textContaining('Other recovery points may be missing'),
      findsOneWidget,
    );
    expect(find.textContaining('not proof of missed jobs'), findsOneWidget);
    expect(controller.archiveReads, ['backup']);
    expect(controller.restoreRequests, isEmpty);
    expect(controller.backups, isEmpty);
    expect(tester.takeException(), isNull);

    // Losing the read scope removes the summary; recovery does not resurrect it.
    for (final access in [false, true]) {
      controller.setArchiveAccess(access);
      await tester.pumpAndSettle();
      expect(history, findsNothing);
      expect(gap, findsNothing);
    }
    expect(controller.archiveReads, ['backup']);
  });

  testWidgets('recovery-point history does not guess a gap or cross storage', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    controller.archiveOverride = GuestBackupArchiveInventory(
      storage: 'backup',
      archives: [_datedArchives.archives.first],
    );
    await _openDialog(tester, 'archives');
    final scroll = find.descendant(
      of: find.byKey(const Key('guest-recovery-list')),
      matching: find.byType(Scrollable),
    );
    final history = find.text('Recovery-point history');
    await tester.scrollUntilVisible(
      history.hitTestable(),
      110,
      scrollable: scroll,
    );
    await tester.pumpAndSettle();
    await tester.tap(history);
    await tester.pumpAndSettle();
    expect(
      find.text('Need two distinct dated points to calculate a gap.'),
      findsOneWidget,
    );
    expect(find.textContaining('Longest observed gap'), findsNothing);

    controller.storages = [...controller.storages, _secondBackup];
    controller.notifyListeners();
    await tester.pumpAndSettle();
    final picker = find.byKey(const Key('guest-backup-archive-storage'));
    await tester.scrollUntilVisible(
      picker.hitTestable(),
      -110,
      scrollable: scroll,
    );
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('pbs-secondary').hitTestable().last);
    await tester.pumpAndSettle();
    expect(history, findsNothing);
    expect(controller.archiveReads, ['backup']);
  });

  testWidgets('restore handoff uses the exact report without another read', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    final profile = controller.active!;
    final source = _datedArchives.archives.first;
    final other = _datedArchives.archives.last;
    controller.archiveOverride = _datedArchives;
    await controller.repository.save(
      profile,
      const ApiCredentials(tokenId: 'test@pve!test', secret: 'example'),
    );
    await controller.repository.saveRestoreTest(profile, source, (
      day: '2024-03-02',
      outcome: RestoreTestOutcome.appPassed,
    ));
    await controller.repository.saveRestoreTest(profile, other, (
      day: '2024-03-03',
      outcome: RestoreTestOutcome.failed,
    ));
    controller.restoreGate = Completer<GuestRestorePlanPreflight?>()
      ..complete(_checkedRestoreDestination(sourceArchive: source));
    await _openDialog(tester, 'restore');
    await _enterRestoreDestination(tester, 901);
    await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
    await tester.pumpAndSettle();

    final open = find.byKey(const Key('guest-open-restore-handoff'));
    await tester.scrollUntilVisible(
      open.hitTestable(),
      110,
      scrollable: _recoveryScroll(),
    );
    await tester.tap(open.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Restore handoff'), findsOneWidget);
    expect(find.text('Source VMID 101 → Target VMID 901'), findsOneWidget);
    final report = find.textContaining('User-reported • 2024-03-02 UTC');
    await tester.scrollUntilVisible(report, 180);
    expect(report, findsOneWidget);
    expect(find.textContaining('2024-03-03 UTC'), findsNothing);
    expect(find.textContaining(source.volid), findsNothing);
    expect(find.textContaining('pve1'), findsNothing);
    controller.setArchiveAccess(false);
    await tester.pumpAndSettle();
    controller.setArchiveAccess(true);
    await tester.pumpAndSettle();
    expect(find.text('Handoff expired'), findsOneWidget);
    expect(report, findsNothing);
    expect(find.textContaining('VMID 901'), findsNothing);
    expect(controller.archiveReads, ['backup']);
    expect(controller.restoreRequests, hasLength(1));
    expect(controller.backups, isEmpty);
  });

  testWidgets(
    'restore source access stays separate from destination and gates handoff',
    (tester) async {
      final controller = await _openGuest(tester);
      final source = _datedArchives.archives.first;
      controller.archiveOverride = _datedArchives;
      controller.restoreGate = Completer<GuestRestorePlanPreflight?>()
        ..complete(
          GuestRestorePlanPreflight(
            sourceArchive: source,
            targetNode: 'pve1',
            targetVmid: 901,
            targetStorage: 'local-lvm',
            status: GuestRestorePlanStatus.preflightComplete,
            sourceArchiveVisible: true,
            sourceStorageUsable: true,
            sourceVmBackup: RestoreSourceGrant.denied,
            sourceDatastoreAllocateSpace: RestoreSourceGrant.reported,
            targetNodeOnline: true,
            targetVmidAvailable: true,
            targetStorageUsable: true,
            vmAllocateAvailable: true,
            datastoreAllocateSpaceAvailable: true,
            storageReadComplete: true,
          ),
        );
      await _openDialog(tester, 'restore');
      await _enterRestoreDestination(tester, 901);
      await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
      await tester.pumpAndSettle();

      final sourceAcl = find.byKey(const Key('guest-restore-source-vm-backup'));
      await tester.scrollUntilVisible(
        sourceAcl,
        100,
        scrollable: _recoveryScroll(),
      );
      expect(find.text('VM.Backup: Check denied'), findsOneWidget);
      expect(find.text('Datastore.AllocateSpace: Reported'), findsOneWidget);
      expect(find.byKey(const Key('guest-open-restore-handoff')), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('guest-restore-plan-headline')))
            .data,
        'Blocked',
      );
      final targetAcl = find.text('VM.Allocate permission reported');
      await tester.scrollUntilVisible(
        targetAcl,
        100,
        scrollable: _recoveryScroll(),
      );
      expect(targetAcl, findsOneWidget);
      expect(controller.restoreRequests, hasLength(1));
    },
  );

  for (final coverPending in [false, true]) {
    testWidgets(
      'archive configuration is opt-in, typed and route-scoped: cover=$coverPending',
      (tester) async {
        final controller = await _openGuest(tester);
        final source = _datedArchives.archives.first;
        controller.archiveOverride = _datedArchives;
        controller.canReadArchiveConfig = true;
        controller.restoreGate = Completer<GuestRestorePlanPreflight?>()
          ..complete(_checkedRestoreDestination(sourceArchive: source));
        final pending = controller.archiveConfigGate =
            Completer<RestoreArchiveConfigEvidence?>();
        await _openDialog(tester, 'restore');
        await _enterRestoreDestination(tester, 901);
        await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
        await tester.pumpAndSettle();

        final action = find.byKey(const Key('guest-inspect-archive-config'));
        await tester.scrollUntilVisible(
          action.hitTestable(),
          130,
          scrollable: _recoveryScroll(),
        );
        expect(controller.archiveConfigReads, 0);
        await tester.tap(action.hitTestable());
        await tester.pump();
        expect(controller.archiveConfigReads, 1);
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        if (coverPending) {
          unawaited(
            navigator.push<void>(
              MaterialPageRoute<void>(
                builder: (_) =>
                    const Scaffold(body: Text('Cover restore review')),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Cover restore review'), findsOneWidget);
          var retired = false;
          unawaited(
            controller.archiveConfigRetired!.then((_) => retired = true),
          );
          await tester.pump();
          expect(retired, isTrue);
        }
        pending.complete(
          RestoreArchiveConfigEvidence.parse(
            'onboot: 1\nnet0: CONFIDENTIAL-VALUE',
            kind: 'qemu',
          ),
        );
        await tester.pumpAndSettle();
        if (coverPending) {
          navigator.pop();
          await tester.pumpAndSettle();
          expect(find.text('Network interface declared'), findsNothing);
        } else {
          final note = find.text('Network interface declared');
          await tester.scrollUntilVisible(
            note,
            100,
            scrollable: _recoveryScroll(),
          );
          expect(note, findsOneWidget);
          expect(find.textContaining('CONFIDENTIAL-VALUE'), findsNothing);
          expect(
            find.textContaining('capacity were not verified'),
            findsOneWidget,
          );
          await tester.pump(const Duration(seconds: 31));
          expect(note, findsNothing);
          expect(action, findsNothing);
        }
        expect(controller.archiveConfigReads, 1);
        expect(controller.backups, isEmpty);
      },
    );
  }

  testWidgets('a handoff is withheld for a different listed source archive', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    controller.archiveOverride = _datedArchives;
    controller.restoreGate = Completer<GuestRestorePlanPreflight?>()
      ..complete(
        _checkedRestoreDestination(sourceArchive: _datedArchives.archives.last),
      );
    await _openDialog(tester, 'restore');
    await _enterRestoreDestination(tester, 901);
    await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
    await tester.pumpAndSettle();
    final plan = find.byKey(const Key('guest-restore-plan-preflight'));
    await tester.scrollUntilVisible(plan, 110, scrollable: _recoveryScroll());
    expect(plan, findsOneWidget);
    expect(find.byKey(const Key('guest-open-restore-handoff')), findsNothing);
    expect(controller.archiveReads, ['backup']);
    expect(controller.restoreRequests, hasLength(1));
  });

  testWidgets('a queued handoff tap rejects changed destination evidence', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    controller.restoreGate = Completer<GuestRestorePlanPreflight?>()
      ..complete(_checkedRestoreDestination());
    await _openDialog(tester, 'restore');
    await _enterRestoreDestination(tester, 901);
    await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
    await tester.pumpAndSettle();
    final open = find.byKey(const Key('guest-open-restore-handoff'));
    await tester.scrollUntilVisible(
      open.hitTestable(),
      110,
      scrollable: _recoveryScroll(),
    );
    final queued = tester.widget<OutlinedButton>(open).onPressed!;

    // No rebuild first: the queued callback must read its current local guards.
    controller.reservedRestoreVmids.add(901);
    queued();
    await tester.pumpAndSettle();
    expect(find.text('Restore handoff'), findsNothing);
    expect(controller.archiveReads, ['backup']);
    expect(controller.restoreRequests, hasLength(1));
    expect(controller.backups, isEmpty);
  });

  testWidgets('restore target conflicts are shown before any server reads', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    final previous = controller.inventory!;
    controller.inventory = Inventory(
      nodes: previous.nodes,
      guests: [
        ...previous.guests,
        ...Inventory.fromResources([
          {'type': 'lxc', 'node': 'pve2', 'vmid': 902, 'status': 'stopped'},
        ]).guests,
      ],
      fetchedAt: DateTime.now(),
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    await _openDialog(tester, 'restore');
    final submit = find.byKey(const Key('guest-restore-plan-submit'));

    await _enterRestoreDestination(tester, 902);
    expect(
      find.text('VMID 902 is already visible in this cluster.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    expect(controller.restoreRequests, isEmpty);

    await _enterRestoreDestination(tester, 901);
    final queued = tester.widget<FilledButton>(submit).onPressed!;
    controller.reservedRestoreVmids.add(901);
    queued();
    await tester.pumpAndSettle();
    expect(
      find.text('VMID 901 has a pending or uncertain operation in VirtHelm.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    expect(controller.restoreRequests, isEmpty);

    controller.reservedRestoreVmids.clear();
    controller.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(controller.restoreRequests.single.targetVmid, 901);
  });

  testWidgets(
    'a later local target reservation retires the completed restore preview',
    (tester) async {
      final controller = await _openGuest(tester);
      controller.restoreGate = Completer<GuestRestorePlanPreflight?>()
        ..complete(_checkedRestoreDestination());
      await _openDialog(tester, 'restore');
      await _enterRestoreDestination(tester, 901);
      await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Preflight complete'), findsOneWidget);
      expect(find.textContaining('does not reserve the VMID'), findsOneWidget);
      expect(find.text('Creation time not reported.'), findsOneWidget);

      controller.reservedRestoreVmids.add(902);
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Preflight complete'), findsOneWidget);

      controller.reservedRestoreVmids.add(901);
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Preflight complete'), findsNothing);
      expect(
        find.textContaining('VMID 901 has a pending or uncertain operation'),
        findsOneWidget,
      );
      controller.reservedRestoreVmids.clear();
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Preflight complete'), findsNothing);
      expect(controller.restoreRequests, hasLength(1));
    },
  );

  for (final change in ['inventory refresh', 'storage observation']) {
    testWidgets('a changed $change retires in-flight restore evidence', (
      tester,
    ) async {
      final controller = await _openGuest(tester);
      final result = controller.restoreGate =
          Completer<GuestRestorePlanPreflight?>();
      await _openDialog(tester, 'restore');
      await _enterRestoreDestination(tester, 901);
      await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('Checking restore target…'), findsOneWidget);
      if (change == 'inventory refresh') {
        controller.refreshing = true;
      } else {
        controller.storages = [...controller.storages];
      }
      controller.notifyListeners();
      await tester.pump();
      controller.refreshing = false;
      controller.notifyListeners();
      result.complete(_checkedRestoreDestination());
      await tester.pumpAndSettle();
      expect(find.text('Preflight complete'), findsNothing);
      expect(find.text('Checking restore target…'), findsNothing);
      expect(find.textContaining('Restore preflight expired'), findsOneWidget);
      expect(controller.restoreRequests, hasLength(1));
      expect(controller.backups, isEmpty);
    });
  }

  testWidgets('restore preflight stays usable at 200% text with a keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 690);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final controller = await _openGuest(tester, largeText: true);
    await _openDialog(tester, 'restore');

    final input = find.byKey(const Key('guest-restore-target-vmid'));
    final submit = find.byKey(const Key('guest-restore-plan-submit'));
    expect(find.text('Source archive').hitTestable(), findsOneWidget);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.ensureVisible(input);
    await tester.enterText(input, '101');
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    await tester.pumpAndSettle();
    expect(
      find.text('Choose a VMID different from the source.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.enterText(input, '901');
    await tester.pumpAndSettle();
    expect(submit.hitTestable(), findsOneWidget);
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
    await tester.tap(submit);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(controller.restoreRequests.single.targetVmid, 901);
    expect(controller.restoreRequests.single.targetStorage, 'local-lvm');
  });

  testWidgets('restore form separates VMID validation from storage choice', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    controller.storages = [...controller.storages, _additionalRestoreStorage];
    controller.notifyListeners();
    await tester.pumpAndSettle();
    await _openDialog(tester, 'restore');
    final submit = find.byKey(const Key('guest-restore-plan-submit'));
    final input = find.byKey(const Key('guest-restore-target-vmid'));
    await tester.ensureVisible(input);
    await tester.enterText(input, '901');
    await tester.pumpAndSettle();
    expect(find.textContaining('identifier is invalid'), findsNothing);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    final choice = find.byKey(const ValueKey('guest-restore-storage-ssd-2'));
    FocusManager.instance.primaryFocus?.unfocus();
    await Scrollable.ensureVisible(tester.element(choice), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(controller.restoreRequests.single.targetStorage, 'ssd-2');
    expect(controller.restoreRequests.single.targetNode, 'pve1');
    expect(controller.restoreRequests.single.targetVmid, 901);
  });

  testWidgets('restore review closes safely after its target choices change', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    await _openDialog(tester, 'restore');
    final input = find.byKey(const Key('guest-restore-target-vmid'));
    final submit = find.byKey(const Key('guest-restore-plan-submit'));
    await tester.ensureVisible(input);
    await tester.enterText(input, '901');
    await tester.pumpAndSettle();
    final queuedClick = tester.widget<FilledButton>(submit).onPressed!;
    final storages = controller.storages;
    controller.storages = [...storages, _additionalRestoreStorage];
    queuedClick();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Available target storage changed'),
      findsOneWidget,
    );
    expect(input, findsNothing);
    controller.storages = storages;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(submit, findsNothing);
    expect(controller.restoreRequests, isEmpty);
  });

  for (final (scenario, sourceVisible, freshSize, listingComplete, showReport)
      in [
        ('exact match', true, 1024, true, true),
        ('changed size', true, 2048, true, false),
        ('incomplete listing', true, 1024, false, false),
        ('unconfirmed source', false, 1024, true, false),
      ]) {
    testWidgets('restore preflight source provenance: $scenario', (
      tester,
    ) async {
      final controller = await _openGuest(tester);
      final profile = controller.active!;
      const volume = 'backup:backup/vzdump-qemu-101-selected.vma.zst';
      GuestBackupArchive datedArchive(int size) => GuestBackupArchive(
        node: 'pve1',
        storage: 'backup',
        volid: volume,
        kind: 'qemu',
        vmid: 101,
        createdAt: DateTime.utc(2024, 3, 1, 12),
        sizeBytes: size,
      );

      final selected = datedArchive(1024);
      final other = _datedArchives.archives.last;
      controller.archiveOverride = GuestBackupArchiveInventory(
        storage: 'backup',
        archives: [selected, other],
        ignoredRecords: listingComplete ? 0 : 1,
      );
      await controller.repository.save(
        profile,
        const ApiCredentials(tokenId: 'test@pve!test', secret: 'example'),
      );
      await controller.repository.saveRestoreTest(profile, selected, (
        day: '2024-03-02',
        outcome: RestoreTestOutcome.appPassed,
      ));
      await controller.repository.saveRestoreTest(profile, other, (
        day: '2024-03-03',
        outcome: RestoreTestOutcome.failed,
      ));
      final prefs = await SharedPreferences.getInstance();
      Map<String, Object?> preferences() => {
        for (final key in prefs.getKeys()) key: prefs.get(key),
      };
      final before = preferences();

      controller.restoreGate = Completer<GuestRestorePlanPreflight?>()
        ..complete(
          GuestRestorePlanPreflight(
            sourceArchive: datedArchive(freshSize),
            targetNode: 'pve1',
            targetVmid: 901,
            targetStorage: 'local-lvm',
            status: sourceVisible
                ? GuestRestorePlanStatus.preflightComplete
                : GuestRestorePlanStatus.blocked,
            sourceArchiveVisible: sourceVisible,
            sourceStorageUsable: true,
            targetNodeOnline: true,
            targetVmidAvailable: true,
            targetStorageUsable: true,
            vmAllocateAvailable: true,
            datastoreAllocateSpaceAvailable: true,
            storageReadComplete: true,
            blockers: sourceVisible ? [] : ['Archive was not re-confirmed.'],
          ),
        );
      await _openDialog(tester, 'restore');
      await _enterRestoreDestination(tester, 901);
      await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('guest-restore-plan-preflight'));
      final list = find.descendant(
        of: find.byKey(const Key('guest-recovery-list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(card, 160, scrollable: list);
      Finder inCard(String text) =>
          find.descendant(of: card, matching: find.textContaining(text));

      expect(
        inCard('Volume: $volume'),
        sourceVisible ? findsOneWidget : findsNothing,
      );
      expect(
        inCard('Created: 2024-03-01 12:00:00 UTC'),
        sourceVisible ? findsOneWidget : findsNothing,
      );
      expect(
        inCard('User-reported • 2024-03-02 UTC'),
        showReport ? findsOneWidget : findsNothing,
      );
      expect(
        inCard('Restore and app checks passed'),
        showReport ? findsOneWidget : findsNothing,
      );
      expect(
        inCard('Not verified by VirtHelm'),
        showReport ? findsOneWidget : findsNothing,
      );
      expect(inCard('2024-03-03 UTC'), findsNothing);
      expect(inCard('Destination: VMID 901'), findsOneWidget);
      expect(
        inCard('Archive integrity and recoverability were not tested'),
        findsOneWidget,
      );
      expect(preferences(), before);
      expect(controller.restoreRequests, hasLength(1));
      expect(controller.backups, isEmpty);
    });
  }

  testWidgets('restore blockers appear beside the selected archive', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    controller.includeOlderArchive = true;
    controller.restoreGate = Completer<GuestRestorePlanPreflight?>();
    await _openDialog(tester, 'restore');
    final input = find.byKey(const Key('guest-restore-target-vmid'));
    await tester.ensureVisible(input);
    await tester.enterText(input, '901');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Checking restore target…'), findsOneWidget);
    controller.restoreGate!.complete(
      const GuestRestorePlanPreflight(
        sourceArchive: GuestBackupArchive(
          node: 'pve1',
          storage: 'backup',
          volid: 'backup:backup/vzdump-qemu-101-synthetic.vma.zst',
          kind: 'qemu',
          vmid: 101,
          sizeBytes: 2048,
        ),
        targetNode: 'pve1',
        targetVmid: 901,
        targetStorage: 'local-lvm',
        status: GuestRestorePlanStatus.blocked,
        sourceArchiveVisible: false,
        sourceStorageUsable: true,
        targetNodeOnline: true,
        targetVmidAvailable: false,
        targetStorageUsable: true,
        vmAllocateAvailable: false,
        datastoreAllocateSpaceAvailable: true,
        storageReadComplete: true,
        blockers: [
          'The selected archive could not be re-confirmed.',
          'VMID 901 already exists.',
        ],
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(const Key('guest-restore-plan-preflight'));
    final list = find.descendant(
      of: find.byKey(const Key('guest-recovery-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(card, 160, scrollable: list);
    expect(find.text('Blocked'), findsOneWidget);
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining(
          'Archive integrity and recoverability were not tested',
        ),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('VMID 901 already exists'), findsOneWidget);
    expect(find.text('Target VMID is free'), findsNothing);
    expect(find.text('Target VMID not confirmed free'), findsOneWidget);
    expect(
      find.text('Selected archive metadata was not re-confirmed.'),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.textContaining('Archive size:')),
      findsNothing,
    );
    final older = find.byKey(const ValueKey('guest-plan-restore-1'));
    await tester.scrollUntilVisible(older, 180, scrollable: list);
    expect(
      tester.getBottomLeft(card).dy,
      lessThan(tester.getTopLeft(older).dy),
    );
  });

  testWidgets('backup archives and open restore review expire on read loss', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    await _openDialog(tester, 'restore');
    final input = find.byKey(const Key('guest-restore-target-vmid'));
    await tester.enterText(input, '901');
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('guest-restore-plan-submit'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);

    controller.setArchiveAccess(false);
    await tester.pumpAndSettle();
    expect(submit, findsNothing);
    controller.setArchiveAccess(true);
    await tester.pumpAndSettle();
    expect(submit, findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    final scrollable = find.descendant(
      of: find.byKey(const Key('guest-recovery-list')),
      matching: find.byType(Scrollable),
    );
    final load = find.byKey(const Key('guest-load-backup-archives'));
    await tester.scrollUntilVisible(load, -180, scrollable: scrollable);
    expect(find.text('Refresh archives'), findsNothing);
    expect(find.text('Load archives'), findsOneWidget);
    expect(find.byKey(const ValueKey('guest-plan-restore-0')), findsNothing);
    expect(controller.restoreRequests, isEmpty);
  });

  testWidgets(
    'archive refresh withdraws old rows and evidence until finished',
    (tester) async {
      final controller = await _openGuest(tester);
      await _openDialog(tester, 'archives');
      final oldArchive = find.textContaining(
        'vzdump-qemu-101-synthetic.vma.zst',
      );
      final load = find.byKey(const Key('guest-load-backup-archives'));
      final scroll = find.descendant(
        of: find.byKey(const Key('guest-recovery-list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        oldArchive.hitTestable(),
        110,
        scrollable: scroll,
      );
      expect(oldArchive, findsOneWidget);
      await tester.scrollUntilVisible(
        load.hitTestable(),
        -110,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('Refresh archives'), findsOneWidget);
      final pending = controller.archiveGate =
          Completer<GuestBackupArchiveInventory?>();
      await tester.tap(load);
      await tester.pump();
      expect(oldArchive, findsNothing);
      expect(find.text('Recovery-point history'), findsNothing);
      expect(find.text('Checking archives…'), findsOneWidget);

      final picker = find.byKey(const Key('guest-recovery-sections'));
      await tester.tap(picker);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.tap(find.byKey(const ValueKey('guest-recovery-evidence')));
      await tester.pumpAndSettle();
      expect(find.text('Partial evidence'), findsNothing);
      expect(find.text('Checking archives…'), findsOneWidget);
      expect(find.textContaining('Archive list checked:'), findsNothing);
      expect(
        find.textContaining('Previous archive evidence is hidden'),
        findsOneWidget,
      );

      pending.complete(
        const GuestBackupArchiveInventory(storage: 'backup', archives: []),
      );
      await tester.pumpAndSettle();
      expect(find.text('Checking archives…'), findsNothing);
      expect(find.text('Insufficient evidence'), findsOneWidget);
      expect(find.textContaining('Archive list checked:'), findsOneWidget);
      expect(controller.restoreRequests, isEmpty);
    },
  );

  testWidgets(
    'covering a restore review retires its pending reads after return',
    (tester) async {
      final controller = await _openGuest(tester);
      controller.restoreGate = Completer<GuestRestorePlanPreflight?>();
      await _openDialog(tester, 'restore');
      await _enterRestoreDestination(tester, 901);
      await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
      await tester.pumpAndSettle();
      expect(controller.restoreReviewIsCurrent?.call(), isTrue);
      final nav = Navigator.of(tester.element(find.byType(GuestPage)));
      unawaited(
        nav.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Temporary cover')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.restoreReviewIsCurrent?.call(), isFalse);
      nav.pop();
      await tester.pumpAndSettle();
      expect(controller.restoreReviewIsCurrent?.call(), isFalse);
      controller.restoreGate!.complete(_checkedRestoreDestination());
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('guest-restore-plan-preflight')),
        findsNothing,
      );
    },
  );

  testWidgets('refreshing archives discards an in-flight restore plan result', (
    tester,
  ) async {
    final controller = await _openGuest(tester);
    controller.restoreGate = Completer<GuestRestorePlanPreflight?>();
    await _openDialog(tester, 'restore');
    await tester.enterText(
      find.byKey(const Key('guest-restore-target-vmid')),
      '901',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(controller.restoreReviewIsCurrent?.call(), isTrue);
    final scrollable = find.descendant(
      of: find.byKey(const Key('guest-recovery-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('guest-load-backup-archives')),
      -180,
      scrollable: scrollable,
    );
    await tester.tap(find.byKey(const Key('guest-load-backup-archives')));
    await tester.pumpAndSettle();
    expect(controller.restoreReviewIsCurrent?.call(), isFalse);
    controller.restoreGate!.complete(
      const GuestRestorePlanPreflight(
        sourceArchive: GuestBackupArchive(
          node: 'pve1',
          storage: 'backup',
          volid: 'backup:backup/vzdump-qemu-101-synthetic.vma.zst',
          kind: 'qemu',
          vmid: 101,
        ),
        targetNode: 'pve1',
        targetVmid: 901,
        targetStorage: 'local-lvm',
        status: GuestRestorePlanStatus.preflightComplete,
        sourceVmBackup: RestoreSourceGrant.reported,
        sourceDatastoreAllocateSpace: RestoreSourceGrant.reported,
        sourceArchiveVisible: true,
        sourceStorageUsable: true,
        targetNodeOnline: true,
        targetVmidAvailable: true,
        targetStorageUsable: true,
        vmAllocateAvailable: true,
        datastoreAllocateSpaceAvailable: true,
        storageReadComplete: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Preflight complete'), findsNothing);
    expect(find.byKey(const Key('guest-restore-plan-preflight')), findsNothing);
  });
}
