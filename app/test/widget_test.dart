import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_preferences.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/main.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/guest_saved_view.dart';
import 'package:virthelm/core/offline_overview.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/connect_page.dart';
import 'package:virthelm/ui/connections_page.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/node_page.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/snapshot_action_dialog.dart';
import 'package:virthelm/ui/storage_page.dart';
import 'package:virthelm/ui/task_details_page.dart';
import 'package:virthelm/ui/theme.dart';

import 'support/recovery_navigation.dart';

void _useDisabledAndroidAppLock() {
  const channel = MethodChannel('com.s4daharu.virthelm/local_security');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'appLockEnabled') return false;
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

class _EmptyVault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

class _TaskInspectionController extends AppController {
  _TaskInspectionController(ProfileRepository repository)
    : super(repository: repository);

  final List<int> requestedStarts = [];

  int inspectionEpoch = 0;

  @override
  ForegroundReadSession? get incidentDetailSession => taskInspectionSession;

  @override
  ForegroundReadSession? get taskInspectionSession => active == null
      ? null
      : (
          foregroundEpoch: 0,
          connection: (
            profileId: active!.id,
            generation: connectionGeneration,
            authEpoch: inspectionEpoch,
            networkEpoch: 0,
            configuration: active!,
          ),
        );

  @override
  Future<TaskInspection?> inspectTask({
    required String profileId,
    required int generation,
    required String node,
    required String upid,
    int logStart = 0,
  }) async {
    requestedStarts.add(logStart);
    return TaskInspection(
      status: const ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
      log: TaskLogResult(
        entries: [
          TaskLogEntry(
            number: logStart + 1,
            text: 'Read-only log entry $logStart',
          ),
        ],
        malformedRecords: logStart == 0 ? 99 : 0,
      ),
    );
  }
}

class _GuestMetricController extends AppController {
  _GuestMetricController(ProfileRepository repository)
    : super(repository: repository);

  final List<GuestMetricTimeframe> requestedTimeframes = [];
  GuestMetricSeries? sampleOverride;

  final Object _testConfiguration = Object();

  @override
  ForegroundReadSession? guestHistorySession({
    required String profileId,
    required int generation,
    required Guest guest,
  }) {
    final matches = inventory?.guests.where((row) => row.vmid == guest.vmid);
    if (active?.id != profileId ||
        generation != connectionGeneration ||
        matches == null ||
        matches.length != 1 ||
        matches.single.node != guest.node ||
        matches.single.kind != guest.kind) {
      return null;
    }
    return (
      foregroundEpoch: 0,
      connection: (
        profileId: profileId,
        generation: generation,
        networkEpoch: 0,
        authEpoch: 0,
        configuration: _testConfiguration,
      ),
    );
  }

  @override
  Future<GuestMetricSeries?> inspectGuestMetrics({
    required String profileId,
    required int generation,
    required Guest guest,
    required GuestMetricTimeframe timeframe,
  }) async {
    requestedTimeframes.add(timeframe);
    return sampleOverride ??
        GuestMetricSeries(
          points: [
            GuestMetricPoint(
              timestamp: DateTime.utc(2026, 11, 5, 12),
              cpuFraction: 0.1,
              memoryFraction: 0.4,
            ),
            GuestMetricPoint(
              timestamp: DateTime.utc(2026, 11, 5, 13),
              cpuFraction: 0.3,
              memoryFraction: 0.6,
            ),
          ],
          malformedRecords: 1,
        );
  }
}

class _GuestSnapshotController extends AppController {
  _GuestSnapshotController(ProfileRepository repository)
    : super(repository: repository);

  bool incompleteSnapshots = false;
  final List<int> requestedVmids = [];
  final List<String> requestedBackupStorages = [];
  final List<int> requestedRestoreVmids = [];
  final List<GuestSnapshot> deletedSnapshots = [];
  final List<GuestSnapshot> rolledBackSnapshots = [];

  final Object _archiveConfiguration = Object();

  @override
  ForegroundReadSession? guestBackupArchiveSession({
    required String profileId,
    required int generation,
    required Guest guest,
    required String storage,
  }) {
    if (profileId != active?.id || generation != connectionGeneration) {
      return null;
    }
    return (
      foregroundEpoch: 0,
      connection: (
        profileId: profileId,
        generation: generation,
        networkEpoch: 0,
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
    requestedBackupStorages.add(storage);
    return GuestBackupArchiveInventory(
      storage: storage,
      archives: [
        GuestBackupArchive(
          node: guest.node,
          storage: storage,
          volid: '$storage:backup/vzdump-qemu-101-2026_11_11-10_00_00.vma.zst',
          kind: guest.kind,
          vmid: guest.vmid,
          sizeBytes: 1024,
          createdAt: DateTime.utc(2026, 11, 11, 10),
        ),
      ],
      ignoredRecords: 1,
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
    requestedRestoreVmids.add(request.targetVmid);
    return GuestRestorePlanPreflight(
      sourceArchive: archive,
      targetNode: request.targetNode,
      targetVmid: request.targetVmid,
      targetStorage: request.targetStorage,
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
      targetStorageAvailableBytes: 10737418240,
    );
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
  }) async {
    requestedVmids.add(guest.vmid);
    return GuestSnapshotInventory(
      snapshots: [
        const GuestSnapshot(name: 'current'),
        GuestSnapshot(
          name: 'before-upgrade',
          parent: 'baseline',
          description: 'Before package update',
          createdAt: DateTime.utc(2026, 11, 8, 10),
          includesMemory: true,
        ),
      ],
      malformedRecords: incompleteSnapshots ? 1 : 0,
    );
  }

  @override
  Future<void> runGuestSnapshotDelete(
    Guest source,
    GuestSnapshot snapshot, {
    required String profileId,
    required int generation,
  }) async {
    deletedSnapshots.add(snapshot);
  }

  @override
  Future<void> runGuestSnapshotRollback(
    Guest source,
    GuestSnapshot snapshot, {
    required String profileId,
    required int generation,
  }) async {
    rolledBackSnapshots.add(snapshot);
  }
}

GuestConfigObservation? _fixtureGuestReadScope(
  AppController controller,
  Object configuration,
  String profileId,
  int generation,
  Guest guest,
) {
  final snapshot = controller.inventory;
  if (snapshot == null ||
      controller.active?.id != profileId ||
      generation != controller.connectionGeneration ||
      !snapshot.guests.contains(guest) ||
      controller.deviceNetworkState == DeviceNetworkState.unavailable) {
    return null;
  }
  return (
    session: (
      profileId: profileId,
      generation: generation,
      networkEpoch: 0,
      authEpoch: 0,
      configuration: configuration,
    ),
    observation: snapshot,
    guest: guest,
    foregroundEpoch: 0,
  );
}

class _GuestConfigurationController extends AppController {
  _GuestConfigurationController(ProfileRepository repository)
    : super(repository: repository);

  final List<int> requestedVmids = [];
  String diskValue = 'local-lvm:vm-101-disk-0,size=64G';

  final _configSession = Object();
  Completer<GuestConfiguration>? configurationGate;

  @override
  GuestConfigObservation? guestConfigurationScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) {
    return _fixtureGuestReadScope(
      this,
      _configSession,
      profileId,
      generation,
      guest,
    );
  }

  @override
  Future<GuestConfiguration?> inspectGuestConfiguration(
    GuestConfigObservation scope,
  ) async {
    final guest = scope.guest;
    requestedVmids.add(guest.vmid);
    if (configurationGate != null) return configurationGate!.future;
    return GuestConfiguration.fromApi({
      'cores': 4,
      'memory': 4096,
      'cpu': 'x86-64-v2-AES',
      'scsi0': diskValue,
      'net0': 'virtio=AA:BB:CC:DD:EE:FF,bridge=vmbr0',
      'cipassword': 'must-not-render',
      'args': 'secret=must-not-render',
    }, kind: guest.kind);
  }
}

class _GuestPermissionController extends AppController {
  _GuestPermissionController(ProfileRepository repository)
    : super(repository: repository);

  final List<int> requestedVmids = [];
  GuestPermissionSnapshot? report;

  final _configSession = Object();
  Completer<GuestPermissionSnapshot>? pendingPermissions;

  @override
  GuestConfigObservation? guestPermissionsScope({
    required String profileId,
    required int generation,
    required Guest guest,
  }) => _fixtureGuestReadScope(
    this,
    _configSession,
    profileId,
    generation,
    guest,
  );

  @override
  Future<GuestPermissionSnapshot?> inspectGuestPermissions(
    GuestConfigObservation scope,
  ) async {
    requestedVmids.add(scope.guest.vmid);
    if (pendingPermissions != null) return pendingPermissions!.future;
    return report ??
        const GuestPermissionSnapshot(
          privileges: {
            'VM.Audit',
            'VM.PowerMgmt',
            'VM.Snapshot',
            'VM.Config.Disk',
            'VM.GuestAgent.Audit',
          },
          malformedPrivileges: 1,
        );
  }
}

class _NodeMetricController extends AppController {
  _NodeMetricController(ProfileRepository repository)
    : super(repository: repository);

  final List<NodeMetricTimeframe> requestedTimeframes = [];

  final Object _testConfiguration = Object();

  @override
  ForegroundReadSession? nodeHistorySession({
    required String profileId,
    required int generation,
    required String node,
  }) {
    if (active?.id != profileId ||
        generation != connectionGeneration ||
        inventory?.nodes.where((row) => row.name == node).length != 1) {
      return null;
    }
    return (
      foregroundEpoch: 0,
      connection: (
        profileId: profileId,
        generation: generation,
        networkEpoch: 0,
        authEpoch: 0,
        configuration: _testConfiguration,
      ),
    );
  }

  @override
  Future<NodeMetricSeries?> inspectNodeMetrics({
    required String profileId,
    required int generation,
    required Node node,
    required NodeMetricTimeframe timeframe,
  }) async {
    requestedTimeframes.add(timeframe);
    return NodeMetricSeries(
      points: [
        NodeMetricPoint(
          timestamp: DateTime.utc(2026, 11, 6, 12),
          cpuFraction: 0.2,
          memoryFraction: 0.5,
        ),
        NodeMetricPoint(
          timestamp: DateTime.utc(2026, 11, 6, 13),
          cpuFraction: 0.4,
          memoryFraction: 0.75,
        ),
      ],
      malformedRecords: 1,
    );
  }
}

class _StorageMetricController extends AppController {
  _StorageMetricController(ProfileRepository repository)
    : super(repository: repository);

  final List<StorageMetricTimeframe> requestedTimeframes = [];
  StorageMetricSeries? sampleOverride;
  Completer<StorageMetricSeries>? pendingHistory;
  bool historyAvailable = true;
  int _historyEpoch = 0;
  final Object _historyConfiguration = Object();

  void setHistoryAvailable(bool available) {
    if (historyAvailable == available) return;
    historyAvailable = available;
    _historyEpoch++;
    notifyListeners();
  }

  @override
  ForegroundReadSession? storageHistorySession({
    required String profileId,
    required int generation,
    required StoragePool storage,
  }) {
    if (!historyAvailable ||
        active?.id != profileId ||
        generation != connectionGeneration ||
        storages
                .where(
                  (row) => row.node == storage.node && row.id == storage.id,
                )
                .length !=
            1) {
      return null;
    }
    return (
      foregroundEpoch: 0,
      connection: (
        profileId: profileId,
        generation: generation,
        networkEpoch: _historyEpoch,
        authEpoch: 0,
        configuration: _historyConfiguration,
      ),
    );
  }

  @override
  Future<StorageMetricSeries?> inspectStorageMetrics({
    required String profileId,
    required int generation,
    required StoragePool storage,
    required StorageMetricTimeframe timeframe,
  }) async {
    requestedTimeframes.add(timeframe);
    if (pendingHistory case final pending?) return pending.future;
    return sampleOverride ??
        StorageMetricSeries(
          points: [
            StorageMetricPoint(
              timestamp: DateTime.utc(2026, 11, 6, 12),
              usedBytes: 512,
              totalBytes: 1024,
            ),
            StorageMetricPoint(
              timestamp: DateTime.utc(2026, 11, 6, 13),
              usedBytes: 768,
              totalBytes: 1024,
            ),
          ],
          malformedRecords: 1,
        );
  }
}

class _BlockingController extends AppController {
  _BlockingController(ProfileRepository repository)
    : super(repository: repository);

  final started = Completer<void>();
  final gate = Completer<void>();

  @override
  Future<ConnectionCheckResult> verifyConnectionConfiguration({
    required String name,
    required String address,
    String tokenId = '',
    String secret = '',
    bool allowInvalidCertificates = false,
    String? existingProfileId,
  }) async => ConnectionCheckResult(
    serverVersion: '9.2-test',
    inventoryAccessible: true,
    certificateVerificationEnabled: !allowInvalidCertificates,
    nodeCount: 1,
    guestCount: 1,
  );

  @override
  Future<void> connect({
    required String name,
    required String address,
    required String tokenId,
    required String secret,
    bool allowInvalidCertificates = false,
  }) async {
    if (!started.isCompleted) started.complete();
    await gate.future;
  }
}

class _RecordingController extends AppController {
  _RecordingController(ProfileRepository repository)
    : super(repository: repository);

  final List<bool> connections = [];
  final List<Map<String, Object?>> updates = [];
  int checks = 0;
  Object? connectionError;
  ConnectionCheckResult checkResult = const ConnectionCheckResult(
    serverVersion: '9.2-test',
    inventoryAccessible: true,
    certificateVerificationEnabled: true,
    nodeCount: 1,
    guestCount: 1,
  );

  @override
  Future<ConnectionCheckResult> verifyConnectionConfiguration({
    required String name,
    required String address,
    String tokenId = '',
    String secret = '',
    bool allowInvalidCertificates = false,
    String? existingProfileId,
  }) async {
    checks++;
    if (connectionError != null) throw connectionError!;
    return ConnectionCheckResult(
      serverVersion: checkResult.serverVersion,
      inventoryAccessible: checkResult.inventoryAccessible,
      certificateVerificationEnabled: !allowInvalidCertificates,
      nodeCount: checkResult.nodeCount,
      guestCount: checkResult.guestCount,
      inventoryMessage: checkResult.inventoryMessage,
      inventoryStatus: checkResult.inventoryStatus,
    );
  }

  @override
  Future<ConnectionCheckResult> testSavedConnection(String profileId) async {
    checks++;
    if (connectionError != null) throw connectionError!;
    final matches = profiles.where((profile) => profile.id == profileId);
    final insecure =
        matches.isNotEmpty && matches.first.allowInvalidCertificates;
    return ConnectionCheckResult(
      serverVersion: checkResult.serverVersion,
      inventoryAccessible: checkResult.inventoryAccessible,
      certificateVerificationEnabled: !insecure,
      nodeCount: checkResult.nodeCount,
      guestCount: checkResult.guestCount,
      inventoryMessage: checkResult.inventoryMessage,
      inventoryStatus: checkResult.inventoryStatus,
    );
  }

  @override
  Future<void> updateConnection({
    required String profileId,
    required String name,
    required String address,
    String tokenId = '',
    String secret = '',
    bool allowInvalidCertificates = false,
  }) async {
    updates.add({
      'profileId': profileId,
      'name': name,
      'address': address,
      'tokenId': tokenId,
      'secret': secret,
      'allowInvalidCertificates': allowInvalidCertificates,
    });
    if (connectionError != null) throw connectionError!;
  }

  @override
  Future<void> connect({
    required String name,
    required String address,
    required String tokenId,
    required String secret,
    bool allowInvalidCertificates = false,
  }) async {
    connections.add(allowInvalidCertificates);
    if (connectionError != null) throw connectionError!;
  }
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

Future<void> _tapAndSettle(WidgetTester tester, Finder finder) async {
  await _tapVisible(tester, finder);
  await tester.pumpAndSettle();
}

Future<void> _advanceConnectionWizard(
  WidgetTester tester, {
  String name = 'Lab',
  String address = 'https://pve.local',
  String? tokenId = 'me@pve!test',
  String? secret = 'test-secret',
  bool toggleInsecure = false,
}) async {
  await tester.enterText(find.byKey(const Key('connection-name')), name);
  await tester.enterText(find.byKey(const Key('connection-url')), address);
  if (toggleInsecure) {
    await _tapVisible(tester, find.byKey(const Key('connection-tls-toggle')));
    await tester.pumpAndSettle();
  }
  await _tapVisible(tester, find.byKey(const Key('connection-next')));
  await tester.pumpAndSettle();
  if (tokenId != null) {
    await tester.enterText(
      find.byKey(const Key('connection-token-id')),
      tokenId,
    );
  }
  if (secret != null) {
    await tester.enterText(
      find.byKey(const Key('connection-token-secret')),
      secret,
    );
  }
  await _tapVisible(tester, find.byKey(const Key('connection-next')));
  await tester.pumpAndSettle();
  expect(find.text('Verify connection'), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('node performance history is explicit and session redacted', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _NodeMetricController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.inventory = Inventory.fromResources([
      {
        'type': 'node',
        'node': 'pve1',
        'status': 'online',
        'cpu': 0.1,
        'mem': 1024,
        'maxmem': 4096,
        'uptime': 3600,
      },
    ]);

    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, isEmpty);

    await tester.scrollUntilVisible(
      find.text('pve1'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('pve1'));
    await tester.pumpAndSettle();
    expect(find.byType(NodePage), findsOneWidget);
    await tester.tap(find.byKey(const Key('node-metrics-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('node-metrics-list')), findsOneWidget);
    expect(find.text('Performance history'), findsOneWidget);
    expect(controller.requestedTimeframes, isEmpty);

    await tester.tap(find.text('Load history'));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, [NodeMetricTimeframe.hour]);
    await tester.ensureVisible(find.textContaining('1 malformed ignored'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 malformed ignored'), findsOneWidget);
    await tester.ensureVisible(find.textContaining('Latest 40.0%'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Latest 40.0%'), findsOneWidget);
    expect(find.textContaining('Range 20.0%–40.0%'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('24 hours'),
      -200,
      scrollable: find.descendant(
        of: find.byKey(const Key('node-metrics-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('24 hours'));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, [NodeMetricTimeframe.hour]);
    expect(find.textContaining('Latest 40.0%'), findsNothing);
    await tester.tap(find.text('Load history'));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, [
      NodeMetricTimeframe.hour,
      NodeMetricTimeframe.day,
    ]);

    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('Node unavailable'), findsWidgets);
    expect(find.textContaining('Latest 40.0%'), findsNothing);
    expect(find.text('pve1'), findsNothing);
  });

  testWidgets('storage capacity history is explicit and session redacted', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _StorageMetricController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'online'},
    ]);
    controller.storages = const [
      StoragePool(
        node: 'pve1',
        id: 'local',
        type: 'dir',
        active: true,
        contentTypes: ['iso', 'backup'],
        used: 512,
        total: 1024,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, isEmpty);

    await tester.scrollUntilVisible(
      find.text('local'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('local'));
    await tester.pumpAndSettle();
    expect(find.byType(StoragePage), findsOneWidget);
    await tester.tap(find.byKey(const Key('storage-capacity-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('storage-capacity-list')), findsOneWidget);
    expect(find.text('Capacity history'), findsOneWidget);
    expect(controller.requestedTimeframes, isEmpty);

    await tester.tap(find.text('Load history'));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, [StorageMetricTimeframe.hour]);
    final capacityScrollable = find.descendant(
      of: find.byKey(const Key('storage-capacity-list')),
      matching: find.byType(Scrollable),
    );
    final latest = find.textContaining('Latest 75.0%');
    await tester.scrollUntilVisible(
      latest.hitTestable(),
      140,
      scrollable: capacityScrollable,
    );
    await tester.pumpAndSettle();
    expect(latest.hitTestable(), findsOneWidget);
    expect(find.textContaining('Usage range 50.0%–75.0%'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Comparison unavailable'),
      150,
      scrollable: capacityScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Comparison unavailable'), findsOneWidget);
    expect(find.textContaining('percentage points'), findsNothing);
    await tester.scrollUntilVisible(
      find.textContaining('1 malformed ignored'),
      -150,
      scrollable: capacityScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('1 malformed ignored'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('24 hours'),
      -200,
      scrollable: find.descendant(
        of: find.byKey(const Key('storage-capacity-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('24 hours'));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, [StorageMetricTimeframe.hour]);
    expect(find.textContaining('Latest 75.0%'), findsNothing);
    await tester.tap(find.text('Load history'));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, [
      StorageMetricTimeframe.hour,
      StorageMetricTimeframe.day,
    ]);

    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('Storage unavailable'), findsWidgets);
    expect(find.textContaining('Latest 75.0%'), findsNothing);
    expect(find.text('local'), findsNothing);
  });

  testWidgets(
    'storage history separates partial readings and expires its table',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final controller =
          _StorageMetricController(
              ProfileRepository(
                await SharedPreferences.getInstance(),
                _EmptyVault(),
              ),
            )
            ..sampleOverride = StorageMetricSeries(
              points: [
                StorageMetricPoint(
                  timestamp: DateTime.utc(2026, 11, 6, 12),
                  usedBytes: 0,
                  totalBytes: 1024,
                ),
                StorageMetricPoint(
                  timestamp: DateTime.utc(2026, 11, 6, 13),
                  usedBytes: 512,
                ),
                StorageMetricPoint(
                  timestamp: DateTime.utc(2026, 11, 6, 14),
                  usedBytes: 2048,
                  totalBytes: 1024,
                ),
              ],
              malformedRecords: 1,
            );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'A',
        endpoint: 'https://a.example',
      );
      controller.inventory = Inventory.fromResources([
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
      ]);
      const storage = StoragePool(
        node: 'pve1',
        id: 'local',
        type: 'dir',
        active: true,
        used: 0,
        total: 1024,
      );
      controller.storages = const [storage];
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: StoragePage(
            controller: controller,
            storage: storage,
            profileId: 'a',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('storage-section-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('storage-section-1')));
      await tester.pumpAndSettle();
      expect(controller.requestedTimeframes, isEmpty);
      final scroll = find.descendant(
        of: find.byKey(const Key('storage-capacity-list')),
        matching: find.byType(Scrollable),
      );
      final load = find.text('Load history');
      await tester.scrollUntilVisible(load, 130, scrollable: scroll);
      await tester.pumpAndSettle();
      await tester.tap(load);
      await tester.pumpAndSettle();
      final coverage = find.byKey(const Key('storage-history-coverage'));
      await tester.scrollUntilVisible(coverage, 130, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('1 of 3 retained samples plotted'),
        findsOneWidget,
      );
      expect(
        find.textContaining('2 without a usable capacity ratio'),
        findsOneWidget,
      );
      expect(find.textContaining('1 malformed ignored'), findsOneWidget);

      final table = find.byKey(const ValueKey('sparkline-table-Storage usage'));
      await tester.scrollUntilVisible(table, 140, scrollable: scroll);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(table), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(table);
      await tester.pumpAndSettle();
      final rows = find.byKey(const ValueKey('sparkline-data-Storage usage'));
      expect(rows, findsOneWidget);
      final tableScroll = find.descendant(
        of: rows,
        matching: find.byType(Scrollable),
      );
      final zero = find.descendant(of: rows, matching: find.text('0.0%'));
      await tester.scrollUntilVisible(zero, 150, scrollable: tableScroll);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close data table').hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: rows, matching: find.text('0.0%')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rows, matching: find.text('100.0%')),
        findsNothing,
      );

      controller.storages = const [];
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
      expect(find.text('History no longer available'), findsOneWidget);
      controller.storages = const [storage];
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
      expect(find.text('History no longer available'), findsOneWidget);
      expect(controller.requestedTimeframes, [StorageMetricTimeframe.hour]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('storage history needs a new explicit load after read loss', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _StorageMetricController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    const storage = StoragePool(
      node: 'pve1',
      id: 'local',
      type: 'dir',
      active: true,
    );
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.storages = const [storage];
    await tester.pumpWidget(
      MaterialApp(
        home: StoragePage(
          controller: controller,
          storage: storage,
          profileId: 'a',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('storage-capacity-tab')));
    await tester.pumpAndSettle();
    final pending = Completer<StorageMetricSeries>();
    controller.pendingHistory = pending;
    await tester.tap(find.text('Load history'));
    await tester.pump();
    expect(find.text('Loading history…'), findsOneWidget);
    controller.setHistoryAvailable(false);
    await tester.pumpAndSettle();
    expect(
      find.text('Reconnect or refresh the overview to load history.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Load history'),
          )
          .onPressed,
      isNull,
    );
    controller.setHistoryAvailable(true);
    controller.pendingHistory = null;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load history'));
    await tester.pumpAndSettle();
    final coverage = find.byKey(const Key('storage-history-coverage'));
    expect(coverage, findsOneWidget);
    pending.complete(const StorageMetricSeries(points: [], truncated: true));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('2 of 2 retained samples plotted'),
      findsOneWidget,
    );
    controller.setHistoryAvailable(false);
    await tester.pumpAndSettle();
    expect(coverage, findsNothing);
    controller.setHistoryAvailable(true);
    await tester.pumpAndSettle();
    expect(coverage, findsNothing);
    expect(
      controller.requestedTimeframes,
      List.filled(2, StorageMetricTimeframe.hour),
    );
  });

  testWidgets('guest performance history is explicit and session redacted', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _GuestMetricController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.inventory = Inventory.fromResources([
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': 'Web',
        'status': 'running',
      },
    ]);
    final guest = controller.inventory!.guests.single;
    await tester.pumpWidget(
      MaterialApp(
        home: GuestPage(
          controller: controller,
          guest: guest,
          profileId: 'a',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guest-metrics-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guest-metrics-list')), findsOneWidget);
    expect(controller.requestedTimeframes, isEmpty);

    await tester.tap(find.text('Load history'));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, [GuestMetricTimeframe.hour]);
    expect(find.textContaining('Latest 30.0%'), findsOneWidget);
    expect(find.textContaining('Range 10.0%–30.0%'), findsOneWidget);
    expect(find.textContaining('1 malformed ignored'), findsOneWidget);

    await tester.tap(find.text('24 hours'));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, [GuestMetricTimeframe.hour]);
    expect(find.textContaining('Latest 30.0%'), findsNothing);
    await tester.tap(find.text('Load history'));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, [
      GuestMetricTimeframe.hour,
      GuestMetricTimeframe.day,
    ]);

    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    controller.notifyListeners();
    await tester.pump();
    expect(find.textContaining('Latest 30.0%'), findsNothing);
    expect(find.text('Web'), findsNothing);
    expect(find.text('Guest unavailable'), findsOneWidget);
  });

  testWidgets('guest data table expires when its guest disappears', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final controller =
        _GuestMetricController(
            ProfileRepository(
              await SharedPreferences.getInstance(),
              _EmptyVault(),
            ),
          )
          ..sampleOverride = GuestMetricSeries(
            points: [
              GuestMetricPoint(
                timestamp: DateTime.utc(2026, 11, 5, 12),
                cpuFraction: 0,
              ),
            ],
          );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://lab.example',
    );
    final inventory = Inventory.fromResources([
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': 'Sample VM',
        'status': 'running',
      },
    ]);
    controller.inventory = inventory;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: GuestPage(
          controller: controller,
          guest: inventory.guests.single,
          profileId: 'a',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('guest-sections-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('guest-section-3')));
    await tester.pumpAndSettle();
    expect(controller.requestedTimeframes, isEmpty);
    final scroll = find.descendant(
      of: find.byKey(const Key('guest-metrics-list')),
      matching: find.byType(Scrollable),
    );
    final load = find.text('Load history');
    await tester.scrollUntilVisible(load, 140, scrollable: scroll);
    await tester.pumpAndSettle();
    await tester.tap(load);
    await tester.pumpAndSettle();

    final cpu = find.text('1 of 1 usable timestamps report CPU');
    await tester.scrollUntilVisible(cpu, 140, scrollable: scroll);
    expect(cpu, findsOneWidget);
    expect(find.textContaining('Latest 0.0%'), findsOneWidget);

    final table = find.byKey(const ValueKey('sparkline-table-CPU average'));
    await tester.scrollUntilVisible(table, 160, scrollable: scroll);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(table), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(table);
    await tester.pumpAndSettle();
    final rows = find.byKey(const ValueKey('sparkline-data-CPU average'));
    expect(rows, findsOneWidget);
    expect(
      find.descendant(of: rows, matching: find.text('0.0%')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    controller.inventory = Inventory.fromResources([]);
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(rows, findsNothing);
    expect(find.text('History no longer available'), findsOneWidget);
    controller.inventory = inventory;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(rows, findsNothing);
    expect(find.text('History no longer available'), findsOneWidget);
    controller.inventory = Inventory.fromResources([]);
    controller.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close data table'));
    await tester.pumpAndSettle();
    final unavailable = find.text('History unavailable');
    await tester.scrollUntilVisible(unavailable, 140, scrollable: scroll);
    expect(unavailable, findsOneWidget);
    expect(table, findsNothing);
    expect(find.textContaining('Latest 0.0%'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'guest configuration is on-demand allowlisted and session redacted',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _GuestConfigurationController(
        ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'A',
        endpoint: 'https://a.example',
      );
      controller.inventory = Inventory.fromResources([
        {
          'type': 'qemu',
          'node': 'pve1',
          'vmid': 101,
          'name': 'Web',
          'status': 'running',
        },
      ]);
      final guest = controller.inventory!.guests.single;
      await tester.pumpWidget(
        MaterialApp(
          home: GuestPage(
            controller: controller,
            guest: guest,
            profileId: 'a',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('guest-configuration-tab')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guest-configuration-list')), findsOneWidget);
      expect(controller.requestedVmids, isEmpty);
      expect(find.text('CPU cores'), findsNothing);

      await tester.tap(find.byKey(const Key('guest-load-configuration')));
      await tester.pumpAndSettle();
      expect(controller.requestedVmids, [101]);
      expect(find.textContaining('2 withheld/unsupported'), findsOneWidget);
      expect(find.textContaining('must-not-render'), findsNothing);

      final configurationScroll = find.descendant(
        of: find.byKey(const Key('guest-configuration-list')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await tester.scrollUntilVisible(
        find.text('CPU cores'),
        120,
        scrollable: configurationScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('CPU cores'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Storage'),
        200,
        scrollable: configurationScroll,
      );
      expect(find.text('Storage'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Network'),
        200,
        scrollable: configurationScroll,
      );
      expect(find.text('Network'), findsOneWidget);

      final previousInventory = controller.inventory;
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('guest-configuration-coverage')),
        findsNothing,
      );
      expect(find.byKey(const Key('guest-configuration-search')), findsNothing);
      controller.setDeviceNetworkState(DeviceNetworkState.unknown);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guest-configuration-search')), findsNothing);
      final load = find.byKey(const Key('guest-load-configuration'));
      await tester.ensureVisible(load);
      await tester.tap(load);
      await tester.pumpAndSettle();
      expect(controller.requestedVmids, [101, 101]);

      await tester.ensureVisible(load);
      final late = Completer<GuestConfiguration>();
      controller.configurationGate = late;
      await tester.tap(load);
      await tester.pump();
      expect(controller.requestedVmids, [101, 101, 101]);
      controller.inventory = Inventory.fromResources([]);
      controller.notifyListeners();
      await tester.pumpAndSettle();
      controller.inventory = previousInventory;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      late.complete(GuestConfiguration.fromApi({'cores': 77}, kind: 'qemu'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('guest-configuration-coverage')),
        findsNothing,
      );
      expect(find.text('77'), findsNothing);
      expect(find.text('CPU cores'), findsNothing);
      expect(find.text('local-lvm:vm-101-disk-0,size=64G'), findsNothing);

      controller.active = const ConnectionProfile(
        id: 'b',
        name: 'B',
        endpoint: 'https://b.example',
      );
      controller.notifyListeners();
      await tester.pump();
      expect(find.text('Web'), findsNothing);
      expect(find.text('Guest unavailable'), findsOneWidget);
    },
  );

  testWidgets('configuration search uses reviewed fields at 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    SharedPreferences.setMockInitialValues({});
    final controller =
        _GuestConfigurationController(
            ProfileRepository(
              await SharedPreferences.getInstance(),
              _EmptyVault(),
            ),
          )
          ..diskValue =
              'homelab-fast-storage:vm-101-disk-0,cache=writeback,discard=on,'
              'iothread=1,ssd=1,backup=1,size=64G';
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://lab.example',
    );
    controller.inventory = Inventory.fromResources([
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': 'Sample VM',
        'status': 'running',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: GuestPage(
          controller: controller,
          guest: controller.inventory!.guests.single,
          profileId: 'a',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('guest-sections-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('guest-section-2')));
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('guest-configuration-search'));
    expect(search, findsNothing);
    expect(controller.requestedVmids, isEmpty);
    final scroll = find.descendant(
      of: find.byKey(const Key('guest-configuration-list')),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    final load = find.byKey(const Key('guest-load-configuration'));
    await tester.scrollUntilVisible(load, 130, scrollable: scroll);
    await tester.pumpAndSettle();
    await tester.tap(load);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(search, 130, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(search.hitTestable(), findsOneWidget);
    final input = tester.widget<TextField>(search);
    expect(input.enableIMEPersonalizedLearning, isFalse);

    await tester.enterText(search, '   CACHE=WRITEBACK  ');
    tester.view.viewInsets = const FakeViewPadding(bottom: 255);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.takeException(), isNull);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    final matchCount = find.text('1 of 5 reviewed fields');
    await tester.scrollUntilVisible(matchCount, 110, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(matchCount, findsOneWidget);
    final value = find.text(controller.diskValue);
    await tester.scrollUntilVisible(value, 120, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(value).maxLines, isNull);
    expect(tester.widget<Text>(value).overflow, isNull);
    expect(find.text('CPU cores'), findsNothing);
    expect(controller.requestedVmids, [101]);

    await tester.scrollUntilVisible(search, -130, scrollable: scroll);
    await tester.enterText(search, 'must-not-render');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('No reviewed fields match'), findsOneWidget);
    expect(value, findsNothing);
    await tester.tap(find.byTooltip('Clear field search'));
    await tester.pumpAndSettle();
    expect(find.text('No reviewed fields match'), findsNothing);
    expect(input.controller!.text, isEmpty);
    expect(controller.requestedVmids, [101]);

    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://other.example',
    );
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    expect(value, findsNothing);
    expect(find.text('Guest unavailable'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest access hints are on-demand and session redacted', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _GuestPermissionController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.inventory = Inventory.fromResources([
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': 'Web',
        'status': 'running',
      },
    ]);
    final guest = controller.inventory!.guests.single;
    await tester.pumpWidget(
      MaterialApp(
        home: GuestPage(
          controller: controller,
          guest: guest,
          profileId: 'a',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('guest-access-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guest-access-list')), findsOneWidget);
    expect(controller.requestedVmids, isEmpty);
    expect(find.text('Power controls'), findsNothing);

    await tester.tap(find.byKey(const Key('guest-load-permissions')));
    await tester.pumpAndSettle();
    expect(controller.requestedVmids, [101]);
    expect(find.textContaining('1 malformed ignored'), findsOneWidget);

    final accessScroll = find.descendant(
      of: find.byKey(const Key('guest-access-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Power controls'),
      150,
      scrollable: accessScroll,
    );
    await tester.pumpAndSettle();
    expect(find.text('Power controls'), findsOneWidget);
    expect(find.text('VM.PowerMgmt'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Configure disks'),
      200,
      scrollable: accessScroll,
    );
    expect(find.text('Configure disks'), findsOneWidget);

    controller.inventory = Inventory.fromResources([]);
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('Power controls'), findsNothing);

    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('Web'), findsNothing);
    expect(find.text('Guest unavailable'), findsOneWidget);
  });

  testWidgets('Guest Access distinguishes partial evidence at 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final controller =
        _GuestPermissionController(
            ProfileRepository(
              await SharedPreferences.getInstance(),
              _EmptyVault(),
            ),
          )
          ..report = const GuestPermissionSnapshot(
            privileges: {
              'VM.Allocate',
              'VM.Config.Disk',
              'VM.GuestAgent.Audit',
            },
            malformedPrivileges: 1,
            truncated: true,
          );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://lab.example',
    );
    controller.inventory = Inventory.fromResources([
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': 'Sample VM',
        'status': 'stopped',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: GuestPage(
          controller: controller,
          guest: controller.inventory!.guests.single,
          profileId: 'a',
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('guest-sections-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('guest-section-1')));
    await tester.pumpAndSettle();
    final scroll = find.descendant(
      of: find.byKey(const Key('guest-access-list')),
      matching: find.byType(Scrollable),
    );
    final load = find.byKey(const Key('guest-load-permissions'));
    expect(controller.requestedVmids, isEmpty);
    final power = find.byKey(const Key('guest-primary-action'));
    final initialPower = tester.widget<FilledButton>(power).onPressed != null;
    await tester.scrollUntilVisible(load, 140, scrollable: scroll);
    await tester.pumpAndSettle();
    await tester.tap(load);
    await tester.pumpAndSettle();
    final coverage = find.byKey(const Key('guest-access-coverage'));
    await tester.scrollUntilVisible(coverage, 130, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(find.text('Partial permission report'), findsOneWidget);
    expect(
      find.textContaining('Reviewed privileges reported: 2'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Other privileges not shown: 1'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Privilege list truncated locally'),
      findsOneWidget,
    );

    final inspect = find.byKey(const ValueKey('guest-permission-VM.Audit'));
    await tester.scrollUntilVisible(inspect, 140, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: inspect, matching: find.text('Not reported')),
      findsOneWidget,
    );
    expect(find.text('Not granted'), findsNothing);

    final filter = find.byKey(const Key('guest-permissions-reported-only'));
    await tester.scrollUntilVisible(filter, -140, scrollable: scroll);
    await tester.pumpAndSettle();
    await tester.tap(filter);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(filter).selected, isTrue);
    final allocate = find.byKey(const ValueKey('guest-permission-VM.Allocate'));
    await tester.scrollUntilVisible(allocate, 140, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: allocate, matching: find.text('Reported')),
      findsOneWidget,
    );
    expect(inspect, findsNothing);
    expect(find.text('VM.GuestAgent.Audit'), findsNothing);
    expect(controller.requestedVmids, [101]);
    expect(tester.widget<FilledButton>(power).onPressed != null, initialPower);

    await tester.scrollUntilVisible(load, -135, scrollable: scroll);
    await tester.pumpAndSettle();
    final late = Completer<GuestPermissionSnapshot>();
    controller.pendingPermissions = late;
    await tester.tap(load);
    await tester.pump();
    expect(controller.requestedVmids, [101, 101]);
    controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
    await tester.pumpAndSettle();
    expect(coverage, findsNothing);
    expect(filter, findsNothing);
    expect(tester.widget<FilledButton>(load).onPressed, isNull);

    controller.setDeviceNetworkState(DeviceNetworkState.unknown);
    await tester.pumpAndSettle();
    late.complete(const GuestPermissionSnapshot(privileges: {'VM.Audit'}));
    await tester.pumpAndSettle();
    expect(coverage, findsNothing);
    expect(tester.widget<FilledButton>(load).onPressed, isNotNull);
    expect(controller.requestedVmids, [101, 101]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'guest recovery tab loads snapshots and scopes recent backup tasks',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _GuestSnapshotController(
        ProfileRepository(prefs, _EmptyVault()),
      )..incompleteSnapshots = true;
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'A',
        endpoint: 'https://a.example',
      );
      controller.inventory = Inventory.fromResources([
        {
          'type': 'qemu',
          'node': 'pve1',
          'vmid': 101,
          'name': 'Web',
          'status': 'running',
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
          available: 10737418240,
        ),
      ];
      controller.serverTasks = const [
        RecentServerTask(
          upid: 'UPID:pve1:1:2:3:vzdump:101:user@pve:',
          node: 'pve1',
          operation: 'vzdump',
          resourceId: '101',
          status: 'stopped',
          exitStatus: 'OK',
        ),
        RecentServerTask(
          upid: 'UPID:pve2:7:8:9:vzdump:101:user@pve:',
          node: 'pve2',
          operation: 'vzdump',
          resourceId: '101',
          status: 'stopped',
          exitStatus: 'Unrelated node failure',
        ),
        RecentServerTask(
          upid: 'UPID:pve1:4:5:6:vzdump:202:user@pve:',
          node: 'pve1',
          operation: 'vzdump',
          resourceId: '202',
          status: 'stopped',
          exitStatus: 'OK',
        ),
      ];
      final guest = controller.inventory!.guests.single;
      await tester.pumpWidget(
        MaterialApp(
          home: GuestPage(
            controller: controller,
            guest: guest,
            profileId: 'a',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('guest-recovery-tab')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guest-recovery-list')), findsOneWidget);
      expect(controller.requestedVmids, isEmpty);
      expect(controller.requestedBackupStorages, isEmpty);
      final recoveryScroll = find.descendant(
        of: find.byKey(const Key('guest-recovery-list')),
        matching: find.byType(Scrollable),
      );

      await selectRecoverySection(tester, 'evidence');
      await tester.scrollUntilVisible(
        find.byKey(const Key('guest-backup-validation-confidence')),
        260,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('guest-backup-validation-headline')),
        findsOneWidget,
      );
      expect(find.text('Not assessed'), findsOneWidget);
      expect(find.textContaining('No PBS verification result'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Recent backup tasks'),
        260,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('does not by itself prove a matching archive'),
        findsOneWidget,
      );
      expect(find.text('Backup task • succeeded'), findsOneWidget);
      expect(find.text('Backup task • failed'), findsNothing);
      expect(find.textContaining('202'), findsNothing);

      await selectRecoverySection(tester, 'backups');
      await tester.scrollUntilVisible(
        find.byKey(const Key('guest-load-backup-archives')),
        120,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guest-load-backup-archives')));
      await tester.pumpAndSettle();
      expect(controller.requestedBackupStorages, ['backup']);
      await tester.scrollUntilVisible(
        find.textContaining('Latest visible • vzdump-qemu-101-2026_11_11'),
        220,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Latest visible • vzdump-qemu-101-2026_11_11'),
        findsOneWidget,
      );
      expect(find.textContaining('1 unusable row(s) ignored'), findsOneWidget);
      expect(
        find.textContaining('Archive visibility is not a checksum'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('guest-plan-restore-0')),
        120,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('guest-plan-restore-0')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Plan restore target'), findsOneWidget);
      expect(
        find.textContaining('will not submit a restore request'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('guest-restore-target-vmid')),
        '901',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('guest-restore-plan-submit')));
      await tester.pumpAndSettle();
      expect(controller.requestedRestoreVmids, [901]);
      await tester.scrollUntilVisible(
        find.byKey(const Key('guest-restore-plan-preflight')),
        180,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('Preflight complete'), findsOneWidget);
      expect(
        find.textContaining('Target VMID was free when checked'),
        findsOneWidget,
      );
      final preflight = find.byKey(const Key('guest-restore-plan-preflight'));
      Finder resultText(String value) =>
          find.descendant(of: preflight, matching: find.textContaining(value));
      expect(
        resultText('No restore request has been submitted'),
        findsOneWidget,
      );
      expect(
        resultText('Archive integrity and recoverability were not tested'),
        findsOneWidget,
      );
      expect(
        resultText('Source archive visible and source storage usable'),
        findsOneWidget,
      );
      expect(
        resultText('not an estimate of the restored disk size'),
        findsOneWidget,
      );
      expect(resultText('Destination: VMID 901'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Restore'), findsNothing);
      await selectRecoverySection(tester, 'evidence');
      await tester.scrollUntilVisible(
        find.byKey(const Key('guest-backup-validation-confidence')),
        220,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('Partial evidence'), findsOneWidget);
      expect(find.textContaining('exact QEMU 101 identity'), findsOneWidget);
      expect(
        find.textContaining('Latest visible task: succeeded'),
        findsOneWidget,
      );
      expect(find.textContaining('never authorizes restore'), findsOneWidget);

      await selectRecoverySection(tester, 'backups');
      await tester.scrollUntilVisible(
        find.byKey(const Key('guest-restore-plan-preflight')),
        180,
        scrollable: recoveryScroll,
      );
      expect(find.text('Preflight complete'), findsOneWidget);
      expect(controller.requestedBackupStorages, ['backup']);
      expect(controller.requestedRestoreVmids, [901]);

      await selectRecoverySection(tester, 'snapshots');
      await tester.scrollUntilVisible(
        find.byKey(const Key('guest-load-snapshots')),
        120,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guest-load-snapshots')));
      await tester.pumpAndSettle();
      expect(controller.requestedVmids, [101]);
      await tester.scrollUntilVisible(
        find.textContaining('1 unusable record omitted'),
        160,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('1 unusable record omitted'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Current state'),
        120,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('Current state'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('before-upgrade'),
        120,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('before-upgrade'), findsOneWidget);
      expect(find.textContaining('Includes VM memory state'), findsOneWidget);

      final snapshotTile = tester.widget<ListTile>(
        find.byKey(const Key('guest-snapshot-before-upgrade')),
      );
      expect(snapshotTile.onTap, isNull);
      expect(controller.deletedSnapshots, isEmpty);
      expect(controller.rolledBackSnapshots, isEmpty);

      controller.serverTaskMessage = 'Recent server tasks are not current.';
      controller.notifyListeners();
      await selectRecoverySection(tester, 'evidence');
      await tester.scrollUntilVisible(
        find.text('Task evidence unavailable while history is incomplete.'),
        160,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Latest visible task: succeeded'),
        findsNothing,
      );
      expect(
        find.text('Task evidence unavailable while history is incomplete.'),
        findsOneWidget,
      );

      controller.inventory = Inventory.fromResources([]);
      controller.notifyListeners();
      await tester.pump();
      expect(find.text('before-upgrade'), findsNothing);
      expect(
        find.textContaining('Latest visible • vzdump-qemu-101'),
        findsNothing,
      );

      controller.active = const ConnectionProfile(
        id: 'b',
        name: 'B',
        endpoint: 'https://b.example',
      );
      controller.notifyListeners();
      await tester.pump();
      expect(find.text('before-upgrade'), findsNothing);
      expect(find.text('Web'), findsNothing);
      expect(find.text('Guest unavailable'), findsOneWidget);
    },
  );

  testWidgets(
    'guest snapshot actions expose mobile rollback/delete confirmation',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _GuestSnapshotController(
        ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'A',
        endpoint: 'https://a.example',
      );
      controller.inventory = Inventory.fromResources([
        {
          'type': 'qemu',
          'node': 'pve1',
          'vmid': 101,
          'name': 'Web',
          'status': 'running',
        },
      ]);
      final guest = controller.inventory!.guests.single;
      await tester.pumpWidget(
        MaterialApp(
          home: GuestPage(
            controller: controller,
            guest: guest,
            profileId: 'a',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guest-recovery-tab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guest-load-snapshots')));
      await tester.pumpAndSettle();
      final recoveryScroll = find.descendant(
        of: find.byKey(const Key('guest-recovery-list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('guest-snapshot-before-upgrade')),
        240,
        scrollable: recoveryScroll,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('guest-snapshot-before-upgrade')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guest-snapshot-actions')), findsOneWidget);
      final rollbackTile = tester.widget<ListTile>(
        find.byKey(const Key('guest-snapshot-rollback-action')),
      );
      expect(rollbackTile.enabled, isFalse);
      expect(find.textContaining('Stop the guest'), findsOneWidget);

      await tester.tap(find.byKey(const Key('guest-snapshot-delete-action')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('snapshot-delete-dialog')), findsOneWidget);
      FilledButton submit = tester.widget<FilledButton>(
        find.byKey(const Key('snapshot-delete-submit')),
      );
      expect(submit.onPressed, isNull);

      await tester.enterText(
        find.byKey(const Key('snapshot-delete-confirm-name')),
        'before-upgrade',
      );
      await tester.pump();
      submit = tester.widget<FilledButton>(
        find.byKey(const Key('snapshot-delete-submit')),
      );
      expect(submit.onPressed, isNotNull);
      await tester.tap(find.byKey(const Key('snapshot-delete-submit')));
      await tester.pumpAndSettle();

      expect(controller.deletedSnapshots, hasLength(1));
      expect(controller.deletedSnapshots.single.name, 'before-upgrade');
      expect(controller.rolledBackSnapshots, isEmpty);
      expect(
        find.textContaining('Snapshot delete task submitted'),
        findsOneWidget,
      );
    },
  );

  testWidgets('snapshot confirmation fits a narrow phone at 200 percent text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _GuestSnapshotController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.inventory = Inventory.fromResources([
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': 'Web',
        'status': 'stopped',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: virthelmTheme(Brightness.dark),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(2),
          ),
          child: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showDialog<bool>(
                    context: context,
                    builder: (_) => GuestSnapshotActionDialog(
                      controller: controller,
                      isCurrent: () => true,
                      blockedReason: () => null,
                      guest: controller.inventory!.guests.single,
                      snapshot: const GuestSnapshot(
                        name: 'before-upgrade',
                        description: 'Before package update',
                      ),
                      action: GuestSnapshotAction.delete,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('snapshot-delete-dialog')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('snapshot-delete-confirm-name')),
      'before-upgrade',
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('snapshot-delete-submit')))
          .onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  for (final kind in ['qemu', 'lxc']) {
    for (final action in GuestSnapshotAction.values) {
      testWidgets(
        'AC-08 $kind ${action.name} requires a current named review',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final controller = _GuestSnapshotController(
            ProfileRepository(
              await SharedPreferences.getInstance(),
              _EmptyVault(),
            ),
          );
          addTearDown(controller.dispose);
          controller.active = const ConnectionProfile(
            id: 'fixture',
            name: 'Test cluster',
            endpoint: 'https://fixture.example',
          );
          final vmid = kind == 'qemu' ? 101 : 202;
          controller.inventory = Inventory.fromResources([
            {
              'type': kind,
              'node': 'pve1',
              'vmid': vmid,
              'name': 'Test guest',
              'status': 'stopped',
            },
          ]);
          const target = GuestSnapshot(name: 'before-upgrade');
          final prefix = 'snapshot-${action.name}';
          String? blocked;
          final decisions = <bool?>[];
          const entry = Key('ac08-open-review');
          await tester.pumpWidget(
            MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: FilledButton(
                    key: entry,
                    onPressed: () async => decisions.add(
                      await showDialog<bool>(
                        context: context,
                        builder: (_) => GuestSnapshotActionDialog(
                          controller: controller,
                          isCurrent: () => true,
                          blockedReason: () => blocked,
                          guest: controller.inventory!.guests.single,
                          snapshot: target,
                          action: action,
                        ),
                      ),
                    ),
                    child: const Text('Open snapshot review'),
                  ),
                ),
              ),
            ),
          );
          Future<void> openReview() async {
            await tester.tap(find.byKey(entry));
            await tester.pumpAndSettle();
          }

          final submit = find.byKey(Key('$prefix-submit'));
          final field = find.byKey(Key('$prefix-confirm-name'));
          bool enabled() =>
              tester.widget<FilledButton>(submit).onPressed != null;
          Future<void> typeName(String value) async {
            await tester.ensureVisible(field);
            await tester.enterText(field, value);
            await tester.pump();
          }

          await openReview();
          expect(find.text('Snapshot: before-upgrade'), findsOneWidget);
          expect(
            find.text('${kind.toUpperCase()} $vmid • pve1 • Test guest'),
            findsOneWidget,
          );
          expect(find.text('Connection: Test cluster'), findsOneWidget);
          final rollback = action == GuestSnapshotAction.rollback;
          expect(
            find.text(
              rollback ? 'Changes will be lost.' : 'Deletion is permanent.',
            ),
            findsOneWidget,
          );
          expect(
            find.textContaining(
              rollback ? 'Snapshots are not backups.' : 'does not roll back',
            ),
            findsOneWidget,
          );
          expect(enabled(), isFalse);
          await typeName('before-upgrad');
          expect(enabled(), isFalse);
          await typeName('Before-upgrade');
          expect(enabled(), isFalse);
          await typeName('before-upgrade');
          expect(enabled(), isTrue);

          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(decisions, [false]);
          await openReview();
          await typeName('before-upgrade');
          expect(enabled(), isTrue);

          // Live evidence can expire after the button builds, before a tap.
          blocked = 'The snapshot observation changed.';
          await tester.tap(submit);
          await tester.pumpAndSettle();
          expect(decisions, [false]);
          expect(find.text('Confirmation expired'), findsOneWidget);
          expect(find.text(blocked), findsOneWidget);

          blocked = null;
          controller.notifyListeners();
          await tester.pumpAndSettle();
          expect(submit, findsNothing);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(decisions, [false, null]);

          await openReview();
          await typeName('before-upgrade');
          await tester.tap(submit);
          await tester.pumpAndSettle();
          expect(decisions, [false, null, true]);
          expect(controller.deletedSnapshots, isEmpty);
          expect(controller.rolledBackSnapshots, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('Home capacity opens current resources and rejects stale taps', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final controller =
        AppController(
            repository: ProfileRepository(
              await SharedPreferences.getInstance(),
              _EmptyVault(),
            ),
          )
          ..active = const ConnectionProfile(
            id: 'lab',
            name: 'Lab',
            endpoint: 'https://example.invalid',
          );
    addTearDown(controller.dispose);
    Inventory snapshot() => Inventory.fromResources([
      {
        'type': 'node',
        'node': 'pve1',
        'status': 'online',
        'mem': 90,
        'maxmem': 100,
      },
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'status': 'running',
        'mem': 96,
        'maxmem': 100,
      },
    ]);
    controller.inventory = snapshot();
    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    final link = find.byKey(const ValueKey('open-capacity-pve1'));
    final scroll = find.descendant(
      of: find.byKey(const Key('home-overview-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(link, 300, scrollable: scroll);
    await tester.pumpAndSettle();
    final staleTap = tester.widget<InkWell>(link).onTap!;
    controller.inventory = snapshot();
    staleTap();
    await tester.pumpAndSettle();
    expect(find.byType(NodePage), findsNothing);
    controller.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(tester.widget<NodePage>(find.byType(NodePage)).node.name, 'pve1');
    await tester.pageBack();
    await tester.pumpAndSettle();
    final guestLink = find.byKey(
      const ValueKey('open-capacity-QEMU 101 on pve1'),
    );
    await Scrollable.ensureVisible(tester.element(guestLink), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(guestLink.hitTestable(), findsOneWidget);
    await tester.tap(guestLink);
    await tester.pumpAndSettle();
    final guest = tester.widget<GuestPage>(find.byType(GuestPage)).guest;
    expect((guest.node, guest.kind, guest.vmid), ('pve1', 'qemu', 101));
  });

  testWidgets('task details open on demand and redact on profile switch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _TaskInspectionController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.tasks.add(
      TrackedTask(
        node: 'pve1',
        upid: 'UPID:pve1:1:2:3:qmstart:101:user@pve:',
        title: 'Started from VirtHelm',
        startedAt: DateTime.utc(2026, 12, 5),
        outcome: OperationOutcome.unknown,
      ),
    );
    controller.serverTasks = const [
      RecentServerTask(
        node: 'pve1',
        upid: 'UPID:pve1:1:2:3:qmstart:101:user@pve:',
        operation: 'qmstart',
        resourceId: '101',
        status: 'stopped',
        exitStatus: 'OK',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.tap(find.text('Tasks'));
    await tester.pumpAndSettle();
    expect(controller.requestedStarts, isEmpty);
    final badge = find.text('Tracked in this session');
    await tester.scrollUntilVisible(
      badge.hitTestable(),
      220,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('task-history-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(badge.hitTestable(), findsOneWidget);
    await tester.tap(badge);

    await tester.pumpAndSettle();
    expect(find.byType(TaskDetailsPage), findsOneWidget);
    expect(find.text('Succeeded'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Read-only log entry'),
      220,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('task-detail-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.textContaining('Read-only log entry'), findsOneWidget);
    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    controller.notifyListeners();
    await tester.pump();
    expect(find.textContaining('Read-only log entry'), findsNothing);
    expect(find.textContaining('Task details expired.'), findsOneWidget);
  });

  for (final recent in [false, true]) {
    testWidgets(
      'task row cannot follow a changed connection (recent: $recent)',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1250);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final controller = _TaskInspectionController(
          ProfileRepository(
            await SharedPreferences.getInstance(),
            _EmptyVault(),
          ),
        );
        addTearDown(controller.dispose);
        controller.active = const ConnectionProfile(
          id: 'site-a',
          name: 'Site A',
          endpoint: 'https://a.example',
        );
        const upid = 'UPID:pve1:1:2:3:qmstart:101:user@pve:';
        void showRows(String title) {
          controller.tasks.clear();
          controller.serverTasks = recent
              ? [
                  RecentServerTask(
                    node: 'pve1',
                    upid: upid,
                    operation: 'qmstart',
                    resourceId: '101',
                    status: 'OK',
                  ),
                ]
              : [];
          if (!recent) {
            controller.tasks.add(
              TrackedTask(
                node: 'pve1',
                upid: upid,
                title: title,
                startedAt: DateTime.utc(2026, 12, 7),
                outcome: OperationOutcome.unknown,
              ),
            );
          }
        }

        showRows('Site A task');
        await tester.pumpWidget(
          MaterialApp(
            home: ListenableBuilder(
              listenable: controller,
              builder: (_, _) => ShellPage(controller: controller),
            ),
          ),
        );
        await tester.tap(find.text('Tasks'));
        await tester.pumpAndSettle();
        VoidCallback callback() => recent
            ? tester
                  .widget<InkWell>(
                    find
                        .ancestor(
                          of: find.text('Start VM • 101'),
                          matching: find.byType(InkWell),
                        )
                        .first,
                  )
                  .onTap!
            : tester
                  .widget<TextButton>(
                    find.widgetWithText(TextButton, 'View details'),
                  )
                  .onPressed!;

        final oldTap = callback();
        controller.active = const ConnectionProfile(
          id: 'site-b',
          name: 'Site B',
          endpoint: 'https://b.example',
        );
        showRows(
          'Site B task',
        ); // Deliberately repeat the same task identifier.
        controller.notifyListeners();
        oldTap();
        await tester.pumpAndSettle();
        expect(find.byType(TaskDetailsPage), findsNothing);
        expect(controller.requestedStarts, isEmpty);

        final beforeRecovery = callback();
        controller.inspectionEpoch++;
        controller.notifyListeners();
        beforeRecovery();
        await tester.pumpAndSettle();
        expect(find.byType(TaskDetailsPage), findsNothing);
        expect(controller.requestedStarts, isEmpty);

        final beforeRefresh = callback();
        showRows('Fresh site B task');
        controller.notifyListeners();
        beforeRefresh();
        await tester.pumpAndSettle();
        expect(find.byType(TaskDetailsPage), findsNothing);
        expect(controller.requestedStarts, isEmpty);

        callback()();
        await tester.pumpAndSettle();
        expect(find.byType(TaskDetailsPage), findsOneWidget);
        expect(controller.requestedStarts, [0]);
      },
    );
  }

  testWidgets('task log pages and refresh remain explicit bounded reads', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _TaskInspectionController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TaskDetailsPage(
          controller: controller,
          entrySession: controller.taskInspectionSession!,
          node: 'pve1',
          upid: 'UPID:pve1:1:2:3:qmstart:101:user@pve:',
          title: 'Task',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.requestedStarts, [0]);
    expect(find.textContaining('Read-only log entry 0'), findsOneWidget);
    await tester.tap(find.text('Next 100'));
    await tester.pumpAndSettle();
    expect(controller.requestedStarts, [0, 100]);
    expect(find.textContaining('Read-only log entry 100'), findsOneWidget);
    expect(find.text('Next 100'), findsNothing);
    await tester.tap(find.byTooltip('Refresh task status and log'));
    await tester.pumpAndSettle();
    expect(controller.requestedStarts, [0, 100, 100]);
    await tester.tap(find.text('Previous 100'));
    await tester.pumpAndSettle();
    expect(controller.requestedStarts, [0, 100, 100, 0]);
    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    controller.notifyListeners();
    await tester.pump();
    expect(find.textContaining('Read-only log entry'), findsNothing);
    expect(find.textContaining('Task details expired.'), findsOneWidget);
  });

  testWidgets(
    'incident inbox shows retained signals and safe task drill-down',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _TaskInspectionController(
        ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'A',
        endpoint: 'https://a.example',
      );
      controller.inventory = Inventory.fromResources([
        {'type': 'node', 'node': 'pve1', 'status': 'offline'},
      ]);
      controller.serverTasks = const [
        RecentServerTask(
          node: 'pve1',
          upid: 'UPID:pve1:1:2:3:vzshutdown:202:user@pve:',
          operation: 'vzshutdown',
          resourceId: '202',
          status: 'stopped',
          exitStatus: 'failed',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: controller,
            builder: (_, _) => ShellPage(controller: controller),
          ),
        ),
      );
      expect(find.text('Incidents'), findsOneWidget);
      await tester.tap(find.text('Incidents'));
      await tester.pumpAndSettle();

      expect(find.text('Incident inbox'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Node pve1 is offline'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Node pve1 is offline'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Task failed: Shut down container • 202'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Task failed: Shut down container • 202'),
        findsOneWidget,
      );
      expect(find.textContaining('UPID:'), findsNothing);

      final incident = find.text('Task failed: Shut down container • 202');
      final previousTap = tester
          .widget<ListTile>(
            find.ancestor(of: incident, matching: find.byType(ListTile)),
          )
          .onTap!;
      controller.inspectionEpoch++;
      controller.notifyListeners();
      previousTap();
      await tester.pumpAndSettle();
      expect(find.byType(TaskDetailsPage), findsNothing);
      expect(controller.requestedStarts, isEmpty);

      await tester.tap(find.text('Task failed: Shut down container • 202'));
      await tester.pumpAndSettle();
      expect(find.byType(TaskDetailsPage), findsOneWidget);
      expect(controller.requestedStarts, [0]);

      await tester.pageBack();
      await tester.pumpAndSettle();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpWidget(
        MaterialApp(home: ShellPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Incidents'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('incident-stale-warning')),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('incident-stale-warning')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Node pve1 is offline'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Node pve1 is offline'), findsOneWidget);
    },
  );

  testWidgets('task history filters stay local and reset on profile switch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _TaskInspectionController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.serverTasks = const [
      RecentServerTask(
        node: 'pve1',
        upid: 'UPID:pve1:1:2:3:qmstart:101:user@pve:',
        operation: 'qmstart',
        resourceId: '101',
        status: 'stopped',
        exitStatus: 'OK',
      ),
      RecentServerTask(
        node: 'pve2',
        upid: 'UPID:pve2:1:2:3:vzshutdown:202:user@pve:',
        operation: 'vzshutdown',
        resourceId: '202',
        status: 'stopped',
        exitStatus: 'failed',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.tap(find.text('Tasks'));
    await tester.pumpAndSettle();
    final scroll = find
        .descendant(
          of: find.byKey(const Key('task-history-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    Future<void> show(Finder target, double step) => tester.scrollUntilVisible(
      target.hitTestable(),
      step,
      scrollable: scroll,
    );
    final all = find.text('2 OF 2 VISIBLE');
    expect(all.hitTestable(), findsOneWidget);
    final refine = find.descendant(
      of: find.byKey(const Key('task-refine-filters')),
      matching: find.text('Refine recent tasks'),
    );
    final state = find.byKey(const Key('task-state-filter'));

    await tester.enterText(
      find.byKey(const Key('task-history-search')),
      'pve2',
    );
    await tester.pumpAndSettle();
    expect(find.text('1 OF 2 VISIBLE'), findsOneWidget);
    final matched = find.text('Shut down container • 202');
    await show(matched, 120);
    expect(matched.hitTestable(), findsOneWidget);
    expect(find.text('Start VM • 101'), findsNothing);
    await show(refine, -120);
    await _tapAndSettle(tester, refine);
    await show(state, 120);
    await _tapAndSettle(tester, state);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Succeeded').last);
    await tester.pumpAndSettle();
    expect(matched, findsNothing);
    final filteredOut = find.text('0 OF 2 VISIBLE');
    await show(filteredOut, -120);
    expect(filteredOut.hitTestable(), findsOneWidget);
    await show(refine, 120);
    await _tapAndSettle(tester, refine);
    expect(find.byKey(const Key('task-history-scroll')), findsOneWidget);
    expect(state, findsNothing);
    final noMatches = find.textContaining('No recent tasks match');
    await show(noMatches, 120);
    expect(noMatches.hitTestable(), findsOneWidget);

    // A different profile must never inherit another profile's task query.
    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await show(all, 120);
    expect(all.hitTestable(), findsOneWidget);
    expect(noMatches, findsNothing);
    expect(controller.requestedStarts, isEmpty);
  });

  testWidgets('task summary filters by state without dropping the search', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final controller = _TaskInspectionController(
      ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'summary',
      name: 'Synthetic',
      endpoint: 'https://fixture.example:8006',
    );
    RecentServerTask row(String id, String operation, String exit) =>
        RecentServerTask(
          upid: id,
          node: 'pve1',
          operation: operation,
          resourceId: id,
          status: 'stopped',
          exitStatus: exit,
        );
    controller.serverTasks = [
      row('101', 'vzdump', 'OK'),
      row('102', 'vzdump', 'failed'),
      row('103', 'qmstart', 'failed'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: ShellPage(controller: controller),
      ),
    );
    await _tapAndSettle(tester, find.byType(NavigationDestination).at(2));
    final scroll = find
        .descendant(
          of: find.byKey(const Key('task-history-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    final search = find.byKey(const Key('task-history-search'));
    final failed = find.byKey(const Key('task-summary-failed'));
    await tester.scrollUntilVisible(search, 130, scrollable: scroll);
    await tester.enterText(search, 'backup');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(failed, -130, scrollable: scroll);
    expect(find.text('Failed 1'), findsOneWidget);
    expect(find.text('Succeeded 1'), findsOneWidget);
    expect(tester.getSize(failed).height, greaterThanOrEqualTo(48));
    await _tapAndSettle(tester, failed);
    expect(tester.widget<FilterChip>(failed).selected, isTrue);
    final filtered = find.text('1 OF 3 VISIBLE');
    await tester.scrollUntilVisible(filtered, 130, scrollable: scroll);
    expect(filtered, findsOneWidget);
    expect(tester.widget<TextField>(search).controller!.text, 'backup');

    await tester.scrollUntilVisible(failed, -130, scrollable: scroll);
    await _tapAndSettle(tester, failed);
    expect(tester.widget<FilterChip>(failed).selected, isFalse);
    final backupOnly = find.text('2 OF 3 VISIBLE');
    await tester.scrollUntilVisible(backupOnly, 130, scrollable: scroll);
    expect(backupOnly, findsOneWidget);

    await tester.scrollUntilVisible(failed, -130, scrollable: scroll);
    await _tapAndSettle(tester, failed);
    final removeState = find.byKey(const Key('task-remove-state-filter'));
    await tester.scrollUntilVisible(removeState, 130, scrollable: scroll);
    await _tapAndSettle(tester, removeState);
    await tester.scrollUntilVisible(backupOnly, -130, scrollable: scroll);
    expect(backupOnly, findsOneWidget);
    expect(tester.widget<TextField>(search).controller!.text, 'backup');
    expect(controller.requestedStarts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'collapsed task refinements can be removed one at a time at 200% text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final controller =
          _TaskInspectionController(
              ProfileRepository(
                await SharedPreferences.getInstance(),
                _EmptyVault(),
              ),
            )
            ..active = const ConnectionProfile(
              id: 'remove-refinements',
              name: 'Synthetic',
              endpoint: 'https://fixture.example:8006',
            );
      addTearDown(controller.dispose);
      const actor = 'automation-operators-and-nightly-maintenance@pve!backup';
      RecentServerTask row(String id, String node, String taskActor) =>
          RecentServerTask(
            upid: id,
            node: node,
            operation: 'vzdump',
            resourceId: id,
            status: 'stopped',
            exitStatus: 'OK',
            actor: taskActor,
          );
      controller.serverTasks = [
        row('101', 'east', actor),
        row('102', 'west', actor),
        row('103', 'east', 'other@pve'),
        row('700', 'east', actor),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark, highContrast: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: ShellPage(controller: controller),
        ),
      );
      await _tapAndSettle(tester, find.byType(NavigationDestination).at(2));
      final scroll = find
          .descendant(
            of: find.byKey(const Key('task-history-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      final search = find.byKey(const Key('task-history-search'));
      final refine = find.byKey(const Key('task-refine-filters'));
      await tester.scrollUntilVisible(search, 120, scrollable: scroll);
      await tester.enterText(search, '10');
      await tester.pumpAndSettle();
      await _tapAndSettle(tester, refine);
      await _tapAndSettle(tester, find.byKey(const Key('task-node-filter')));
      await _tapAndSettle(tester, find.text('east'));
      await _tapAndSettle(tester, find.byKey(const Key('task-actor-filter')));
      await _tapAndSettle(tester, find.text(actor));
      await _tapAndSettle(tester, find.text('Refine recent tasks'));

      final node = find.byKey(const Key('task-remove-node-filter'));
      final actorFilter = find.byKey(const Key('task-remove-actor-filter'));
      expect(find.byKey(const Key('task-node-filter')), findsNothing);
      expect(find.text('1 OF 4 VISIBLE'), findsOneWidget);
      final semantics = tester.ensureSemantics();
      try {
        expect(node, findsOneWidget);
        await tester.ensureVisible(node);
        await tester.pumpAndSettle();
        expect(tester.getSize(node).height, greaterThanOrEqualTo(48));
        expect(
          find.bySemanticsLabel('Remove node filter: east'),
          findsOneWidget,
        );
        final oldRemoveEast = tester.widget<OutlinedButton>(node).onPressed!;
        await _tapAndSettle(tester, node);
        expect(node, findsNothing);
        expect(find.text('2 OF 4 VISIBLE'), findsOneWidget);
        expect(tester.widget<TextField>(search).controller!.text, '10');

        await _tapAndSettle(tester, find.text('Refine recent tasks'));
        await _tapAndSettle(tester, find.byKey(const Key('task-node-filter')));
        await _tapAndSettle(tester, find.text('west'));
        await _tapAndSettle(tester, find.text('Refine recent tasks'));
        expect(find.text('Node: west'), findsOneWidget);
        oldRemoveEast();
        await tester.pumpAndSettle();
        expect(find.text('Node: west'), findsOneWidget);
        expect(find.text('1 OF 4 VISIBLE'), findsOneWidget);
        await _tapAndSettle(tester, node);
        expect(find.text('2 OF 4 VISIBLE'), findsOneWidget);

        await tester.ensureVisible(actorFilter);
        await tester.pumpAndSettle();
        expect(tester.getSize(actorFilter).height, greaterThanOrEqualTo(48));
        expect(
          find.bySemanticsLabel('Remove actor filter: $actor'),
          findsOneWidget,
        );
        await _tapAndSettle(tester, actorFilter);
        expect(actorFilter, findsNothing);
        expect(find.text('3 OF 4 VISIBLE'), findsOneWidget);
        expect(tester.widget<TextField>(search).controller!.text, '10');
        expect(find.byKey(const Key('task-node-filter')), findsNothing);
        expect(controller.requestedStarts, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('task operation picker searches labels and keeps exact scoping', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final controller = _TaskInspectionController(
      ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'ops',
      name: 'Synthetic',
      endpoint: 'https://fixture.example:8006',
    );
    RecentServerTask row(String operation, String id) => RecentServerTask(
      upid: id,
      node: 'pve1',
      operation: operation,
      resourceId: id,
      status: 'stopped',
      exitStatus: 'OK',
    );
    final tasks = [
      row('qmstart', '101'),
      row('vzstart', '102'),
      row('vzdump', '103'),
    ];
    controller.serverTasks = tasks;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    await _tapAndSettle(tester, find.byType(NavigationDestination).at(2));
    final scroll = find
        .descendant(
          of: find.byKey(const Key('task-history-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    final refine = find.byKey(const Key('task-refine-filters'));
    final operation = find.byKey(const Key('task-operation-filter'));
    await tester.scrollUntilVisible(refine, 130, scrollable: scroll);
    await _tapAndSettle(tester, refine);
    await tester.scrollUntilVisible(operation, 130, scrollable: scroll);
    await _tapAndSettle(tester, operation);
    final search = find.byKey(const Key('task-operation-search'));
    await tester.enterText(search, 'start vm');
    await tester.pumpAndSettle();
    expect(find.text('Start container (vzstart)'), findsNothing);
    await _tapAndSettle(tester, find.text('Start VM (qmstart)'));
    final filtered = find.text('1 OF 3 VISIBLE');
    await tester.scrollUntilVisible(filtered, -130, scrollable: scroll);
    expect(filtered, findsOneWidget);

    controller.serverTasks = tasks.skip(1).toList();
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('0 OF 2 VISIBLE'), findsOneWidget);
    final missing = find.descendant(
      of: operation,
      matching: find.text('qmstart (not visible)'),
    );
    await tester.scrollUntilVisible(missing, 130, scrollable: scroll);
    expect(missing, findsOneWidget);
    final clear = find.byKey(const Key('task-remove-operation-filter'));
    await tester.scrollUntilVisible(clear, 130, scrollable: scroll);
    await _tapAndSettle(tester, clear);
    final unfiltered = find.text('2 OF 2 VISIBLE');
    await tester.scrollUntilVisible(unfiltered, -130, scrollable: scroll);
    expect(unfiltered, findsOneWidget);
    expect(controller.requestedStarts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('task start filter works at large text without another request', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final controller = _TaskInspectionController(
      ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
    );
    addTearDown(controller.dispose);
    const first = ConnectionProfile(
      id: 'first',
      name: 'First',
      endpoint: 'https://first.example:8006',
    );
    const second = ConnectionProfile(
      id: 'second',
      name: 'Second',
      endpoint: 'https://second.example:8006',
    );
    final now = DateTime.now();
    RecentServerTask row(String id, DateTime? startedAt) => RecentServerTask(
      upid: id,
      node: 'pve1',
      operation: 'qmstart',
      resourceId: id,
      status: 'stopped',
      exitStatus: 'OK',
      startedAt: startedAt,
    );
    controller.active = first;
    controller.serverTasks = [
      row('101', now.subtract(const Duration(minutes: 20))),
      row('102', now.subtract(const Duration(hours: 2))),
      row('103', null),
    ];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    await _tapAndSettle(tester, find.byType(NavigationDestination).at(2));
    final scroll = find
        .descendant(
          of: find.byKey(const Key('task-history-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    final refine = find.byKey(const Key('task-refine-filters'));
    final start = find.byKey(const Key('task-start-filter'));
    await tester.scrollUntilVisible(refine, 130, scrollable: scroll);
    await _tapAndSettle(tester, refine);
    await tester.scrollUntilVisible(start, 130, scrollable: scroll);
    await _tapAndSettle(tester, start);
    await _tapAndSettle(tester, find.text('Past hour').last);

    final total = find.text('1 OF 3 VISIBLE');
    await tester.scrollUntilVisible(total, -130, scrollable: scroll);
    expect(total, findsOneWidget);
    final clear = find.byKey(const Key('task-remove-started-filter'));
    await tester.scrollUntilVisible(clear, 130, scrollable: scroll);
    await _tapAndSettle(tester, clear);
    final all = find.text('3 OF 3 VISIBLE');
    await tester.scrollUntilVisible(all, -130, scrollable: scroll);
    expect(all, findsOneWidget);

    await tester.scrollUntilVisible(start, 130, scrollable: scroll);
    await _tapAndSettle(tester, start);
    await _tapAndSettle(tester, find.text('Past hour').last);
    controller.active = second;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(all.hitTestable(), 130, scrollable: scroll);
    expect(all.hitTestable(), findsOneWidget);
    expect(clear, findsNothing);
    expect(controller.requestedStarts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('200 recent tasks can be filtered by exact actor at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final controller = _TaskInspectionController(
      ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
    );
    final now = DateTime.now();
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'tasks-fixture',
      name: 'Synthetic lab',
      endpoint: 'https://fixture.example',
    );
    controller.tasks.add(
      TrackedTask(
        upid: 'UPID:pve1:0:0:0:qmstop:101:sample@pve:',
        node: 'pve1',
        title: 'Unconfirmed session operation',
        startedAt: now,
        outcome: OperationOutcome.unknown,
      ),
    );
    final inventory = List<RecentServerTask>.unmodifiable([
      for (var i = 0; i < 200; i++)
        RecentServerTask.fromApi({
          'upid': 'UPID:fixture:$i',
          'type': 'qmstart',
          'id': '${1000 + i}',
          'user': const ['demo@pve', 'demo@pve', null, 'other@pve'][i % 4],
          if (i % 4 == 1) 'tokenid': 'backup',
          'status': 'stopped',
          'exitstatus': i.isEven ? 'OK' : 'failed',
        }, node: i.isEven ? 'pve1' : 'pve2'),
    ]);
    controller.serverTasks = inventory;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    await _tapAndSettle(tester, find.byType(NavigationDestination).at(2));
    expect(tester.takeException(), isNull);
    final actor = find.byKey(const Key('task-actor-filter'));
    final clear = find.byKey(const Key('task-clear-filters'));
    final scroll = find
        .descendant(
          of: find.byKey(const Key('task-history-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    final uncertain = find.text('Unconfirmed session operation');
    await tester.scrollUntilVisible(uncertain, 150, scrollable: scroll);
    expect(uncertain, findsOneWidget);
    final total = find.text('200 OF 200 VISIBLE');
    await tester.scrollUntilVisible(total, 150, scrollable: scroll);
    expect(total, findsOneWidget);
    expect(find.text('Start VM • 1199'), findsNothing);
    final refine = find.byKey(const Key('task-refine-filters'));
    await tester.scrollUntilVisible(refine, 150, scrollable: scroll);
    await _tapAndSettle(tester, refine);
    await tester.scrollUntilVisible(actor, 150, scrollable: scroll);
    await _tapAndSettle(tester, actor);
    await tester.enterText(
      find.byKey(const Key('task-actor-search')),
      'BACKUP',
    );
    await tester.pumpAndSettle();
    await _tapAndSettle(tester, find.text('demo@pve!backup'));
    expect(find.text('50 OF 200 VISIBLE'), findsOneWidget);
    await tester.scrollUntilVisible(uncertain, -150, scrollable: scroll);
    expect(uncertain, findsOneWidget);
    expect(controller.requestedStarts, isEmpty);

    controller.serverTasks = inventory
        .where((item) => item.actor != 'demo@pve!backup')
        .toList();
    controller.serverTaskMessage = 'Some recent tasks could not be loaded.';
    controller.notifyListeners();
    await tester.pumpAndSettle();
    final filteredTotal = find.text('0 OF 150 VISIBLE');
    await tester.scrollUntilVisible(filteredTotal, 150, scrollable: scroll);
    expect(filteredTotal, findsOneWidget);
    expect(find.text('demo@pve!backup (not visible)'), findsOneWidget);
    final warning = find.text('Some recent tasks could not be loaded.');
    await tester.scrollUntilVisible(
      warning.hitTestable(),
      120,
      scrollable: scroll,
    );
    expect(warning.hitTestable(), findsOneWidget);
    await tester.scrollUntilVisible(clear, 120, scrollable: scroll);
    await _tapAndSettle(tester, clear);
    final unfilteredTotal = find.text('150 OF 150 VISIBLE');
    await tester.scrollUntilVisible(unfilteredTotal, -150, scrollable: scroll);
    expect(unfilteredTotal, findsOneWidget);
    expect(warning, findsOneWidget);
    expect(controller.requestedStarts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'task refinements keep exact nodes and missing actors selectable',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _TaskInspectionController(
        ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'A',
        endpoint: 'https://a.example',
      );
      final tasks = List<RecentServerTask>.unmodifiable([
        for (var i = 0; i < 30; i++)
          RecentServerTask.fromApi({
            'upid': 'UPID:fixture:$i',
            'type': 'qmstart',
            'id': '${1000 + i}',
            'status': 'stopped',
            'exitstatus': 'OK',
          }, node: 'node-$i'),
      ]);
      controller.serverTasks = tasks;
      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedBuilder(
            animation: controller,
            builder: (_, _) => ShellPage(controller: controller),
          ),
        ),
      );
      await _tapAndSettle(tester, find.text('Tasks'));
      final refine = find.byKey(const Key('task-refine-filters'));
      await _tapAndSettle(tester, refine);
      final actor = find.byKey(const Key('task-actor-filter'));
      await _tapAndSettle(tester, actor);
      await _tapAndSettle(tester, find.text('Unknown actor'));
      final node = find.byKey(const Key('task-node-filter'));
      await _tapAndSettle(tester, node);
      await tester.enterText(
        find.byKey(const Key('task-node-search')),
        'NODE-24',
      );
      await tester.pumpAndSettle();
      expect(find.text('node-2'), findsNothing);
      await _tapAndSettle(tester, find.text('node-24'));
      await _tapAndSettle(tester, find.text('Refine recent tasks'));
      expect(find.text('Node: node-24'), findsOneWidget);
      expect(find.text('Actor: Unknown actor'), findsOneWidget);
      expect(find.text('1 OF 30 VISIBLE'), findsOneWidget);

      controller.serverTasks = tasks
          .where((task) => task.node != 'node-24')
          .toList();
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Node: node-24 (not visible)'), findsOneWidget);
      expect(find.text('0 OF 29 VISIBLE'), findsOneWidget);
      await _tapAndSettle(tester, find.text('Refine recent tasks'));
      await _tapAndSettle(tester, node);
      controller.active = const ConnectionProfile(
        id: 'b',
        name: 'B',
        endpoint: 'https://b.example',
      );
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('task-node-search')), findsNothing);
      expect(find.text('node-24'), findsNothing);
      expect(
        find.text('Connection changed. Go back to reopen filters.'),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('29 OF 29 VISIBLE'), findsOneWidget);

      expect(controller.requestedStarts, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('onboarding stages server token and verification', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _RecordingController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: ConnectPage(controller: controller)),
    );
    expect(find.text('Connect to Proxmox VE'), findsOneWidget);
    expect(find.text('Step 1 of 3 • Server'), findsOneWidget);
    expect(find.text('Server URL'), findsOneWidget);
    expect(find.text('API token identifier'), findsNothing);

    await tester.enterText(
      find.byKey(const Key('connection-name')),
      'Home Lab',
    );
    await tester.enterText(
      find.byKey(const Key('connection-url')),
      'https://pve.local',
    );
    await _tapVisible(tester, find.byKey(const Key('connection-next')));
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 3 • API token').hitTestable(), findsOneWidget);
    expect(find.text('Connect to Proxmox VE'), findsNothing);
    expect(find.text('API token identifier'), findsOneWidget);
    expect(find.text('API token secret'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('connection-token-id')),
      'me@pve!test',
    );
    await tester.enterText(
      find.byKey(const Key('connection-token-secret')),
      'test-secret',
    );
    await _tapVisible(tester, find.byKey(const Key('connection-next')));
    await tester.pumpAndSettle();

    expect(find.text('Step 3 of 3 • Verify').hitTestable(), findsOneWidget);
    expect(find.text('Verify connection'), findsOneWidget);
    expect(find.text('https://pve.local:8006'), findsOneWidget);
    expect(find.byKey(const Key('connection-save')), findsNothing);

    await _tapVisible(tester, find.byKey(const Key('connection-test')));
    await tester.pumpAndSettle();
    expect(find.text('Connection verified'), findsOneWidget);
    expect(controller.checks, 1);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('connection-save')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('a revealed connection secret is masked on focus loss', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _RecordingController(
      ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
    );
    addTearDown(controller.dispose);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pumpWidget(
      MaterialApp(home: ConnectPage(controller: controller)),
    );

    EditableText input(String key) => tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(EditableText),
      ),
    );

    expect(input('connection-url').enableIMEPersonalizedLearning, isFalse);
    await tester.enterText(find.byKey(const Key('connection-name')), 'Lab');
    await tester.enterText(
      find.byKey(const Key('connection-url')),
      'https://pve.invalid',
    );
    await _tapAndSettle(tester, find.byKey(const Key('connection-next')));
    await tester.enterText(
      find.byKey(const Key('connection-token-id')),
      'audit@pve!fixture',
    );
    await tester.enterText(
      find.byKey(const Key('connection-token-secret')),
      'synthetic-token-value',
    );
    expect(input('connection-token-id').enableIMEPersonalizedLearning, isFalse);
    expect(input('connection-token-secret').obscureText, isTrue);
    await _tapAndSettle(tester, find.byTooltip('Show token'));
    expect(input('connection-token-secret').obscureText, isFalse);
    expect(
      input('connection-token-secret').enableIMEPersonalizedLearning,
      isFalse,
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(input('connection-token-secret').obscureText, isTrue);
    await _tapAndSettle(tester, find.byTooltip('Show token'));
    expect(input('connection-token-secret').obscureText, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(input('connection-token-secret').obscureText, isTrue);
    expect(
      input('connection-token-secret').controller.text,
      'synthetic-token-value',
    );
    await _tapAndSettle(tester, find.byTooltip('Show token'));
    await _tapAndSettle(tester, find.byKey(const Key('connection-back')));
    await _tapAndSettle(tester, find.byKey(const Key('connection-next')));
    expect(input('connection-token-secret').obscureText, isTrue);
    expect(
      input('connection-token-secret').controller.text,
      'synthetic-token-value',
    );
    expect(controller.checks, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'insecure connection requires confirmation before check and save',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _RecordingController(
        ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: ConnectPage(controller: controller)),
      );
      await _advanceConnectionWizard(
        tester,
        address: 'https://public.example',
        toggleInsecure: true,
      );

      await _tapVisible(tester, find.byKey(const Key('connection-test')));
      await tester.pumpAndSettle();
      expect(controller.checks, 0);
      expect(
        find.textContaining('Server: https://public.example:8006'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.checks, 0);

      await _tapVisible(tester, find.byKey(const Key('connection-test')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect without verification'));
      await tester.pumpAndSettle();
      expect(controller.checks, 1);
      expect(find.text('Server responded'), findsOneWidget);
      expect(find.text('Connection verified'), findsNothing);
      expect(
        find.textContaining('TLS identity verification was disabled'),
        findsOneWidget,
      );

      await _tapVisible(tester, find.byKey(const Key('connection-save')));
      await tester.pumpAndSettle();
      expect(controller.connections, isEmpty);
      await tester.tap(find.text('Connect without verification'));
      await tester.pumpAndSettle();
      expect(controller.connections, [true]);
    },
  );

  testWidgets(
    'strict connection verifies and saves without TLS warning dialog',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _RecordingController(
        ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: ConnectPage(controller: controller)),
      );
      await _advanceConnectionWizard(tester, address: 'https://public.example');
      await _tapVisible(tester, find.byKey(const Key('connection-test')));
      await tester.pumpAndSettle();
      expect(controller.checks, 1);
      expect(find.byType(AlertDialog), findsNothing);
      await _tapVisible(tester, find.byKey(const Key('connection-save')));
      await tester.pumpAndSettle();
      expect(controller.connections, [false]);
    },
  );

  testWidgets(
    'profile edit keeps saved token when credential step stays blank',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _RecordingController(
        ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      const profile = ConnectionProfile(
        id: 'lab',
        name: 'Home Lab',
        endpoint: 'https://pve.local:8006',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ConnectPage(controller: controller, profile: profile),
        ),
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('connection-name')))
            .controller
            ?.text,
        'Home Lab',
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('connection-url')))
            .controller
            ?.text,
        'https://pve.local:8006',
      );

      await _tapVisible(tester, find.byKey(const Key('connection-next')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Leave both token fields blank'),
        findsOneWidget,
      );
      await _tapVisible(tester, find.byKey(const Key('connection-next')));
      await tester.pumpAndSettle();
      expect(
        find.text('Credential: keep encrypted saved token'),
        findsOneWidget,
      );

      await _tapVisible(tester, find.byKey(const Key('connection-test')));
      await tester.pumpAndSettle();
      await _tapVisible(tester, find.byKey(const Key('connection-save')));
      await tester.pumpAndSettle();

      expect(controller.updates, hasLength(1));
      expect(controller.updates.single['profileId'], profile.id);
      expect(controller.updates.single['name'], profile.name);
      expect(controller.updates.single['tokenId'], '');
      expect(controller.updates.single['secret'], '');
    },
  );

  testWidgets('profile edit rejects a partial replacement token', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _RecordingController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    const profile = ConnectionProfile(
      id: 'lab',
      name: 'Home Lab',
      endpoint: 'https://pve.local:8006',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ConnectPage(controller: controller, profile: profile),
      ),
    );
    await _tapVisible(tester, find.byKey(const Key('connection-next')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('connection-token-id')),
      'me@pve!new',
    );
    await _tapVisible(tester, find.byKey(const Key('connection-next')));
    await tester.pump();

    expect(controller.updates, isEmpty);
    expect(controller.checks, 0);
    expect(find.text('Enter the secret or clear the token ID'), findsOneWidget);
  });

  testWidgets('add-connection route cannot pop while final save is running', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _BlockingController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ConnectPage(controller: controller),
                ),
              ),
              child: const Text('Open connection form'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open connection form'));
    await tester.pumpAndSettle();
    await _advanceConnectionWizard(tester);
    await _tapVisible(tester, find.byKey(const Key('connection-test')));
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.byKey(const Key('connection-save')));
    await tester.pump();
    await controller.started.future;
    expect(find.text('Saving…'), findsOneWidget);
    expect(find.text('Testing…'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(ConnectPage), findsOneWidget);

    controller.gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ConnectPage), findsNothing);
  });

  testWidgets('connection actions stay in reach at 320dp and 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 660);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    SharedPreferences.setMockInitialValues({});
    final controller = _RecordingController(
      ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: ConnectPage(controller: controller),
      ),
    );
    await tester.enterText(
      find.byKey(const Key('connection-name')),
      'Test lab',
    );
    await tester.enterText(
      find.byKey(const Key('connection-url')),
      'https://example.invalid',
    );
    await _tapAndSettle(tester, find.byKey(const Key('connection-next')));
    await tester.enterText(
      find.byKey(const Key('connection-token-id')),
      'me@pve!test',
    );
    await tester.enterText(
      find.byKey(const Key('connection-token-secret')),
      'fixture-secret',
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.pumpAndSettle();
    final next = find.byKey(const Key('connection-next'));
    expect(next.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(next).dy, lessThanOrEqualTo(420));
    await tester.tap(next);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    final test = find.byKey(const Key('connection-test'));
    final save = find.byKey(const Key('connection-save'));
    expect(test.hitTestable(), findsOneWidget);
    expect(save, findsNothing);
    for (final failure in [
      (401, 'Token authentication failed'),
      (403, 'Inventory permission blocked'),
    ]) {
      controller.checkResult = ConnectionCheckResult(
        serverVersion: '9.2.0',
        inventoryAccessible: false,
        certificateVerificationEnabled: true,
        inventoryStatus: failure.$1,
      );
      await tester.tap(test);
      await tester.pumpAndSettle();
      expect(find.text(failure.$2), findsOneWidget);
      expect(save, findsNothing);
      expect(controller.connections, isEmpty);
    }
    controller.checkResult = const ConnectionCheckResult(
      serverVersion: '9.2.0',
      inventoryAccessible: true,
      certificateVerificationEnabled: true,
      nodeCount: 1,
    );
    await tester.tap(test);
    await tester.pumpAndSettle();
    expect(save.hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const Key('connection-back')));
    await tester.pumpAndSettle();
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(save, findsNothing);
    expect(test.hitTestable(), findsOneWidget);
    expect(controller.checks, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('connection-check exceptions are never displayed verbatim', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _RecordingController(
      ProfileRepository(prefs, _EmptyVault()),
    )..connectionError = StateError('sensitive-test-marker');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: ConnectPage(controller: controller)),
    );
    await _advanceConnectionWizard(tester);
    await _tapVisible(tester, find.byKey(const Key('connection-test')));
    await tester.pumpAndSettle();
    expect(find.textContaining('sensitive-test-marker'), findsNothing);
    expect(
      find.textContaining('Could not test this connection'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Guests exposes the constrained QEMU create wizard from live inventory',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'lab',
        name: 'Lab',
        endpoint: 'https://pve.local',
      );
      controller.inventory = Inventory.fromResources([
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {
          'type': 'qemu',
          'node': 'pve1',
          'vmid': 101,
          'name': 'Existing VM',
          'status': 'stopped',
        },
      ]);

      await tester.pumpWidget(
        MaterialApp(home: ShellPage(controller: controller)),
      );
      await tester.tap(find.text('Guests'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('guest-create-qemu')), findsNothing);
      await _tapAndSettle(
        tester,
        find.byKey(const Key('guest-provision-button')),
      );
      expect(find.text('Create workload'), findsOneWidget);
      expect(
        find.byKey(const Key('guest-create-lxc')).hitTestable(),
        findsOneWidget,
      );
      await _tapAndSettle(tester, find.byKey(const Key('guest-create-qemu')));

      expect(find.text('Create QEMU VM'), findsOneWidget);
      expect(find.text('Empty VM shell'), findsOneWidget);
      expect(find.byKey(const Key('qemu-create-node')), findsOneWidget);
      expect(find.byKey(const Key('qemu-create-vmid')), findsOneWidget);
      expect(find.textContaining('does not attach storage'), findsOneWidget);
      final createScroll = find
          .descendant(
            of: find.byKey(const Key('qemu-create-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      expect(createScroll, findsOneWidget);
      for (final key in [
        'qemu-create-name',
        'qemu-create-cores',
        'qemu-create-memory',
      ]) {
        await tester.scrollUntilVisible(
          find.byKey(Key(key)),
          180,
          scrollable: createScroll,
        );
        expect(find.byKey(Key(key)), findsOneWidget);
      }
      await tester.scrollUntilVisible(
        find.byKey(const Key('qemu-create-onboot')),
        260,
        scrollable: createScroll,
      );
      expect(find.byKey(const Key('qemu-create-onboot')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Safety boundary'),
        260,
        scrollable: createScroll,
      );
      expect(find.text('Safety boundary'), findsOneWidget);
    },
  );

  testWidgets(
    'guest browsing and provisioning stay separate on a narrow phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'lab',
        name: 'Lab',
        endpoint: 'https://pve.example',
      );
      List<Map<String, dynamic>> resources(String status) => [
        {'type': 'node', 'node': 'pve1', 'status': status},
        {
          'type': 'qemu',
          'vmid': 101,
          'node': 'pve1',
          'name': 'Production workload',
          'status': 'running',
        },
      ];
      controller.inventory = Inventory.fromResources(resources('online'));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: AnimatedBuilder(
            animation: controller,
            builder: (_, _) => ShellPage(controller: controller),
          ),
        ),
      );
      await tester.tap(find.byType(NavigationDestination).at(1));
      await tester.pumpAndSettle();
      final create = find.byKey(const Key('guest-provision-button'));
      final views = find.byKey(const Key('guest-views-button'));
      final filters = find.byKey(const Key('guest-filter-button'));
      final qemu = find.byKey(const Key('guest-create-qemu'));
      final lxc = find.byKey(const Key('guest-create-lxc'));
      for (final control in [create, views, filters]) {
        expect(control.hitTestable(), findsOneWidget);
        final size = tester.getSize(control);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      expect(qemu, findsNothing);
      expect(lxc, findsNothing);
      expect(tester.takeException(), isNull);
      await _tapAndSettle(tester, views);
      expect(find.text('No saved views on this connection.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await _tapAndSettle(tester, create);
      expect(qemu.hitTestable(), findsOneWidget);
      expect(lxc.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.inventory = Inventory.fromResources(resources('offline'));
      controller.notifyListeners();
      await tester.pumpAndSettle();
      for (final tile in [qemu, lxc]) {
        expect(tester.widget<ListTile>(tile).enabled, isFalse);
        expect(tester.widget<ListTile>(tile).onTap, isNull);
      }
      expect(find.textContaining('Creation needs a fresh'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(create).onPressed, isNull);
      expect(filters.hitTestable(), findsOneWidget);
      controller.inventory = Inventory.fromResources(
        resources('online'),
        fetchedAt: DateTime.now().subtract(const Duration(hours: 1)),
      );
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(create).onPressed, isNull);

      controller.inventory = Inventory.fromResources(resources('online'));
      controller.notifyListeners();
      await tester.pumpAndSettle();
      await _tapAndSettle(tester, create);
      await _tapAndSettle(tester, lxc);
      expect(find.text('Create LXC container'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'template discovery exposes guarded clone instead of power actions',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'lab',
        name: 'Lab',
        endpoint: 'https://pve.local',
      );
      controller.inventory = Inventory.fromResources([
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {
          'type': 'qemu',
          'node': 'pve1',
          'vmid': 900,
          'name': 'Ubuntu template',
          'status': 'stopped',
          'template': 1,
        },
      ]);

      await tester.pumpWidget(
        MaterialApp(home: ShellPage(controller: controller)),
      );
      await tester.tap(find.text('Guests'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('TEMPLATE • QEMU • 900 • pve1'),
        findsOneWidget,
      );
      await _tapAndSettle(tester, find.byKey(const Key('guest-filter-button')));
      await _tapAndSettle(
        tester,
        find.byKey(const Key('guest-filter-status-templates')),
      );
      await _tapAndSettle(tester, find.byKey(const Key('guest-filter-apply')));
      expect(find.text('1 template'), findsOneWidget);

      await tester.tap(find.text('Ubuntu template'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('guest-overview-identity')),
          matching: find.textContaining('VMID 900 • Template'),
        ),
        findsOneWidget,
      );
      expect(
        find.text('Templates can be cloned, not powered on.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('guest-primary-action')), findsNothing);
      final clone = tester.widget<FilledButton>(
        find.byKey(const Key('guest-clone-template')),
      );
      expect(clone.onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('guest-clone-template')));
      await tester.pumpAndSettle();
      expect(find.text('Clone template'), findsOneWidget);
      expect(find.text('Full same-node clone'), findsOneWidget);
      expect(find.byKey(const Key('clone-vmid-field')), findsOneWidget);
      expect(find.byKey(const Key('clone-name-field')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Safety preflight'),
        160,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('clone-create-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Safety preflight'), findsOneWidget);
    },
  );

  testWidgets(
    'guest navigation captures the profile before building the route',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      const a = ConnectionProfile(
        id: 'a',
        name: 'A',
        endpoint: 'https://a.example',
      );
      const b = ConnectionProfile(
        id: 'b',
        name: 'B',
        endpoint: 'https://b.example',
      );
      controller.active = a;
      controller.inventory = Inventory.fromResources([
        {
          'type': 'qemu',
          'vmid': 101,
          'node': 'pve1',
          'name': 'Web',
          'status': 'running',
        },
      ]);
      await tester.pumpWidget(
        MaterialApp(home: ShellPage(controller: controller)),
      );
      await tester.tap(find.text('Guests'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Web'));
      controller.active = b;
      await tester.pumpAndSettle();
      expect(tester.widget<GuestPage>(find.byType(GuestPage)).profileId, a.id);
    },
  );

  testWidgets('shell opens dedicated connection manager with metadata', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _RecordingController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    const profile = ConnectionProfile(
      id: 'lab',
      name: 'Lab',
      endpoint: 'https://pve.local:8006',
      lastServerVersion: '9.2.4',
    );
    controller.active = profile;
    controller.profiles = const [profile];

    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );

    expect(find.textContaining('PVE 9.2.4'), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('manage-connections')), findsOneWidget);
    expect(find.textContaining('PVE 9.2.4 (last observed)'), findsNothing);

    await tester.tap(find.byKey(const Key('manage-connections')));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectionsPage), findsOneWidget);
    expect(find.text('PVE 9.2.4 • last observed'), findsOneWidget);
    expect(find.text('TLS verification on'), findsOneWidget);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('connection-test-lab')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Connection verified'), findsOneWidget);
    expect(controller.checks, 1);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets('saved insecure connection test requires confirmation', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _RecordingController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    const profile = ConnectionProfile(
      id: 'lab',
      name: 'Lab',
      endpoint: 'https://pve.local:8006',
      allowInvalidCertificates: true,
      lastServerVersion: '9.2.4',
    );
    controller.active = profile;
    controller.profiles = const [profile];

    await tester.pumpWidget(
      MaterialApp(home: ConnectionsPage(controller: controller)),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('connection-test-lab')),
    );
    await tester.pumpAndSettle();

    expect(controller.checks, 0);
    expect(find.text('Test without certificate verification?'), findsOneWidget);
    expect(
      find.textContaining('Server: https://pve.local:8006'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.checks, 0);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('connection-test-lab')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test without verification'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(controller.checks, 1);
    expect(find.text('Server responded'), findsOneWidget);
    expect(
      find.textContaining('TLS identity verification was disabled'),
      findsOneWidget,
    );
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets('connection actions stay scoped at 320dp and 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final controller = _RecordingController(
      ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
    );
    addTearDown(controller.dispose);
    const active = ConnectionProfile(
      id: 'active',
      name: 'Primary',
      endpoint: 'https://primary.example.invalid',
    );
    const secondary = ConnectionProfile(
      id: 'secondary',
      name: 'Secondary',
      endpoint: 'https://secondary.example.invalid',
      allowInvalidCertificates: true,
    );
    controller.profiles = const [secondary, active];
    controller.active = active;
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'sample', 'status': 'online'},
    ]);
    controller.inventoryWarning = 'Some inventory rows were not usable.';
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: ConnectionsPage(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Active connection').hitTestable(), findsOneWidget);
    expect(find.text('Partial inventory'), findsOneWidget);
    expect(find.text('Live'), findsNothing);
    final mainMenu = find.byKey(const ValueKey('connection-actions-active'));
    final otherMenu = find.byKey(
      const ValueKey('connection-actions-secondary'),
    );
    expect(mainMenu.hitTestable(), findsOneWidget);
    await tester.scrollUntilVisible(
      otherMenu,
      170,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(tester.element(otherMenu), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('connection-remove-secondary')),
      findsNothing,
    );
    await tester.tap(otherMenu);
    await tester.pumpAndSettle();
    final remove = find.byKey(const ValueKey('connection-remove-secondary'));
    expect(remove.hitTestable(), findsOneWidget);
    expect(
      find.byKey(const ValueKey('connection-background-checks-secondary')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('connection-edit-active')), findsNothing);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(find.text('Remove connection?'), findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('Secondary')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('https://secondary.example.invalid'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.profiles.map((p) => p.id), ['secondary', 'active']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'saved connection review refuses testing after the endpoint changes',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = _RecordingController(
        ProfileRepository(await SharedPreferences.getInstance(), _EmptyVault()),
      );
      addTearDown(controller.dispose);
      const profile = ConnectionProfile(
        id: 'lab',
        name: 'Lab',
        endpoint: 'https://old.example.invalid',
        allowInvalidCertificates: true,
      );
      controller.profiles = const [profile];
      await tester.pumpWidget(
        MaterialApp(home: ConnectionsPage(controller: controller)),
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('connection-test-lab')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Test without certificate verification?'),
        findsOneWidget,
      );
      controller.profiles = const [
        ConnectionProfile(
          id: 'lab',
          name: 'Lab',
          endpoint: 'https://new.example.invalid',
          allowInvalidCertificates: true,
        ),
      ];
      controller.notifyListeners();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test without verification'));
      await tester.pumpAndSettle();
      expect(controller.checks, 0);
      expect(
        find.text('Connection changed. Review it again before continuing.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'connection manager fits a narrow phone at 200 percent text scale',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = _RecordingController(
        ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      const profile = ConnectionProfile(
        id: 'lab',
        name: 'A very long saved connection display name',
        endpoint: 'https://pve-long-hostname.example:8006',
        allowInvalidCertificates: true,
        lastServerVersion: '9.2.4',
      );
      controller.active = profile;
      controller.profiles = const [profile];
      controller.message =
          'Authentication needs attention before live inventory can be trusted.';

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: ConnectionsPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Connections'), findsOneWidget);
      expect(find.text('TLS UNVERIFIED'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('all shell tabs fit a narrow phone at 200 percent text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(
      repository: ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'lab',
      name: 'Lab',
      endpoint: 'https://pve.local',
      allowInvalidCertificates: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: ShellPage(controller: controller),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final destinations = find.byType(NavigationDestination);
    for (final index in [1, 2, 3, 4, 0]) {
      await tester.tap(destinations.at(index));
      await tester.pumpAndSettle();
      final navigation = tester.widget<NavigationBar>(
        find.byType(NavigationBar),
      );
      expect(navigation.selectedIndex, index);
      expect(
        navigation.labelBehavior,
        NavigationDestinationLabelBehavior.alwaysHide,
      );
      final destination = tester.widget<NavigationDestination>(
        destinations.at(index),
      );
      final label = destination.label;
      expect(
        tester
            .widget<Text>(find.byKey(const Key('shell-selected-destination')))
            .data,
        label,
      );
      expect(
        tester.takeException(),
        isNull,
        reason: '$label must not overflow',
      );
      if (index == 1) {
        await tester.tap(find.byKey(const Key('guest-filter-button')));
        await tester.pumpAndSettle();
        expect(find.text('Filter guests'), findsOneWidget);
        expect(find.byKey(const Key('guest-filter-apply')), findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'guest filter sheet must not overflow at large text',
        );
        expect(
          find.byKey(const Key('guest-filter-apply')).hitTestable(),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('guest-filter-apply')));
        await tester.pumpAndSettle();
        expect(find.text('Filter guests'), findsNothing);
      }
    }
  });

  testWidgets('large-text guest and task rows keep identity readable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(
      repository: ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'lab',
      name: 'Lab',
      endpoint: 'https://pve.local',
    );
    const guestName = 'Long guest name for responsive browsing';
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'online'},
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': guestName,
        'status': 'running',
      },
    ]);
    controller.serverTasks = const [
      RecentServerTask(
        node: 'pve1',
        upid: 'UPID:pve1:1:2:3:qmstart:101:user@pve:',
        operation: 'qmstart',
        resourceId: '101',
        status: 'stopped',
        exitStatus: 'OK',
      ),
    ];
    for (final width in [320.0, 360.0, 412.0]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: ShellPage(key: ValueKey(width), controller: controller),
        ),
      );
      final destinations = find.byType(NavigationDestination);
      await tester.tap(destinations.at(1));
      await tester.pumpAndSettle();
      final name = find.text(guestName);
      await tester.scrollUntilVisible(
        name,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<Text>(name).maxLines, isNull);
      final tile = find.ancestor(of: name, matching: find.byType(ListTile));
      expect(tester.widget<ListTile>(tile).trailing, isNull);
      expect(
        find.descendant(of: tile, matching: find.byTooltip('Add to favorites')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(destinations.at(2));
      await tester.pumpAndSettle();
      final title = find.text('Start VM • 101');
      await tester.scrollUntilVisible(
        title,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<Text>(title).maxLines, isNull);
      expect(find.textContaining('UPID:'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'guest detail tabs and actions fit a narrow phone at 200 percent text scale',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'lab',
        name: 'Lab',
        endpoint: 'https://pve.local',
      );
      controller.inventory = Inventory.fromResources([
        {
          'type': 'qemu',
          'node': 'pve1',
          'vmid': 101,
          'name': 'A very long guest display name',
          'status': 'running',
        },
      ]);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: GuestPage(
            controller: controller,
            guest: controller.inventory!.guests.single,
            profileId: 'lab',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final sections = find.byKey(const Key('guest-sections-menu'));
      expect(sections.hitTestable(), findsOneWidget);
      await tester.tap(sections);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckedPopupMenuItem<int>>(
              find.byKey(const ValueKey('guest-section-0')),
            )
            .checked,
        isTrue,
      );
      final recovery = find.byKey(const ValueKey('guest-section-5'));
      await tester.ensureVisible(recovery);
      await tester.pumpAndSettle();
      await tester.tap(recovery);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guest-recovery-list')), findsOneWidget);
      await tester.tap(sections);
      await tester.pumpAndSettle();
      expect(
        tester.widget<CheckedPopupMenuItem<int>>(recovery).checked,
        isTrue,
      );
      final overview = find.byKey(const ValueKey('guest-section-0'));
      await tester.ensureVisible(overview);
      await tester.pumpAndSettle();
      await tester.tap(overview);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guest-overview-list')), findsOneWidget);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      final guard = tester.widget<Text>(
        find.text('No default network — actions are disabled.'),
      );
      expect(guard.maxLines, isNull);
      expect(guard.overflow, isNull);
      expect(tester.takeException(), isNull);
      for (final tab in [
        'Configuration',
        'Metrics',
        'I/O',
        'Recovery',
        'Overview',
      ]) {
        await tester.ensureVisible(find.text(tab));
        await tester.pumpAndSettle();
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: '$tab must not overflow',
        );
      }
    },
  );

  testWidgets(
    'insecure profiles retain contextual labels without persistent banners',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'lab',
        name: 'Lab',
        endpoint: 'https://pve.local:8006',
        allowInvalidCertificates: true,
      );
      await tester.pumpWidget(
        MaterialApp(home: ShellPage(controller: controller)),
      );
      expect(find.textContaining('TLS UNVERIFIED'), findsWidgets);
      final contextStrip = find.byKey(const Key('shell-connection-context'));
      for (final label in ['Lab', 'TLS UNVERIFIED']) {
        expect(
          find
              .descendant(of: contextStrip, matching: find.text(label))
              .hitTestable(),
          findsOneWidget,
        );
      }
      expect(
        find.text('INSECURE: certificate verification disabled.'),
        findsNothing,
      );
      await tester.tap(find.text('Guests'));
      await tester.pumpAndSettle();
      expect(
        find.text('INSECURE: certificate verification disabled.'),
        findsNothing,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: GuestPage(
            controller: controller,
            guest: const Guest(
              node: 'pve1',
              vmid: 101,
              kind: 'qemu',
              name: 'Web',
              status: 'running',
            ),
            profileId: 'lab',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      expect(
        find.text('INSECURE: certificate verification disabled.'),
        findsNothing,
      );
      controller.active = const ConnectionProfile(
        id: 'strict',
        name: 'Strict',
        endpoint: 'https://pve.local:8006',
      );
      await tester.pumpWidget(
        MaterialApp(home: ShellPage(controller: controller)),
      );
      expect(find.textContaining('TLS UNVERIFIED'), findsNothing);
    },
  );

  testWidgets(
    'guest I/O counters show totals and redact after a profile switch',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var now = DateTime.now();
      final controller = AppController(
        inventoryClock: () => now,
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'a',
        name: 'A',
        endpoint: 'https://a.example',
      );
      controller.inventory = Inventory.fromResources([
        {
          'type': 'qemu',
          'node': 'pve1',
          'vmid': 101,
          'name': 'Web',
          'status': 'running',
          'netin': 1048576,
          'netout': 0,
          'diskread': 1073741824,
        },
      ]);
      now = controller.inventory!.fetchedAt;
      await tester.pumpWidget(
        MaterialApp(
          home: GuestPage(
            controller: controller,
            guest: controller.inventory!.guests.single,
            profileId: 'a',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guest-io-tab')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Guest I/O counters'));
      await tester.pumpAndSettle();

      expect(find.text('Guest I/O counters'), findsOneWidget);
      expect(find.text('Network traffic'), findsOneWidget);
      expect(find.textContaining('Received: 1.0 MiB'), findsOneWidget);
      expect(find.textContaining('Sent: 0 B'), findsOneWidget);
      expect(find.textContaining('Read: 1.0 GiB'), findsOneWidget);
      expect(find.textContaining('Written: Not reported'), findsOneWidget);
      expect(find.textContaining('not live transfer rates'), findsOneWidget);

      expect(find.text('Latest reported counters'), findsOneWidget);
      controller.refreshing = true;
      controller.notifyListeners();
      await tester.pump();
      expect(find.text('Refreshing inventory'), findsOneWidget);
      expect(find.text('Sent: 0 B'), findsOneWidget);
      controller.refreshing = false;
      now = now.add(const Duration(minutes: 3));
      controller.notifyListeners();
      await tester.pump();
      expect(find.text('Last observed counters'), findsOneWidget);
      expect(find.text('Sent: 0 B'), findsOneWidget);
      expect(find.text('Written: Not reported'), findsOneWidget);

      controller.active = const ConnectionProfile(
        id: 'b',
        name: 'B',
        endpoint: 'https://b.example',
      );
      controller.notifyListeners();
      await tester.pump();
      expect(find.textContaining('Received: 1.0 MiB'), findsNothing);
      expect(find.textContaining('Read: 1.0 GiB'), findsNothing);
      expect(find.text('Web'), findsNothing);
      expect(find.textContaining('VMID 101'), findsNothing);
      expect(find.text('Guest unavailable'), findsOneWidget);
    },
  );

  testWidgets('guest confirmation redacts when same profile reconnects', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = _TaskInspectionController(
      ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    const profile = ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.active = profile;
    controller.inventory = Inventory.fromResources([
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': 'Confidential guest',
        'status': 'running',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: GuestPage(
          controller: controller,
          guest: controller.inventory!.guests.single,
          profileId: profile.id,
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final shutdownButton = find.byKey(const Key('guest-primary-action'));
    await tester.ensureVisible(shutdownButton);
    await tester.pumpAndSettle();
    await tester.tap(shutdownButton);
    await tester.pumpAndSettle();
    expect(find.text('Shut down Confidential guest?'), findsOneWidget);

    await controller.activate(profile);
    await tester.pumpAndSettle();
    expect(find.textContaining('Confidential guest'), findsNothing);
    expect(find.text('Connection changed'), findsOneWidget);
    expect(find.text('Confirm'), findsNothing);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('Guest unavailable'), findsOneWidget);
    expect(find.textContaining('Confidential guest'), findsNothing);
  });

  testWidgets('200 workloads stay browsable at large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final repository = ProfileRepository(
      await SharedPreferences.getInstance(),
      _EmptyVault(),
    );
    const profile = ConnectionProfile(
      id: 'scale-fixture',
      name: 'Sample lab',
      endpoint: 'https://scale.example',
    );
    await repository.save(
      profile,
      const ApiCredentials(tokenId: 'me@pve!test', secret: 'test'),
    );
    final controller = AppController(repository: repository);
    addTearDown(controller.dispose);
    controller.active = profile;

    Inventory inventory({bool rename = false, bool dropTag = false}) =>
        Inventory.fromResources([
          for (var i = 0; i < 4; i++)
            {'type': 'node', 'node': 'pve$i', 'status': 'online'},
          for (var i = 0; i < 200; i++)
            {
              'type': i.isEven ? 'qemu' : 'lxc',
              'node': 'pve${i % 4}',
              'vmid': 200 + i,
              'name': rename && i == 137
                  ? 'Renamed workload'
                  : 'Workload-${i.toString().padLeft(3, '0')}',
              'status': 'running',
              if (!(dropTag && i == 137))
                'tags': 'team-${i.toString().padLeft(3, '0')}',
              'pool': 'pool-${i % 16}',
            },
        ]);
    controller.inventory = inventory();

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    await _tapAndSettle(tester, find.byType(NavigationDestination).at(1));
    expect(find.text('200 workloads'), findsOneWidget);
    expect(find.text('Workload-199'), findsNothing); // Lazy list.
    final search = find.byKey(const Key('guest-search'));
    await tester.enterText(search, 'Workload-19');
    await tester.pumpAndSettle();
    expect(find.text('10 workloads'), findsOneWidget);
    await tester.enterText(search, '');
    await tester.pumpAndSettle();

    final filters = find.byKey(const Key('guest-filter-button'));
    final apply = find.byKey(const Key('guest-filter-apply'));
    final tagPicker = find.byKey(const Key('guest-filter-picker-tag'));
    final pickerSearch = find.byKey(const Key('guest-dimension-search'));
    await _tapAndSettle(tester, filters);
    await tester.ensureVisible(tagPicker);
    await _tapAndSettle(tester, tagPicker);
    expect(find.text('Choose tag'), findsOneWidget);
    expect(find.text('team-137'), findsNothing); // Lazy choices.
    await tester.enterText(pickerSearch, 'invalid');
    await tester.pumpAndSettle();
    expect(find.text('No matching choices'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('All tags'), findsOneWidget);

    await tester.ensureVisible(tagPicker);
    await _tapAndSettle(tester, tagPicker);
    await tester.enterText(pickerSearch, ' TEAM-137 ');
    await tester.pumpAndSettle();
    await _tapAndSettle(tester, find.text('team-137'));
    await _tapAndSettle(tester, apply);
    expect(find.text('1 workload'), findsOneWidget);
    // Refresh invalidates matched rows without clearing the selected filter.
    final updated = inventory(rename: true);
    controller.inventory = updated;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    final resized = find.text('Renamed workload');
    final guestScroll = find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(resized, 150, scrollable: guestScroll);
    await tester.pumpAndSettle();
    expect(resized.hitTestable(), findsOneWidget);
    expect(find.text('Workload-137'), findsNothing);

    controller.inventory = inventory(rename: true, dropTag: true);
    controller.notifyListeners();
    await tester.pumpAndSettle();
    final missingTag = find.text('Tag: team-137 (not visible)');
    await tester.scrollUntilVisible(missingTag, -150, scrollable: guestScroll);
    await tester.pumpAndSettle();
    expect(missingTag.hitTestable(), findsOneWidget);
    expect(find.text('0 workloads'), findsOneWidget);
    controller.inventory = updated;
    controller.notifyListeners();
    await tester.pumpAndSettle();

    // A favorite changes the existing snapshot's default order.
    await controller.setGuestFavorite(
      updated.guests.singleWhere((guest) => guest.vmid == 399),
      true,
      expectedProfileId: 'scale-fixture',
    );
    await tester.pumpAndSettle();
    final clear = find.byKey(const Key('guest-clear-filters'));
    await tester.scrollUntilVisible(clear, -150, scrollable: guestScroll);
    await _tapAndSettle(tester, clear);
    final favorite = find.text('Workload-199');
    await tester.scrollUntilVisible(favorite, 150, scrollable: guestScroll);
    expect(favorite.hitTestable(), findsOneWidget);

    await tester.scrollUntilVisible(filters, -150, scrollable: guestScroll);
    await _tapAndSettle(tester, filters);
    await tester.ensureVisible(tagPicker);
    await _tapAndSettle(tester, tagPicker);
    await tester.enterText(pickerSearch, 'team-137');
    await tester.pumpAndSettle();
    expect(find.text('team-137'), findsWidgets);
    controller.active = const ConnectionProfile(
      id: 'different-scale-fixture',
      name: 'Another lab',
      endpoint: 'https://other.example',
    );
    controller.inventory = Inventory.fromResources([]);
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('team-137'), findsNothing);
    expect(pickerSearch, findsNothing);
    expect(find.textContaining('Connection changed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest browse filters and sorting reset on profile switch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(
      repository: ProfileRepository(prefs, _EmptyVault()),
    );
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'a',
      name: 'A',
      endpoint: 'https://a.example',
    );
    controller.inventory = Inventory.fromResources([
      {
        'type': 'qemu',
        'vmid': 101,
        'node': 'pve1',
        'name': 'Alpha',
        'status': 'running',
      },
      {
        'type': 'lxc',
        'vmid': 102,
        'node': 'pve2',
        'name': 'Beta',
        'status': 'stopped',
      },
      {
        'type': 'qemu',
        'vmid': 103,
        'node': 'pve2',
        'name': 'Gamma',
        'status': 'running',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.tap(find.text('Guests'));
    await tester.pumpAndSettle();
    expect(find.text('3 workloads'), findsOneWidget);

    await tester.tap(find.byKey(const Key('guest-filter-button')));
    await tester.pumpAndSettle();
    await _tapAndSettle(tester, find.text('Containers'));
    await tester.ensureVisible(find.byKey(const Key('guest-filter-apply')));
    await tester.tap(find.byKey(const Key('guest-filter-apply')));
    await tester.pumpAndSettle();
    expect(find.text('1 workload'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);

    await tester.tap(find.byKey(const Key('guest-filter-button')));
    await tester.pumpAndSettle();
    await _tapAndSettle(tester, find.text('Any type'));
    await tester.ensureVisible(find.byKey(const Key('guest-filter-node-pve2')));
    await tester.tap(find.byKey(const Key('guest-filter-node-pve2')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('guest-filter-apply')));
    await tester.tap(find.byKey(const Key('guest-filter-apply')));
    await tester.pumpAndSettle();
    expect(find.text('2 workloads'), findsOneWidget);

    await tester.tap(find.byKey(const Key('guest-filter-button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('guest-filter-sort-vmid')));
    await tester.tap(find.byKey(const Key('guest-filter-sort-vmid')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('guest-filter-apply')));
    await tester.tap(find.byKey(const Key('guest-filter-apply')));
    await tester.pumpAndSettle();
    expect(find.text('Filters (2)'), findsOneWidget);

    await _tapAndSettle(tester, find.byKey(const Key('guest-filter-button')));
    await _tapAndSettle(
      tester,
      find.byKey(const Key('guest-filter-status-stopped')),
    );
    controller.active = const ConnectionProfile(
      id: 'b',
      name: 'B',
      endpoint: 'https://b.example',
    );
    controller.inventory = Inventory.fromResources([
      {
        'type': 'lxc',
        'vmid': 201,
        'node': 'other-node',
        'name': 'New profile workload',
        'status': 'running',
      },
    ]);
    controller.notifyListeners();
    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guest-filter-apply')), findsNothing);
    expect(find.textContaining('Connection changed'), findsOneWidget);
    await _tapAndSettle(tester, find.byKey(const Key('guest-filter-cancel')));
    expect(find.text('1 workload'), findsOneWidget);
    expect(find.text('New profile workload'), findsOneWidget);
    expect(find.text('Filters'), findsOneWidget);
    expect(find.text('Stopped'), findsNothing);
  });

  testWidgets('guest filters can be saved and restored as a named view', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _EmptyVault());
    const profile = ConnectionProfile(
      id: 'lab',
      name: 'Lab',
      endpoint: 'https://pve.local:8006',
    );
    await repo.save(
      profile,
      const ApiCredentials(tokenId: 'me@pve!test', secret: 'test'),
    );
    final controller = AppController(repository: repo);
    addTearDown(controller.dispose);
    controller.active = profile;
    controller.inventory = Inventory.fromResources([
      {
        'type': 'qemu',
        'vmid': 101,
        'node': 'pve1',
        'name': 'Alpha',
        'status': 'running',
        'tags': 'all;prod;web',
        'pool': 'team-a',
      },
      {
        'type': 'lxc',
        'vmid': 102,
        'node': 'pve2',
        'name': 'Beta',
        'status': 'stopped',
        'tags': 'dev;cache',
        'pool': 'team-a',
      },
      {
        'type': 'lxc',
        'vmid': 103,
        'node': 'pve2',
        'name': 'Gamma',
        'status': 'running',
        'tags': 'dev',
        'pool': 'team-b',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.tap(find.text('Guests'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'Beta');
    await _tapAndSettle(tester, find.byKey(const Key('guest-filter-button')));
    await _tapAndSettle(
      tester,
      find.byKey(const Key('guest-filter-status-stopped')),
    );
    await _tapAndSettle(tester, find.text('Containers'));
    expect(find.byKey(const Key('guest-filter-all-tag')), findsOneWidget);
    expect(find.byKey(const Key('guest-filter-tag-all')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('guest-filter-node-pve2')));
    await tester.tap(find.byKey(const Key('guest-filter-node-pve2')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('guest-filter-tag-dev')));
    await tester.tap(find.byKey(const Key('guest-filter-tag-dev')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('guest-filter-pool-team-a')),
    );
    await tester.tap(find.byKey(const Key('guest-filter-pool-team-a')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('guest-filter-sort-vmid')));
    await tester.tap(find.byKey(const Key('guest-filter-sort-vmid')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('guest-filter-apply')));
    await tester.tap(find.byKey(const Key('guest-filter-apply')));
    await tester.pumpAndSettle();
    expect(find.text('1 workload'), findsOneWidget);

    final viewsButton = find.byKey(const Key('guest-views-button'));
    await _tapAndSettle(tester, viewsButton);
    await _tapAndSettle(tester, find.text('Save current view'));
    await tester.enterText(find.byType(TextField).last, 'PVE2 stopped');
    await _tapAndSettle(tester, find.text('Save'));
    expect(find.text('View: PVE2 stopped'), findsOneWidget);
    final saved = repo.readGuestViews(profile.id).single;
    expect(saved.status, 'stopped');
    expect(saved.kind.name, 'lxc');
    expect(saved.node, 'pve2');
    expect(saved.tag, 'dev');
    expect(saved.pool, 'team-a');
    expect(saved.sort.name, 'vmid');

    await _tapAndSettle(tester, find.byKey(const Key('guest-clear-filters')));
    expect(find.text('3 workloads'), findsOneWidget);
    expect(find.text('View: PVE2 stopped'), findsNothing);

    await _tapAndSettle(tester, viewsButton);
    await _tapAndSettle(tester, find.text('PVE2 stopped'));
    expect(find.text('1 workload'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Beta'), findsOneWidget);
    expect(find.text('Filters (6)'), findsOneWidget);
    expect(find.text('Stopped'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('guest-search')))
          .controller
          ?.text,
      'Beta',
    );

    final filterButton = find.byKey(const Key('guest-filter-button'));
    await _tapAndSettle(tester, filterButton);
    await _tapAndSettle(tester, find.byKey(const Key('guest-filter-apply')));
    expect(find.text('View: PVE2 stopped'), findsOneWidget);
    await _tapAndSettle(tester, filterButton);
    await _tapAndSettle(tester, find.text('Reset'));
    await _tapAndSettle(tester, find.byKey(const Key('guest-filter-cancel')));
    expect(find.text('View: PVE2 stopped'), findsOneWidget);
    expect(find.text('Filters (6)'), findsOneWidget);

    final removeNode = find.byTooltip('Remove node refinement');
    await _tapAndSettle(tester, removeNode);
    expect(find.byKey(const ValueKey('guest-applied-node')), findsNothing);
    expect(find.text('View: PVE2 stopped'), findsNothing);
    expect(find.text('Filters (5)'), findsOneWidget);
    expect(repo.readGuestViews(profile.id).single.node, 'pve2');
    expect(find.text('Tag: dev'), findsOneWidget);
    await _tapAndSettle(tester, viewsButton);
    await _tapAndSettle(tester, find.text('PVE2 stopped'));
    expect(find.text('Node: pve2'), findsOneWidget);

    await _tapAndSettle(tester, viewsButton);
    final view = tester.widget<ListTile>(
      find.byKey(ValueKey('guest-saved-view-${saved.id}')),
    );
    expect(view.selected, isTrue);
    await _tapAndSettle(
      tester,
      find.byTooltip('Remove saved view PVE2 stopped'),
    );
    expect(find.text('Remove saved view?'), findsOneWidget);
    expect(repo.readGuestViews(profile.id), hasLength(1));
    await _tapAndSettle(tester, find.text('Remove view'));
    expect(repo.readGuestViews(profile.id), isEmpty);
    expect(find.text('View: PVE2 stopped'), findsNothing);
    expect(find.text('Filters (6)'), findsOneWidget);
  });

  testWidgets('replacing a saved view requires an explicit review', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final repo = ProfileRepository(
      await SharedPreferences.getInstance(),
      _EmptyVault(),
    );
    const profile = ConnectionProfile(
      id: 'fixture',
      name: 'Sample lab',
      endpoint: 'https://sample.example',
    );
    await repo.save(
      profile,
      const ApiCredentials(tokenId: 'test@pve!sample', secret: 'fixture'),
    );
    final previous = SavedGuestView.create(
      name: 'Media',
      search: 'before',
      tag: 'old',
    );
    await repo.saveGuestView(profile.id, previous);
    final controller = AppController(repository: repo);
    addTearDown(controller.dispose);
    controller.active = profile;
    controller.guestSavedViews = repo.readGuestViews(profile.id);
    controller.inventory = Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'status': 'online'},
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 100,
        'name': 'After',
        'status': 'running',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: ShellPage(controller: controller),
      ),
    );
    await _tapAndSettle(tester, find.byType(NavigationDestination).at(1));
    await tester.enterText(find.byKey(const Key('guest-search')), 'After');
    await tester.pumpAndSettle();

    Future<void> reviewReplacement() async {
      await _tapAndSettle(tester, find.byKey(const Key('guest-views-button')));
      expect(find.textContaining('Tag: old'), findsOneWidget);
      await _tapAndSettle(tester, find.text('Save current view'));
      await tester.enterText(find.byType(TextField).last, 'media');
      expect(find.text('Filters to save'), findsOneWidget);
      expect(find.textContaining('Search: After'), findsOneWidget);
      await _tapAndSettle(tester, find.text('Save'));
      expect(find.text('Replace saved view?'), findsOneWidget);
      expect(repo.readGuestViews(profile.id).single.search, 'before');
    }

    await reviewReplacement();
    await _tapAndSettle(tester, find.text('Cancel'));
    expect(repo.readGuestViews(profile.id).single.id, previous.id);
    expect(repo.readGuestViews(profile.id).single.search, 'before');
    await reviewReplacement();
    await _tapAndSettle(tester, find.text('Replace view'));
    final replaced = repo.readGuestViews(profile.id).single;
    expect(replaced.id, previous.id);
    expect(replaced.search, 'After');
    expect(replaced.tag, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'saved guest view search only filters names in the picker at large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _EmptyVault());
      const profile = ConnectionProfile(
        id: 'fixture-one',
        name: 'Main fixture',
        endpoint: 'https://main.example',
      );
      const other = ConnectionProfile(
        id: 'fixture-two',
        name: 'Other fixture',
        endpoint: 'https://other.example',
      );
      for (final connection in [profile, other]) {
        await repo.save(
          connection,
          const ApiCredentials(tokenId: 'test@pve!fixture', secret: 'fixture'),
        );
      }
      final running = SavedGuestView.create(
        name: 'Evening checks',
        search: 'Alpha',
        status: 'running',
      );
      final stopped = SavedGuestView.create(
        name: 'Night checks',
        status: 'stopped',
        tag: 'diagnostics',
      );
      await repo.saveGuestView(profile.id, running);
      await repo.saveGuestView(profile.id, stopped);
      await repo.saveGuestView(
        other.id,
        SavedGuestView.create(name: 'Evening other'),
      );
      var gatewayCalls = 0;
      final controller = AppController(
        repository: repo,
        gatewayFactory: (_, _) {
          gatewayCalls++;
          throw StateError('The saved-view picker must not connect.');
        },
      );
      addTearDown(controller.dispose);
      controller.active = profile;
      controller.guestSavedViews = repo.readGuestViews(profile.id);
      controller.inventory = Inventory.fromResources([
        {
          'type': 'qemu',
          'node': 'pve1',
          'vmid': 100,
          'name': 'Alpha',
          'status': 'running',
        },
        {
          'type': 'lxc',
          'node': 'pve1',
          'vmid': 101,
          'name': 'Beta',
          'status': 'stopped',
        },
      ]);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: virthelmTheme(Brightness.light),
          highContrastTheme: virthelmTheme(
            Brightness.light,
            highContrast: true,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2), highContrast: true),
            child: child!,
          ),
          home: ListenableBuilder(
            listenable: controller,
            builder: (_, _) => ShellPage(controller: controller),
          ),
        ),
      );

      await _tapAndSettle(tester, find.byType(NavigationDestination).at(1));
      final guestSearch = find.byKey(const Key('guest-search'));
      await tester.enterText(guestSearch, 'Beta');
      await tester.pumpAndSettle();

      final open = find.byKey(const Key('guest-views-button'));
      final search = find.byKey(const Key('guest-saved-view-search'));
      final clear = find.byTooltip('Clear saved view search');
      final savedRunning = find.byKey(
        ValueKey('guest-saved-view-${running.id}'),
      );
      final savedStopped = find.byKey(
        ValueKey('guest-saved-view-${stopped.id}'),
      );

      await _tapAndSettle(tester, open);
      expect(savedRunning, findsOneWidget);
      expect(savedStopped, findsOneWidget);
      expect(find.text('Evening other'), findsNothing);
      expect(search, findsOneWidget);
      final input = tester.widget<TextField>(search);
      expect(input.autocorrect, isFalse);
      expect(input.enableSuggestions, isFalse);
      expect(input.enableIMEPersonalizedLearning, isFalse);
      final oldStoppedTap = tester.widget<ListTile>(savedStopped).onTap!;
      final oldRemove =
          (tester.widget<ListTile>(savedStopped).trailing! as IconButton)
              .onPressed!;
      await tester.enterText(search, '  EvEnInG  ');
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(find.text('1 of 2 saved views'), findsOneWidget);
      expect(savedRunning, findsOneWidget);
      expect(savedStopped, findsNothing);
      expect(find.text('Evening other'), findsNothing);
      await tester.ensureVisible(search);
      await tester.pumpAndSettle();
      expect(search.hitTestable(), findsOneWidget);
      expect(clear.hitTestable(), findsOneWidget);
      oldStoppedTap();
      oldRemove();
      await tester.pumpAndSettle();
      expect(find.text('Saved guest views'), findsOneWidget);
      expect(find.text('Remove saved view?'), findsNothing);
      final staleClear =
          (tester.widget<TextField>(search).decoration!.suffixIcon!
                  as IconButton)
              .onPressed!;

      await tester.enterText(search, 'diagnostics');
      await tester.pumpAndSettle();
      staleClear();
      await tester.pumpAndSettle();
      expect(find.text('No saved view names match.'), findsOneWidget);
      expect(find.text('0 of 2 saved views'), findsOneWidget);
      expect(savedStopped, findsNothing);
      final save = find.text('Save current view');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
      await _tapAndSettle(tester, clear);
      expect(savedRunning, findsOneWidget);
      expect(savedStopped, findsOneWidget);

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(guestSearch).controller?.text, 'Beta');
      expect(find.widgetWithText(ListTile, 'Beta'), findsOneWidget);
      await _tapAndSettle(tester, open);
      await tester.enterText(search, 'evening');
      await _tapAndSettle(tester, savedRunning);
      expect(tester.widget<TextField>(guestSearch).controller?.text, 'Alpha');
      expect(find.text('View: Evening checks'), findsOneWidget);
      expect(find.text('1 workload'), findsOneWidget);
      final alpha = find.widgetWithText(ListTile, 'Alpha');
      await tester.scrollUntilVisible(
        alpha,
        120,
        scrollable: find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(alpha.hitTestable(), findsOneWidget);
      await _tapAndSettle(tester, open);
      expect(tester.widget<TextField>(search).controller?.text, isEmpty);
      expect(tester.widget<ListTile>(savedRunning).selected, isTrue);
      expect(savedStopped, findsOneWidget);
      final settledTap = tester.widget<ListTile>(savedRunning).onTap!;

      unawaited(
        showDialog<void>(
          context: navigator.currentContext!,
          builder: (_) => const AlertDialog(title: Text('Covering dialog')),
        ),
      );
      await tester.pumpAndSettle();
      settledTap();
      await tester.pumpAndSettle();
      expect(find.text('Covering dialog'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      controller.active = other;
      controller.guestSavedViews = repo.readGuestViews(other.id);
      controller.notifyListeners();
      settledTap();
      await tester.pumpAndSettle();
      expect(
        find.text('The connection changed. Reopen saved views.'),
        findsOneWidget,
      );
      expect(find.text('Evening other'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tapAndSettle(tester, open);
      expect(find.text('Evening other'), findsOneWidget);
      expect(savedRunning, findsNothing);
      expect(repo.readGuestViews(profile.id).map((view) => view.id), [
        running.id,
        stopped.id,
      ]);
      expect(gatewayCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('saved profiles without an active selection show chooser', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repository = ProfileRepository(prefs, _EmptyVault());
    const profile = ConnectionProfile(
      id: 'lab',
      name: 'Home Lab',
      endpoint: 'https://pve.local:8006',
      lastServerVersion: '9.2.4',
    );
    await repository.save(
      profile,
      const ApiCredentials(tokenId: 'me@pve!test', secret: 'test-secret'),
    );
    await repository.setActive(null);

    _useDisabledAndroidAppLock();
    await tester.pumpWidget(VirtHelmApp(repository: repository));
    await tester.pumpAndSettle();

    expect(find.byType(ConnectionsPage), findsOneWidget);
    expect(find.text('Choose connection'), findsOneWidget);
    expect(find.text('Choose where to connect'), findsOneWidget);
    expect(find.text('Home Lab'), findsOneWidget);
    expect(find.byKey(const ValueKey('connection-use-lab')), findsOneWidget);
  });

  testWidgets('app applies persisted theme before connection setup', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repository = ProfileRepository(prefs, _EmptyVault());
    await repository.setThemePreference(AppThemePreference.dark);
    _useDisabledAndroidAppLock();
    await tester.pumpWidget(VirtHelmApp(repository: repository));
    await tester.pumpAndSettle();

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });

  testWidgets('app applies AMOLED, contrast and reduced motion before setup', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repository = ProfileRepository(prefs, _EmptyVault());
    await repository.setThemePreference(AppThemePreference.amoled);
    await repository.setHighContrast(true);
    await repository.setReduceMotion(true);

    _useDisabledAndroidAppLock();
    await tester.pumpWidget(VirtHelmApp(repository: repository));
    await tester.pumpAndSettle();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);
    expect(app.darkTheme?.scaffoldBackgroundColor, Colors.black);
    expect(app.themeAnimationDuration, Duration.zero);
    expect(
      MediaQuery.of(tester.element(find.byType(ConnectPage))).disableAnimations,
      isTrue,
    );
  });

  testWidgets('local settings persist and hide optional node metrics', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repository = ProfileRepository(prefs, _EmptyVault());
    final controller = AppController(repository: repository);
    addTearDown(controller.dispose);
    controller.active = const ConnectionProfile(
      id: 'lab',
      name: 'Lab',
      endpoint: 'https://pve.local:8006',
    );
    controller.inventory = Inventory.fromResources([
      {
        'type': 'node',
        'node': 'pve1',
        'status': 'online',
        'cpu': 0.1,
        'mem': 1024,
        'uptime': 3600,
      },
    ]);

    await tester.pumpWidget(
      MaterialApp(home: ShellPage(controller: controller)),
    );
    await tester.scrollUntilVisible(
      find.text('pve1'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('CPU 10.0%'), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Appearance & accessibility'), findsOneWidget);
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('settings-open-appearance')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('theme-preference')));
    await tester.tap(find.byKey(const Key('theme-preference')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark').last);
    await tester.pumpAndSettle();
    expect(repository.themePreference, AppThemePreference.dark);

    await tester.ensureVisible(
      find.byKey(const Key('high-contrast-preference')),
    );
    await tester.tap(find.byKey(const Key('high-contrast-preference')));
    await tester.pumpAndSettle();
    expect(repository.highContrast, isTrue);

    await tester.ensureVisible(
      find.byKey(const Key('reduce-motion-preference')),
    );
    await tester.tap(find.byKey(const Key('reduce-motion-preference')));
    await tester.pumpAndSettle();
    expect(repository.reduceMotion, isTrue);
    await tester.tap(find.byTooltip('Back to Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Dark'), findsOneWidget);
    await _tapVisible(tester, find.byKey(const ValueKey('settings-open-home')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('refresh-preference')));
    await tester.tap(find.byKey(const Key('refresh-preference')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every minute').last);
    await tester.pumpAndSettle();
    expect(
      repository.autoRefreshPreference,
      AutoRefreshPreference.every60Seconds,
    );

    await tester.ensureVisible(
      find.byKey(const Key('node-metrics-preference')),
    );
    await tester.tap(find.byKey(const Key('node-metrics-preference')));
    await tester.pumpAndSettle();
    expect(repository.showNodeMetrics, isFalse);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CPU 10.0%'), findsNothing);
    expect(find.text('pve1'), findsOneWidget);
  });

  testWidgets('Home labels cached counts without exposing a guest list', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'cached-lab',
        name: 'Lab',
        endpoint: 'https://pve.local:8006',
      );
      controller.cachedOverview = OfflineOverview(
        fetchedAt: DateTime.now().subtract(const Duration(hours: 1)),
        totalNodes: 2,
        onlineNodes: 1,
        totalGuests: 12,
        runningGuests: 8,
        stoppedGuests: 4,
      );
      controller.message = 'Network unavailable to the server.';
      await tester.pumpWidget(
        MaterialApp(home: ShellPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('CACHED COUNTS'), findsOneWidget);
      expect(find.textContaining('Last-known counts only'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.bySemanticsLabel('Nodes online: 1 / 2'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Nodes online: 1 / 2'), findsOneWidget);
      expect(find.bySemanticsLabel('Guests total: 12'), findsOneWidget);
      expect(find.bySemanticsLabel('Running: 8'), findsOneWidget);
      expect(find.bySemanticsLabel('Stopped: 4'), findsOneWidget);
      await tester.tap(find.text('Guests'));
      await tester.pumpAndSettle();
      expect(find.text('No live data'), findsOneWidget);
      expect(find.text('Web'), findsNothing);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'Android offline signal shows a scoped status, not a TLS banner',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppController(
        repository: ProfileRepository(prefs, _EmptyVault()),
      );
      addTearDown(controller.dispose);
      controller.active = const ConnectionProfile(
        id: 'lab',
        name: 'Lab',
        endpoint: 'https://pve.local:8006',
        allowInvalidCertificates: true,
      );
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpWidget(
        MaterialApp(home: ShellPage(controller: controller)),
      );
      expect(
        find.byKey(const Key('device-network-unavailable')),
        findsOneWidget,
      );
      expect(find.textContaining('TLS UNVERIFIED'), findsWidgets);
      expect(
        find.text('INSECURE: certificate verification disabled.'),
        findsNothing,
      );
      controller.setDeviceNetworkState(DeviceNetworkState.unknown);
      await tester.pumpWidget(
        MaterialApp(home: ShellPage(controller: controller)),
      );
      expect(find.byKey(const Key('device-network-unavailable')), findsNothing);
    },
  );
}
