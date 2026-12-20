import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/alert_rules.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/app_preferences.dart';
import 'package:virthelm/core/ceph_inventory.dart';
import 'package:virthelm/core/ceph_status.dart';
import 'package:virthelm/core/cluster_status.dart';
import 'package:virthelm/core/replication_configuration.dart';
import 'package:virthelm/core/datacenter_firewall.dart';
import 'package:virthelm/core/ha_status.dart';
import 'package:virthelm/core/connection_audit.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/guest_backup_overview.dart';
import 'package:virthelm/core/guest_saved_view.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_certificates.dart';
import 'package:virthelm/core/node_clock.dart';
import 'package:virthelm/core/node_disks.dart';
import 'package:virthelm/core/node_firewall.dart';
import 'package:virthelm/core/firewall_rules.dart';
import 'package:virthelm/core/node_interfaces.dart';
import 'package:virthelm/core/node_services.dart';
import 'package:virthelm/core/node_versions.dart';
import 'package:virthelm/core/offline_overview.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/core/sdn_inventory.dart';
import 'package:virthelm/core/storage_content.dart';
import 'package:virthelm/core/zfs_pools.dart';
import 'package:virthelm/ui/node_page.dart';
import 'package:virthelm/ui/cluster_status_page.dart';
import 'package:virthelm/ui/connections_page.dart';
import 'package:virthelm/ui/connection_audit_page.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/storage_page.dart';

import 'support/recovery_navigation.dart';

class _Vault implements CredentialVault {
  final Map<String, ApiCredentials> values = {};
  int storeCalls = 0;

  @override
  Future<void> store(String id, ApiCredentials creds) async {
    storeCalls++;
    values[id] = creds;
  }

  @override
  Future<ApiCredentials?> retrieve(String id) async => values[id];
  @override
  Future<void> remove(String id) async {
    values.remove(id);
  }
}

class _PausedVault extends _Vault {
  final removeGate = Completer<void>();

  @override
  Future<void> remove(String id) async {
    await removeGate.future;
    await super.remove(id);
  }
}

class _PausedStoreVault extends _Vault {
  final started = Completer<void>();
  final gate = Completer<void>();

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    if (!started.isCompleted) started.complete();
    await gate.future;
    await super.store(id, credentials);
  }
}

class _FailingStoreVault extends _Vault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    await super.store(id, credentials);
    throw StateError('Failed after write');
  }
}

class _FailNextStoreVault extends _Vault {
  bool failNextStore = false;

  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    await super.store(id, credentials);
    if (failNextStore) {
      failNextStore = false;
      throw StateError('Failed after replacement write');
    }
  }
}

class _PausedOfflineRepository extends ProfileRepository {
  _PausedOfflineRepository(super.prefs, super.vault);

  final countsSaved = Completer<void>();
  final resume = Completer<void>();
  bool pause = false;

  @override
  Future<void> saveOfflineOverview(
    String profileId,
    OfflineOverview summary, {
    bool Function()? canWrite,
  }) async {
    await super.saveOfflineOverview(profileId, summary, canWrite: canWrite);
    if (!pause) return;
    pause = false;
    countsSaved.complete();
    await resume.future;
  }
}

class _BackupScanGateway extends _Gateway {
  final checked = <String>[];
  FutureOr<GuestBackupArchiveInventory> Function(Guest, String)? respond;

  @override
  Future<GuestBackupArchiveInventory> guestBackupArchives(
    Guest guest,
    String storage,
  ) async {
    checked.add(storage);
    final response = respond;
    if (response != null) return response(guest, storage);
    return GuestBackupArchiveInventory(storage: storage, archives: []);
  }
}

class _ReadAccessGateway extends _BackupScanGateway {
  final paths = <String>[];
  FutureOr<GuestPermissionSnapshot> Function(String)? audit;

  @override
  Future<GuestPermissionSnapshot> permissionsForPath(
    String path, {
    bool retryRead = true,
  }) async {
    paths.add(path);
    final respond = audit;
    if (respond != null) return respond(path);
    return const GuestPermissionSnapshot(privileges: {'Sys.Audit'});
  }
}

class _ClusterObservationGateway extends _BackupScanGateway
    implements ClusterStatusGateway {
  int reads = 0;
  late FutureOr<ClusterStatusObservation> Function() statusReader;

  @override
  Future<ClusterStatusObservation> clusterStatus() async {
    reads++;
    return statusReader();
  }
}

class _ReplicationGateway extends _ClusterObservationGateway
    implements ReplicationConfigurationGateway {
  int replicationReads = 0;
  late FutureOr<ReplicationConfiguration> Function() reader;
  @override
  Future<ReplicationConfiguration> replicationConfiguration() async {
    replicationReads++;
    return reader();
  }
}

class _HaObservationGateway extends _ClusterObservationGateway
    implements HaStatusGateway {
  int haReads = 0;
  late FutureOr<HaStatusObservation> Function() haReader;

  @override
  Future<HaStatusObservation> haStatus() async {
    haReads++;
    return haReader();
  }
}

class _SequencedHaGateway extends _HaObservationGateway {
  final pendingInventories = <Completer<Inventory>>[];
  bool hold = false;
  @override
  Future<Inventory> inventory() {
    if (!hold) return super.inventory();
    final pending = Completer<Inventory>();
    pendingInventories.add(pending);
    return pending.future;
  }
}

class _CephObservationGateway extends _ClusterObservationGateway
    implements CephStatusGateway {
  int cephReads = 0;
  late FutureOr<CephStatusObservation> Function() cephReader;

  @override
  Future<CephStatusObservation> cephStatus() async {
    cephReads++;
    return cephReader();
  }
}

class _SdnObservationGateway extends _ClusterObservationGateway
    implements SdnInventoryGateway {
  final sdnReads = <SdnListKind>[];
  final sdnModes = <SdnViewMode>[];
  late FutureOr<SdnInventoryList> Function(SdnListKind) sdnReader;

  @override
  Future<SdnInventoryList> sdnInventoryList(
    SdnListKind kind, {
    SdnViewMode mode = SdnViewMode.running,
  }) async {
    sdnReads.add(kind);
    sdnModes.add(mode);
    return sdnReader(kind);
  }
}

class _CephInventoryGateway extends _BackupScanGateway
    implements CephInventoryGateway {
  final reads = <(String, CephInventoryKind)>[];
  final firstPools = Completer<CephInventory<CephPool>>();
  final secondOsds = Completer<CephInventory<CephOsd>>();

  @override
  Future<CephInventory<CephPool>> cephPools(String node) async {
    reads.add((node, CephInventoryKind.pools));
    if (reads.length == 1) return firstPools.future;
    throw const PveFailure('Fixture denial', status: 403);
  }

  @override
  Future<CephInventory<CephOsd>> cephOsds(String node) async {
    reads.add((node, CephInventoryKind.osds));
    if (reads.length == 4) {
      return CephInventory.readOsds(
        List.filled(CephInventory.maxTreeEntries + 1, null),
      );
    }
    if (reads.length > 4) return secondOsds.future;
    return CephInventory.readOsds([
      {'id': 6, 'type': 'osd', 'status': 'down', 'in': 1},
    ]);
  }
}

class _StorageContentGateway extends _BackupScanGateway
    implements StorageContentGateway {
  final reads = <(String, String, StorageContentKind)>[];
  final lateIso = Completer<StorageContent>();
  bool denyContainer = false;

  @override
  Future<StorageContent> storageContent(
    StoragePool storage,
    StorageContentKind kind,
  ) async {
    reads.add((storage.node, storage.id, kind));
    if (kind == StorageContentKind.iso) return lateIso.future;
    if (kind == StorageContentKind.container && denyContainer) {
      throw const PveFailure('Fixture denial', status: 403);
    }
    return StorageContent.fromRows(
      [
        if (kind == StorageContentKind.template) ...[
          {'volid': '${storage.id}:vztmpl/container.tar.zst', 'size': 1024},
          {'volid': '${storage.id}:vztmpl/other-template.tar.zst'},
          {'volid': 'wrong-pool:vztmpl/never-visible.tar.zst'},
        ],
        if (kind == StorageContentKind.container) ...[
          {'volid': '${storage.id}:subvol-101-disk-0', 'size': 2048},
          {'volid': '${storage.id}:subvol-202-disk-1'},
        ],
      ],
      storage: storage.id,
      kind: kind,
    );
  }
}

class _NodeFirewallGateway extends _BackupScanGateway
    implements NodeFirewallGateway {
  final firewallReads = <String>[];
  final lateFirewall = Completer<NodeFirewall>();

  @override
  Future<NodeFirewall> nodeFirewall(String node) async {
    firewallReads.add(node);
    if (firewallReads.length == 1) {
      return NodeFirewall.fromOptions({'enable': true, 'ndp': 'invalid'});
    }
    if (firewallReads.length == 2) {
      throw const PveFailure('not allowed', status: 403);
    }
    return lateFirewall.future;
  }
}

class _NodeFirewallRulesGateway extends _NodeFirewallGateway
    implements NodeFirewallRulesGateway {
  final rulesReads = <String>[];
  final pendingRules = Completer<FirewallRules>();

  @override
  Future<FirewallRules> nodeFirewallRules(String node) async {
    rulesReads.add(node);
    switch (rulesReads.length) {
      case 1:
        return FirewallRules.fromRows([
          {'pos': 0, 'type': 'in', 'action': 'DROP', 'enable': 1},
          {'pos': 'bad'},
        ]);
      case 2:
        throw const PveFailure('raw denial must stay private', status: 403);
      default:
        return pendingRules.future;
    }
  }
}

class _DatacenterFirewallRulesGateway extends _NodeFirewallRulesGateway
    implements DatacenterFirewallRulesGateway {
  int clusterRuleReads = 0;
  final pendingClusterRules = Completer<FirewallRules>();

  @override
  Future<FirewallRules> datacenterFirewallRules() async {
    switch (++clusterRuleReads) {
      case 1:
        return FirewallRules.fromRows([
          {'pos': 0, 'type': 'out', 'action': 'ACCEPT', 'enable': 1},
        ]);
      case 2:
        throw const PveFailure('fixture raw datacenter denial', status: 403);
      default:
        return pendingClusterRules.future;
    }
  }
}

class _DatacenterFirewallGateway extends _NodeFirewallGateway
    implements DatacenterFirewallGateway {
  int datacenterReads = 0;
  final first = Completer<DatacenterFirewall>();
  final last = Completer<DatacenterFirewall>();

  @override
  Future<DatacenterFirewall> datacenterFirewall() async {
    switch (++datacenterReads) {
      case 1:
        return first.future;
      case 2:
        throw const PveFailure('fixture permission denial', status: 403);
      default:
        return last.future;
    }
  }
}

class _NodeClockGateway extends _BackupScanGateway implements NodeClockGateway {
  final reads = <String>[];
  final lateReading = Completer<NodeClock>();

  @override
  Future<NodeClock> nodeClock(String node) async {
    reads.add(node);
    return switch (reads.length) {
      1 => NodeClock.fromApi({
        'time': 1760000000,
        'localtime': 1760019800,
        'timezone': 'Asia/Kolkata',
      }),
      2 => throw const PveFailure('Fixture access denied.', status: 403),
      _ => lateReading.future,
    };
  }
}

class _NodeVersionsGateway extends _BackupScanGateway
    implements NodeVersionsGateway {
  final reads = <String>[];
  final lateVersions = Completer<NodeVersions>();

  @override
  Future<NodeVersions> nodeVersions(String node) async {
    reads.add(node);
    if (reads.length == 1) {
      return NodeVersions.fromRows([
        {
          'Package': 'pve-manager',
          'CurrentState': 'Installed',
          'OldVersion': '8.4.22',
          'Version': '9.2.26',
          'ManagerVersion': 'pve-manager/8.4.21/fixture',
        },
      ]);
    }
    if (reads.length == 2) {
      return NodeVersions.fromRows(
        List.generate(
          NodeVersions.maxScanRows + 1,
          (i) => {'Package': 'synthetic-$i', 'CurrentState': 'Installed'},
        ),
      );
    }
    return lateVersions.future;
  }
}

class _NodeInterfacesGateway extends _BackupScanGateway
    implements NodeInterfacesGateway {
  final reads = <String>[];
  final lateInterfaces = Completer<NodeInterfaces>();

  @override
  Future<NodeInterfaces> nodeInterfaces(String node) async {
    reads.add(node);
    if (reads.length == 1) {
      return NodeInterfaces.fromRows([
        {'iface': 'vmbr0', 'type': 'bridge', 'active': true, 'autostart': true},
      ], changes: NodeNetworkChanges.pending);
    }
    return lateInterfaces.future;
  }
}

class _NodeDisksGateway extends _BackupScanGateway implements NodeDisksGateway {
  final reads = <String>[];
  final lateDisks = Completer<NodeDisks>();

  @override
  Future<NodeDisks> nodeDisks(String node) async {
    reads.add(node);
    if (reads.length == 1) {
      return NodeDisks.fromRows([
        {
          'devpath': '/dev/sdb',
          'size': 1073741824,
          'used': 'LVM',
          'type': 'hdd',
          'rpm': '7200',
        },
        {
          'devpath': '/dev/nvme0n1',
          'type': 'nvme',
          'used': 'ZFS',
          'health': 'FAILED',
        },
      ]);
    }
    return lateDisks.future;
  }
}

class _NodeCertificatesGateway extends _BackupScanGateway
    implements NodeCertificatesGateway {
  final reads = <String>[];
  final lateCertificates = Completer<NodeCertificates>();

  @override
  Future<NodeCertificates> nodeCertificates(String node) async {
    reads.add(node);
    if (reads.length == 1) {
      return NodeCertificates.fromRows([
        {'filename': 'pve-ssl.pem', 'notafter': 1800000000},
      ]);
    }
    return lateCertificates.future;
  }
}

class _NodeServicesGateway extends _BackupScanGateway
    implements NodeServicesGateway {
  final serviceReads = <String>[];
  final lateServices = Completer<NodeServices>();

  @override
  Future<NodeServices> nodeServices(String node) async {
    serviceReads.add(node);
    return switch (serviceReads.length) {
      1 => NodeServices.fromRows([
        {
          'service': 'pveproxy',
          'active-state': 'failed',
          'unit-state': 'enabled',
        },
        {'service': 'pvestatd', 'active-state': 'active', 'state': 'running'},
      ]),
      2 => throw const PveFailure('Synthetic denial', status: 403),
      3 => NodeServices.fromRows(
        List.generate(
          NodeServices.maxScanRows + 1,
          (i) => {'service': 'unit-$i'},
        ),
      ),
      _ => lateServices.future,
    };
  }
}

class _ZfsObservationGateway extends _BackupScanGateway
    implements ZfsPoolGateway {
  final zfsReads = <String>[];
  late FutureOr<ZfsPoolList> Function() zfsReader;

  @override
  Future<ZfsPoolList> zfsPools(String node) async {
    zfsReads.add(node);
    return zfsReader();
  }
}

StoragePool _backupScanStorage(
  String id, {
  String node = 'pve1',
  bool? active = true,
  bool enabled = true,
}) => StoragePool(
  node: node,
  id: id,
  type: 'dir',
  enabled: enabled,
  active: active,
  contentTypes: const ['backup'],
);

GuestBackupArchive _comparisonArchive(
  Guest guest,
  String storage,
  DateTime? time, {
  String name = 'fixture',
}) => GuestBackupArchive(
  node: guest.node,
  kind: guest.kind,
  vmid: guest.vmid,
  storage: storage,
  volid: '$storage:backup/$name',
  createdAt: time,
);

Future<AppController> _backupScanController(
  _BackupScanGateway gateway, {
  DateTime Function()? inventoryClock,
}) async {
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  await repo.save(
    const ConnectionProfile(
      id: 'scan-lab',
      name: 'Scan lab',
      endpoint: 'https://scan.example:8006',
    ),
    const ApiCredentials(tokenId: 'audit@pve!test', secret: 'synthetic'),
  );
  final controller = AppController(
    repository: repo,
    inventoryClock: inventoryClock,
    gatewayFactory: (profile, credentials) => gateway,
  );
  addTearDown(controller.dispose);
  await controller.initialize();
  return controller;
}

GuestBackupScanScope _scanScope(AppController controller) =>
    controller.guestBackupScanScope(
      profileId: controller.active!.id,
      generation: controller.connectionGeneration,
      guest: controller.inventory!.guests.single,
    )!;

Future<Finder> _backupComparisonEntry(
  WidgetTester tester,
  AppController controller,
) async {
  tester.view.physicalSize = const Size(320, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      ),
      home: GuestPage(
        controller: controller,
        guest: controller.inventory!.guests.single,
        profileId: controller.active!.id,
        generation: controller.connectionGeneration,
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('guest-sections-menu')));
  await tester.pumpAndSettle();
  final recovery = find.byKey(const ValueKey('guest-section-5'));
  await tester.ensureVisible(recovery);
  await tester.tap(recovery);
  await tester.pumpAndSettle();
  await selectRecoverySection(tester, 'evidence');
  final compare = find.byKey(const Key('compare-guest-backup-storage'));
  final scrollable = find.descendant(
    of: find.byKey(const Key('guest-recovery-list')),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(
    compare.hitTestable(),
    150,
    scrollable: scrollable.first,
  );
  return compare;
}

class _Gateway
    implements
        PveGateway,
        GuestPermissionGateway,
        GuestBackupGateway,
        GuestSnapshotCreateGateway,
        GuestSnapshotMutationGateway,
        GuestCloneGateway,
        GuestMigrationGateway,
        GuestDeleteGateway,
        GuestCreateGateway,
        LxcCreateGateway {
  int submissions = 0;
  int inventoryCalls = 0;
  int taskStatusCalls = 0;
  int taskLogCalls = 0;
  final List<int> taskLogStarts = [];
  int guestSnapshotCalls = 0;
  int guestStatusCalls = 0;
  PveFailure? guestStatusFailure;
  Completer<GuestSnapshotInventory>? guestSnapshotGate;
  PveFailure? guestSnapshotFailure;
  GuestSnapshotInventory guestSnapshotResult = const GuestSnapshotInventory(
    snapshots: [
      GuestSnapshot(name: 'current'),
      GuestSnapshot(name: 'before-upgrade'),
    ],
  );
  int snapshotCreateSubmissions = 0;
  Guest? lastSnapshotGuest;
  GuestSnapshotCreateRequest? lastSnapshotRequest;
  PveFailure? snapshotCreateFailure;
  Completer<String>? snapshotCreateGate;
  int snapshotDeleteSubmissions = 0;
  int snapshotRollbackSubmissions = 0;
  Guest? lastSnapshotMutationGuest;
  GuestSnapshot? lastSnapshotMutation;
  PveFailure? snapshotMutationFailure;
  Completer<String>? snapshotMutationGate;
  int backupStorageCalls = 0;
  List<String> backupStorageResult = const ['backup'];
  PveFailure? backupStorageFailure;
  int backupArchiveCalls = 0;
  Guest? lastBackupArchiveGuest;
  String? lastBackupArchiveStorage;
  PveFailure? backupArchiveFailure;
  Completer<GuestBackupArchiveInventory>? backupArchiveGate;
  GuestBackupArchiveInventory backupArchiveResult =
      const GuestBackupArchiveInventory(
        storage: 'backup',
        archives: [
          GuestBackupArchive(
            node: 'pve1',
            storage: 'backup',
            volid: 'backup:backup/vzdump-qemu-101-2026_11_11-10_00_00.vma.zst',
            kind: 'qemu',
            vmid: 101,
            sizeBytes: 1024,
          ),
        ],
      );
  int backupSubmissions = 0;
  Guest? lastBackupGuest;
  GuestBackupRequest? lastBackupRequest;
  PveFailure? backupSubmissionFailure;
  Completer<String>? backupGate;
  final List<String> permissionPaths = [];
  int guestConfigurationCalls = 0;
  Completer<GuestConfiguration>? guestConfigurationGate;
  PveFailure? guestConfigurationFailure;
  GuestConfiguration guestConfigurationResult = GuestConfiguration.fromApi({
    'cores': 4,
    'memory': 4096,
    'scsi0': 'local-lvm:vm-101-disk-0,size=64G',
  }, kind: 'qemu');
  int guestPermissionCalls = 0;
  Completer<GuestPermissionSnapshot>? guestPermissionGate;
  PveFailure? guestPermissionFailure;
  GuestPermissionSnapshot guestPermissionResult = const GuestPermissionSnapshot(
    privileges: {'VM.Audit', 'VM.PowerMgmt', 'VM.Snapshot'},
  );
  int nextCloneVmid = 901;
  final List<int> clonePermissionVmids = [];
  final List<int> assertedCloneVmids = [];
  final Map<int, GuestPermissionSnapshot> clonePermissionResults = {};
  PveFailure? vmidPermissionFailure;
  int cloneSubmissions = 0;
  PveFailure? cloneAvailabilityFailure;
  PveFailure? cloneSubmissionFailure;
  int migrationPreflightCalls = 0;
  int migrationSubmissions = 0;
  GuestMigrationPreflight migrationPreflightResult =
      const GuestMigrationPreflight(running: true, allowedNodes: ['pve2']);
  PveFailure? migrationPreflightFailure;
  PveFailure? migrationSubmissionFailure;
  GuestMigrationRequest? lastMigrationRequest;
  Guest? lastMigratedGuest;
  Completer<GuestMigrationPreflight>? migrationPreflightGate;
  Completer<String>? migrationGate;
  int deleteSubmissions = 0;
  Guest? lastDeletedGuest;
  PveFailure? deleteSubmissionFailure;
  Completer<String>? deleteGate;
  int qemuCreateSubmissions = 0;
  QemuCreateRequest? lastQemuCreateRequest;
  PveFailure? qemuCreateSubmissionFailure;
  int lxcCreateSubmissions = 0;
  LxcCreateRequest? lastLxcCreateRequest;
  final Map<String, GuestPermissionSnapshot> pathPermissionResults = {};
  PveFailure? pathPermissionFailure;
  final pathPermissionFailures = <String, PveFailure>{};
  LxcCreateOptions lxcCreateOptionsResult = const LxcCreateOptions(
    rootfsStorages: ['local-lvm'],
    templates: [
      LxcTemplate(
        node: 'pve1',
        storage: 'local',
        volid: 'local:vztmpl/debian-13.tar.zst',
      ),
    ],
  );
  Completer<int>? nextVmidGate;
  Completer<GuestPermissionSnapshot>? provisioningPermissionGate;
  Completer<void>? availabilityGate;
  Completer<String>? createGate;
  int guestMetricCalls = 0;
  final List<GuestMetricTimeframe> guestMetricTimeframes = [];
  Completer<GuestMetricSeries>? guestMetricGate;
  PveFailure? guestMetricFailure;
  GuestMetricSeries guestMetricResult = GuestMetricSeries(
    points: [
      GuestMetricPoint(
        timestamp: DateTime.fromMillisecondsSinceEpoch(
          1700000000000,
          isUtc: true,
        ),
        cpuFraction: 0.2,
        memoryFraction: 0.4,
      ),
    ],
  );
  int nodeMetricCalls = 0;
  final List<NodeMetricTimeframe> nodeMetricTimeframes = [];
  Completer<NodeMetricSeries>? nodeMetricGate;
  PveFailure? nodeMetricFailure;
  NodeMetricSeries nodeMetricResult = NodeMetricSeries(
    points: [
      NodeMetricPoint(
        timestamp: DateTime.fromMillisecondsSinceEpoch(
          1700000000000,
          isUtc: true,
        ),
        cpuFraction: 0.25,
        memoryFraction: 0.5,
      ),
    ],
  );
  int storageMetricCalls = 0;
  final List<StorageMetricTimeframe> storageMetricTimeframes = [];
  Completer<StorageMetricSeries>? storageMetricGate;
  PveFailure? storageMetricFailure;
  StorageMetricSeries storageMetricResult = StorageMetricSeries(
    points: [
      StorageMetricPoint(
        timestamp: DateTime.fromMillisecondsSinceEpoch(
          1700000000000,
          isUtc: true,
        ),
        usedBytes: 512,
        totalBytes: 1024,
      ),
    ],
  );
  String status = 'running';
  String serverVersion = '9.2';
  PveFailure? versionFailure;
  Completer<String>? versionGate;
  PveFailure? inventoryFailure;
  List<dynamic>? inventoryResources;
  Completer<Inventory>? inventoryGate;
  bool connected = true;
  Completer<String>? preflight;
  PveFailure? submissionError;
  ServerTaskStatus taskResult = const ServerTaskStatus(status: 'running');
  PveFailure? taskFailure;
  PveFailure? boundPowerStatusFailure;
  Completer<ServerTaskStatus>? taskGate;
  Completer<void>? taskStarted;
  Completer<TaskLogResult>? logGate;
  PveFailure? logFailure;
  TaskLogResult logResult = const TaskLogResult(
    entries: [TaskLogEntry(number: 1, text: 'Task started')],
    malformedRecords: 0,
  );
  ReadCollection<StoragePool> storageResult = ReadCollection(
    values: const [
      StoragePool(
        node: 'pve1',
        id: 'local',
        type: 'dir',
        enabled: true,
        active: true,
        used: 512,
        total: 1024,
      ),
    ],
  );
  PveFailure? storageFailure;
  PveFailure? recentTaskFailure;
  ReadCollection<RecentServerTask> recentTaskResult = ReadCollection(
    values: const [
      RecentServerTask(
        upid: 'UPID:pve1:1:2:3:qmstart:101:user@pve:',
        node: 'pve1',
        operation: 'qmstart',
        resourceId: '101',
        status: 'stopped',
        exitStatus: 'OK',
      ),
    ],
  );
  @override
  Future<String> version() async {
    if (versionFailure != null) throw versionFailure!;
    final gate = versionGate;
    if (gate != null) return gate.future;
    return serverVersion;
  }

  @override
  Future<Inventory> inventory() {
    inventoryCalls++;
    if (inventoryFailure != null) return Future.error(inventoryFailure!);
    final value = Inventory.fromResources(
      inventoryResources ??
          [
            {
              'type': 'node',
              'node': 'pve1',
              'status': 'online',
              'uptime': 3600,
            },
            {
              'type': 'qemu',
              'vmid': 101,
              'node': 'pve1',
              'name': 'Web',
              'status': status,
              'uptime': 1800,
            },
          ],
    );
    return inventoryGate?.future ?? Future.value(value);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    if (storageFailure != null) throw storageFailure!;
    return storageResult;
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    if (recentTaskFailure != null) throw recentTaskFailure!;
    return recentTaskResult;
  }

  @override
  Future<String> guestStatus(Guest guest) {
    guestStatusCalls++;
    if (guestStatusFailure != null) return Future.error(guestStatusFailure!);
    return preflight?.future ?? Future.value(status);
  }

  @override
  Future<String> submit(Guest guest, GuestAction action) async {
    submissions++;
    if (submissionError != null) throw submissionError!;
    return 'UPID:pve1:1234:123:abc:qmshutdown:101:operator@pve:';
  }

  @override
  Future<ServerTaskStatus> taskStatus(TrackedTask task) async {
    taskStatusCalls++;
    if (taskStarted?.isCompleted == false) taskStarted!.complete();
    if (taskGate != null) return taskGate!.future;
    if (taskFailure != null) throw taskFailure!;
    if (task.requiresPowerReceipt && boundPowerStatusFailure != null) {
      throw boundPowerStatusFailure!;
    }
    return taskResult;
  }

  @override
  Future<TaskLogResult> taskLog(
    String node,
    String upid, {
    int start = 0,
    bool retryRead = true,
  }) async {
    taskLogCalls++;
    taskLogStarts.add(start);
    if (logGate != null) return logGate!.future;
    if (logFailure != null) throw logFailure!;
    return logResult;
  }

  @override
  Future<GuestSnapshotInventory> guestSnapshots(Guest guest) async {
    guestSnapshotCalls++;
    if (guestSnapshotGate != null) return guestSnapshotGate!.future;
    if (guestSnapshotFailure != null) throw guestSnapshotFailure!;
    return guestSnapshotResult;
  }

  @override
  Future<String> createGuestSnapshot(
    Guest guest,
    GuestSnapshotCreateRequest request,
  ) async {
    snapshotCreateSubmissions++;
    lastSnapshotGuest = guest;
    lastSnapshotRequest = request;
    if (snapshotCreateFailure != null) throw snapshotCreateFailure!;
    if (snapshotCreateGate != null) return snapshotCreateGate!.future;
    final worker = guest.kind == 'qemu' ? 'qmsnapshot' : 'vzsnapshot';
    return 'UPID:${guest.node}:1234:123:abc:$worker:${guest.vmid}:operator@pve:';
  }

  @override
  Future<String> deleteGuestSnapshot(
    Guest guest,
    GuestSnapshot snapshot,
  ) async {
    snapshotDeleteSubmissions++;
    lastSnapshotMutationGuest = guest;
    lastSnapshotMutation = snapshot;
    if (snapshotMutationFailure != null) throw snapshotMutationFailure!;
    if (snapshotMutationGate != null) return snapshotMutationGate!.future;
    final worker = guest.kind == 'qemu' ? 'qmdelsnapshot' : 'vzdelsnapshot';
    return 'UPID:${guest.node}:1234:123:abc:$worker:${guest.vmid}:operator@pve:';
  }

  @override
  Future<String> rollbackGuestSnapshot(
    Guest guest,
    GuestSnapshot snapshot,
  ) async {
    snapshotRollbackSubmissions++;
    lastSnapshotMutationGuest = guest;
    lastSnapshotMutation = snapshot;
    if (snapshotMutationFailure != null) throw snapshotMutationFailure!;
    if (snapshotMutationGate != null) return snapshotMutationGate!.future;
    final worker = guest.kind == 'qemu' ? 'qmrollback' : 'vzrollback';
    return 'UPID:${guest.node}:1234:123:abc:$worker:${guest.vmid}:operator@pve:';
  }

  @override
  Future<GuestBackupArchiveInventory> guestBackupArchives(
    Guest guest,
    String storage,
  ) async {
    backupArchiveCalls++;
    lastBackupArchiveGuest = guest;
    lastBackupArchiveStorage = storage;
    if (backupArchiveFailure != null) throw backupArchiveFailure!;
    if (backupArchiveGate case final gate?) return gate.future;
    return backupArchiveResult;
  }

  @override
  Future<List<String>> backupStorages(String node) async {
    backupStorageCalls++;
    if (backupStorageFailure != null) throw backupStorageFailure!;
    return backupStorageResult;
  }

  @override
  Future<String> startGuestBackup(
    Guest guest,
    GuestBackupRequest request,
  ) async {
    backupSubmissions++;
    lastBackupGuest = guest;
    lastBackupRequest = request;
    if (backupSubmissionFailure != null) throw backupSubmissionFailure!;
    if (backupGate != null) return backupGate!.future;
    return 'UPID:${guest.node}:1234:123:abc:vzdump:${guest.vmid}:operator@pve:';
  }

  @override
  Future<GuestConfiguration> guestConfiguration(Guest guest) async {
    guestConfigurationCalls++;
    if (guestConfigurationGate != null) return guestConfigurationGate!.future;
    if (guestConfigurationFailure != null) throw guestConfigurationFailure!;
    return guestConfigurationResult;
  }

  @override
  Future<GuestPermissionSnapshot> guestPermissions(Guest guest) async {
    guestPermissionCalls++;
    if (guestPermissionGate != null) return guestPermissionGate!.future;
    if (guestPermissionFailure != null) throw guestPermissionFailure!;
    return guestPermissionResult;
  }

  @override
  Future<int> nextFreeVmid() async => nextVmidGate?.future ?? nextCloneVmid;

  @override
  Future<void> assertVmidAvailable(int vmid) async {
    assertedCloneVmids.add(vmid);
    if (cloneAvailabilityFailure != null) throw cloneAvailabilityFailure!;
    if (availabilityGate != null) await availabilityGate!.future;
  }

  @override
  Future<GuestPermissionSnapshot> permissionsForVmid(
    int vmid, {
    bool retryRead = true,
  }) async {
    clonePermissionVmids.add(vmid);
    if (vmidPermissionFailure case final failure?) throw failure;
    if (provisioningPermissionGate != null) {
      return provisioningPermissionGate!.future;
    }
    return clonePermissionResults[vmid] ??
        const GuestPermissionSnapshot(privileges: <String>{});
  }

  @override
  Future<String> cloneTemplate(Guest source, GuestCloneRequest request) async {
    cloneSubmissions++;
    if (cloneSubmissionFailure != null) throw cloneSubmissionFailure!;
    return 'UPID:pve1:1234:123:abc:qmclone:${source.vmid}:operator@pve:';
  }

  @override
  Future<GuestMigrationPreflight> migrationPreflight(
    Guest guest,
    String targetNode,
  ) async {
    migrationPreflightCalls++;
    if (migrationPreflightFailure != null) throw migrationPreflightFailure!;
    if (migrationPreflightGate != null) return migrationPreflightGate!.future;
    return migrationPreflightResult;
  }

  @override
  Future<String> migrateGuest(
    Guest guest,
    GuestMigrationRequest request,
  ) async {
    migrationSubmissions++;
    lastMigratedGuest = guest;
    lastMigrationRequest = request;
    if (migrationSubmissionFailure != null) {
      throw migrationSubmissionFailure!;
    }
    if (migrationGate != null) return migrationGate!.future;
    final worker = guest.kind == 'qemu' ? 'qmigrate' : 'vzmigrate';
    return 'UPID:${guest.node}:1234:123:abc:$worker:${guest.vmid}:operator@pve:';
  }

  @override
  Future<String> deleteGuest(Guest guest) async {
    deleteSubmissions++;
    lastDeletedGuest = guest;
    if (deleteSubmissionFailure != null) throw deleteSubmissionFailure!;
    if (deleteGate != null) return deleteGate!.future;
    final worker = guest.kind == 'qemu' ? 'qmdestroy' : 'vzdestroy';
    return 'UPID:${guest.node}:1234:123:abc:$worker:${guest.vmid}:operator@pve:';
  }

  @override
  Future<String> createQemu(QemuCreateRequest request) async {
    qemuCreateSubmissions++;
    lastQemuCreateRequest = request;
    if (qemuCreateSubmissionFailure != null) {
      throw qemuCreateSubmissionFailure!;
    }
    if (createGate != null) return createGate!.future;
    return 'UPID:${request.node}:1234:123:abc:qmcreate:${request.vmid}:operator@pve:';
  }

  @override
  Future<GuestPermissionSnapshot> permissionsForPath(
    String path, {
    bool retryRead = true,
  }) async {
    permissionPaths.add(path);
    if ((pathPermissionFailures[path] ?? pathPermissionFailure)
        case final failure?) {
      throw failure;
    }
    return pathPermissionResults[path] ??
        const GuestPermissionSnapshot(privileges: <String>{});
  }

  @override
  Future<LxcCreateOptions> lxcCreateOptions(String node) async =>
      lxcCreateOptionsResult;

  @override
  Future<String> createLxc(LxcCreateRequest request) async {
    lxcCreateSubmissions++;
    lastLxcCreateRequest = request;
    return 'UPID:${request.node}:1234:123:abc:vzcreate:${request.vmid}:operator@pve:';
  }

  @override
  Future<GuestMetricSeries> guestMetrics(
    Guest guest,
    GuestMetricTimeframe timeframe,
  ) async {
    guestMetricCalls++;
    guestMetricTimeframes.add(timeframe);
    if (guestMetricGate != null) return guestMetricGate!.future;
    if (guestMetricFailure != null) throw guestMetricFailure!;
    return guestMetricResult;
  }

  @override
  Future<NodeMetricSeries> nodeMetrics(
    String node,
    NodeMetricTimeframe timeframe,
  ) async {
    nodeMetricCalls++;
    nodeMetricTimeframes.add(timeframe);
    if (nodeMetricGate != null) return nodeMetricGate!.future;
    if (nodeMetricFailure != null) throw nodeMetricFailure!;
    return nodeMetricResult;
  }

  @override
  Future<StorageMetricSeries> storageMetrics(
    StoragePool storage,
    StorageMetricTimeframe timeframe,
  ) async {
    storageMetricCalls++;
    storageMetricTimeframes.add(timeframe);
    if (storageMetricGate != null) return storageMetricGate!.future;
    if (storageMetricFailure != null) throw storageMetricFailure!;
    return storageMetricResult;
  }

  @override
  void close() {
    connected = false;
  }
}

Future<(AppController, _Gateway)> _auditController({
  String status = 'running',
}) async {
  final prefs = await SharedPreferences.getInstance();
  late _Gateway gateway;
  final controller = AppController(
    repository: ProfileRepository(prefs, _Vault()),
    gatewayFactory: (profile, credentials) => gateway = _Gateway()
      ..status = status
      ..inventoryResources = [
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {'type': 'node', 'node': 'pve2', 'status': 'online'},
        {
          'type': 'qemu',
          'vmid': 101,
          'node': 'pve1',
          'name': 'Web',
          'status': status,
        },
      ]
      ..storageResult = ReadCollection(
        values: const [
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
            contentTypes: ['images', 'rootdir'],
          ),
        ],
      )
      ..guestPermissionResult = const GuestPermissionSnapshot(
        privileges: {'VM.Snapshot', 'VM.Backup', 'VM.Allocate', 'VM.Migrate'},
      )
      ..migrationPreflightResult = GuestMigrationPreflight(
        running: status == 'running',
        allowedNodes: const ['pve2'],
      )
      ..clonePermissionResults[901] = const GuestPermissionSnapshot(
        privileges: {'VM.Allocate'},
      )
      ..pathPermissionResults['/storage/local-lvm'] =
          const GuestPermissionSnapshot(privileges: {'Datastore.AllocateSpace'})
      ..pathPermissionResults['/vms/101'] = const GuestPermissionSnapshot(
        privileges: {'VM.Backup'},
      )
      ..pathPermissionResults['/storage/backup'] =
          const GuestPermissionSnapshot(
            privileges: {'Datastore.AllocateSpace'},
          ),
  );
  await controller.initialize();
  await controller.connect(
    name: 'Lab',
    address: 'https://pve.example',
    tokenId: 'me@pve!test',
    secret: 'synthetic',
  );
  return (controller, gateway);
}

Future<GuestRestorePlanPreflight?> _auditRestorePlan(
  AppController controller,
  _Gateway gateway, {
  GuestBackupArchive? archive,
}) => controller.inspectGuestRestorePlan(
  profileId: controller.active!.id,
  generation: controller.connectionGeneration,
  guest: controller.inventory!.guests.single,
  archive: archive ?? gateway.backupArchiveResult.archives.single,
  request: const GuestRestorePlanRequest(
    targetNode: 'pve1',
    targetVmid: 901,
    targetStorage: 'local-lvm',
  ),
);

Future<void> _selectNodeInspector(WidgetTester tester, String key) async {
  final menu = find.byKey(const Key('node-section-menu'));
  if (menu.evaluate().isNotEmpty) {
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('node-section-2')));
  } else {
    await tester.tap(find.byKey(const Key('node-inspect-tab')));
  }
  await tester.pumpAndSettle();
  final list = find.byKey(const Key('node-inspect-list'));
  final target = find.byKey(Key(key));
  await tester.scrollUntilVisible(
    target.hitTestable(),
    120,
    scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
  );
  await tester.tap(target);
  await tester.pumpAndSettle();
}

class _ForegroundAlertGateway extends _Gateway {
  _ForegroundAlertGateway(this.clock);

  final DateTime Function() clock;
  double cpu = 0.95;
  bool failInventory = false;
  Completer<void>? storageStarted;
  Completer<void>? releaseStorage;

  @override
  Future<Inventory> inventory() async {
    if (failInventory) throw const PveFailure('Fixture inventory unavailable.');
    return Inventory.fromResources([
      {'type': 'node', 'node': 'pve1', 'cpu': cpu, 'status': 'online'},
    ], fetchedAt: clock());
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    final gate = releaseStorage;
    if (gate != null) {
      final started = storageStarted;
      if (started != null && !started.isCompleted) started.complete();
      await gate.future;
    }
    return ReadCollection(values: const []);
  }
}

Future<(AppController, _ForegroundAlertGateway)> _alertFixture(
  DateTime Function() clock, {
  int consecutiveSamples = 1,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final repo = ProfileRepository(prefs, _Vault());
  final profile = ConnectionProfile.create(
    name: 'Lab',
    address: 'https://pve.invalid',
  );
  await repo.save(
    profile,
    const ApiCredentials(tokenId: 'fixture@pve!app', secret: 'synthetic'),
  );
  await repo.saveThresholdAlertRule(
    profile.id,
    ForegroundThresholdAlertRule(
      id: 'node-load',
      metric: ForegroundThresholdMetric.nodeCpu,
      node: 'pve1',
      displayName: 'PVE node',
      thresholdPercent: 80,
      severity: ForegroundAlertSeverity.warning,
      consecutiveSamples: consecutiveSamples,
    ),
  );
  final gateway = _ForegroundAlertGateway(clock);
  final controller = AppController(
    repository: repo,
    gatewayFactory: (_, _) => gateway,
    inventoryClock: clock,
  );
  addTearDown(controller.dispose);
  await controller.activate(profile);
  return (controller, gateway);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final background in [false, true]) {
    final failure = background ? 'foreground changed' : 'sample expired';
    test(
      'foreground alert cannot clear after $failure during refresh',
      () async {
        var now = DateTime.utc(2026, 12, 6);
        final (controller, gateway) = await _alertFixture(() => now);
        Iterable<String> ruleKeys() => controller.incidents
            .map((incident) => incident.key)
            .where((key) => key.startsWith('rule:'));
        expect(ruleKeys(), ['rule:node-load']);

        gateway
          ..cpu = 0.2
          ..storageStarted = Completer<void>()
          ..releaseStorage = Completer<void>();
        now = now.add(const Duration(seconds: 10));
        final delayed = controller.refresh();
        await gateway.storageStarted!.future;
        if (background) {
          controller.setForeground(false);
          controller.setForeground(true);
        } else {
          now = now.add(const Duration(minutes: 3));
        }
        if (background) gateway.cpu = 0.95;
        gateway.releaseStorage!.complete();
        await delayed;
        if (background) await controller.refresh();
        expect(ruleKeys(), ['rule:node-load']);
        expect(controller.earlierIncidentTriage, isEmpty);

        gateway
          ..releaseStorage = null
          ..cpu = 0.2;
        now = now.add(const Duration(seconds: 10));
        await controller.refresh();
        expect(ruleKeys(), isEmpty);
        expect(
          controller.earlierIncidentTriage.single.incident.key,
          'rule:node-load',
        );
      },
    );
  }

  test('failed foreground inventory breaks threshold confirmation', () async {
    var now = DateTime.utc(2026, 12, 6);
    final (controller, gateway) = await _alertFixture(
      () => now,
      consecutiveSamples: 2,
    );
    bool hasRule() => controller.incidents.any(
      (incident) => incident.key == 'rule:node-load',
    );
    expect(hasRule(), isFalse);

    gateway.failInventory = true;
    now = now.add(const Duration(seconds: 30));
    await controller.refresh();
    gateway.failInventory = false;
    now = now.add(const Duration(seconds: 30));
    await controller.refresh();
    expect(hasRule(), isFalse);

    now = now.add(const Duration(seconds: 30));
    await controller.refresh();
    expect(hasRule(), isTrue);
  });

  for (final status in [400, 403, 503]) {
    test(
      'restore plan fails closed on server VMID check HTTP $status',
      () async {
        final (controller, gateway) = await _auditController();
        addTearDown(controller.dispose);
        gateway.cloneAvailabilityFailure = PveFailure(
          'Cannot confirm VMID',
          status: status,
        );
        final plan = await _auditRestorePlan(controller, gateway);
        expect(gateway.assertedCloneVmids, [901]);
        expect(plan?.targetVmidAvailable, isFalse);
        expect(plan?.preflightComplete, isFalse);
        expect(plan?.blockers, contains(contains('could not be confirmed')));
        expect(controller.tasks, isEmpty);
        expect(gateway.qemuCreateSubmissions + gateway.backupSubmissions, 0);
      },
    );
  }

  test(
    'restore VMID-check authentication loss invalidates live writes',
    () async {
      final (controller, gateway) = await _auditController();
      addTearDown(controller.dispose);
      gateway.cloneAvailabilityFailure = const PveFailure(
        'Authentication failed',
        status: 401,
      );
      await expectLater(
        _auditRestorePlan(controller, gateway),
        throwsA(isA<PveFailure>()),
      );
      expect(controller.isInventoryWriteSafe, isFalse);
      expect(controller.tasks, isEmpty);
    },
  );

  test('restore plan discards results after default-network loss', () async {
    final (controller, gateway) = await _auditController();
    addTearDown(controller.dispose);
    gateway.availabilityGate = Completer<void>();
    final pending = _auditRestorePlan(controller, gateway);
    await Future<void>.delayed(Duration.zero);
    expect(gateway.assertedCloneVmids, [901]);
    controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
    controller.setDeviceNetworkState(DeviceNetworkState.unknown);
    gateway.availabilityGate!.complete();
    expect(await pending, isNull);
    expect(gateway.clonePermissionVmids, isEmpty);
    expect(controller.tasks, isEmpty);
  });

  test('restore plan discards results after same-profile reconnect', () async {
    final (controller, gateway) = await _auditController();
    addTearDown(controller.dispose);
    gateway.availabilityGate = Completer<void>();
    final pending = _auditRestorePlan(controller, gateway);
    await Future<void>.delayed(Duration.zero);
    await controller.activate(controller.active!);
    gateway.availabilityGate!.complete();
    expect(await pending, isNull);
    expect(controller.tasks, isEmpty);
  });

  test('backgrounding discards an old restore preflight 401', () async {
    final (controller, gateway) = await _auditController();
    addTearDown(controller.dispose);
    final waitForVmid = gateway.availabilityGate = Completer<void>();
    final pending = _auditRestorePlan(controller, gateway);
    final discarded = expectLater(pending, completion(isNull));
    await Future<void>.delayed(Duration.zero);
    expect(gateway.assertedCloneVmids, [901]);

    controller.setForeground(false);
    waitForVmid.completeError(
      const PveFailure('Obsolete restore preflight rejection', status: 401),
    );
    await discarded;
    expect(controller.message, isNull);
    expect(gateway.clonePermissionVmids, isEmpty);

    controller.setForeground(true);
    await controller.refresh();
    expect(controller.isInventoryWriteSafe, isTrue);
    gateway.availabilityGate = null;
    expect(
      (await _auditRestorePlan(controller, gateway))?.preflightComplete,
      isTrue,
    );
    expect(gateway.qemuCreateSubmissions + gateway.backupSubmissions, 0);
    expect(controller.tasks, isEmpty);
  });

  test('restore plan uses freshly read archive metadata', () async {
    final (controller, gateway) = await _auditController();
    addTearDown(controller.dispose);
    final oldArchive = gateway.backupArchiveResult.archives.single;
    final fresh = GuestBackupArchive(
      node: oldArchive.node,
      storage: oldArchive.storage,
      volid: oldArchive.volid,
      kind: oldArchive.kind,
      vmid: oldArchive.vmid,
      sizeBytes: 2048,
    );
    gateway.backupArchiveResult = GuestBackupArchiveInventory(
      storage: 'backup',
      archives: [fresh],
    );
    final plan = await _auditRestorePlan(
      controller,
      gateway,
      archive: oldArchive,
    );
    expect(plan?.sourceArchive, same(fresh));
    expect(plan?.sourceArchive.sizeBytes, 2048);
  });

  for (final operation in ['snapshot', 'backup', 'delete', 'migration']) {
    for (final authLost in [false, true]) {
      test(
        '$operation final live status blocks ${authLost ? '401' : 'state drift'} before mutation',
        () async {
          final (controller, gateway) = await _auditController(
            status: 'stopped',
          );
          addTearDown(controller.dispose);
          if (authLost) {
            gateway.guestStatusFailure = const PveFailure(
              'Authentication failed',
              status: 401,
            );
          } else {
            gateway.preflight = Completer<String>()..complete('running');
          }
          final guest = controller.inventory!.guests.single;
          final profileId = controller.active!.id;
          final generation = controller.connectionGeneration;
          final Future<void> pending;
          switch (operation) {
            case 'snapshot':
              pending = controller.runGuestSnapshotCreate(
                guest,
                const GuestSnapshotCreateRequest(name: 'audit'),
                profileId: profileId,
                generation: generation,
              );
            case 'backup':
              pending = controller.runGuestBackup(
                guest,
                const GuestBackupRequest(storage: 'backup'),
                profileId: profileId,
                generation: generation,
              );
            case 'delete':
              pending = controller.runGuestDeletion(
                guest,
                profileId: profileId,
                generation: generation,
              );
            default:
              pending = controller.runGuestMigration(
                guest,
                const GuestMigrationRequest(targetNode: 'pve2'),
                profileId: profileId,
                generation: generation,
              );
          }
          await expectLater(pending, throwsA(isA<PveFailure>()));
          expect(gateway.guestStatusCalls, 1);
          expect(
            gateway.snapshotCreateSubmissions +
                gateway.backupSubmissions +
                gateway.deleteSubmissions +
                gateway.migrationSubmissions,
            0,
          );
          expect(controller.tasks, isEmpty);
          expect(controller.isGuestActionBlocked(guest), isFalse);
          if (authLost) expect(controller.isInventoryWriteSafe, isFalse);
        },
      );
    }
  }

  test('deletion rejects a renamed live target before mutation', () async {
    final (controller, gateway) = await _auditController(status: 'stopped');
    addTearDown(controller.dispose);
    final guest = controller.inventory!.guests.single;
    gateway.inventoryResources!.last['name'] = 'Renamed';
    await expectLater(
      controller.runGuestDeletion(
        guest,
        profileId: controller.active!.id,
        generation: controller.connectionGeneration,
      ),
      throwsA(
        isA<PveFailure>().having(
          (e) => e.message,
          'message',
          contains('name changed'),
        ),
      ),
    );
    expect(gateway.deleteSubmissions, 0);
  });

  test(
    'candidate connection check reports limited inventory without persistence',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      final gateway = _Gateway()
        ..serverVersion = '9.2.8'
        ..inventoryFailure = const PveFailure(
          'Permission denied for cluster inventory.',
          status: 403,
        );
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (profile, credentials) => gateway,
      );
      addTearDown(ctl.dispose);

      final result = await ctl.verifyConnectionConfiguration(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test-secret',
      );

      expect(result.serverVersion, '9.2.8');
      expect(result.inventoryAccessible, isFalse);
      expect(result.permissionLimited, isTrue);
      expect(result.inventoryStatus, 403);
      expect(repo.readProfiles(), isEmpty);
      expect(vault.values, isEmpty);
      expect(vault.storeCalls, 0);
      expect(ctl.active, isNull);
    },
  );

  test(
    'saved connection test refreshes version metadata without rewriting token',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      final profile = ConnectionProfile.create(
        name: 'Lab',
        address: 'https://pve.local',
      ).withServerVersion('8.4.0');
      await repo.save(
        profile,
        const ApiCredentials(tokenId: 'me@pve!test', secret: 'test-secret'),
      );
      await repo.setActive(null);
      expect(vault.storeCalls, 1);

      final ctl = AppController(
        repository: repo,
        gatewayFactory: (candidate, credentials) =>
            _Gateway()..serverVersion = '9.2.8',
      );
      addTearDown(ctl.dispose);
      ctl.profiles = repo.readProfiles();

      final result = await ctl.testSavedConnection(profile.id);

      expect(result.inventoryAccessible, isTrue);
      expect(result.serverVersion, '9.2.8');
      expect(repo.readProfiles().single.lastServerVersion, '9.2.8');
      expect(vault.storeCalls, 1);
      expect(ctl.active, isNull);
    },
  );

  test(
    'initialize preserves explicit chooser state when no profile is selected',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      final profiles = [
        ConnectionProfile.create(name: 'A', address: 'https://a.example'),
        ConnectionProfile.create(name: 'B', address: 'https://b.example'),
      ];
      for (final profile in profiles) {
        await repo.save(
          profile,
          const ApiCredentials(tokenId: 'me@pve!test', secret: 'test-secret'),
        );
      }
      await repo.setActive(null);
      var gatewayCreations = 0;
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (profile, credentials) {
          gatewayCreations++;
          return _Gateway();
        },
      );
      addTearDown(ctl.dispose);

      await ctl.initialize();

      expect(ctl.initialized, isTrue);
      expect(ctl.profiles, hasLength(2));
      expect(ctl.active, isNull);
      expect(repo.activeId, isNull);
      expect(gatewayCreations, 0);
    },
  );

  test(
    'guest performance inspection is read-only and session isolated',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );

      final guest = ctl.inventory!.guests.single;
      final generation = ctl.connectionGeneration;
      final series = await ctl.inspectGuestMetrics(
        profileId: ctl.active!.id,
        generation: generation,
        guest: guest,
        timeframe: GuestMetricTimeframe.day,
      );
      expect(series?.points.single.cpuFraction, 0.2);
      expect(gateway.guestMetricCalls, 1);
      expect(gateway.guestMetricTimeframes, [GuestMetricTimeframe.day]);
      expect(gateway.submissions, 0);

      final stale = await ctl.inspectGuestMetrics(
        profileId: ctl.active!.id,
        generation: generation - 1,
        guest: guest,
        timeframe: GuestMetricTimeframe.hour,
      );
      expect(stale, isNull);
      expect(gateway.guestMetricCalls, 1);
    },
  );

  test('guest snapshot inspection is read-only and session isolated', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (profile, credentials) => gateway = _Gateway(),
    );
    addTearDown(ctl.dispose);
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!test',
      secret: 'test',
    );

    final guest = ctl.inventory!.guests.single;
    final generation = ctl.connectionGeneration;
    final result = await ctl.inspectGuestSnapshots(
      profileId: ctl.active!.id,
      generation: generation,
      guest: guest,
    );
    expect(result?.snapshots.last.name, 'before-upgrade');
    expect(gateway.guestSnapshotCalls, 1);
    expect(gateway.submissions, 0);

    final stale = await ctl.inspectGuestSnapshots(
      profileId: ctl.active!.id,
      generation: generation - 1,
      guest: guest,
    );
    expect(stale, isNull);
    expect(gateway.guestSnapshotCalls, 1);
  });

  test('snapshot listing discards late data and 401s after recovery', () async {
    for (final stale401 in [false, true]) {
      final (controller, gateway) = await _auditController();
      final profileId = controller.active!.id;
      final generation = controller.connectionGeneration;
      final guest = controller.inventory!.guests.single;
      Future<GuestSnapshotInventory?> load() =>
          controller.inspectGuestSnapshots(
            profileId: profileId,
            generation: generation,
            guest: guest,
          );
      final gate = Completer<GuestSnapshotInventory>();
      gateway.guestSnapshotGate = gate;
      final pending = load();
      expect(gateway.guestSnapshotCalls, 1);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      expect(await load(), isNull);
      controller.setDeviceNetworkState(DeviceNetworkState.available);
      await controller.refresh();
      gateway.guestSnapshotGate = null;
      expect(await load(), same(gateway.guestSnapshotResult));
      if (stale401) {
        gate.completeError(
          const PveFailure('Old token rejection', status: 401),
        );
      } else {
        gate.complete(gateway.guestSnapshotResult);
      }
      expect(await pending, isNull);
      expect(controller.isInventoryWriteSafe, isTrue);

      final observed = controller.inventory!;
      controller.inventory = Inventory(
        nodes: observed.nodes,
        guests: [guest, guest],
        fetchedAt: observed.fetchedAt,
      );
      expect(await load(), isNull);
      expect(gateway.guestSnapshotCalls, 2);
      expect(gateway.submissions, 0);
    }
  });

  test(
    'guest configuration inspection is read-only and session isolated',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );

      final guest = ctl.inventory!.guests.single;
      final generation = ctl.connectionGeneration;
      final scope = ctl.guestConfigurationScope(
        profileId: ctl.active!.id,
        generation: generation,
        guest: guest,
      )!;
      final result = await ctl.inspectGuestConfiguration(scope);
      expect(result?.visibleFieldCount, 3);
      expect(gateway.guestConfigurationCalls, 1);
      expect(gateway.submissions, 0);

      expect(
        ctl.guestConfigurationScope(
          profileId: ctl.active!.id,
          generation: generation - 1,
          guest: guest,
        ),
        isNull,
      );
      expect(gateway.guestConfigurationCalls, 1);

      final response = Completer<GuestConfiguration>();
      gateway.guestConfigurationGate = response;
      final pending = ctl.inspectGuestConfiguration(scope);
      expect(gateway.guestConfigurationCalls, 2);
      ctl.setDeviceNetworkState(DeviceNetworkState.unavailable);
      expect(await ctl.inspectGuestConfiguration(scope), isNull);
      expect(gateway.guestConfigurationCalls, 2);
      response.complete(gateway.guestConfigurationResult);
      expect(await pending, isNull);
      expect(gateway.submissions, 0);
    },
  );

  test(
    'guest configuration distinguishes guest ACL from connection loss',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final gateway = _Gateway();
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (_, _) => gateway,
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final guest = ctl.inventory!.guests.single;
      GuestConfigObservation? current() => ctl.guestConfigurationScope(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        guest: guest,
      );
      final scope = current()!;
      gateway.guestConfigurationFailure = const PveFailure(
        'Denied',
        status: 403,
      );
      await expectLater(
        ctl.inspectGuestConfiguration(scope),
        throwsA(isA<PveFailure>().having((e) => e.status, 'status', 403)),
      );
      expect(current(), scope);

      gateway.guestConfigurationFailure = const PveFailure(
        'Revoked',
        status: 401,
      );
      expect(await ctl.inspectGuestConfiguration(scope), isNull);
      expect(current(), isNull);
      expect(await ctl.inspectGuestConfiguration(scope), isNull);
      expect(gateway.guestConfigurationCalls, 2);
      expect(gateway.submissions, 0);
    },
  );

  test(
    'guest permission inspection is read-only and session isolated',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );

      final guest = ctl.inventory!.guests.single;
      final generation = ctl.connectionGeneration;
      final scope = ctl.guestPermissionsScope(
        profileId: ctl.active!.id,
        generation: generation,
        guest: guest,
      )!;
      final result = await ctl.inspectGuestPermissions(scope);
      expect(result?.has('VM.PowerMgmt'), isTrue);
      expect(gateway.guestPermissionCalls, 1);
      expect(gateway.submissions, 0);

      expect(
        ctl.guestPermissionsScope(
          profileId: ctl.active!.id,
          generation: generation - 1,
          guest: guest,
        ),
        isNull,
      );
      final delayed = Completer<GuestPermissionSnapshot>();
      gateway.guestPermissionGate = delayed;
      final pending = ctl.inspectGuestPermissions(scope);
      expect(gateway.guestPermissionCalls, 2);
      ctl.setForeground(false);
      expect(await ctl.inspectGuestPermissions(scope), isNull);
      expect(gateway.guestPermissionCalls, 2);
      delayed.completeError(
        const PveFailure('Old token rejection', status: 401),
      );
      expect(await pending, isNull);
      expect(ctl.message, isNull);
    },
  );

  test(
    'node performance inspection is read-only and session isolated',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );

      final node = ctl.inventory!.nodes.single;
      final generation = ctl.connectionGeneration;
      final series = await ctl.inspectNodeMetrics(
        profileId: ctl.active!.id,
        generation: generation,
        node: node,
        timeframe: NodeMetricTimeframe.day,
      );
      expect(series?.points.single.cpuFraction, 0.25);
      expect(gateway.nodeMetricCalls, 1);
      expect(gateway.nodeMetricTimeframes, [NodeMetricTimeframe.day]);
      expect(gateway.submissions, 0);

      final stale = await ctl.inspectNodeMetrics(
        profileId: ctl.active!.id,
        generation: generation - 1,
        node: node,
        timeframe: NodeMetricTimeframe.hour,
      );
      expect(stale, isNull);
      expect(gateway.nodeMetricCalls, 1);
    },
  );

  test(
    'incident inbox retains failed tasks across incomplete reads and resolves on clean data',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      final profile = ConnectionProfile.create(
        name: 'Lab',
        address: 'https://pve.local',
      );
      await repo.save(
        profile,
        const ApiCredentials(tokenId: 'me@pve!test', secret: 'test'),
      );
      final gateway = _Gateway()
        ..inventoryResources = [
          {'type': 'node', 'node': 'pve1', 'status': 'offline'},
        ]
        ..recentTaskResult = ReadCollection(
          values: const [
            RecentServerTask(
              upid: 'UPID:pve1:1:2:3:qmstart:101:user@pve:',
              node: 'pve1',
              operation: 'qmstart',
              resourceId: '101',
              status: 'stopped',
              exitStatus: 'ERROR',
            ),
          ],
        );
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (profile, credentials) => gateway,
      );
      addTearDown(ctl.dispose);

      await ctl.activate(profile);
      expect(ctl.incidents, hasLength(2));
      expect(
        ctl.incidents.map((incident) => incident.title),
        containsAll(['Node pve1 is offline', 'Task failed: Start VM • 101']),
      );

      gateway.inventoryResources = [
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
      ];
      gateway.recentTaskResult = ReadCollection(
        values: const <RecentServerTask>[],
        permissionDeniedNodes: 1,
      );
      await ctl.refresh();

      expect(
        ctl.incidents.map((incident) => incident.title),
        isNot(contains('Node pve1 is offline')),
      );
      expect(
        ctl.incidents.map((incident) => incident.title),
        contains('Task failed: Start VM • 101'),
      );
      expect(ctl.serverTaskMessage, contains('denied access'));

      gateway.recentTaskResult = ReadCollection(
        values: const [
          RecentServerTask(
            upid: 'UPID:pve1:1:2:4:qmstart:102:user@pve:',
            node: 'pve1',
            operation: 'qmstart',
            resourceId: '102',
            status: 'stopped',
            exitStatus: 'OK',
          ),
        ],
        omittedRecords: 1,
      );
      await ctl.refresh();
      expect(ctl.serverTasks.single.resourceId, '102');
      expect(
        ctl.incidents.map((incident) => incident.title),
        contains('Task failed: Start VM • 101'),
      );
      expect(
        ctl.serverTaskMessage,
        contains('1 record(s) beyond local limits'),
      );

      gateway.recentTaskResult = ReadCollection(
        values: const <RecentServerTask>[],
      );
      await ctl.refresh();
      expect(ctl.incidents, isEmpty);
      expect(ctl.serverTaskMessage, isNull);
    },
  );

  test(
    'guest history ignores pre-recovery replies and ambiguous VMIDs',
    () async {
      for (final stale401 in [false, true]) {
        final (controller, gateway) = await _auditController();
        final profileId = controller.active!.id;
        final generation = controller.connectionGeneration;
        final guest = controller.inventory!.guests.first;
        ForegroundReadSession? scope() => controller.guestHistorySession(
          profileId: profileId,
          generation: generation,
          guest: guest,
        );
        Future<GuestMetricSeries?> load() => controller.inspectGuestMetrics(
          profileId: profileId,
          generation: generation,
          guest: guest,
          timeframe: GuestMetricTimeframe.day,
        );
        final before = scope();
        expect(before, isNotNull);
        final pending = Completer<GuestMetricSeries>();
        gateway.guestMetricGate = pending;
        final old = load();
        expect(gateway.guestMetricCalls, 1);
        controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
        expect(scope(), isNull);
        controller.setDeviceNetworkState(DeviceNetworkState.available);
        await controller.refresh();
        expect(scope(), isNotNull);
        expect(scope(), isNot(before));
        if (stale401) {
          pending.completeError(
            const PveFailure('Old token rejection', status: 401),
          );
        } else {
          pending.complete(gateway.guestMetricResult);
        }
        expect(await old, isNull);
        expect(controller.isInventoryWriteSafe, isTrue);
        gateway.guestMetricGate = null;
        expect(await load(), same(gateway.guestMetricResult));
        final inventory = controller.inventory!;
        controller.inventory = Inventory(
          nodes: inventory.nodes,
          guests: [
            ...inventory.guests,
            Guest(
              vmid: guest.vmid,
              node: 'other',
              kind: 'lxc',
              name: 'Unknown',
              status: 'running',
            ),
          ],
          fetchedAt: inventory.fetchedAt,
        );
        expect(scope(), isNull);
        expect(await load(), isNull);
        expect(gateway.guestMetricCalls, 2);
        expect(gateway.submissions, 0);
      }
    },
  );

  test(
    'node history ignores late data and 401s after network recovery',
    () async {
      for (final stale401 in [false, true]) {
        final (controller, gateway) = await _auditController();
        final profileId = controller.active!.id;
        final generation = controller.connectionGeneration;
        final node = controller.inventory!.nodes.first;
        ForegroundReadSession? scope() => controller.nodeHistorySession(
          profileId: profileId,
          generation: generation,
          node: node.name,
        );
        Future<NodeMetricSeries?> load() => controller.inspectNodeMetrics(
          profileId: profileId,
          generation: generation,
          node: node,
          timeframe: NodeMetricTimeframe.day,
        );
        final before = scope();
        expect(before, isNotNull);
        final pending = Completer<NodeMetricSeries>();
        gateway.nodeMetricGate = pending;
        final old = load();
        expect(gateway.nodeMetricCalls, 1);
        controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
        expect(scope(), isNull);
        controller.setDeviceNetworkState(DeviceNetworkState.available);
        await controller.refresh();
        expect(scope(), isNotNull);
        expect(scope(), isNot(before));
        if (stale401) {
          pending.completeError(
            const PveFailure('Old token rejection', status: 401),
          );
        } else {
          pending.complete(gateway.nodeMetricResult);
        }
        expect(await old, isNull);
        expect(controller.isInventoryWriteSafe, isTrue);
        gateway.nodeMetricGate = null;
        expect(await load(), same(gateway.nodeMetricResult));
        expect(gateway.nodeMetricCalls, 2);
        expect(gateway.submissions, 0);
      }
    },
  );

  for (final lateAuthFailure in [false, true]) {
    test(
      'all history reads expire across foreground changes (late 401: $lateAuthFailure)',
      () async {
        final (controller, gateway) = await _auditController();
        addTearDown(controller.dispose);
        final id = controller.active!.id;
        final generation = controller.connectionGeneration;
        final guest = controller.inventory!.guests.single;
        final node = controller.inventory!.nodes.first;
        final storage = controller.storages.first;
        Future<List<Object?>> read() => Future.wait<Object?>([
          controller.inspectGuestMetrics(
            profileId: id,
            generation: generation,
            guest: guest,
            timeframe: GuestMetricTimeframe.hour,
          ),
          controller.inspectNodeMetrics(
            profileId: id,
            generation: generation,
            node: node,
            timeframe: NodeMetricTimeframe.hour,
          ),
          controller.inspectStorageMetrics(
            profileId: id,
            generation: generation,
            storage: storage,
            timeframe: StorageMetricTimeframe.hour,
          ),
        ]);
        List<int> calls() => [
          gateway.guestMetricCalls,
          gateway.nodeMetricCalls,
          gateway.storageMetricCalls,
        ];

        final guestGate = Completer<GuestMetricSeries>();
        final nodeGate = Completer<NodeMetricSeries>();
        final storageGate = Completer<StorageMetricSeries>();
        gateway
          ..guestMetricGate = guestGate
          ..nodeMetricGate = nodeGate
          ..storageMetricGate = storageGate;
        final pending = read();
        expect(calls(), [1, 1, 1]);

        controller.setForeground(false);
        final backgroundBlocked = read();
        // These futures must settle without waiting for any gateway result.
        expect(calls(), [1, 1, 1]);
        expect(await backgroundBlocked, [null, null, null]);

        controller.setForeground(true);
        await controller.refresh();
        expect(calls(), [1, 1, 1]);

        if (lateAuthFailure) {
          const denied = PveFailure('Obsolete read rejection', status: 401);
          guestGate.completeError(denied);
          nodeGate.completeError(denied);
          storageGate.completeError(denied);
        } else {
          guestGate.complete(gateway.guestMetricResult);
          nodeGate.complete(gateway.nodeMetricResult);
          storageGate.complete(gateway.storageMetricResult);
        }
        expect(await pending, [null, null, null]);
        expect(controller.isInventoryWriteSafe, isTrue);

        gateway
          ..guestMetricGate = null
          ..nodeMetricGate = null
          ..storageMetricGate = null;
        expect(await read(), [
          same(gateway.guestMetricResult),
          same(gateway.nodeMetricResult),
          same(gateway.storageMetricResult),
        ]);
        expect(calls(), [2, 2, 2]);
        expect(gateway.submissions, 0);
      },
    );
  }

  testWidgets(
    'open capacity samples clear on background and require a fresh read',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (controller, gateway) = await _auditController();
      addTearDown(controller.dispose);
      final storage = controller.storages.first;
      await tester.pumpWidget(
        MaterialApp(
          home: StoragePage(
            controller: controller,
            storage: storage,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('storage-capacity-tab')));
      await tester.pumpAndSettle();
      expect(gateway.storageMetricCalls, 0);
      await tester.tap(find.text('Load history'));
      await tester.pumpAndSettle();
      final table = find.byKey(const ValueKey('sparkline-table-Storage usage'));
      await tester.ensureVisible(table);
      await tester.pumpAndSettle();
      await tester.tap(table);
      await tester.pumpAndSettle();
      final rows = find.byKey(const ValueKey('sparkline-data-Storage usage'));
      expect(rows, findsOneWidget);

      controller.setForeground(false);
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
      expect(find.text('History no longer available'), findsOneWidget);
      controller.setForeground(true);
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
      expect(gateway.storageMetricCalls, 1);
      await tester.tap(find.byTooltip('Close data table'));
      await tester.pumpAndSettle();
      expect(table, findsNothing);

      await tester.tap(find.text('Load history'));
      await tester.pumpAndSettle();
      expect(table, findsOneWidget);
      expect(gateway.storageMetricCalls, 2);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  test(
    'storage capacity inspection is read-only and session isolated',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );

      final storage = ctl.storages.single;
      final generation = ctl.connectionGeneration;
      final series = await ctl.inspectStorageMetrics(
        profileId: ctl.active!.id,
        generation: generation,
        storage: storage,
        timeframe: StorageMetricTimeframe.week,
      );
      expect(series?.points.single.usageFraction, 0.5);
      expect(gateway.storageMetricCalls, 1);
      expect(gateway.storageMetricTimeframes, [StorageMetricTimeframe.week]);
      expect(gateway.submissions, 0);

      final stale = await ctl.inspectStorageMetrics(
        profileId: ctl.active!.id,
        generation: generation - 1,
        storage: storage,
        timeframe: StorageMetricTimeframe.hour,
      );
      expect(stale, isNull);
      expect(gateway.storageMetricCalls, 1);
    },
  );

  test(
    'storage history discards replies from before network recovery',
    () async {
      for (final lateAuthFailure in [false, true]) {
        final (ctl, gateway) = await _auditController();
        final profileId = ctl.active!.id;
        final generation = ctl.connectionGeneration;
        final storage = ctl.storages.first;
        ForegroundReadSession? session() => ctl.storageHistorySession(
          profileId: profileId,
          generation: generation,
          storage: storage,
        );
        Future<StorageMetricSeries?> load() => ctl.inspectStorageMetrics(
          profileId: profileId,
          generation: generation,
          storage: storage,
          timeframe: StorageMetricTimeframe.day,
        );
        final original = session();
        final pending = Completer<StorageMetricSeries>();
        gateway.storageMetricGate = pending;
        final reading = load();
        expect(gateway.storageMetricCalls, 1);
        ctl.setDeviceNetworkState(DeviceNetworkState.unavailable);
        expect(session(), isNull);
        ctl.setDeviceNetworkState(DeviceNetworkState.available);
        await ctl.refresh();
        expect(ctl.connectionGeneration, generation);
        expect(session(), isNotNull);
        expect(session(), isNot(original));
        if (lateAuthFailure) {
          pending.completeError(const PveFailure('Old rejection', status: 401));
        } else {
          pending.complete(gateway.storageMetricResult);
        }
        expect(await reading, isNull);
        expect(ctl.isInventoryWriteSafe, isTrue);
        gateway.storageMetricGate = null;
        expect(await load(), same(gateway.storageMetricResult));
        expect(gateway.storageMetricCalls, 2);
        expect(gateway.submissions, 0);
      }
    },
  );

  test(
    'storage history invalidates retained storage and replies from older overviews',
    () async {
      for (final staleAuthorizationFailure in [false, true]) {
        final (controller, gateway) = await _auditController();
        final profileId = controller.active!.id;
        final generation = controller.connectionGeneration;
        final storage = controller.storages.first;
        ForegroundReadSession? session() => controller.storageHistorySession(
          profileId: profileId,
          generation: generation,
          storage: storage,
        );
        Future<StorageMetricSeries?> load() => controller.inspectStorageMetrics(
          profileId: profileId,
          generation: generation,
          storage: storage,
          timeframe: StorageMetricTimeframe.day,
        );

        final pending = Completer<StorageMetricSeries>();
        gateway.storageMetricGate = pending;
        expect(session(), isNotNull);
        final oldRead = load();
        expect(gateway.storageMetricCalls, 1);
        gateway.storageFailure = const PveFailure(
          'Storage denied',
          status: 403,
        );
        await controller.refresh();
        expect(controller.storages, contains(storage));
        expect(controller.isInventoryFresh, isTrue);
        expect(session(), isNull);
        expect(await load(), isNull);
        expect(gateway.storageMetricCalls, 1);

        gateway.storageFailure = null;
        gateway.storageResult = ReadCollection(
          values: [storage],
          failedNodes: 1,
        );
        await controller.refresh();
        expect(controller.connectionGeneration, generation);
        expect(session(), isNotNull);
        if (staleAuthorizationFailure) {
          pending.completeError(const PveFailure('Old rejection', status: 401));
        } else {
          pending.complete(gateway.storageMetricResult);
        }
        expect(await oldRead, isNull);
        expect(session(), isNotNull);
        expect(controller.message, isNull);
        gateway.storageMetricGate = null;
        expect(await load(), same(gateway.storageMetricResult));
        expect(gateway.storageMetricCalls, 2);
        expect(gateway.submissions, 0);
      }
    },
  );

  testWidgets(
    'capacity history stays on a successful refresh but clears on overview loss',
    (tester) async {
      final (controller, gateway) = await _auditController();
      final storage = controller.storages.first;
      await tester.pumpWidget(
        MaterialApp(
          home: StoragePage(
            controller: controller,
            storage: storage,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('storage-capacity-tab')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load history'));
      await tester.pumpAndSettle();
      expect(find.text('Refresh history'), findsOneWidget);

      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Refresh history'), findsOneWidget);
      expect(gateway.storageMetricCalls, 1);

      gateway.storageFailure = const PveFailure('Storage denied', status: 403);
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Refresh history'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Load history'),
            )
            .onPressed,
        isNull,
      );
      expect(find.byKey(const Key('storage-history-coverage')), findsNothing);

      gateway.storageFailure = null;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Refresh history'), findsNothing);
      expect(gateway.storageMetricCalls, 1);
      await tester.tap(find.text('Load history'));
      await tester.pumpAndSettle();
      expect(find.text('Refresh history'), findsOneWidget);
      expect(gateway.storageMetricCalls, 2);
      expect(gateway.submissions, 0);
      controller.setForeground(false);
    },
  );

  test(
    'on-demand reads short-circuit while Android network is unavailable',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );

      final profileId = ctl.active!.id;
      final generation = ctl.connectionGeneration;
      final task = ctl.serverTasks.single;
      final guest = ctl.inventory!.guests.single;
      final node = ctl.inventory!.nodes.single;
      final storage = ctl.storages.single;
      final beforeTaskStatus = gateway.taskStatusCalls;
      final beforeTaskLog = gateway.taskLogCalls;
      final beforeGuestMetrics = gateway.guestMetricCalls;
      final beforeNodeMetrics = gateway.nodeMetricCalls;
      final beforeStorageMetrics = gateway.storageMetricCalls;

      ctl.setDeviceNetworkState(DeviceNetworkState.unavailable);

      expect(
        await ctl.inspectTask(
          profileId: profileId,
          generation: generation,
          node: task.node,
          upid: task.upid,
        ),
        isNull,
      );
      expect(
        await ctl.inspectGuestMetrics(
          profileId: profileId,
          generation: generation,
          guest: guest,
          timeframe: GuestMetricTimeframe.hour,
        ),
        isNull,
      );
      expect(
        await ctl.inspectNodeMetrics(
          profileId: profileId,
          generation: generation,
          node: node,
          timeframe: NodeMetricTimeframe.hour,
        ),
        isNull,
      );
      expect(gateway.taskStatusCalls, beforeTaskStatus);
      expect(gateway.taskLogCalls, beforeTaskLog);
      expect(gateway.guestMetricCalls, beforeGuestMetrics);
      expect(
        await ctl.inspectStorageMetrics(
          profileId: profileId,
          generation: generation,
          storage: storage,
          timeframe: StorageMetricTimeframe.hour,
        ),
        isNull,
      );
      expect(gateway.nodeMetricCalls, beforeNodeMetrics);
      expect(gateway.storageMetricCalls, beforeStorageMetrics);
      expect(gateway.submissions, 0);
    },
  );

  test(
    'on-demand metric authentication loss invalidates live write safety',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );

      final profileId = ctl.active!.id;
      var generation = ctl.connectionGeneration;
      final guest = ctl.inventory!.guests.single;
      gateway.guestMetricFailure = const PveFailure(
        'Authentication failed. Check or rotate your API token.',
        status: 401,
      );
      await expectLater(
        ctl.inspectGuestMetrics(
          profileId: profileId,
          generation: generation,
          guest: guest,
          timeframe: GuestMetricTimeframe.hour,
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(ctl.message, contains('Authentication failed'));
      expect(ctl.isInventoryWriteSafe, isFalse);

      gateway.guestMetricFailure = null;
      await ctl.refresh();
      expect(ctl.message, isNull);
      expect(ctl.isInventoryWriteSafe, isTrue);

      generation = ctl.connectionGeneration;
      final node = ctl.inventory!.nodes.single;
      gateway.nodeMetricFailure = const PveFailure(
        'Authentication failed. Check or rotate your API token.',
        status: 401,
      );
      await expectLater(
        ctl.inspectNodeMetrics(
          profileId: profileId,
          generation: generation,
          node: node,
          timeframe: NodeMetricTimeframe.day,
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(ctl.message, contains('Authentication failed'));
      expect(ctl.isInventoryWriteSafe, isFalse);

      gateway.nodeMetricFailure = null;
      await ctl.refresh();
      expect(ctl.message, isNull);
      expect(ctl.isInventoryWriteSafe, isTrue);

      generation = ctl.connectionGeneration;
      final storage = ctl.storages.single;
      gateway.storageMetricFailure = const PveFailure(
        'Authentication failed. Check or rotate your API token.',
        status: 401,
      );
      await expectLater(
        ctl.inspectStorageMetrics(
          profileId: profileId,
          generation: generation,
          storage: storage,
          timeframe: StorageMetricTimeframe.day,
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(ctl.message, contains('Authentication failed'));
      expect(ctl.isInventoryWriteSafe, isFalse);
      expect(gateway.submissions, 0);
    },
  );

  test(
    'task inspection reads status and logs without posting, with partial 403',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      gateway.taskResult = const ServerTaskStatus(
        status: 'stopped',
        exitStatus: 'OK',
      );
      final task = ctl.serverTasks.single;
      final detail = await ctl.inspectTask(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        node: task.node,
        upid: task.upid,
      );
      expect(detail?.status?.succeeded, isTrue);
      expect(detail?.log?.entries.single.text, 'Task started');
      expect(gateway.taskLogCalls, 1);
      expect(gateway.taskLogStarts, [0]);
      expect(gateway.submissions, 0);

      final nextPage = await ctl.inspectTask(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        node: task.node,
        upid: task.upid,
        logStart: 100,
      );
      expect(nextPage?.status?.succeeded, isTrue);
      expect(gateway.taskLogStarts, [0, 100]);
      expect(gateway.submissions, 0);

      gateway.logFailure = const PveFailure('Permission denied.', status: 403);
      final partial = await ctl.inspectTask(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        node: task.node,
        upid: task.upid,
      );
      expect(partial?.status?.succeeded, isTrue);
      expect(partial?.log, isNull);
      expect(partial?.logError, contains('Permission denied'));
    },
  );

  test(
    'on-demand worker validation binds only the exact local power receipt',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (_, _) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      const ownUpid =
          'UPID:pve1:00000001:00000002:68E77800:qmshutdown:101:me@pve!test:';
      ctl.tasks.add(
        TrackedTask(
          upid: ownUpid,
          node: 'pve1',
          title: 'Fixture power',
          startedAt: DateTime.utc(2026),
          outcome: OperationOutcome.unknown,
          requiresPowerReceipt: true,
        ),
      );
      final otherTask = ctl.serverTasks.single;
      gateway.taskResult = const ServerTaskStatus(
        status: 'stopped',
        exitStatus: 'OK',
      );
      // A generic status read would accept this anonymous OK. The bound power
      // reader rejects it without denying access to its independent log.
      gateway.boundPowerStatusFailure = const GuestPowerStatusUnverified();
      Future<TaskInspection?> inspect(String node, String upid) =>
          ctl.inspectTask(
            profileId: ctl.active!.id,
            generation: ctl.connectionGeneration,
            node: node,
            upid: upid,
          );

      final mismatch = await inspect('pve1', ownUpid);
      expect(mismatch?.status, isNull);
      expect(mismatch?.statusError, const GuestPowerStatusUnverified().message);
      expect(mismatch?.log?.entries.single.text, 'Task started');
      expect(await inspect('different-node', ownUpid), isNull);

      final other = await inspect(otherTask.node, otherTask.upid);
      expect(other?.status?.succeeded, isTrue);
      expect(other?.statusError, isNull);
      gateway.boundPowerStatusFailure = null;
      final valid = await inspect('pve1', ownUpid);
      expect(valid?.status?.succeeded, isTrue);
      expect(valid?.statusError, isNull);
      expect(ctl.tasks.single.outcome, OperationOutcome.unknown);
      expect(gateway.taskStatusCalls, 3);
      expect(gateway.taskLogCalls, 3);
      expect(gateway.submissions, 0);
    },
  );

  test(
    'late task inspection cannot return logs from another session',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'A',
        address: 'https://a.example',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final old = gateway;
      old.logGate = Completer<TaskLogResult>();
      final task = ctl.serverTasks.single;
      final inspection = ctl.inspectTask(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        node: task.node,
        upid: task.upid,
      );
      await Future<void>.delayed(Duration.zero);
      expect(old.taskLogCalls, 1);
      await ctl.connect(
        name: 'B',
        address: 'https://b.example',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      old.logGate!.complete(old.logResult);
      expect(await inspection, isNull);
      expect(gateway.submissions, 0);
    },
  );

  test('task inspection expires across background and resume', () async {
    for (final readingStatus in [true, false]) {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final generation = ctl.connectionGeneration;
      final task = ctl.serverTasks.single;
      Future<TaskInspection?> inspect() => ctl.inspectTask(
        profileId: ctl.active!.id,
        generation: generation,
        node: task.node,
        upid: task.upid,
      );
      final firstSession = ctl.taskInspectionSession;
      expect(firstSession, isNotNull);
      if (readingStatus) {
        gateway.taskGate = Completer<ServerTaskStatus>();
      } else {
        gateway.logGate = Completer<TaskLogResult>();
      }
      final pending = inspect();
      await Future<void>.delayed(Duration.zero);
      expect(gateway.taskLogCalls, readingStatus ? 0 : 1);

      ctl.setForeground(false);
      expect(ctl.taskInspectionSession, isNull);
      expect(await inspect(), isNull);
      ctl.setForeground(true);
      expect(ctl.connectionGeneration, generation);
      expect(ctl.taskInspectionSession, isNotNull);
      expect(ctl.taskInspectionSession, isNot(firstSession));

      // An expired 401 must not invalidate the newly resumed scope.
      if (readingStatus) {
        gateway.taskGate!.completeError(
          const PveFailure('Expired', status: 401),
        );
        gateway.taskGate = null;
      } else {
        gateway.logGate!.complete(gateway.logResult);
        gateway.logGate = null;
      }
      expect(await pending, isNull);
      expect(ctl.taskInspectionSession, isNotNull);
      expect(gateway.taskLogCalls, readingStatus ? 0 : 1);

      expect((await inspect())?.log?.entries.single.text, 'Task started');
      expect(gateway.taskLogCalls, readingStatus ? 1 : 2);
      expect(gateway.submissions, 0);
    }
  });

  test('task status and log completions expire after network loss', () async {
    for (final readingStatus in [true, false]) {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final generation = ctl.connectionGeneration;
      final task = ctl.serverTasks.single;
      if (readingStatus) {
        gateway.taskGate = Completer<ServerTaskStatus>();
      } else {
        gateway.logGate = Completer<TaskLogResult>();
      }
      final reading = ctl.inspectTask(
        profileId: ctl.active!.id,
        generation: generation,
        node: task.node,
        upid: task.upid,
      );
      await Future<void>.delayed(Duration.zero);
      expect(gateway.taskLogCalls, readingStatus ? 0 : 1);
      ctl.setDeviceNetworkState(DeviceNetworkState.unavailable);
      expect(ctl.connectionGeneration, generation);
      expect(ctl.taskInspectionSession, isNull);
      if (readingStatus) {
        gateway.taskGate!.complete(gateway.taskResult);
      } else {
        gateway.logGate!.complete(gateway.logResult);
      }
      expect(await reading, isNull);
      expect(gateway.taskLogCalls, readingStatus ? 0 : 1);
    }
  });

  test(
    'malformed profile metadata cannot brick valid profiles or new onboarding',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      const valid = ConnectionProfile(
        id: 'valid-profile',
        name: 'Valid',
        endpoint: 'https://valid.example:8006',
      );
      await prefs.setString(
        'profile_metadata_v1',
        jsonEncode([
          {'id': 'bad-type', 'name': 7, 'endpoint': 'https://bad.example:8006'},
          valid.toJson(),
          {'id': 'unsafe', 'name': 'Unsafe', 'endpoint': 'http://bad.example'},
          valid.toJson(),
        ]),
      );

      final recovered = repo.readProfiles();
      expect(recovered, hasLength(2));
      expect(recovered.first.id, valid.id);
      expect(recovered.last.id, 'unsafe');
      // Unsafe stored origins remain removable metadata; DioPveGateway
      // independently refuses them before attaching credentials or sending I/O.
      expect(
        () => DioPveGateway(
          recovered.last,
          const ApiCredentials(tokenId: 'me@pve!test', secret: 'test'),
        ),
        throwsA(isA<FormatException>()),
      );

      await prefs.setString('profile_metadata_v1', '{malformed-json');
      expect(repo.readProfiles(), isEmpty);

      // Native preference types can be corrupt too, not just JSON contents.
      await prefs.setInt('profile_metadata_v1', 7);
      await prefs.setBool('active_profile_v1', true);
      for (final key in [
        'guest_favorites_v1',
        'guest_saved_views_v1',
        'foreground_threshold_rules_v1',
      ]) {
        await prefs.setStringList(key, ['malformed']);
      }
      expect(repo.readProfiles(), isEmpty);
      expect(repo.activeId, isNull);
      expect(repo.readGuestFavorites('valid-profile'), isEmpty);
      expect(repo.readGuestViews('valid-profile'), isEmpty);
      expect(repo.readThresholdAlertRules('valid-profile'), isEmpty);

      final replacement = ConnectionProfile.create(
        name: 'Replacement',
        address: 'https://replacement.example',
      );
      await repo.save(
        replacement,
        const ApiCredentials(tokenId: 'me@pve!test', secret: 'test'),
      );
      expect(repo.readProfiles().single.id, replacement.id);
      await repo.delete(replacement.id);
      for (final key in [
        'guest_favorites_v1',
        'guest_saved_views_v1',
        'foreground_threshold_rules_v1',
      ]) {
        expect(prefs.containsKey(key), isFalse);
      }
    },
  );

  test('onboarding persists the observed server version', () async {
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _Vault());
    final ctl = AppController(
      repository: repo,
      gatewayFactory: (profile, credentials) =>
          _Gateway()..serverVersion = '9.2.4',
    );
    addTearDown(ctl.dispose);

    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!test',
      secret: 'secret',
    );

    expect(repo.readProfiles().single.lastServerVersion, '9.2.4');
    expect(ctl.active?.lastServerVersion, '9.2.4');
  });

  test('activation refreshes version without rewriting credentials', () async {
    final prefs = await SharedPreferences.getInstance();
    final vault = _Vault();
    final repo = ProfileRepository(prefs, vault);
    final profile = ConnectionProfile.create(
      name: 'Lab',
      address: 'https://pve.local',
    ).withServerVersion('8.4.0');
    await repo.save(
      profile,
      const ApiCredentials(tokenId: 'me@pve!test', secret: 'secret'),
    );
    expect(vault.storeCalls, 1);

    final ctl = AppController(
      repository: repo,
      gatewayFactory: (profile, credentials) =>
          _Gateway()..serverVersion = '9.2.7',
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();

    expect(ctl.active?.lastServerVersion, '9.2.7');
    expect(repo.readProfiles().single.lastServerVersion, '9.2.7');
    expect(vault.storeCalls, 1);
  });

  test('profile update preserves identity and local guest metadata', () async {
    final prefs = await SharedPreferences.getInstance();
    final vault = _Vault();
    final repo = ProfileRepository(prefs, vault);
    final profile = ConnectionProfile.create(
      name: 'Lab',
      address: 'https://pve.local',
    );
    const originalCredentials = ApiCredentials(
      tokenId: 'me@pve!old',
      secret: 'old-secret',
    );
    await repo.save(profile, originalCredentials);
    await repo.setGuestFavorite(profile.id, 'qemu:pve1:101', true);
    await repo.saveGuestView(
      profile.id,
      SavedGuestView.create(name: 'Running', status: 'running'),
    );

    final updated = ConnectionProfile(
      id: profile.id,
      name: 'Primary Lab',
      endpoint: 'https://new.example:8006',
      allowInvalidCertificates: true,
    );
    const replacementCredentials = ApiCredentials(
      tokenId: 'me@pve!new',
      secret: 'new-secret',
    );
    await repo.update(updated, replacementCredentials);

    expect(repo.readProfiles(), hasLength(1));
    expect(repo.readProfiles().single.id, profile.id);
    expect(repo.readProfiles().single.name, 'Primary Lab');
    expect(repo.activeId, profile.id);
    expect(repo.readGuestFavorites(profile.id), contains('qemu:pve1:101'));
    expect(repo.readGuestViews(profile.id).single.name, 'Running');
    final stored = await vault.retrieve(profile.id);
    expect(stored?.tokenId, replacementCredentials.tokenId);
    expect(stored?.secret, replacementCredentials.secret);
  });

  test(
    'failed profile update restores metadata and encrypted credentials',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _FailNextStoreVault();
      final repo = ProfileRepository(prefs, vault);
      final profile = ConnectionProfile.create(
        name: 'Lab',
        address: 'https://pve.local',
      );
      const original = ApiCredentials(
        tokenId: 'me@pve!old',
        secret: 'old-secret',
      );
      await repo.save(profile, original);
      vault.failNextStore = true;

      await expectLater(
        repo.update(
          ConnectionProfile(
            id: profile.id,
            name: 'Changed',
            endpoint: 'https://changed.example:8006',
          ),
          const ApiCredentials(tokenId: 'me@pve!new', secret: 'new-secret'),
        ),
        throwsStateError,
      );

      final persisted = repo.readProfiles().single;
      expect(persisted.id, profile.id);
      expect(persisted.name, profile.name);
      expect(persisted.endpoint, profile.endpoint);
      final stored = await vault.retrieve(profile.id);
      expect(stored?.tokenId, original.tokenId);
      expect(stored?.secret, original.secret);
    },
  );

  test(
    'controller profile edit reuses saved token and revalidates before persistence',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      final profile = ConnectionProfile.create(
        name: 'Lab',
        address: 'https://pve.local',
      );
      const credentials = ApiCredentials(
        tokenId: 'me@pve!test',
        secret: 'test-secret',
      );
      await repo.save(profile, credentials);
      final createdGateways = <ConnectionProfile>[];
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (candidate, credential) {
          createdGateways.add(candidate);
          expect(credential.tokenId, credentials.tokenId);
          expect(credential.secret, credentials.secret);
          return _Gateway();
        },
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();

      await ctl.updateConnection(
        profileId: profile.id,
        name: 'Edited Lab',
        address: 'https://edited.example',
      );

      expect(createdGateways, isNotEmpty);
      expect(createdGateways.last.id, profile.id);
      expect(createdGateways.last.endpoint, 'https://edited.example:8006');
      expect(repo.readProfiles().single.id, profile.id);
      expect(repo.readProfiles().single.name, 'Edited Lab');
      final stored = await vault.retrieve(profile.id);
      expect(stored?.tokenId, credentials.tokenId);
      expect(stored?.secret, credentials.secret);
      expect(
        vault.storeCalls,
        1,
        reason: 'Unchanged credentials must not be rewritten',
      );
    },
  );

  test('overlapping profile saves cannot lose another profile', () async {
    final prefs = await SharedPreferences.getInstance();
    final vault = _PausedStoreVault();
    final repo = ProfileRepository(prefs, vault);
    final a = ConnectionProfile.create(name: 'A', address: 'https://a.example');
    final b = ConnectionProfile.create(name: 'B', address: 'https://b.example');
    const creds = ApiCredentials(tokenId: 'me@pve!test', secret: 'test');
    final first = repo.save(a, creds);
    final second = repo.save(b, creds);
    await vault.started.future;
    vault.gate.complete();
    await Future.wait([first, second]);
    expect(repo.readProfiles().map((profile) => profile.id), [a.id, b.id]);
    expect(vault.values.keys.toSet(), {a.id, b.id});
  });

  test(
    'a partial vault write is rolled back and a failed write does not poison the queue',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _FailingStoreVault();
      final repo = ProfileRepository(prefs, vault);
      final profile = ConnectionProfile.create(
        name: 'Lab',
        address: 'https://pve.local',
      );
      const creds = ApiCredentials(tokenId: 'me@pve!test', secret: 'test');
      await expectLater(repo.save(profile, creds), throwsStateError);
      expect(vault.values, isEmpty);
      expect(repo.readProfiles(), isEmpty);
      await repo.setActive(null);
      expect(repo.activeId, isNull);
    },
  );

  test(
    'deleted connections cannot be recreated by a late favorite update',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      final profile = ConnectionProfile.create(
        name: 'Lab',
        address: 'https://pve.local',
      );
      await repo.save(
        profile,
        const ApiCredentials(tokenId: 'me@pve!test', secret: 'test'),
      );
      await repo.delete(profile.id);
      await expectLater(
        repo.setGuestFavorite(profile.id, 'qemu:pve1:101', true),
        throwsStateError,
      );
      expect(repo.readGuestFavorites(profile.id), isEmpty);
    },
  );

  test(
    'deletion cannot override a connection selected while vault I/O is pending',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _PausedVault();
      final repo = ProfileRepository(prefs, vault);
      final profiles = [
        for (final name in ['a', 'b', 'c'])
          ConnectionProfile.create(
            name: name,
            address: 'https://$name.example',
          ),
      ];
      for (final profile in profiles) {
        await repo.save(
          profile,
          const ApiCredentials(tokenId: 'me@pve!test', secret: 'test'),
        );
      }
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (p, c) => _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      final deleting = ctl.deleteProfile(profiles.last.id);
      // Activation is intentionally started without waiting: repository writes
      // are serialized behind the pending deletion.
      final activating = ctl.activate(profiles[1]);
      vault.removeGate.complete();
      await Future.wait([deleting, activating]);
      expect(ctl.active!.id, profiles[1].id);
      expect(repo.activeId, profiles[1].id);
    },
  );

  test('a connection pending deletion cannot be reactivated', () async {
    final prefs = await SharedPreferences.getInstance();
    final vault = _PausedVault();
    final repo = ProfileRepository(prefs, vault);
    final a = ConnectionProfile.create(name: 'A', address: 'https://a.example');
    final b = ConnectionProfile.create(name: 'B', address: 'https://b.example');
    for (final profile in [a, b]) {
      await repo.save(
        profile,
        const ApiCredentials(tokenId: 'me@pve!test', secret: 'test'),
      );
    }
    final ctl = AppController(
      repository: repo,
      gatewayFactory: (p, c) => _Gateway(),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    final deleting = ctl.deleteProfile(a.id);
    await ctl.activate(a);
    expect(ctl.active!.id, b.id);
    vault.removeGate.complete();
    await deleting;
    expect(ctl.active!.id, b.id);
  });

  test(
    'a hung old-session poll never blocks or changes new-session tasks',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (p, c) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'A',
        address: 'https://a.example',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final old = gateway;
      old.taskGate = Completer<ServerTaskStatus>();
      old.taskStarted = Completer<void>();
      await ctl.runAction(
        ctl.inventory!.guests.single,
        GuestAction.shutdown,
        profileId: ctl.active!.id,
      );
      await old.taskStarted!.future;
      await ctl.connect(
        name: 'B',
        address: 'https://b.example',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      gateway.taskResult = const ServerTaskStatus(
        status: 'stopped',
        exitStatus: 'OK',
      );
      // Only the independent post-task inventory has changed. The
      // direct preflight still reports the prior running guest.
      gateway.inventoryResources = [
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {
          'type': 'qemu',
          'vmid': 101,
          'node': 'pve1',
          'name': 'Web',
          'status': 'stopped',
        },
      ];
      final guest = ctl.inventory!.guests.single;
      final completed = Completer<void>();
      ctl.addListener(() {
        if (!completed.isCompleted &&
            ctl.tasks.isNotEmpty &&
            ctl.tasks.single.outcome == OperationOutcome.succeeded &&
            !ctl.isGuestActionBlocked(guest)) {
          completed.complete();
        }
      });
      await ctl.runAction(
        guest,
        GuestAction.shutdown,
        profileId: ctl.active!.id,
      );
      await completed.future.timeout(const Duration(seconds: 2));
      old.taskGate!.completeError(StateError('Old connection closed'));
      await Future<void>.delayed(Duration.zero);
      expect(ctl.tasks.single.outcome, OperationOutcome.succeeded);
      expect(ctl.active!.name, 'B');
    },
  );

  test('backgrounding during preflight prevents a late POST', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (p, c) => gateway = _Gateway(),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!test',
      secret: 'test',
    );
    gateway.preflight = Completer<String>();
    final action = ctl.runAction(
      ctl.inventory!.guests.single,
      GuestAction.shutdown,
      profileId: ctl.active!.id,
    );
    ctl.setForeground(false);
    gateway.preflight!.complete('running');
    await expectLater(action, throwsA(isA<PveFailure>()));
    expect(gateway.submissions, 0);
    final before = gateway.inventoryCalls;
    ctl.setForeground(true);
    await ctl.refresh();
    expect(gateway.inventoryCalls, before + 1);
  });

  test(
    'disposal during onboarding does not persist a late connection',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final gateway = _Gateway()..inventoryGate = Completer<Inventory>();
      final repo = ProfileRepository(prefs, _Vault());
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (p, c) => gateway,
      );
      final connecting = ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      await Future<void>.delayed(Duration.zero);
      ctl.dispose();
      gateway.inventoryGate!.complete(Inventory.fromResources([]));
      await expectLater(connecting, throwsA(isA<PveFailure>()));
      expect(repo.readProfiles(), isEmpty);
    },
  );

  test(
    'disposal during secure persistence rolls back a late connection',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _PausedStoreVault();
      final repo = ProfileRepository(prefs, vault);
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (profile, credentials) => _Gateway(),
      );
      final connecting = ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      await vault.started.future;
      ctl.dispose();
      vault.gate.complete();

      await expectLater(connecting, throwsA(isA<PveFailure>()));
      expect(repo.readProfiles(), isEmpty);
      expect(repo.activeId, isNull);
      expect(vault.values, isEmpty);
    },
  );

  test('future-dated inventory cannot authorize writes', () async {
    final prefs = await SharedPreferences.getInstance();
    final ctl = AppController(repository: ProfileRepository(prefs, _Vault()));
    addTearDown(ctl.dispose);
    ctl.inventory = Inventory.fromResources(
      [],
      fetchedAt: DateTime.now().add(const Duration(hours: 1)),
    );
    expect(ctl.isInventoryFresh, isFalse);
  });

  test(
    'TLS opt-in persists across restart without affecting other profiles',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      final seen = <ConnectionProfile>[];
      PveGateway factory(
        ConnectionProfile profile,
        ApiCredentials credentials,
      ) {
        seen.add(profile);
        return _Gateway();
      }

      final ctl = AppController(repository: repo, gatewayFactory: factory);
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://lab.example',
        tokenId: 'me@pve!app',
        secret: 'test-secret',
        allowInvalidCertificates: true,
      );
      expect(seen.every((profile) => profile.allowInvalidCertificates), isTrue);
      final lab = ctl.active!;
      await ctl.connect(
        name: 'Strict',
        address: 'https://strict.example',
        tokenId: 'me@pve!app',
        secret: 'test-secret',
      );
      expect(ctl.active!.allowInvalidCertificates, isFalse);
      expect(seen.last.allowInvalidCertificates, isFalse);
      await ctl.activate(lab);
      final restarted = AppController(
        repository: repo,
        gatewayFactory: factory,
      );
      addTearDown(restarted.dispose);
      await restarted.initialize();
      expect(restarted.active!.allowInvalidCertificates, isTrue);
      expect(seen.last.allowInvalidCertificates, isTrue);
      expect(repo.readProfiles().last.allowInvalidCertificates, isFalse);
    },
  );

  test('profile secrets are outside unencrypted preference records', () async {
    final prefs = await SharedPreferences.getInstance();
    final vault = _Vault();
    final repo = ProfileRepository(prefs, vault);
    final profile = ConnectionProfile.create(
      name: 'Lab',
      address: 'https://pve.local',
    );
    const creds = ApiCredentials(tokenId: 'me@pve!app', secret: 's3cr3t');
    await repo.save(profile, creds);
    expect(prefs.getString('profile_metadata_v1'), isNot(contains('s3cr3t')));
    expect(
      prefs.getString('profile_metadata_v1'),
      isNot(contains('me@pve!app')),
    );
    expect((await vault.retrieve(profile.id))?.secret, 's3cr3t');
    await repo.delete(profile.id);
    expect(await vault.retrieve(profile.id), isNull);
  });

  test('submits a guarded write only once and tracks a UPID', () async {
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _Vault());
    final gateways = <_Gateway>[];
    final ctl = AppController(
      repository: repo,
      gatewayFactory: (p, c) {
        final gateway = _Gateway();
        gateways.add(gateway);
        return gateway;
      },
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local:8006',
      tokenId: 'me@pve!app',
      secret: 's3cr3t',
    );
    final guest = ctl.inventory!.guests.single;
    await ctl.runAction(guest, GuestAction.shutdown, profileId: ctl.active!.id);
    expect(gateways.last.submissions, 1);
    expect(ctl.tasks.length, 1);
    expect(ctl.tasks.single.outcome, OperationOutcome.running);
  });

  test('template inventory can never authorize a power mutation', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (profile, credentials) =>
          gateway = _Gateway()
            ..inventoryResources = [
              {'type': 'node', 'node': 'pve1', 'status': 'online'},
              {
                'type': 'qemu',
                'vmid': 900,
                'node': 'pve1',
                'name': 'Ubuntu template',
                'status': 'stopped',
                'template': 1,
              },
            ],
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 's3cr3t',
    );

    final template = ctl.inventory!.guests.single;
    expect(template.isTemplate, isTrue);
    await expectLater(
      ctl.runAction(template, GuestAction.start, profileId: ctl.active!.id),
      throwsA(isA<PveFailure>()),
    );
    expect(gateway.submissions, 0);
  });

  test('stale or changed guest state blocks dangerous mutation', () async {
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _Vault());
    late _Gateway gateway;
    final ctl = AppController(
      repository: repo,
      gatewayFactory: (p, c) {
        gateway = _Gateway();
        return gateway;
      },
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 's3cr3t',
    );
    gateway.status = 'stopped';
    final guest = ctl.inventory!.guests.single;
    await expectLater(
      ctl.runAction(guest, GuestAction.shutdown, profileId: ctl.active!.id),
      throwsA(isA<PveFailure>()),
    );
    expect(gateway.submissions, 0);
  });

  test(
    'double submission is blocked during preflight and while task runs',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final gateways = <_Gateway>[];
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (p, c) {
          final gateway = _Gateway();
          gateways.add(gateway);
          return gateway;
        },
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      final gateway = gateways.last;
      final guest = ctl.inventory!.guests.single;
      final profileId = ctl.active!.id;
      gateway.preflight = Completer<String>();

      final first = ctl.runAction(
        guest,
        GuestAction.shutdown,
        profileId: profileId,
      );
      expect(ctl.isGuestActionBlocked(guest), isTrue);
      await expectLater(
        ctl.runAction(guest, GuestAction.shutdown, profileId: profileId),
        throwsA(isA<PveFailure>()),
      );
      expect(gateway.submissions, 0);
      gateway.preflight!.complete('running');
      await first;
      expect(gateway.submissions, 1);
      expect(ctl.isGuestActionBlocked(guest), isTrue);
      await expectLater(
        ctl.runAction(guest, GuestAction.reboot, profileId: profileId),
        throwsA(isA<PveFailure>()),
      );
      expect(gateway.submissions, 1);
    },
  );

  test('ambiguous POST failure blocks further writes to that guest', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (p, c) => gateway = _Gateway(),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 's3cr3t',
    );
    final guest = ctl.inventory!.guests.single;
    final profileId = ctl.active!.id;
    gateway.submissionError = const PveFailure(
      'Timed out after submit; check task history.',
      mayHaveExecuted: true,
    );
    await expectLater(
      ctl.runAction(guest, GuestAction.shutdown, profileId: profileId),
      throwsA(isA<PveFailure>()),
    );
    expect(ctl.isGuestActionBlocked(guest), isTrue);
    gateway.submissionError = null;
    await expectLater(
      ctl.runAction(guest, GuestAction.stop, profileId: profileId),
      throwsA(isA<PveFailure>()),
    );
    expect(gateway.submissions, 1);
  });

  test('replaced inventory snapshot cannot authorize a stale guest', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (p, c) => gateway = _Gateway(),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 's3cr3t',
    );
    final oldGuest = ctl.inventory!.guests.single;
    await ctl.refresh();
    await expectLater(
      ctl.runAction(oldGuest, GuestAction.shutdown, profileId: ctl.active!.id),
      throwsA(isA<PveFailure>()),
    );
    expect(gateway.submissions, 0);
  });

  test('profile activation during preflight cancels the old action', () async {
    final prefs = await SharedPreferences.getInstance();
    final gateways = <_Gateway>[];
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (p, c) {
        final gateway = _Gateway();
        gateways.add(gateway);
        return gateway;
      },
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 's3cr3t',
    );
    final previous = gateways.last;
    final guest = ctl.inventory!.guests.single;
    previous.preflight = Completer<String>();
    final action = ctl.runAction(
      guest,
      GuestAction.shutdown,
      profileId: ctl.active!.id,
    );
    await ctl.activate(ctl.active!);
    previous.preflight!.complete('running');
    await expectLater(action, throwsA(isA<PveFailure>()));
    expect(previous.submissions, 0);
    expect(gateways.last.submissions, 0);
    expect(ctl.tasks, isEmpty);
  });

  test(
    'terminal UPID result releases a guest for a new verified action',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (p, c) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      gateway.taskResult = const ServerTaskStatus(
        status: 'stopped',
        exitStatus: 'OK',
      );
      // Only the independent post-task inventory has changed. The
      // direct preflight still reports the prior running guest.
      gateway.inventoryResources = [
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {
          'type': 'qemu',
          'vmid': 101,
          'node': 'pve1',
          'name': 'Web',
          'status': 'stopped',
        },
      ];
      final guest = ctl.inventory!.guests.single;
      await ctl.runAction(
        guest,
        GuestAction.shutdown,
        profileId: ctl.active!.id,
      );
      // Polling is asynchronous and reconciliation replaces the old snapshot.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctl.tasks.single.outcome, OperationOutcome.succeeded);
      expect(ctl.isGuestActionBlocked(guest), isFalse);
      expect(ctl.inventory!.guests.single, isNot(same(guest)));
    },
  );

  test(
    'deleting an active profile invalidates preflight before vault I/O completes',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _PausedVault();
      final gateways = <_Gateway>[];
      final ctl = AppController(
        repository: ProfileRepository(prefs, vault),
        gatewayFactory: (p, c) {
          final gateway = _Gateway();
          gateways.add(gateway);
          return gateway;
        },
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      final gateway = gateways.last;
      final guest = ctl.inventory!.guests.single;
      final profileId = ctl.active!.id;
      gateway.preflight = Completer<String>();
      final action = ctl.runAction(
        guest,
        GuestAction.shutdown,
        profileId: profileId,
      );

      final deleting = ctl.deleteProfile(profileId);
      expect(ctl.active, isNull);
      gateway.preflight!.complete('running');
      await expectLater(action, throwsA(isA<PveFailure>()));
      expect(gateway.submissions, 0);

      vault.removeGate.complete();
      await deleting;
      expect(ctl.profiles, isEmpty);
    },
  );

  test('refresh loads storage and recent server task history', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (p, c) => gateway = _Gateway(),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 's3cr3t',
    );
    expect(ctl.storages.single.id, 'local');
    expect(ctl.serverTasks.single.operationLabel, 'Start VM');
    expect(ctl.storageMessage, isNull);
    expect(ctl.serverTaskMessage, isNull);

    gateway.storageResult = ReadCollection(
      values: const <StoragePool>[],
      permissionDeniedNodes: 1,
    );
    gateway.recentTaskResult = ReadCollection(
      values: const <RecentServerTask>[],
      failedNodes: 1,
    );
    await ctl.refresh();
    expect(ctl.storageMessage, contains('denied access'));
    expect(ctl.serverTaskMessage, contains('unavailable'));
  });

  test('supplemental 401 marks live inventory unsafe for mutations', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (p, c) => gateway = _Gateway(),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 's3cr3t',
    );
    expect(ctl.isInventoryFresh, isTrue);
    gateway.storageFailure = const PveFailure(
      'Authentication failed. Check or rotate your API token.',
      status: 401,
    );
    await ctl.refresh();
    expect(ctl.message, contains('Authentication failed'));
    expect(ctl.isInventoryFresh, isFalse);
    final guest = ctl.inventory!.guests.single;
    await expectLater(
      ctl.runAction(guest, GuestAction.shutdown, profileId: ctl.active!.id),
      throwsA(isA<PveFailure>()),
    );
    expect(gateway.submissions, 0);
  });

  test(
    'refresh is single-flight and does not issue overlapping inventory reads',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final gateways = <_Gateway>[];
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (p, c) {
          final gateway = _Gateway();
          gateways.add(gateway);
          return gateway;
        },
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      final gateway = gateways.last;
      final baseline = gateway.inventoryCalls;
      gateway.inventoryGate = Completer<Inventory>();
      final first = ctl.refresh();
      final second = ctl.refresh();
      expect(gateway.inventoryCalls, baseline + 1);
      gateway.inventoryGate!.complete(
        Inventory.fromResources([
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {'type': 'qemu', 'vmid': 101, 'node': 'pve1', 'status': 'running'},
        ]),
      );
      await Future.wait([first, second]);
      expect(gateway.inventoryCalls, baseline + 1);
    },
  );

  test(
    'task verification TTL becomes unknown and keeps the guest blocked',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (p, c) => gateway = _Gateway(),
        taskVerificationTtl: Duration.zero,
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      final guest = ctl.inventory!.guests.single;
      final reads = gateway.inventoryCalls;
      await ctl.runAction(
        guest,
        GuestAction.shutdown,
        profileId: ctl.active!.id,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctl.tasks.single.outcome, OperationOutcome.unknown);
      expect(ctl.isGuestActionBlocked(guest), isTrue);
      expect(gateway.submissions, 1);
      expect(gateway.taskStatusCalls, 0);
      expect(gateway.inventoryCalls, reads);
    },
  );

  test(
    'same VMID in another profile cannot authorize the old profile action',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final gateways = <_Gateway>[];
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (p, c) {
          final gateway = _Gateway();
          gateways.add(gateway);
          return gateway;
        },
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Cluster A',
        address: 'https://a.example',
        tokenId: 'me@pve!app',
        secret: 'a-secret',
      );
      final profileA = ctl.active!.id;
      final guestA = ctl.inventory!.guests.single;
      await ctl.connect(
        name: 'Cluster B',
        address: 'https://b.example',
        tokenId: 'me@pve!app',
        secret: 'b-secret',
      );
      final submissionsBefore = gateways.fold<int>(
        0,
        (total, gateway) => total + gateway.submissions,
      );
      await expectLater(
        ctl.runAction(guestA, GuestAction.shutdown, profileId: profileA),
        throwsA(isA<PveFailure>()),
      );
      expect(ctl.active!.id, isNot(profileA));
      expect(
        gateways.fold<int>(0, (total, gateway) => total + gateway.submissions),
        submissionsBefore,
      );
    },
  );

  test(
    'repository rejects duplicate profile metadata before overwriting its secret',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      const profile = ConnectionProfile(
        id: 'fixed-id',
        name: 'Lab',
        endpoint: 'https://pve.local:8006',
      );
      const first = ApiCredentials(tokenId: 'me@pve!app', secret: 'first');
      const second = ApiCredentials(tokenId: 'me@pve!app', secret: 'second');
      await repo.save(profile, first);
      await expectLater(repo.save(profile, second), throwsA(isA<StateError>()));
      expect((await vault.retrieve(profile.id))?.secret, 'first');
    },
  );

  test(
    'malformed guest inventory remains readable but cannot authorize writes',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (p, c) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      gateway.inventoryGate = Completer<Inventory>();
      final refresh = ctl.refresh();
      gateway.inventoryGate!.complete(
        Inventory.fromResources([
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {'type': 'qemu', 'vmid': 101, 'node': 'pve1', 'status': 'running'},
          {'type': 'qemu', 'vmid': 101, 'status': 'running'},
        ]),
      );
      await refresh;
      expect(ctl.isInventoryFresh, isTrue);
      expect(ctl.isInventoryWriteSafe, isFalse);
      expect(ctl.inventoryWarning, contains('malformed guest'));
      final guest = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runAction(guest, GuestAction.shutdown, profileId: ctl.active!.id),
        throwsA(isA<PveFailure>()),
      );
      expect(gateway.submissions, 0);
    },
  );

  test(
    'preflight 401 invalidates cached authorization for all writes',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (p, c) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      final guest = ctl.inventory!.guests.single;
      gateway.preflight = Completer<String>();
      final action = ctl.runAction(
        guest,
        GuestAction.shutdown,
        profileId: ctl.active!.id,
      );
      gateway.preflight!.completeError(
        const PveFailure(
          'Authentication failed. Check or rotate your API token.',
          status: 401,
        ),
      );
      await expectLater(action, throwsA(isA<PveFailure>()));
      expect(ctl.message, contains('Authentication failed'));
      expect(ctl.isInventoryFresh, isFalse);
      expect(gateway.submissions, 0);
    },
  );

  test(
    'task polling 401 invalidates cached authorization without claiming outcome',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (p, c) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      gateway.taskFailure = const PveFailure(
        'Authentication failed. Check or rotate your API token.',
        status: 401,
      );
      final guest = ctl.inventory!.guests.single;
      await ctl.runAction(
        guest,
        GuestAction.shutdown,
        profileId: ctl.active!.id,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctl.message, contains('Authentication failed'));
      expect(ctl.tasks.single.outcome, OperationOutcome.unknown);
      expect(ctl.isGuestActionBlocked(guest), isTrue);
      expect(gateway.taskStatusCalls, 1);
    },
  );

  test(
    'guest favorites persist per profile and are removed with profile',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      const creds = ApiCredentials(tokenId: 'me@pve!app', secret: 'secret');
      const first = ConnectionProfile(
        id: 'profile-a',
        name: 'Cluster A',
        endpoint: 'https://a.example',
      );
      const second = ConnectionProfile(
        id: 'profile-b',
        name: 'Cluster B',
        endpoint: 'https://b.example',
      );
      await repo.save(first, creds);
      await repo.save(second, creds);
      await repo.setGuestFavorite(first.id, 'qemu:pve1:101', true);
      await repo.setGuestFavorite(second.id, 'lxc:pve2:202', true);

      expect(repo.readGuestFavorites(first.id), {'qemu:pve1:101'});
      expect(repo.readGuestFavorites(second.id), {'lxc:pve2:202'});

      await repo.delete(first.id);
      expect(repo.readGuestFavorites(first.id), isEmpty);
      expect(repo.readGuestFavorites(second.id), {'lxc:pve2:202'});
    },
  );

  test(
    'node favorites follow the current profile, survive activation and clear on deletion',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (_, _) => _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'A',
        address: 'https://a.example',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final first = ctl.active!;
      final original = ctl.inventory!.nodes.single;
      final generation = ctl.connectionGeneration;
      await ctl.setNodeFavorite(
        original,
        true,
        expectedProfileId: first.id,
        generation: generation,
      );
      expect(ctl.favoriteNodes, {'pve1'});
      expect(repo.readGuestFavorites(first.id), isEmpty);
      expect(vault.storeCalls, 1);
      await ctl.connect(
        name: 'B',
        address: 'https://b.example',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final second = ctl.active!;
      expect(ctl.favoriteNodes, isEmpty);
      await ctl.setNodeFavorite(
        original,
        true,
        expectedProfileId: first.id,
        generation: generation,
      );
      expect(repo.readNodeFavorites(second.id), isEmpty);
      await ctl.activate(first);
      expect(ctl.favoriteNodes, {'pve1'});
      await ctl.setNodeFavorite(
        ctl.inventory!.nodes.single,
        false,
        expectedProfileId: first.id,
        generation: generation,
      );
      await ctl.setNodeFavorite(
        original,
        false,
        expectedProfileId: first.id,
        generation: ctl.connectionGeneration,
      );
      expect(repo.readNodeFavorites(first.id), {'pve1'});
      await ctl.deleteProfile(first.id);
      expect(repo.readNodeFavorites(first.id), isEmpty);
      expect(ctl.favoriteNodes, isEmpty);
      expect(vault.storeCalls, 2);
    },
  );

  test(
    'node favorites isolate malformed values and expire when the endpoint changes',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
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
      const creds = ApiCredentials(tokenId: 'me@pve!test', secret: 'test');
      await repo.save(a, creds);
      await repo.save(b, creds);
      await prefs.setStringList('node_favorites_v1:a', [
        'x',
        '',
        'Unknown',
        'a/q',
        ' x',
        'x',
      ]);
      expect(repo.readNodeFavorites(a.id), {'x'});
      await Future.wait([
        repo.setNodeFavorite(a, 'y', true),
        repo.setNodeFavorite(a, 'z', true),
        repo.setNodeFavorite(b, 'x', true),
      ]);
      expect(repo.readNodeFavorites(a.id), {'x', 'y', 'z'});
      await repo.updateConfigurationMetadata(
        const ConnectionProfile(
          id: 'a',
          name: 'Edited',
          endpoint: 'https://else.example',
        ),
      );
      expect(repo.readNodeFavorites(a.id), isEmpty);
      await expectLater(
        repo.setNodeFavorite(a, 'stale', true),
        throwsStateError,
      );
      await repo.delete(a.id);
      await expectLater(
        repo.setNodeFavorite(a, 'late', true),
        throwsStateError,
      );
      expect(repo.readNodeFavorites(a.id), isEmpty);
      expect(repo.readNodeFavorites(b.id), {'x'});
      await repo.setNodeFavorite(b, 'x', false);
      expect(prefs.containsKey('node_favorites_v1:b'), isFalse);
      expect(vault.storeCalls, 2);
    },
  );

  for (final (label, type) in [
    ('pve1', NodePage),
    ('local-lvm', StoragePage),
    ('Web', GuestPage),
  ]) {
    testWidgets(
      'Home recent shortcuts reopen $type at 200% text and expire on background',
      (tester) async {
        final (controller, gateway) = await _auditController();
        addTearDown(controller.dispose);
        final reads = gateway.inventoryCalls;
        tester.view.physicalSize = const Size(320, 880);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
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
        final scroll = find
            .descendant(
              of: find.byKey(const Key('home-overview-list')),
              matching: find.byType(Scrollable),
            )
            .first;
        final shortcut = find.byKey(const Key('home-recent-0'));
        expect(shortcut, findsNothing);
        final target = find.text(label).hitTestable();
        await tester.scrollUntilVisible(target, 160, scrollable: scroll);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(find.byType(type), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          shortcut.hitTestable(),
          -160,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: shortcut, matching: find.textContaining(label)),
          findsOneWidget,
        );
        expect(tester.getSize(shortcut).height, greaterThanOrEqualTo(48));
        await tester.tap(shortcut);
        await tester.pumpAndSettle();
        expect(find.byType(type), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('home-recent-1')), findsNothing);
        final tap = tester.widget<OutlinedButton>(shortcut).onPressed!;
        controller.setForeground(false);
        tap();
        await tester.pumpAndSettle();
        expect(find.byType(type), findsNothing);
        expect(shortcut, findsNothing);
        expect(gateway.inventoryCalls, reads);
        expect(gateway.submissions, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'recent shortcuts use distinct exact targets, reset on refresh, and never cross sessions',
    () async {
      final (controller, gateway) = await _auditController();
      addTearDown(controller.dispose);
      final first = controller.inventory!.nodes.first;
      final second = controller.inventory!.nodes.last;
      final guest = controller.inventory!.guests.single;
      final pool = controller.storages.first;
      final initial = controller.recentResourceScope!;
      final calls = gateway.inventoryCalls;
      void visit(Object target) => controller.rememberResource(initial, target);
      visit(first);
      visit(second);
      visit(guest);
      visit(pool);
      expect(controller.recentResources, [pool, guest, second]);
      visit(guest);
      expect(controller.recentResources, [guest, pool, second]);
      visit(Node(name: first.name, status: first.status));
      visit(Object());
      expect(controller.recentResources, [guest, pool, second]);
      expect(gateway.inventoryCalls, calls);
      controller.storageMessage = 'Incomplete data';
      expect(controller.recentResources, [guest, second]);
      await controller.refresh();
      expect(controller.recentResources, isEmpty);
      visit(controller.inventory!.nodes.first);
      expect(controller.recentResources, isEmpty);
      final refreshed = controller.recentResourceScope!;
      controller.rememberResource(refreshed, controller.inventory!.nodes.first);
      expect(controller.recentResources, hasLength(1));
      await controller.activate(controller.active!);
      controller.rememberResource(refreshed, controller.inventory!.nodes.first);
      expect(controller.recentResources, isEmpty);
      final reconnected = controller.recentResourceScope!;
      controller.rememberResource(reconnected, controller.storages.first);
      expect(controller.recentResources, hasLength(1));
      await controller.connect(
        name: 'Other',
        address: 'https://other.example',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      controller.rememberResource(reconnected, controller.storages.first);
      expect(controller.recentResources, isEmpty);
      controller.rememberResource(
        controller.recentResourceScope!,
        controller.storages.first,
      );
      expect(controller.recentResources, hasLength(1));
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      expect(controller.recentResources, isEmpty);
      expect(controller.recentResourceScope, isNull);
    },
  );

  test(
    'recent shortcuts reject ambiguous resources and incomplete inventory',
    () async {
      final (controller, _) = await _auditController();
      addTearDown(controller.dispose);
      final node = controller.inventory!.nodes.first;
      controller.inventory = Inventory(
        nodes: [node, node],
        guests: const [],
        fetchedAt: DateTime.now(),
      );
      controller.rememberResource(controller.recentResourceScope!, node);
      expect(controller.recentResources, isEmpty);
      controller.inventoryWarning = 'Incomplete';
      expect(controller.recentResourceScope, isNull);
    },
  );

  test('controller favorites do not leak across connection profiles', () async {
    final prefs = await SharedPreferences.getInstance();
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (p, c) => _Gateway(),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Cluster A',
      address: 'https://a.example',
      tokenId: 'me@pve!app',
      secret: 'a-secret',
    );
    final profileA = ctl.active!;
    final guestA = ctl.inventory!.guests.single;
    await ctl.setGuestFavorite(guestA, true);
    expect(ctl.isGuestFavorite(guestA), isTrue);

    await ctl.connect(
      name: 'Cluster B',
      address: 'https://b.example',
      tokenId: 'me@pve!app',
      secret: 'b-secret',
    );
    final guestB = ctl.inventory!.guests.single;
    expect(ctl.isGuestFavorite(guestB), isFalse);

    await ctl.activate(profileA);
    expect(ctl.isGuestFavorite(ctl.inventory!.guests.single), isTrue);
  });

  test(
    'terminal task reconciliation waits for a post-terminal inventory read',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final guest = ctl.inventory!.guests.single;
      gateway.taskGate = Completer<ServerTaskStatus>();
      gateway.taskStarted = Completer<void>();
      await ctl.runAction(
        guest,
        GuestAction.shutdown,
        profileId: ctl.active!.id,
      );
      await gateway.taskStarted!.future;
      final before = gateway.inventoryCalls;
      gateway.inventoryGate = Completer<Inventory>();
      final earlierRefresh = ctl.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(gateway.inventoryCalls, before + 1);

      gateway.taskGate!.complete(
        const ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(ctl.isGuestActionBlocked(guest), isTrue);

      final reconciled = Completer<void>();
      ctl.addListener(() {
        if (!reconciled.isCompleted && !ctl.isGuestActionBlocked(guest)) {
          reconciled.complete();
        }
      });
      gateway.inventoryGate!.complete(
        Inventory.fromResources([
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {
            'type': 'qemu',
            'vmid': 101,
            'node': 'pve1',
            'name': 'Web',
            'status': 'stopped',
          },
        ]),
      );
      await earlierRefresh;
      await reconciled.future.timeout(const Duration(seconds: 3));
      expect(gateway.inventoryCalls, before + 2);
      expect(ctl.tasks.single.outcome, OperationOutcome.succeeded);
      expect(ctl.isGuestActionBlocked(guest), isFalse);
    },
  );

  test(
    'a favorite tap from an old profile cannot change a new profile',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (profile, credentials) => _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'A',
        address: 'https://a.example',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final oldProfile = ctl.active!.id;
      final oldGuest = ctl.inventory!.guests.single;
      await ctl.connect(
        name: 'B',
        address: 'https://b.example',
        tokenId: 'me@pve!test',
        secret: 'test',
      );
      final newProfile = ctl.active!.id;
      await ctl.toggleGuestFavorite(oldGuest, expectedProfileId: oldProfile);
      expect(repo.readGuestFavorites(newProfile), isEmpty);
      expect(repo.readGuestFavorites(oldProfile), isEmpty);
      expect(ctl.favoriteGuests, isEmpty);
      await ctl.toggleGuestFavorite(
        ctl.inventory!.guests.single,
        expectedProfileId: newProfile,
      );
      expect(repo.readGuestFavorites(newProfile), isNotEmpty);
      expect(repo.readGuestFavorites(oldProfile), isEmpty);
    },
  );

  test('saved guest views reject stale profile writes', () async {
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _Vault());
    final a = ConnectionProfile.create(name: 'A', address: 'https://a.example');
    final b = ConnectionProfile.create(name: 'B', address: 'https://b.example');
    const credentials = ApiCredentials(tokenId: 'me@pve!test', secret: 'test');
    await repo.save(a, credentials);
    await repo.save(b, credentials);
    final ctl = AppController(
      repository: repo,
      gatewayFactory: (profile, credentials) => _Gateway(),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.activate(a);
    final view = SavedGuestView.create(name: 'Stopped', status: 'stopped');
    await ctl.activate(b);

    expect(await ctl.saveGuestView(view, expectedProfileId: a.id), isNull);
    expect(repo.readGuestViews(a.id), isEmpty);
    expect(repo.readGuestViews(b.id), isEmpty);

    final saved = await ctl.saveGuestView(view, expectedProfileId: b.id);
    expect(saved?.name, 'Stopped');
    expect(ctl.guestSavedViews.single.name, 'Stopped');
    expect(repo.readGuestViews(a.id), isEmpty);
  });

  for (final scenario in [
    'latest resume',
    'background again',
    'rejected token',
  ]) {
    test('a slow foreground refresh respects $scenario', () async {
      final repo = ProfileRepository(
        await SharedPreferences.getInstance(),
        _Vault(),
      );
      final gateway = _Gateway();
      final controller = AppController(
        repository: repo,
        gatewayFactory: (_, _) => gateway,
      );
      addTearDown(controller.dispose);
      await controller.connect(
        name: 'Lab',
        address: 'https://pve.invalid',
        tokenId: 'fixture@pve!app',
        secret: 'synthetic',
      );
      final before = gateway.inventoryCalls;
      final oldSnapshot = Completer<Inventory>();
      gateway.inventoryGate = oldSnapshot;
      final pending = controller.refresh();
      expect(gateway.inventoryCalls, before + 1);

      controller.setForeground(false);
      controller.setForeground(true);
      controller.setForeground(false);
      controller.setForeground(true);
      if (scenario == 'background again') controller.setForeground(false);
      expect(gateway.inventoryCalls, before + 1);

      final refreshed = Completer<void>();
      controller.addListener(() {
        if (!refreshed.isCompleted &&
            !controller.refreshing &&
            gateway.inventoryCalls == before + 2) {
          refreshed.complete();
        }
      });
      gateway.inventoryGate = null;
      if (scenario == 'rejected token') {
        oldSnapshot.completeError(
          const PveFailure('Fixture token rejected.', status: 401),
        );
      } else {
        oldSnapshot.complete(
          Inventory.fromResources([
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
            {
              'type': 'qemu',
              'vmid': 101,
              'node': 'pve1',
              'name': 'Earlier read',
              'status': 'running',
            },
          ]),
        );
      }
      await pending;

      if (scenario == 'latest resume') {
        await refreshed.future.timeout(const Duration(seconds: 2));
        expect(controller.inventory!.guests.single.name, 'Web');
        expect(gateway.inventoryCalls, before + 2);
      } else {
        await Future<void>.delayed(Duration.zero);
        expect(gateway.inventoryCalls, before + 1);
        if (scenario == 'rejected token') {
          expect(controller.message, 'Fixture token rejected.');
        }
      }
      expect(gateway.submissions, 0);
    });
  }

  testWidgets('auto refresh stops in background and resumes in foreground', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final controller = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (profile, credentials) => gateway = _Gateway(),
    );
    addTearDown(controller.dispose);
    await controller.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 'secret',
    );
    await controller.setAutoRefreshPreference(
      AutoRefreshPreference.every30Seconds,
    );
    final before = gateway.inventoryCalls;
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(gateway.inventoryCalls, before + 1);

    controller.setForeground(false);
    await tester.pump(const Duration(minutes: 1));
    expect(gateway.inventoryCalls, before + 1);

    controller.setForeground(true);
    await tester.pump();
    final onResume = gateway.inventoryCalls;
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(gateway.inventoryCalls, onResume + 1);
    expect(gateway.submissions, 0);
    // Cancel periodic timer before test teardown.
    controller.setForeground(false);
  });

  test(
    'opt-in live counts restore after cold transport failure only',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      final first = AppController(
        repository: repo,
        gatewayFactory: (p, c) => _Gateway(),
      );
      await first.initialize();
      await first.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      final id = first.active!.id;
      await first.setOfflineOverviewEnabled(true);
      expect(repo.readOfflineOverview(id)?.totalGuests, 1);
      first.dispose();

      late _Gateway offline;
      final restored = AppController(
        repository: ProfileRepository(prefs, vault),
        gatewayFactory: (p, c) => offline = _Gateway()
          ..versionFailure = const PveFailure(
            'DNS lookup failed.',
            transportFailure: PveTransportFailure.dnsFailure,
          ),
      );
      addTearDown(restored.dispose);
      await restored.initialize();
      expect(restored.active?.id, id);
      expect(restored.inventory, isNull);
      expect(restored.cachedOverview?.totalGuests, 1);
      expect(restored.cachedOverview?.runningGuests, 1);
      expect(restored.message, contains('DNS lookup failed'));
      expect(restored.isInventoryFresh, isFalse);
      expect(restored.isInventoryWriteSafe, isFalse);
      await expectLater(
        restored.runAction(
          const Guest(
            node: 'pve1',
            vmid: 101,
            kind: 'qemu',
            name: 'Web',
            status: 'running',
          ),
          GuestAction.shutdown,
          profileId: id,
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(offline.submissions, 0);
    },
  );

  testWidgets(
    'Home retries a cold timeout once and waits for an authenticated read',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      final first = AppController(
        repository: repo,
        gatewayFactory: (_, _) => _Gateway(),
      );
      await first.connect(
        name: 'Retry lab',
        address: 'https://pve.example',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );
      await first.setOfflineOverviewEnabled(true);
      final profile = first.active!;
      first.dispose();

      final version = Completer<String>();
      final retry = _Gateway()..versionGate = version;
      final offline = _Gateway()
        ..versionFailure = const PveFailure(
          'Connection timed out.',
          transportFailure: PveTransportFailure.connectTimeout,
        );
      var opens = 0;
      final controller = AppController(
        repository: repo,
        gatewayFactory: (_, _) => ++opens == 1 ? offline : retry,
      );
      addTearDown(controller.dispose);
      controller.setDeviceNetworkState(DeviceNetworkState.available);
      await controller.initialize();
      final before = controller.connectionGeneration;
      expect(controller.cachedOverview?.totalGuests, 1);
      expect(controller.isInventoryWriteSafe, isFalse);
      expect(offline.inventoryCalls, 0);
      await controller.refresh();
      expect(opens, 1);

      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedBuilder(
            animation: controller,
            builder: (context, _) => ShellPage(controller: controller),
          ),
        ),
      );
      expect(
        find.widgetWithText(TextButton, 'Retry connection'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Retry connection'));
      await tester.pump();
      expect(controller.connectionGeneration, before + 1);
      expect(controller.validatingConnection, isTrue);
      await controller.refreshManually();
      await controller.refresh();
      expect(opens, 2);
      expect(retry.inventoryCalls, 0);
      expect(controller.isInventoryWriteSafe, isFalse);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is CircularProgressIndicator &&
              widget.semanticsLabel == 'Checking connection',
        ),
        findsOneWidget,
      );

      version.complete('9.2.0');
      await tester.pumpAndSettle();
      expect(controller.active?.id, profile.id);
      expect(controller.active?.lastServerVersion, '9.2.0');
      expect(controller.cachedOverview, isNull);
      expect(controller.isInventoryWriteSafe, isTrue);
      expect(retry.inventoryCalls, 1);
      expect(offline.submissions + retry.submissions, 0);
      expect(find.byTooltip('Refresh inventory'), findsOneWidget);
      controller.setForeground(false);
    },
  );

  test('a late version response cannot reopen a previous connection', () async {
    final prefs = await SharedPreferences.getInstance();
    final repo = ProfileRepository(prefs, _Vault());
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
    const credentials = ApiCredentials(
      tokenId: 'me@pve!app',
      secret: 'synthetic',
    );
    await repo.save(first, credentials);
    await repo.save(second, credentials);

    final delayed = Completer<String>();
    final original = _Gateway()..versionGate = delayed;
    final current = _Gateway();
    final controller = AppController(
      repository: repo,
      gatewayFactory: (profile, _) =>
          profile.id == first.id ? original : current,
    );
    addTearDown(controller.dispose);

    final obsolete = controller.activate(first);
    await Future<void>.delayed(Duration.zero);
    expect(controller.validatingConnection, isTrue);
    await controller.activate(second);
    final snapshot = controller.inventory;
    expect(snapshot, isNotNull);
    delayed.complete('9.2.0');
    await obsolete;
    expect(controller.active?.id, second.id);
    expect(repo.activeId, second.id);
    expect(controller.inventory, same(snapshot));
    expect(controller.canRefreshManually, isTrue);
    expect(original.inventoryCalls, 0);
    expect(current.inventoryCalls, 1);
  });

  test(
    'token rotation cannot be followed by a prior session cache write',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = _PausedOfflineRepository(prefs, _Vault());
      final controller = AppController(
        repository: repo,
        gatewayFactory: (_, _) => _Gateway(),
      );
      addTearDown(controller.dispose);
      await controller.connect(
        name: 'Cache lab',
        address: 'https://cache.example',
        tokenId: 'me@pve!old',
        secret: 'synthetic',
      );
      await controller.setOfflineOverviewEnabled(true);
      await controller.setOfflineInventoryEnabled(true);
      final profile = controller.active!;
      expect(repo.readOfflineInventory(profile.id), isNotNull);

      repo.pause = true;
      final refresh = controller.refresh();
      await repo.countsSaved.future;
      try {
        await repo.update(
          profile,
          const ApiCredentials(tokenId: 'me@pve!new', secret: 'synthetic'),
        );
        expect(repo.readOfflineOverview(profile.id), isNull);
        expect(repo.readOfflineInventory(profile.id), isNull);
      } finally {
        repo.resume.complete();
      }
      await refresh;
      expect(repo.readOfflineOverview(profile.id), isNull);
      expect(repo.readOfflineInventory(profile.id), isNull);

      await controller.activate(profile);
      expect(repo.readOfflineOverview(profile.id), isNotNull);
      expect(repo.readOfflineInventory(profile.id), isNotNull);
    },
  );

  test(
    'guest backup comparison bounds reads and distinguishes partial sources',
    () async {
      final gateway = _BackupScanGateway()
        ..storageResult = ReadCollection(
          values: [
            for (final name in ['a', 'b', 'c', 'd', 'e', 'f', 'g'])
              _backupScanStorage(name),
            _backupScanStorage('other-node', node: 'pve2'),
            _backupScanStorage('disabled', enabled: false),
            _backupScanStorage('unknown', active: null),
            _backupScanStorage('duplicate'),
            _backupScanStorage('duplicate'),
          ],
        );
      final earlier = DateTime.utc(2026, 11, 1);
      final newer = DateTime.utc(2026, 11, 8);
      final stillNewer = DateTime.utc(2026, 11, 10);
      gateway.respond = (guest, storage) {
        if (storage == 'a') {
          throw const PveFailure('Denied.', status: 403);
        }
        return GuestBackupArchiveInventory(
          storage: storage,
          ignoredRecords: storage == 'd' ? 1 : 0,
          archives: [
            if (storage == 'b') _comparisonArchive(guest, storage, earlier),
            if (storage == 'c' || storage == 'e')
              _comparisonArchive(guest, storage, newer),
            if (storage == 'd') ...[
              _comparisonArchive(guest, storage, stillNewer, name: 'same'),
              _comparisonArchive(guest, storage, earlier, name: 'same'),
              _comparisonArchive(guest, storage, null, name: 'undated'),
              _comparisonArchive(
                guest,
                storage,
                DateTime.utc(2099),
                name: 'future',
              ),
            ],
          ],
        );
      };
      final controller = await _backupScanController(gateway);
      final scope = _scanScope(controller);
      final result = (await controller.inspectGuestBackupOverview(scope))!;
      expect(gateway.checked, ['a', 'b', 'c', 'd', 'e', 'f']);
      expect(result.eligibleCount, 7);
      expect(result.uncheckedCount, 1);
      expect(result.discoveryLimited, isTrue);
      expect(result.partial, isTrue);
      expect(result.newestVisible.map((check) => check.storage), ['c', 'e']);
      expect(result.checks[0].status, BackupStorageCheckStatus.denied);
      expect(result.checks[3].status, BackupStorageCheckStatus.partial);
      expect(result.checks[3].latestAt, isNull);
      expect(result.checks[5].hasMatchingArchive, isFalse);
      expect(gateway.backupSubmissions, 0);
      expect(gateway.submissions, 0);

      gateway.respond = (_, _) =>
          throw const PveFailure('Denied.', status: 403);
      final denied = (await controller.inspectGuestBackupOverview(scope))!;
      expect(denied.hasReadableResponse, isFalse);
      expect(denied.newestVisible, isEmpty);
      expect(denied.partial, isTrue);
    },
  );

  test(
    'backup comparison uses fresh partial storage but not retained stale rows',
    () async {
      final gateway = _BackupScanGateway()
        ..storageResult = ReadCollection(
          values: [_backupScanStorage('old-store')],
        );
      final controller = await _backupScanController(gateway);
      final previous = _scanScope(controller);
      final scan = await controller.inspectGuestBackupOverview(previous);
      expect(scan?.partial, isFalse);
      expect(gateway.checked, ['old-store']);

      GuestBackupScanScope? scope() => controller.guestBackupScanScope(
        profileId: controller.active!.id,
        generation: controller.connectionGeneration,
        guest: controller.inventory!.guests.single,
      );
      gateway.storageFailure = const PveFailure(
        'Storage unavailable',
        status: 503,
      );
      await controller.refresh();
      expect(controller.storages.single.id, 'old-store');
      expect(controller.isGuestBackupScanCurrent(previous), isFalse);
      expect(scope(), isNull);
      expect(await controller.inspectGuestBackupOverview(previous), isNull);
      expect(gateway.checked, ['old-store']);

      gateway.storageFailure = null;
      gateway.storageResult = ReadCollection(
        values: [_backupScanStorage('new-store')],
        failedNodes: 1,
      );
      await controller.refresh();
      final recovered = scope()!;
      expect(recovered.eligibleStorageIds, ['new-store']);
      final result = await controller.inspectGuestBackupOverview(recovered);
      expect(result?.partial, isTrue);
      expect(result?.discoveryLimited, isTrue);
      expect(gateway.checked, ['old-store', 'new-store']);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
    },
  );

  test(
    'network loss discards the in-flight pair and prevents later storage reads',
    () async {
      final gateway = _BackupScanGateway()
        ..storageResult = ReadCollection(
          values: [
            for (final name in ['a', 'b', 'c']) _backupScanStorage(name),
          ],
        );
      final controller = await _backupScanController(gateway);
      final first = Completer<GuestBackupArchiveInventory>();
      final second = Completer<GuestBackupArchiveInventory>();
      gateway.respond = (_, storage) =>
          storage == 'a' ? first.future : second.future;
      final scope = _scanScope(controller);
      final checking = controller.inspectGuestBackupOverview(scope);
      expect(gateway.checked, ['a', 'b']);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      first.complete(
        const GuestBackupArchiveInventory(storage: 'a', archives: []),
      );
      second.complete(
        const GuestBackupArchiveInventory(storage: 'b', archives: []),
      );
      expect(await checking, isNull);
      expect(gateway.checked, ['a', 'b']);
      expect(controller.isGuestBackupScanCurrent(scope), isFalse);
    },
  );

  test(
    'authentication rejection ends the backup comparison before the next pair',
    () async {
      final gateway = _BackupScanGateway()
        ..storageResult = ReadCollection(
          values: [
            for (final name in ['a', 'b', 'c']) _backupScanStorage(name),
          ],
        )
        ..respond = (_, storage) {
          if (storage == 'a') {
            throw const PveFailure('Authentication rejected.', status: 401);
          }
          return GuestBackupArchiveInventory(storage: storage, archives: []);
        };
      final controller = await _backupScanController(gateway);
      final scope = _scanScope(controller);
      expect(await controller.inspectGuestBackupOverview(scope), isNull);
      expect(gateway.checked, ['a', 'b']);
      expect(controller.message, 'Authentication rejected.');
      expect(controller.isInventoryWriteSafe, isFalse);
    },
  );

  test(
    'backup comparison treats a scan-budget result as incomplete evidence',
    () async {
      final gateway = _BackupScanGateway()
        ..storageResult = ReadCollection(values: [_backupScanStorage('a')])
        ..respond = (_, storage) => GuestBackupArchiveInventory(
          storage: storage,
          archives: const [],
          scanLimited: true,
        );
      final controller = await _backupScanController(gateway);
      final result = (await controller.inspectGuestBackupOverview(
        _scanScope(controller),
      ))!;
      expect(result.partial, isTrue);
      expect(result.hasMatchingArchive, isFalse);
      expect(result.checks.single.status, BackupStorageCheckStatus.partial);
    },
  );

  testWidgets(
    'backup comparison distinguishes a partial empty scan from a complete one',
    (tester) async {
      final gateway = _BackupScanGateway()
        ..storageResult = ReadCollection(
          values: [
            _backupScanStorage('restricted'),
            _backupScanStorage('empty'),
          ],
        )
        ..respond = (_, storage) {
          if (storage == 'restricted') {
            throw const PveFailure('Denied.', status: 403);
          }
          return GuestBackupArchiveInventory(storage: storage, archives: []);
        };
      final controller = await _backupScanController(gateway);
      await tester.tap(await _backupComparisonEntry(tester, controller));
      await tester.pumpAndSettle();
      expect(find.text('No matching archive confirmed'), findsOneWidget);
      expect(find.text('No matching archive visible'), findsNothing);

      gateway.respond = (_, storage) =>
          GuestBackupArchiveInventory(storage: storage, archives: []);
      await tester.tap(find.byTooltip('Check backup storage again'));
      await tester.pumpAndSettle();
      expect(find.text('No matching archive visible'), findsOneWidget);
      expect(find.text('No matching archive confirmed'), findsNothing);
      controller.setForeground(false);
    },
  );

  for (final cover in [false, true]) {
    testWidgets(
      '${cover ? 'covering' : 'leaving'} backup comparison stops after the in-flight pair',
      (tester) async {
        final first = Completer<GuestBackupArchiveInventory>();
        final second = Completer<GuestBackupArchiveInventory>();
        final gateway = _BackupScanGateway()
          ..storageResult = ReadCollection(
            values: [
              for (final name in ['a', 'b', 'c']) _backupScanStorage(name),
            ],
          )
          ..respond = (_, storage) => switch (storage) {
            'a' => first.future,
            'b' => second.future,
            _ => GuestBackupArchiveInventory(storage: storage, archives: []),
          };
        final controller = await _backupScanController(gateway);
        await tester.tap(await _backupComparisonEntry(tester, controller));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(gateway.checked, ['a', 'b']);

        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        if (cover) {
          unawaited(
            navigator.push<void>(
              PageRouteBuilder<void>(
                opaque: false,
                pageBuilder: (_, _, _) => const Center(child: Text('Overlay')),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text('Overlay'), findsOneWidget);
        }
        navigator.pop();
        if (cover) {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        }
        first.complete(
          const GuestBackupArchiveInventory(storage: 'a', archives: []),
        );
        second.complete(
          const GuestBackupArchiveInventory(storage: 'b', archives: []),
        );
        await tester.pumpAndSettle();
        expect(gateway.checked, ['a', 'b']);
        if (cover) {
          expect(find.textContaining('reopen the comparison'), findsOneWidget);
        } else {
          expect(
            find.byKey(const Key('guest-backup-storage-overview')),
            findsNothing,
          );
        }
        expect(gateway.submissions + gateway.backupSubmissions, 0);
        controller.setForeground(false);
      },
    );
  }

  testWidgets(
    'Backup evidence opens the comparison and labels an incomplete scan',
    (tester) async {
      final gateway = _BackupScanGateway()
        ..storageResult = ReadCollection(
          values: [
            _backupScanStorage('visible'),
            _backupScanStorage('restricted'),
          ],
        )
        ..respond = (guest, storage) {
          if (storage == 'restricted') {
            throw const PveFailure('Denied.', status: 403);
          }
          return GuestBackupArchiveInventory(
            storage: storage,
            archives: [
              _comparisonArchive(guest, storage, DateTime.utc(2026, 11, 8)),
            ],
          );
        };
      final controller = await _backupScanController(gateway);
      final compare = await _backupComparisonEntry(tester, controller);
      expect(gateway.checked, isEmpty);
      await tester.tap(compare);
      await tester.pumpAndSettle();
      expect(gateway.checked, ['restricted', 'visible']);
      expect(find.text('Newest visible archive'), findsOneWidget);
      expect(find.textContaining('Partial view'), findsOneWidget);
      expect(find.textContaining('backup/fixture'), findsNothing);
      expect(tester.takeException(), isNull);

      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      expect(find.text('Newest visible archive'), findsNothing);
      expect(find.textContaining('reopen the comparison'), findsOneWidget);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'Snapshot ancestry is read-only, reuses the loaded list and redacts on network loss',
    (tester) async {
      tester.view.physicalSize = const Size(320, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _BackupScanGateway()
        ..guestSnapshotResult = const GuestSnapshotInventory(
          snapshots: [
            GuestSnapshot(name: 'current', parent: 'branch-b'),
            GuestSnapshot(name: 'branch-b', parent: 'base'),
            GuestSnapshot(name: 'branch-a', parent: 'base'),
            GuestSnapshot(name: 'base'),
            GuestSnapshot(name: 'unknown-base', parent: 'absent'),
          ],
        );
      final controller = await _backupScanController(gateway);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: GuestPage(
            controller: controller,
            guest: controller.inventory!.guests.single,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('guest-sections-menu')));
      await tester.pumpAndSettle();
      final recovery = find.byKey(const ValueKey('guest-section-5'));
      await tester.ensureVisible(recovery);
      await tester.tap(recovery);
      await tester.pumpAndSettle();
      final load = find.byKey(const Key('guest-load-snapshots'));
      final recoveryList = find
          .descendant(
            of: find.byKey(const Key('guest-recovery-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        load.hitTestable(),
        100,
        scrollable: recoveryList,
      );
      await tester.tap(load);
      await tester.pumpAndSettle();
      expect(gateway.guestSnapshotCalls, 1);
      final ancestry = find.byKey(const Key('view-snapshot-ancestry'));
      await tester.scrollUntilVisible(
        ancestry.hitTestable(),
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('guest-recovery-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(ancestry);
      await tester.pumpAndSettle();
      expect(gateway.guestSnapshotCalls, 1);
      expect(find.text('Reported parent: branch-b'), findsOneWidget);
      expect(find.text('This is not a restore point.'), findsOneWidget);
      expect(find.text('Tap for rollback or delete'), findsNothing);
      expect(find.byKey(const Key('guest-create-snapshot')), findsNothing);
      expect(tester.takeException(), isNull);

      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      expect(find.text('Reported parent: branch-b'), findsNothing);
      expect(find.textContaining('no longer current'), findsOneWidget);
      expect(gateway.snapshotCreateSubmissions, 0);
      expect(gateway.snapshotRollbackSubmissions, 0);
      expect(gateway.snapshotDeleteSubmissions, 0);
      controller.setDeviceNetworkState(DeviceNetworkState.available);
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Reported parent: branch-b'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guest-snapshot-branch-b')), findsNothing);
      expect(gateway.guestSnapshotCalls, 1);
      await tester.scrollUntilVisible(
        load.hitTestable(),
        -100,
        scrollable: recoveryList,
      );
      await tester.tap(load);
      await tester.pumpAndSettle();
      expect(gateway.guestSnapshotCalls, 2);
      controller.setForeground(false);
    },
  );

  test(
    'cluster self-check can diagnose denied inventory without reading hidden scopes',
    () async {
      final gateway = _ReadAccessGateway()
        ..inventoryFailure = const PveFailure('Inventory denied.', status: 403);
      final controller = await _backupScanController(gateway);
      final session = controller.connectionAuditSession!;
      expect(controller.isInventoryFresh, isFalse);
      expect(controller.connectionAuditTargets(session).nodes.values, isEmpty);
      final outside = ConnectionAuditTarget.fromId(
        ConnectionAuditKind.node,
        'hidden-node',
      )!;
      expect(await controller.inspectConnectionAudit(session, outside), isNull);
      expect(gateway.paths, isEmpty);
      final result = await controller.inspectConnectionAudit(
        session,
        ConnectionAuditTarget.cluster,
      );
      expect(result?.has('Sys.Audit'), isTrue);
      expect(gateway.paths, ['/']);
      gateway.audit = (_) =>
          throw const PveFailure('Token rejected.', status: 401);
      expect(
        await controller.inspectConnectionAudit(
          session,
          ConnectionAuditTarget.cluster,
        ),
        isNull,
      );
      expect(controller.connectionAuditSession, isNull);
      expect(controller.message, 'Token rejected.');
    },
  );

  testWidgets(
    'Connections opens scoped read access and discards a late response',
    (tester) async {
      tester.view.physicalSize = const Size(320, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final late = Completer<GuestPermissionSnapshot>();
      final gateway = _ReadAccessGateway()
        ..storageResult = ReadCollection(values: [_backupScanStorage('backup')])
        ..audit = (path) {
          if (path == '/') {
            return const GuestPermissionSnapshot(privileges: {'Sys.Audit'});
          }
          return late.future;
        };
      final controller = await _backupScanController(gateway);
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
      expect(gateway.paths, isEmpty);
      final link = find.byKey(
        const ValueKey('connection-read-access-scan-lab'),
      );
      await tester.scrollUntilVisible(
        link.hitTestable(),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(gateway.paths, ['/']);
      final reported = find.text('Audit grant reported');
      await tester.scrollUntilVisible(
        reported.hitTestable(),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(reported, findsOneWidget);
      final choose = find.byKey(const Key('choose-connection-audit-scope'));
      await tester.scrollUntilVisible(
        choose.hitTestable(),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(choose);
      await tester.pumpAndSettle();
      final storage = find.byKey(const ValueKey('audit-scope-/storage/backup'));
      await tester.ensureVisible(storage);
      await tester.pumpAndSettle();
      await tester.tap(storage);
      await tester.pump(const Duration(milliseconds: 300));
      expect(gateway.paths, ['/', '/storage/backup']);
      expect(find.text('Audit grant reported'), findsNothing);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      late.complete(
        const GuestPermissionSnapshot(privileges: {'Datastore.Audit'}),
      );
      await tester.pumpAndSettle();
      expect(find.text('Datastore.Audit'), findsNothing);
      expect(find.textContaining('Reopen Read access'), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets('Read access report expires on background without auto-read', (
    tester,
  ) async {
    final gateway = _ReadAccessGateway();
    final controller = await _backupScanController(gateway);
    final old = controller.connectionAuditSession!;
    await tester.pumpWidget(
      MaterialApp(
        home: ConnectionAuditPage(controller: controller, session: old),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Audit grant reported'), findsOneWidget);
    expect(gateway.paths, ['/']);

    controller.setForeground(false);
    await tester.pump();
    expect(find.text('Audit grant reported'), findsNothing);

    controller.setForeground(true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Reopen Read access'), findsOneWidget);
    expect(find.byKey(const Key('reload-connection-audit')), findsNothing);
    expect(gateway.paths, ['/']);

    await tester.pumpWidget(
      MaterialApp(
        home: ConnectionAuditPage(
          key: const Key('read-access-reopened'),
          controller: controller,
          session: controller.connectionAuditSession!,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Audit grant reported'), findsOneWidget);
    expect(gateway.paths, ['/', '/']);
    controller.setForeground(false);
  });

  test(
    'late read-access denial cannot invalidate the resumed session',
    () async {
      final reply = Completer<GuestPermissionSnapshot>();
      final gateway = _ReadAccessGateway()..audit = (_) => reply.future;
      final controller = await _backupScanController(gateway);
      final stale = controller.connectionAuditSession!;
      final read = controller.inspectConnectionAudit(
        stale,
        ConnectionAuditTarget.cluster,
      );
      controller.setForeground(false);
      controller.setForeground(true);
      final current = controller.connectionAuditSession;
      reply.completeError(
        const PveFailure('Obsolete audit denial.', status: 401),
      );
      expect(await read, isNull);
      expect(current, isNotNull);
      expect(controller.connectionAuditSession, current);
      expect(controller.connectionAuditTargets(stale).nodes.values, isEmpty);
      expect(
        await controller.inspectConnectionAudit(
          stale,
          ConnectionAuditTarget.cluster,
        ),
        isNull,
      );
      expect(gateway.paths, ['/']);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'Home cluster observation is explicit and a late reply cannot reopen it',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final observation = ClusterStatusObservation.fromRows([
        {'type': 'cluster', 'id': 'cluster', 'quorate': 0, 'nodes': 2},
        {
          'type': 'node',
          'id': 'node/pve1',
          'name': 'pve1',
          'online': 1,
          'local': 1,
        },
        {'type': 'node', 'id': 'node/pve2', 'name': 'pve2', 'online': 0},
      ]);
      final oversized = ClusterStatusObservation.fromRows(
        List.filled(ClusterStatusObservation.maxScanRows + 1, null),
      );
      final late = Completer<ClusterStatusObservation>();
      final gateway = _ClusterObservationGateway();
      gateway.statusReader = () => switch (gateway.reads) {
        1 => observation,
        2 => oversized,
        _ => late.future,
      };
      final controller = await _backupScanController(gateway);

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
            builder: (context, _) => ShellPage(controller: controller),
          ),
        ),
      );
      expect(gateway.reads, 0);
      final open = find.byKey(const Key('open-cluster-status'));
      await tester.scrollUntilVisible(
        open.hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('home-overview-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(gateway.reads, 1);
      final list = find.byKey(const Key('cluster-status-list'));
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('Server reports no quorum').hitTestable(),
        120,
        scrollable: scrollable,
      );
      expect(find.text('Readable node entries: 2'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Reported offline').hitTestable(),
        120,
        scrollable: scrollable,
      );
      expect(find.text('pve2'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Reload cluster status'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find
            .text('Too many cluster entries to verify. No status shown.')
            .hitTestable(),
        -120,
        scrollable: scrollable,
      );
      expect(find.text('Quorum not reported'), findsNothing);
      expect(
        find.text('No readable node entries were returned.'),
        findsNothing,
      );
      await tester.tap(find.byTooltip('Reload cluster status'));
      await tester.pump();
      expect(gateway.reads, 3);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      late.complete(observation);
      await tester.pumpAndSettle();
      expect(find.text('Server reports no quorum'), findsNothing);
      expect(find.textContaining('Reopen Cluster status'), findsOneWidget);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      controller.setForeground(false);
    },
  );

  testWidgets('cluster status clears on background and must be reopened', (
    tester,
  ) async {
    final gateway = _ClusterObservationGateway()
      ..statusReader = () => ClusterStatusObservation.fromRows([
        {'type': 'cluster', 'id': 'cluster', 'quorate': 0, 'nodes': 1},
      ]);
    final controller = await _backupScanController(gateway);
    final scope = controller.clusterStatusSession!;
    await tester.pumpWidget(
      MaterialApp(
        home: ClusterStatusPage(controller: controller, session: scope),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Server reports no quorum'), findsOneWidget);
    expect(gateway.reads, 1);

    controller.setForeground(false);
    await tester.pump();
    expect(find.text('Server reports no quorum'), findsNothing);
    controller.setForeground(true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Reopen Cluster status'), findsOneWidget);
    final reload = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.refresh_rounded),
    );
    expect(reload.onPressed, isNull);
    expect(gateway.reads, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: ClusterStatusPage(
          key: const Key('reopened'),
          controller: controller,
          session: controller.clusterStatusSession!,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Server reports no quorum'), findsOneWidget);
    expect(gateway.reads, 2);
    controller.setForeground(false);
  });

  test(
    'late cluster-menu authentication failure cannot reject a resumed scope',
    () async {
      final late = Completer<CephStatusObservation>();
      final gateway = _CephObservationGateway()..cephReader = () => late.future;
      final controller = await _backupScanController(gateway);
      final old = controller.cephStatusSession!;
      final pending = controller.inspectCephStatus(old);
      expect(gateway.cephReads, 1);
      controller.setForeground(false);
      controller.setForeground(true);
      final resumed = controller.cephStatusSession;
      late.completeError(
        const PveFailure('Obsolete fixture denial', status: 401),
      );
      expect(await pending, isNull);
      expect(resumed, isNotNull);
      expect(controller.cephStatusSession, resumed);
      expect(await controller.inspectCephStatus(old), isNull);
      expect(gateway.cephReads, 1);
      gateway.cephReader = () =>
          throw const PveFailure('Current fixture denial', status: 401);
      expect(await controller.inspectCephStatus(resumed!), isNull);
      expect(controller.cephStatusSession, isNull);
      expect(gateway.cephReads, 2);
      controller.setForeground(false);
    },
  );

  test(
    'HA comparison does not revive an expired inventory after a wall-clock correction',
    () async {
      final anchor = DateTime.now().toUtc().add(const Duration(seconds: 5));
      var now = anchor;
      final gateway = _HaObservationGateway();
      final c = await _backupScanController(gateway, inventoryClock: () => now);
      final session = c.haStatusSession!;
      final snapshot = c.inventory!;
      expect(c.haLocationInventory(session), same(snapshot));
      now = anchor.add(const Duration(minutes: 3));
      expect(c.haLocationInventory(session), isNull);
      now = anchor;
      expect(c.haLocationInventory(session), isNull);
      expect(gateway.haReads, 0);
      c.setForeground(false);
    },
  );

  test(
    'HA location inventory must start and finish in one accepted foreground connection',
    () async {
      final gateway = _SequencedHaGateway();
      final c = await _backupScanController(gateway);
      final first = c.haStatusSession!;
      final prior = c.inventory!;
      expect(c.haLocationInventory(first), same(prior));
      gateway.hold = true;
      final original = c.refresh();
      expect(c.haLocationInventory(first), isNull);
      c.setForeground(false);
      c.setForeground(true);
      final resumed = c.haStatusSession!;
      expect(resumed, isNot(first));
      expect(c.haLocationInventory(resumed), isNull);
      gateway.pendingInventories.first.complete(prior);
      await original;
      for (var i = 0; i < 30 && gateway.pendingInventories.length < 2; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(gateway.pendingInventories, hasLength(2));
      expect(c.haLocationInventory(resumed), isNull);
      final settled = c.refresh(); // coalesces with the resume read
      gateway.pendingInventories.last.complete(prior);
      await settled;
      expect(c.haLocationInventory(resumed), same(prior));
      expect(c.haLocationInventory(first), isNull);
      gateway.hold = false;
      await c.activate(c.active!);
      expect(c.haStatusSession, isNot(resumed));
      expect(c.haLocationInventory(resumed), isNull);
      expect(c.haLocationReadWindow(resumed, prior), isNull);
      expect(gateway.haReads, 0);
      c.setForeground(false);
    },
  );

  testWidgets(
    'HA guest location review uses only the pinned reads and retires on any route cover',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _HaObservationGateway()
        ..inventoryResources = [
          {'type': 'node', 'node': 'a'},
          {'type': 'node', 'node': 'b'},
          {'type': 'qemu', 'vmid': 101, 'node': 'a', 'name': 'private fixture'},
        ]
        ..statusReader = () => ClusterStatusObservation.fromRows([]);
      gateway.haReader = () => HaStatusObservation.fromRows([
        {
          'type': 'service',
          'id': 'service:vm:101',
          'sid': 'vm:101',
          'node': 'b',
        },
        {
          'type': 'service',
          'id': 'service:ct:102',
          'sid': 'ct:102',
          'node': 'b',
        },
      ]);
      final controller = await _backupScanController(gateway);
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: AnimatedBuilder(
            animation: controller,
            builder: (context, _) => ShellPage(controller: controller),
          ),
        ),
      );
      final cluster = find.byKey(const Key('open-cluster-status'));
      await tester.scrollUntilVisible(
        cluster.hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('home-overview-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(cluster);
      await tester.pumpAndSettle();
      final invReads = gateway.inventoryCalls;
      await tester.tap(find.byKey(const Key('open-ha-status')));
      await tester.pumpAndSettle();
      final action = find.byKey(const Key('ha-location-review'));
      final scroller = find.descendant(
        of: find.byKey(const Key('ha-status-list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        action.hitTestable(),
        120,
        scrollable: scroller,
      );
      final open = tester.widget<OutlinedButton>(action).onPressed!;
      open();
      await tester.pumpAndSettle();
      expect(find.textContaining('Inventory read:'), findsOneWidget);
      expect(find.textContaining('HA read completed:'), findsOneWidget);
      final filter = find.text('Different (1)');
      await tester.scrollUntilVisible(
        filter.hitTestable(),
        120,
        scrollable: scroller,
      );
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Inventory node: a').hitTestable(),
        120,
        scrollable: scroller,
      );
      expect(find.text('HA service node: b'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final cover = MaterialPageRoute<void>(builder: (_) => const Scaffold());
      unawaited(nav.currentState!.push(cover));
      nav.currentState!.pop();
      open(); // the push/pop and stale callback all occur before another frame
      await tester.pumpAndSettle();
      expect(find.text('Inventory node: a'), findsNothing);
      tester.state<ScrollableState>(scroller).position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(action).onPressed, isNull);
      expect(gateway.inventoryCalls, invReads);
      expect(gateway.haReads, 1);
      await tester.tap(find.byTooltip('Reload HA status'));
      await tester.pumpAndSettle();
      final reopen = tester.widget<OutlinedButton>(action).onPressed!;
      reopen();
      await tester.pumpAndSettle();
      expect(find.textContaining('Inventory read:'), findsOneWidget);
      // A new inventory observation cannot be paired with an old HA read.
      await controller.refresh();
      await tester.pumpAndSettle();
      reopen();
      await tester.pump();
      expect(find.textContaining('Inventory read:'), findsNothing);
      expect(tester.widget<OutlinedButton>(action).onPressed, isNull);
      // The pair has its own local expiry even when the controller's wall
      // clock has not advanced with the synthetic Flutter timer.
      final readsAfterRefresh = gateway.inventoryCalls;
      await tester.tap(find.byTooltip('Reload HA status'));
      await tester.pumpAndSettle();
      final beforeExpiry = tester.widget<OutlinedButton>(action).onPressed!;
      beforeExpiry();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 2, seconds: 1));
      beforeExpiry();
      await tester.pumpAndSettle();
      expect(find.textContaining('Inventory read:'), findsNothing);
      expect(tester.widget<OutlinedButton>(action).onPressed, isNull);
      expect(gateway.inventoryCalls, readsAfterRefresh);
      expect(gateway.haReads, 3);
      expect(gateway.submissions, 0);
      controller.setForeground(false);
    },
  );

  testWidgets('HA status loads only on opening and discards obsolete replies', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final status = HaStatusObservation.fromRows([
      {
        'type': 'service',
        'id': 'service:ct:103',
        'sid': 'ct:103',
        'crm_state': 'stopped',
        'request_state': 'started',
      },
    ]);
    final oversized = HaStatusObservation.fromRows(
      List.filled(HaStatusObservation.maxScanRows + 1, null),
    );
    final pending = Completer<HaStatusObservation>();
    final gateway = _HaObservationGateway()
      ..statusReader = () => ClusterStatusObservation.fromRows([]);
    gateway.haReader = () => switch (gateway.haReads) {
      1 => status,
      2 => oversized,
      _ => pending.future,
    };
    final controller = await _backupScanController(gateway);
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
          builder: (context, _) => ShellPage(controller: controller),
        ),
      ),
    );
    final cluster = find.byKey(const Key('open-cluster-status'));
    await tester.scrollUntilVisible(
      cluster.hitTestable(),
      120,
      scrollable: find.descendant(
        of: find.byKey(const Key('home-overview-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(cluster);
    await tester.pumpAndSettle();
    expect(gateway.haReads, 0);
    await tester.tap(find.byKey(const Key('open-ha-status')));
    await tester.pumpAndSettle();
    expect(gateway.haReads, 1);
    await tester.scrollUntilVisible(
      find.text('Requested state: started').hitTestable(),
      120,
      scrollable: find.descendant(
        of: find.byKey(const Key('ha-status-list')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('Reported manager state: stopped'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Reload HA status'));
    await tester.pumpAndSettle();
    expect(
      find.text('Too many HA entries to verify. No status shown.'),
      findsOneWidget,
    );
    expect(find.textContaining('No readable HA manager'), findsNothing);
    expect(find.text('Container 103'), findsNothing);
    await tester.tap(find.byTooltip('Reload HA status'));
    await tester.pump();
    expect(gateway.haReads, 3);
    controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
    pending.complete(status);
    await tester.pumpAndSettle();
    expect(find.text('Container 103'), findsNothing);
    expect(find.textContaining('Reopen HA status'), findsOneWidget);
    expect(gateway.submissions + gateway.backupSubmissions, 0);
    controller.setForeground(false);
  });

  testWidgets(
    'Ceph status loads only on opening and discards obsolete replies',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final status = CephStatusObservation.fromMap({
        'health': {'status': 'HEALTH_WARN'},
        'pgmap': {'bytes_total': 100, 'bytes_used': 30, 'degraded_objects': 5},
      });
      final pending = Completer<CephStatusObservation>();
      final gateway = _CephObservationGateway()
        ..statusReader = () => ClusterStatusObservation.fromRows([]);
      gateway.cephReader = () =>
          gateway.cephReads == 1 ? status : pending.future;
      final controller = await _backupScanController(gateway);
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
            builder: (context, _) => ShellPage(controller: controller),
          ),
        ),
      );
      final cluster = find.byKey(const Key('open-cluster-status'));
      await tester.scrollUntilVisible(
        cluster.hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('home-overview-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(cluster);
      await tester.pumpAndSettle();
      expect(gateway.cephReads, 0);
      await tester.tap(find.byKey(const Key('open-ceph-status')));
      await tester.pumpAndSettle();
      expect(gateway.cephReads, 1);
      await tester.scrollUntilVisible(
        find.text('Usage: 30.0%').hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('ceph-status-list')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Used: 30 B'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Reload Ceph status'));
      await tester.pump();
      expect(gateway.cephReads, 2);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      pending.complete(status);
      await tester.pumpAndSettle();
      expect(find.text('Ceph reports a warning'), findsNothing);
      expect(find.textContaining('Reopen Ceph status'), findsOneWidget);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'replication configuration is manual, scoped and not a status report',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gate = Completer<ReplicationConfiguration>();
      final gateway = _ReplicationGateway()
        ..statusReader = () => ClusterStatusObservation.fromRows([]);
      gateway.reader = () => switch (gateway.replicationReads) {
        1 => throw const PveFailure('synthetic', status: 403),
        2 => ReplicationConfiguration.fromRows([]),
        3 => ReplicationConfiguration.fromRows([
          {
            'id': '101-0',
            'guest': 101,
            'jobnum': 0,
            'type': 'local',
            'target': 'peer',
          },
        ]),
        _ => gate.future,
      };
      final ctl = await _backupScanController(gateway);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: ClusterStatusPage(
            controller: ctl,
            session: ctl.clusterStatusSession!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.replicationReads, 0);
      final entry = find.byKey(const Key('open-replication-configuration'));
      await tester.scrollUntilVisible(
        entry.hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('cluster-status-list')),
          matching: find.byType(Scrollable),
        ),
      );
      final launch = tester.widget<OutlinedButton>(entry).onPressed!;
      launch();
      launch();
      await tester.pumpAndSettle();
      expect(find.textContaining('denied'), findsOneWidget);
      launch();
      await tester.pumpAndSettle();
      expect(gateway.replicationReads, 1);
      final reload = find.byTooltip('Reload replication configuration');
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No replication jobs were visible'),
        findsOneWidget,
      );
      await tester.tap(reload);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Job 101-0'),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('replication-configuration-list')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Job 101-0'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(reload);
      await tester.pump();
      ctl.setForeground(false);
      await tester.pump();
      gate.complete(
        ReplicationConfiguration.fromRows([
          {
            'id': '404-0',
            'guest': 404,
            'jobnum': 0,
            'type': 'local',
            'target': 'peer',
          },
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('connection changed'), findsOneWidget);
      expect(find.textContaining('404-0'), findsNothing);
      expect(gateway.replicationReads, 4);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
    },
  );

  testWidgets('covered replication route cannot reload or display late data', (
    tester,
  ) async {
    final gate = Completer<ReplicationConfiguration>();
    final gateway = _ReplicationGateway()
      ..statusReader = () => ClusterStatusObservation.fromRows([]);
    gateway.reader = () => gate.future;
    final ctl = await _backupScanController(gateway);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        home: ClusterStatusPage(
          controller: ctl,
          session: ctl.clusterStatusSession!,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.byKey(const Key('open-replication-configuration'));
    await tester.scrollUntilVisible(
      entry.hitTestable(),
      120,
      scrollable: find.descendant(
        of: find.byKey(const Key('cluster-status-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(entry);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh;
    expect(gateway.replicationReads, 1);
    unawaited(
      nav.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Other view')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await refresh();
    gate.complete(
      ReplicationConfiguration.fromRows([
        {
          'id': '555-0',
          'guest': 555,
          'jobnum': 0,
          'type': 'local',
          'target': 'peer',
        },
      ]),
    );
    await tester.pump();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.textContaining('This view expired'), findsOneWidget);
    expect(find.textContaining('555-0'), findsNothing);
    expect(gateway.replicationReads, 1);
    ctl.setForeground(false);
  });

  test(
    'replication configuration 401 expires the foreground session',
    () async {
      final gw = _ReplicationGateway()
        ..reader = () =>
            throw const PveFailure('Authentication failed.', status: 401);
      final ctl = await _backupScanController(gw);
      final session = ctl.replicationConfigurationSession!;
      expect(await ctl.inspectReplicationConfiguration(session), isNull);
      expect(ctl.replicationConfigurationSession, isNull);
      expect(await ctl.inspectReplicationConfiguration(session), isNull);
      expect(gw.replicationReads, 1);
      ctl.setForeground(false);
    },
  );
  testWidgets(
    'SDN inventory loads only on opening and discards obsolete replies',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final zones = SdnInventoryList.fromRows(SdnListKind.zones, [
        {'zone': 'testzone', 'type': 'vlan'},
      ]);
      final vnets = SdnInventoryList.fromRows(SdnListKind.vnets, [
        {'vnet': 'testnet', 'zone': 'testzone', 'type': 'vnet'},
      ]);
      final firstVnets = Completer<SdnInventoryList>();
      final pending = Completer<SdnInventoryList>();
      final gateway = _SdnObservationGateway()
        ..statusReader = () => ClusterStatusObservation.fromRows([]);
      gateway.sdnReader = (kind) {
        if (gateway.sdnReads.length > 2) return pending.future;
        if (kind == SdnListKind.zones) return zones;
        return firstVnets.future;
      };
      final controller = await _backupScanController(gateway);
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
            builder: (context, _) => ShellPage(controller: controller),
          ),
        ),
      );
      final cluster = find.byKey(const Key('open-cluster-status'));
      await tester.scrollUntilVisible(
        cluster.hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('home-overview-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(cluster);
      await tester.pumpAndSettle();
      expect(gateway.sdnReads, isEmpty);
      await tester.tap(find.byKey(const Key('open-sdn-inventory')));
      await tester.pumpAndSettle();
      expect(gateway.sdnReads, SdnListKind.values);
      final scrollable = find.descendant(
        of: find.byKey(const Key('sdn-inventory-list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('testzone').hitTestable(),
        120,
        scrollable: scrollable,
      );
      expect(find.text('Proxmox denied access to this list.'), findsNothing);
      firstVnets.completeError(
        const PveFailure('redacted server message', status: 403),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Proxmox denied access to this list.').hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('sdn-inventory-list')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('testzone'), findsOneWidget);
      expect(find.text('redacted server message'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Reload SDN inventory'));
      await tester.pump();
      expect(gateway.sdnReads, [...SdnListKind.values, ...SdnListKind.values]);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      pending.complete(vnets);
      await tester.pumpAndSettle();
      expect(find.text('testnet'), findsNothing);
      expect(find.textContaining('Reopen SDN inventory'), findsOneWidget);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      controller.setForeground(false);
    },
  );

  testWidgets('Pending SDN stays separate and gives removals a scoped label', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final zones = SdnInventoryList.fromRows(SdnListKind.zones, [
      {'zone': 'livezone', 'type': 'vlan'},
    ]);
    final pending = SdnInventoryList.fromRows(SdnListKind.vnets, [
      {'vnet': 'removednet', 'type': 'vnet', 'state': 'deleted'},
    ], mode: SdnViewMode.pending);
    final gateway = _SdnObservationGateway()
      ..statusReader = () => ClusterStatusObservation.fromRows([]);
    gateway.sdnReader = (kind) => gateway.sdnModes.last == SdnViewMode.running
        ? zones
        : kind == SdnListKind.vnets
        ? pending
        : SdnInventoryList.fromRows(
            kind,
            List.filled(SdnInventoryList.maxScanRows + 1, null),
            mode: SdnViewMode.pending,
          );
    final controller = await _backupScanController(gateway);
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
          builder: (context, _) => ShellPage(controller: controller),
        ),
      ),
    );
    final cluster = find.byKey(const Key('open-cluster-status'));
    await tester.scrollUntilVisible(
      cluster.hitTestable(),
      120,
      scrollable: find.descendant(
        of: find.byKey(const Key('home-overview-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(cluster);
    await tester.pumpAndSettle();
    expect(gateway.sdnReads, isEmpty);
    await tester.tap(find.byKey(const Key('open-sdn-inventory')));
    await tester.pumpAndSettle();
    expect(gateway.sdnModes, [SdnViewMode.running, SdnViewMode.running]);
    await tester.tap(find.byKey(const Key('open-sdn-pending')));
    await tester.pumpAndSettle();
    expect(gateway.sdnModes, [
      SdnViewMode.running,
      SdnViewMode.running,
      SdnViewMode.pending,
      SdnViewMode.pending,
    ]);
    final pendingScroll = find.descendant(
      of: find.byKey(const Key('sdn-pending-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find
          .text('Too many rows to verify this list. No entries shown.')
          .hitTestable(),
      120,
      scrollable: pendingScroll,
    );
    expect(
      find.text('No readable pending zone changes returned.'),
      findsNothing,
    );
    await tester.scrollUntilVisible(
      find.text('Pending removal or move out of view').hitTestable(),
      120,
      scrollable: pendingScroll,
    );
    expect(find.text('livezone'), findsNothing);
    expect(tester.takeException(), isNull);
    expect(gateway.submissions + gateway.backupSubmissions, 0);
    controller.setForeground(false);
  });

  test(
    'Ceph detail rejects an in-flight result across foreground loss',
    () async {
      final gateway = _CephInventoryGateway();
      final controller = await _backupScanController(gateway);
      final scope = controller.cephInventoryScope(
        controller.inventory!.nodes.single.name,
      )!;
      final future = controller.inspectCephPools(scope);
      expect(gateway.reads, [(scope.node, CephInventoryKind.pools)]);
      controller.setForeground(false);
      expect(controller.cephInventoryScope(scope.node), isNull);
      gateway.firstPools.complete(
        CephInventory.readPools([
          {'pool': 10, 'pool_name': 'hidden'},
        ]),
      );
      expect(await future, isNull);
      expect(await controller.inspectCephPools(scope), isNull);
      expect(gateway.reads.length, 1);
    },
  );

  testWidgets(
    'Ceph details are explicit, exact-node scoped, independent and redacted',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _CephInventoryGateway();
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      expect(controller.cephInventoryScope('different-node'), isNull);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _selectNodeInspector(tester, 'open-ceph-inventory');
      expect(gateway.reads, isEmpty);
      await tester.tap(find.text('Pools'));
      await tester.pump();
      await tester.tap(find.text('OSDs'));
      await tester.pumpAndSettle();
      expect(find.text('Status: Down'), findsOneWidget);
      expect(find.text('Placement: In'), findsOneWidget);
      gateway.firstPools.complete(
        CephInventory.readPools([
          {'pool': 4, 'pool_name': 'late-result'},
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('late-result'), findsNothing);
      expect(find.text('OSD 6'), findsOneWidget);
      await tester.tap(find.text('Pools'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Permission denied.'), findsOneWidget);
      expect(find.text('OSD 6'), findsNothing);
      await tester.tap(find.text('OSDs'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Ceph response exceeds verification limits. No entries shown.',
        ),
        findsOneWidget,
      );
      expect(find.text('No readable entries.'), findsNothing);
      expect(find.text('OSD 6'), findsNothing);
      await tester.tap(find.byTooltip('Reload Ceph details'));
      await tester.pump();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      gateway.secondOsds.complete(
        CephInventory.readOsds([
          {'id': 500, 'type': 'osd'},
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('OSD 500'), findsNothing);
      expect(
        find.textContaining('The node is no longer current.'),
        findsOneWidget,
      );
      expect(gateway.reads, [
        (node.name, CephInventoryKind.pools),
        (node.name, CephInventoryKind.osds),
        (node.name, CephInventoryKind.pools),
        (node.name, CephInventoryKind.osds),
        (node.name, CephInventoryKind.osds),
      ]);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets('Inspect shortcut preserves Overview and does not start reads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 790);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = _NodeServicesGateway();
    final controller = await _backupScanController(gateway);
    final node = controller.inventory!.nodes.single;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: NodePage(
          controller: controller,
          node: node,
          profileId: controller.active!.id,
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('open-node-services')), findsNothing);
    expect(find.text('CPU'), findsOneWidget);
    final overviewScroll = find.descendant(
      of: find.byKey(const Key('node-overview-list')),
      matching: find.byType(Scrollable),
    );
    final shortcut = find.byKey(const Key('node-inspect-shortcut'));
    await tester.scrollUntilVisible(
      shortcut.hitTestable(),
      120,
      scrollable: overviewScroll,
    );
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('node-inspect-list')), findsOneWidget);
    expect(find.text('System'), findsOneWidget);
    expect(find.byKey(const Key('open-node-services')), findsOneWidget);
    expect(find.byKey(const Key('open-node-disks')), findsNothing);
    expect(gateway.serviceReads, isEmpty);
    controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('open-node-services')), findsNothing);
    expect(find.textContaining('Node tools'), findsOneWidget);
    expect(gateway.serviceReads, isEmpty);
    expect(tester.takeException(), isNull);
    controller.setForeground(false);
  });

  testWidgets(
    'power review shows explicit blockers without contacting Proxmox',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final gateway = _BackupScanGateway()
        ..inventoryResources = [
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {'type': 'node', 'node': 'pve2', 'status': 'offline'},
          {
            'type': 'qemu',
            'node': 'pve1',
            'vmid': 120,
            'name': 'Alpha VM',
            'status': 'stopped',
          },
          {
            'type': 'lxc',
            'node': 'pve2',
            'vmid': 121,
            'name': 'Beta Container',
            'status': 'stopped',
          },
          {
            'type': 'qemu',
            'node': 'pve1',
            'vmid': 122,
            'name': 'Hidden Template',
            'status': 'stopped',
            'template': 1,
          },
        ];
      final controller = await _backupScanController(gateway);
      final before = gateway.inventoryCalls;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: AnimatedBuilder(
              animation: controller,
              builder: (_, _) => GuestInventoryTab(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review guest power'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final scroll = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      for (final label in ['Alpha VM', 'Beta Container']) {
        await tester.scrollUntilVisible(
          find.text(label).hitTestable(),
          100,
          scrollable: scroll,
        );
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(find.text('Hidden Template'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Review (2/10)'), findsOneWidget);
      await tester.tap(find.text('Review (2/10)'));
      await tester.pumpAndSettle();
      expect(find.text('1 blocked · 1 reported match'), findsOneWidget);
      for (final finding in [
        'Permission and live status not checked',
        'node not confirmed online',
        'Reported state matches.',
      ]) {
        final row = find.textContaining(finding);
        await tester.scrollUntilVisible(row, 100, scrollable: scroll);
        expect(row, findsOneWidget);
      }
      expect(gateway.guestStatusCalls, 0);
      expect(find.byType(FilledButton), findsNothing);
      expect(gateway.inventoryCalls, before);
      expect(gateway.submissions, 0);

      controller.setForeground(false);
      controller.setForeground(true);
      await tester.pumpAndSettle();
      expect(find.textContaining('Review expired'), findsOneWidget);
      expect(find.text('Alpha VM'), findsNothing);
      expect(find.text('Edit selection'), findsNothing);
      expect(gateway.submissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'node workloads filter local placement and reject obsolete rows',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const vm = {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 101,
        'name': 'Primary VM',
        'status': 'running',
      };
      final gateway = _BackupScanGateway()
        ..inventoryResources = [
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {'type': 'node', 'node': 'pve2', 'status': 'online'},
          vm,
          {
            'type': 'lxc',
            'node': 'pve1',
            'vmid': 102,
            'name': 'Primary Container',
            'status': 'stopped',
          },
          {
            'type': 'qemu',
            'node': 'pve1',
            'vmid': 103,
            'name': 'Template Only',
            'status': 'stopped',
            'template': 1,
          },
          {
            'type': 'qemu',
            'node': 'pve2',
            'vmid': 104,
            'name': 'Other Node VM',
            'status': 'running',
          },
        ];
      final controller = await _backupScanController(gateway);
      var before = gateway.inventoryCalls;
      final node = controller.inventory!.nodes.firstWhere(
        (n) => n.name == 'pve1',
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final entry = find.byKey(const Key('open-node-workloads'));
      await tester.scrollUntilVisible(
        entry.hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('node-overview-list')),
          matching: find.byType(Scrollable),
        ),
      );
      final priorEntry = tester.widget<OutlinedButton>(entry).onPressed!;
      final priorObservation = controller.inventory;
      await controller.refresh();
      expect(controller.inventory, isNot(same(priorObservation)));
      priorEntry();
      await tester.pumpAndSettle();
      expect(find.text('Node workloads'), findsNothing);
      before++;
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.text('2 visible workloads'), findsOneWidget);

      final workloadScroll = find
          .descendant(
            of: find.byKey(const Key('node-workloads-list')),
            matching: find.byType(Scrollable),
          )
          .first;
      Future<void> reveal(Finder target, double delta) async {
        await tester.scrollUntilVisible(
          target,
          delta,
          scrollable: workloadScroll,
        );
        await tester.pumpAndSettle();
      }

      final primaryVm = find.text('Primary VM');
      final primaryContainer = find.text('Primary Container');
      // Rows are built lazily after the wrapping masthead and filters.
      await reveal(primaryContainer, 120);
      expect(primaryContainer.hitTestable(), findsOneWidget);
      await reveal(primaryVm, 120);
      expect(primaryVm.hitTestable(), findsOneWidget);
      expect(find.text('Template Only'), findsNothing);
      expect(find.text('Other Node VM'), findsNothing);
      expect(gateway.inventoryCalls, before);

      final containers = find.text('Containers');
      await reveal(containers, -120);
      await tester.tap(containers);
      await tester.pumpAndSettle();
      await reveal(primaryContainer, 120);
      expect(primaryVm, findsNothing);
      expect(primaryContainer.hitTestable(), findsOneWidget);
      final all = find.text('All');
      await reveal(all, -120);
      await tester.tap(all);
      await tester.pumpAndSettle();
      final search = find.byKey(const Key('node-workloads-search'));
      await reveal(search, -120);
      await tester.enterText(search, '101');
      await tester.pumpAndSettle();
      await reveal(primaryVm, 120);
      expect(find.text('Primary Container'), findsNothing);
      final row = find.ancestor(of: primaryVm, matching: find.byType(ListTile));
      expect(row.hitTestable(), findsOneWidget);
      final staleTap = tester.widget<ListTile>(row).onTap!;

      gateway.inventoryResources = [
        for (final resource in gateway.inventoryResources!)
          if (identical(resource, vm)) {...vm, 'node': 'pve2'} else resource,
      ];
      await controller.refresh();
      staleTap();
      await tester.pumpAndSettle();
      expect(find.text('Node workloads'), findsOneWidget);
      expect(find.text('Primary VM'), findsNothing);
      expect(find.text('No workloads match your filters.'), findsOneWidget);
      expect(gateway.inventoryCalls, before + 1);

      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Current node inventory is unavailable'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('node-workloads-search')), findsNothing);
      expect(gateway.submissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'guest volumes read only the supported type on the selected node',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const storage = StoragePool(
        node: 'pve1',
        id: 'library',
        type: 'dir',
        enabled: true,
        active: true,
        contentTypes: ['rootdir'],
      );
      final gateway = _StorageContentGateway()
        ..inventoryResources = [
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {'type': 'node', 'node': 'pve2', 'status': 'online'},
        ]
        ..storageResult = ReadCollection(
          values: const [
            storage,
            StoragePool(
              node: 'pve2',
              id: 'library',
              type: 'dir',
              enabled: true,
              active: true,
              contentTypes: ['iso'],
            ),
          ],
        );
      final controller = await _backupScanController(gateway);
      expect(
        controller.storageContentScope('pve2', 'library', installer: false),
        isNull,
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: StoragePage(
            controller: controller,
            storage: storage,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final entry = find.byKey(const Key('open-storage-volumes'));
      await tester.scrollUntilVisible(
        entry.hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('storage-overview-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(gateway.reads, isEmpty);
      expect(find.text('VM volumes'), findsNothing);
      expect(find.text('ISO images'), findsNothing);
      final filter = find.byKey(const Key('storage-content-filter'));
      expect(filter, findsNothing);
      await tester.tap(find.text('Container volumes'));
      await tester.pumpAndSettle();
      expect(find.text('subvol-101-disk-0'), findsOneWidget);
      expect(find.text('Reported sizes are not used space.'), findsOneWidget);
      expect(gateway.reads, [
        ('pve1', 'library', StorageContentKind.container),
      ]);
      await tester.enterText(filter, '202-DISK');
      await tester.pumpAndSettle();
      expect(find.text('subvol-101-disk-0'), findsNothing);
      expect(find.text('subvol-202-disk-1'), findsOneWidget);
      expect(gateway.reads.length, 1);
      gateway.denyContainer = true;
      await tester.tap(find.byTooltip('Reload guest volumes'));
      await tester.pumpAndSettle();
      expect(find.text('Permission denied for this storage.'), findsOneWidget);
      expect(filter, findsNothing);
      expect(find.text('subvol-202-disk-1'), findsNothing);
      gateway.denyContainer = false;
      await tester.tap(find.byTooltip('Reload guest volumes'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(filter).controller!.text, isEmpty);
      await tester.enterText(filter, 'subvol-101');
      await tester.pumpAndSettle();
      expect(gateway.reads.length, 3);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      expect(find.text('subvol-101-disk-0'), findsNothing);
      expect(
        find.textContaining('This storage is no longer current.'),
        findsOneWidget,
      );
      expect(filter, findsNothing);
      expect(find.text('subvol-101'), findsNothing);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'Installer media opens on demand and stays scoped by node, storage and type',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const storage = StoragePool(
        node: 'pve1',
        id: 'library',
        type: 'dir',
        enabled: true,
        active: true,
        contentTypes: ['iso', 'vztmpl'],
      );
      final gateway = _StorageContentGateway()
        ..inventoryResources = [
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {'type': 'node', 'node': 'pve2', 'status': 'online'},
        ]
        ..storageResult = ReadCollection(
          values: const [
            storage,
            StoragePool(
              node: 'pve2',
              id: 'library',
              type: 'dir',
              enabled: true,
              active: true,
              contentTypes: ['iso'],
            ),
          ],
        );
      final controller = await _backupScanController(gateway);
      expect(
        controller.storageContentScope('pve2', storage.id)?.storage.node,
        'pve2',
      );
      expect(
        controller.storageContentScope('different-node', storage.id),
        isNull,
      );
      expect(
        await controller.inspectStorageContent(
          controller.storageContentScope('pve2', storage.id)!,
          StorageContentKind.template,
        ),
        isNull,
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: StoragePage(
            controller: controller,
            storage: storage,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('open-storage-media')).hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('storage-overview-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.byKey(const Key('open-storage-media')));
      await tester.pumpAndSettle();
      expect(gateway.reads, isEmpty);
      final catalogScroll = find.descendant(
        of: find.byKey(const Key('storage-content-list')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      Future<void> reveal(Finder target, {double step = 120}) async {
        await tester.scrollUntilVisible(
          target.hitTestable(),
          step,
          scrollable: catalogScroll,
        );
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('ISO images'));
      await tester.pump();
      await tester.tap(find.text('Container templates'));
      await tester.pumpAndSettle();
      expect(gateway.reads, [
        ('pve1', 'library', StorageContentKind.iso),
        ('pve1', 'library', StorageContentKind.template),
      ]);
      final first = find.text('container.tar.zst');
      await reveal(first);
      expect(first.hitTestable(), findsOneWidget);
      gateway.lateIso.complete(
        StorageContent.fromRows(
          List.generate(
            StorageContent.maxScanRows + 1,
            (i) => {'volid': 'library:iso/late-$i.iso'},
          ),
          storage: 'library',
          kind: StorageContentKind.iso,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('late-0.iso'), findsNothing);
      expect(find.text('container.tar.zst'), findsOneWidget);
      expect(gateway.reads, [
        ('pve1', 'library', StorageContentKind.iso),
        ('pve1', 'library', StorageContentKind.template),
      ]);
      final filter = find.byKey(const Key('storage-content-filter'));
      final partial = find.textContaining('Partial list:');
      await reveal(filter, step: -120);
      await tester.enterText(filter, '  OTHER-TEMPLATE  ');
      await tester.pumpAndSettle();
      final other = find.text('other-template.tar.zst');
      await reveal(other);
      expect(other.hitTestable(), findsOneWidget);
      expect(first, findsNothing);
      await reveal(partial, step: -120);
      expect(partial.hitTestable(), findsOneWidget);
      await reveal(filter, step: -120);
      await tester.enterText(filter, 'not-loaded');
      await tester.pumpAndSettle();
      final noMatch = find.text('No matches in loaded results.');
      await reveal(noMatch);
      expect(noMatch.hitTestable(), findsOneWidget);
      expect(find.text('No media of this type returned.'), findsNothing);
      await reveal(partial);
      expect(partial.hitTestable(), findsOneWidget);
      final clear = find.byTooltip('Clear filter');
      await reveal(clear, step: -120);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      await reveal(first);
      expect(first.hitTestable(), findsOneWidget);
      expect(gateway.reads.length, 2);
      await reveal(filter, step: -120);
      await tester.enterText(filter, 'not-loaded');
      await tester.pumpAndSettle();
      final iso = find.text('ISO images');
      await reveal(iso, step: -120);
      await tester.tap(iso);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Too many entries to check for duplicates. No entries shown.',
        ),
        findsOneWidget,
      );
      expect(find.text('No media of this type returned.'), findsNothing);
      expect(find.text('late-0.iso'), findsNothing);
      expect(find.text('container.tar.zst'), findsNothing);
      expect(gateway.reads.last, ('pve1', 'library', StorageContentKind.iso));
      expect(gateway.reads.length, 3);
      expect(filter, findsNothing);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await tester.pumpAndSettle();
      expect(find.text('container.tar.zst'), findsNothing);
      expect(
        find.textContaining('This storage is no longer current.'),
        findsOneWidget,
      );
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'Datacenter firewall is explicit and independent of node settings',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final gateway = _DatacenterFirewallGateway();
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _selectNodeInspector(tester, 'open-node-firewall');
      expect(gateway.datacenterReads, 0);
      expect(gateway.firewallReads, [node.name]);
      expect(find.text('Enabled'), findsOneWidget);
      final scroll = find.byType(Scrollable);
      final read = find.text('Read datacenter settings');
      await tester.scrollUntilVisible(
        read.hitTestable(),
        100,
        scrollable: scroll,
      );
      await tester.tap(read);
      await tester.pump();
      expect(gateway.datacenterReads, 1);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is LinearProgressIndicator &&
              w.semanticsLabel == 'Reading datacenter firewall settings',
        ),
        findsOneWidget,
      );
      gateway.first.complete(
        DatacenterFirewall.fromOptions({
          'enable': 1730000000,
          'policy_in': 'DROP',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('Temporary enable reported'), findsOneWidget);
      final reload = find.text('Reload datacenter settings');
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Datacenter permission denied'),
        findsOneWidget,
      );
      expect(find.text('Temporary enable reported'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Enabled').hitTestable(),
        -120,
        scrollable: scroll,
      );
      expect(find.text('Enabled'), findsOneWidget);
      expect(gateway.firewallReads, [node.name]);
      await tester.scrollUntilVisible(
        reload.hitTestable(),
        120,
        scrollable: scroll,
      );
      await tester.tap(reload);
      await tester.pump();
      controller.setForeground(false);
      gateway.last.complete(DatacenterFirewall.fromOptions({'enable': 0}));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('This node is no longer current.'),
        findsOneWidget,
      );
      expect(find.text('Disabled'), findsNothing);
      expect(gateway.datacenterReads, 3);
      expect(gateway.submissions, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Node firewall reports settings without claiming enforcement', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = _NodeFirewallGateway();
    final controller = await _backupScanController(gateway);
    final node = controller.inventory!.nodes.single;
    expect(controller.nodeFirewallScope('different-node'), isNull);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: NodePage(
          controller: controller,
          node: node,
          profileId: controller.active!.id,
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(gateway.firewallReads, isEmpty);
    await _selectNodeInspector(tester, 'open-node-firewall');
    expect(find.textContaining('Live enforcement not checked'), findsOneWidget);
    expect(find.text('Enabled'), findsOneWidget);
    expect(find.text('Unrecognized value'), findsOneWidget);
    expect(find.text('Not reported'), findsWidgets);
    final reload = find.byTooltip('Reload node firewall settings');
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(find.textContaining('Sys.Audit'), findsOneWidget);
    expect(find.text('Enabled'), findsNothing);
    await tester.tap(reload);
    await tester.pump();
    controller.setForeground(false);
    gateway.lateFirewall.complete(NodeFirewall.fromOptions({'enable': false}));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('This node is no longer current.'),
      findsOneWidget,
    );
    expect(find.text('Disabled'), findsNothing);
    expect(gateway.firewallReads, [node.name, node.name, node.name]);
    expect(gateway.submissions, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Datacenter firewall rules opt in separately and expire across reconnect',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final gateway = _DatacenterFirewallRulesGateway()
        ..serverVersion = '8.4.22';
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      final scope = controller.nodeFirewallScope(node.name)!;
      expect(controller.canInspectDatacenterFirewallRules(scope), isTrue);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _selectNodeInspector(tester, 'open-node-firewall');
      expect(gateway.firewallReads, [node.name]);
      expect(gateway.clusterRuleReads, 0);
      expect(gateway.rulesReads, isEmpty);
      final scroll = find.byType(Scrollable);
      final nodeButton = find.byKey(const Key('load-node-firewall-rules'));
      final clusterButton = find.byKey(
        const Key('load-datacenter-firewall-rules'),
      );
      await tester.scrollUntilVisible(
        nodeButton.hitTestable(),
        160,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(nodeButton.hitTestable());
      await tester.pumpAndSettle();
      expect(find.textContaining('Inbound · Drop'), findsOneWidget);
      expect(gateway.clusterRuleReads, 0);
      await tester.scrollUntilVisible(
        clusterButton.hitTestable(),
        180,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(clusterButton.hitTestable());
      await tester.pumpAndSettle();
      final clusterRow = find.textContaining('Outbound · Accept');
      await tester.scrollUntilVisible(
        clusterRow.hitTestable(),
        140,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(clusterRow.hitTestable(), findsOneWidget);
      await tester.scrollUntilVisible(
        clusterButton.hitTestable(),
        -150,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(clusterButton.hitTestable());
      await tester.pumpAndSettle();
      expect(find.textContaining('Sys.Audit at /'), findsOneWidget);
      expect(find.textContaining('fixture raw'), findsNothing);
      expect(clusterRow, findsNothing);
      final nodeRow = find.textContaining('Inbound · Drop');
      await tester.scrollUntilVisible(
        nodeRow.hitTestable(),
        -150,
        scrollable: scroll,
      );
      expect(nodeRow.hitTestable(), findsOneWidget);
      expect(gateway.rulesReads, [node.name]);
      await tester.scrollUntilVisible(
        clusterButton.hitTestable(),
        150,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(clusterButton.hitTestable());
      await tester.pump();
      await controller.activate(controller.active!);
      gateway.pendingClusterRules.complete(
        FirewallRules.fromRows([
          {'pos': 0, 'type': 'forward', 'action': 'REJECT', 'enable': 1},
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Forward · Reject'), findsNothing);
      expect(clusterButton, findsNothing);
      expect(controller.canInspectDatacenterFirewallRules(scope), isFalse);
      expect(await controller.inspectDatacenterFirewallRules(scope), isNull);
      expect(gateway.clusterRuleReads, 3);
      expect(gateway.submissions, 0);
      controller.setForeground(false);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'Datacenter firewall rules ignore late auth loss from a replaced observation',
    () async {
      final gateway = _DatacenterFirewallRulesGateway()
        ..serverVersion = '9.2.26';
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      final scope = controller.nodeFirewallScope(node.name)!;
      expect(await controller.inspectDatacenterFirewallRules(scope), isNotNull);
      await expectLater(
        controller.inspectDatacenterFirewallRules(scope),
        throwsA(isA<PveFailure>().having((f) => f.status, 'status', 403)),
      );
      final delayed = controller.inspectDatacenterFirewallRules(scope);
      await controller.refresh();
      gateway.pendingClusterRules.completeError(
        const PveFailure('fixture auth loss', status: 401),
      );
      expect(await delayed, isNull);
      expect(await controller.inspectDatacenterFirewallRules(scope), isNull);
      expect(controller.message, isNull);
      expect(
        controller.canInspectDatacenterFirewallRules(
          controller.nodeFirewallScope(node.name)!,
        ),
        isTrue,
      );
      expect(gateway.clusterRuleReads, 3);
    },
  );

  testWidgets(
    'Node firewall rules load explicitly, preserve settings, and expire',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final gateway = _NodeFirewallRulesGateway()..serverVersion = '9.2.26';
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      final scope = controller.nodeFirewallScope(node.name)!;
      expect(controller.canInspectNodeFirewallRules(scope), isTrue);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.rulesReads, isEmpty);
      await _selectNodeInspector(tester, 'open-node-firewall');
      expect(gateway.firewallReads, [node.name]);
      expect(gateway.rulesReads, isEmpty);
      final button = find.byKey(const Key('load-node-firewall-rules'));
      final scroll = find.byType(Scrollable);
      await tester.scrollUntilVisible(
        button.hitTestable(),
        160,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('1 rule row not shown'), findsOneWidget);
      final rule = find.textContaining('Inbound · Drop');
      await tester.scrollUntilVisible(
        rule.hitTestable(),
        150,
        scrollable: scroll,
      );
      expect(rule.hitTestable(), findsOneWidget);
      expect(find.text('Enabled in configuration'), findsOneWidget);
      expect(gateway.firewallReads, [node.name]);
      await tester.scrollUntilVisible(
        button.hitTestable(),
        -180,
        scrollable: scroll,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('Sys.Audit'), findsOneWidget);
      expect(find.textContaining('raw denial'), findsNothing);
      expect(find.textContaining('Inbound · Drop'), findsNothing);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button.hitTestable());
      await tester.pump();
      controller.setForeground(false);
      gateway.pendingRules.complete(
        FirewallRules.fromRows([
          {'pos': 0, 'type': 'in', 'action': 'ACCEPT', 'enable': 1},
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Inbound · Accept'), findsNothing);
      expect(button, findsNothing);
      expect(controller.canInspectNodeFirewallRules(scope), isFalse);
      expect(await controller.inspectNodeFirewallRules(scope), isNull);
      expect(gateway.rulesReads, [node.name, node.name, node.name]);
      expect(gateway.submissions, 0);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'Node firewall rule scope rejects unreviewed versions independently',
    () async {
      final gateway = _NodeFirewallRulesGateway()..serverVersion = '9.1.4';
      final controller = await _backupScanController(gateway);
      final scope = controller.nodeFirewallScope(
        controller.inventory!.nodes.single.name,
      )!;
      expect(controller.canInspectNodeFirewallRules(scope), isFalse);
      expect(await controller.inspectNodeFirewallRules(scope), isNull);
      expect(gateway.rulesReads, isEmpty);
    },
  );

  testWidgets(
    'Node clock is explicit, accessible, and drops late readings after network loss',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _NodeClockGateway();
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      expect(controller.nodeClockScope('different-node'), isNull);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.reads, isEmpty);
      await _selectNodeInspector(tester, 'open-node-clock');
      expect(find.text('2025-10-09 08:53:20 UTC'), findsOneWidget);
      expect(find.text('Asia/Kolkata'), findsOneWidget);
      expect(find.text('UTC+05:30'), findsOneWidget);
      final reload = find.byTooltip('Reload node clock');
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expect(find.textContaining('Sys.Audit'), findsOneWidget);
      expect(find.text('Asia/Kolkata'), findsNothing);
      await tester.tap(reload);
      await tester.pump();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      gateway.lateReading.complete(NodeClock.fromApi({'timezone': 'Etc/UTC'}));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('This node is no longer current.'),
        findsOneWidget,
      );
      expect(find.text('Etc/UTC'), findsNothing);
      expect(gateway.reads, [node.name, node.name, node.name]);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'Node package versions distinguish running and installed components',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _NodeVersionsGateway();
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      expect(controller.nodeVersionsScope('different-node'), isNull);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.reads, isEmpty);
      await _selectNodeInspector(tester, 'open-node-versions');
      expect(
        find.text('Running manager: pve-manager/8.4.21/fixture'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('pve-manager'),
        120,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('Installed: 8.4.22'), findsOneWidget);
      expect(find.textContaining('9.2.26'), findsNothing);
      await tester.tap(find.byTooltip('Reload package versions'));
      await tester.pumpAndSettle();
      expect(
        find.text('Package list is too large to review safely.'),
        findsOneWidget,
      );
      expect(find.text('No installed packages returned.'), findsNothing);
      expect(find.textContaining('Running manager:'), findsNothing);
      await tester.tap(find.byTooltip('Reload package versions'));
      await tester.pump();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      gateway.lateVersions.complete(
        NodeVersions.fromRows([
          {
            'Package': 'late-package',
            'CurrentState': 'Installed',
            'OldVersion': '1.0',
          },
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('pve-manager'), findsNothing);
      expect(find.text('late-package'), findsNothing);
      expect(
        find.textContaining('This node is no longer current.'),
        findsOneWidget,
      );
      expect(gateway.reads, [node.name, node.name, node.name]);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'Node interfaces show pending configuration and discard stale results',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _NodeInterfacesGateway();
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      expect(controller.nodeInterfacesScope('different-node'), isNull);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.reads, isEmpty);
      await _selectNodeInspector(tester, 'open-node-interfaces');
      expect(
        find.textContaining('Pending configuration reported.'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('vmbr0'),
        120,
        scrollable: find.byType(Scrollable),
      );
      expect(find.text('vmbr0'), findsOneWidget);
      expect(find.text('Bridge'), findsOneWidget);
      expect(find.text('Reported active'), findsNothing);
      await tester.tap(find.byTooltip('Reload node interfaces'));
      await tester.pump();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      gateway.lateInterfaces.complete(
        NodeInterfaces.fromRows([
          {'iface': 'late-interface'},
        ], changes: NodeNetworkChanges.notReported),
      );
      await tester.pumpAndSettle();
      expect(find.text('vmbr0'), findsNothing);
      expect(find.text('late-interface'), findsNothing);
      expect(
        find.textContaining('This node is no longer current.'),
        findsOneWidget,
      );
      expect(gateway.reads, [node.name, node.name]);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  test('Node disks reject aliases and disagreeing node observations', () async {
    final gateway = _NodeDisksGateway()
      ..inventoryResources = [
        {'type': 'node', 'node': 'pve-lab', 'status': 'online'},
        {'type': 'node', 'node': ' pve-lab ', 'status': 'online'},
        {'type': 'node', 'node': 'localhost', 'status': 'online'},
        {'type': 'node', 'node': 'Unknown', 'status': 'online'},
        {'type': 'node', 'node': 'exact', 'status': 'online'},
      ];
    final controller = await _backupScanController(gateway);
    for (final invalid in ['pve-lab', 'localhost', 'Unknown']) {
      expect(controller.nodeDisksScope(invalid), isNull);
    }
    expect(controller.nodeDisksScope('exact'), isNotNull);
    expect(gateway.reads, isEmpty);
  });

  testWidgets('Node disks are explicit, scoped and discarded on scope loss', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = _NodeDisksGateway();
    final controller = await _backupScanController(gateway);
    final node = controller.inventory!.nodes.single;
    expect(controller.nodeDisksScope('different-node'), isNull);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: NodePage(
          controller: controller,
          node: node,
          profileId: controller.active!.id,
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(gateway.reads, isEmpty);
    await _selectNodeInspector(tester, 'open-node-disks');
    expect(
      find.text('Disk inventory only. SMART health isn’t checked.'),
      findsOneWidget,
    );
    final scroll = find.byType(Scrollable);
    final hdd = find.text('sdb').hitTestable();
    await tester.scrollUntilVisible(hdd, 150, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(hdd, findsOneWidget);
    expect(find.text('Reported use: LVM'), findsOneWidget);
    expect(find.text('Reported type: HDD'), findsOneWidget);
    expect(find.text('Nominal rotation: 7200 RPM'), findsOneWidget);
    final nvme = find.byKey(const ValueKey('node-disk-media-nvme'));
    await tester.scrollUntilVisible(
      nvme.hitTestable(),
      -150,
      scrollable: scroll,
    );
    await tester.pumpAndSettle();
    await tester.tap(nvme.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('sdb'), findsNothing);
    final nvmeRow = find.text('nvme0n1').hitTestable();
    await tester.scrollUntilVisible(nvmeRow, 100, scrollable: scroll);
    expect(nvmeRow, findsOneWidget);
    expect(find.text('Reported type: NVMe'), findsOneWidget);
    expect(find.textContaining('FAILED'), findsNothing);
    expect(gateway.reads, [node.name]);
    final all = find.byKey(const Key('node-disk-media-all')).hitTestable();
    await tester.scrollUntilVisible(all, -100, scrollable: scroll);
    await tester.pumpAndSettle();
    await tester.tap(all);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(hdd, 150, scrollable: scroll);
    expect(hdd, findsOneWidget);
    expect(gateway.reads, [node.name]);
    await tester.tap(find.byTooltip('Reload node disks'));
    await tester.pump();
    controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
    gateway.lateDisks.complete(
      NodeDisks.fromRows([
        {'devpath': '/dev/late'},
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('sdb'), findsNothing);
    expect(find.text('late'), findsNothing);
    expect(find.text('nvme0n1'), findsNothing);
    expect(nvme, findsNothing);
    expect(find.text('Nominal rotation: 7200 RPM'), findsNothing);
    expect(
      find.textContaining('This node is no longer current.'),
      findsOneWidget,
    );
    expect(gateway.reads, [node.name, node.name]);
    expect(gateway.submissions + gateway.backupSubmissions, 0);
    expect(tester.takeException(), isNull);
    controller.setForeground(false);
  });

  testWidgets(
    'Node certificates are explicit, dated and discarded on scope loss',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _NodeCertificatesGateway();
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      expect(controller.nodeCertificatesScope('different-node'), isNull);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.reads, isEmpty);
      await _selectNodeInspector(tester, 'open-node-certificates');
      expect(find.text('Node certificate'), findsOneWidget);
      expect(find.text('Expires: 2027-01-15 08:00:00 UTC'), findsOneWidget);
      expect(
        find.text('Stored certificates, not the live TLS connection.'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Reload node certificates'));
      await tester.pump();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      gateway.lateCertificates.complete(
        NodeCertificates.fromRows([
          {'filename': 'pveproxy-ssl.pem', 'notafter': 1900000000},
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Node certificate'), findsNothing);
      expect(find.text('Custom proxy certificate'), findsNothing);
      expect(
        find.textContaining('This node is no longer current.'),
        findsOneWidget,
      );
      expect(gateway.reads, [node.name, node.name]);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets('Node services load on demand and hide denied or late evidence', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = _NodeServicesGateway();
    final controller = await _backupScanController(gateway);
    final node = controller.inventory!.nodes.single;
    expect(controller.nodeServicesScope('another-node'), isNull);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: NodePage(
          controller: controller,
          node: node,
          profileId: controller.active!.id,
          generation: controller.connectionGeneration,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(gateway.serviceReads, isEmpty);
    await _selectNodeInspector(tester, 'open-node-services');
    expect(find.text('pveproxy'), findsOneWidget);
    expect(find.text('pvestatd'), findsOneWidget);
    expect(find.text('Failed'), findsOneWidget);
    expect(find.text('Active · Running'), findsOneWidget);
    final reload = find.byTooltip('Reload node services');
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(find.text('pveproxy'), findsNothing);
    expect(find.textContaining('Permission denied.'), findsOneWidget);
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(
      find.text('Service list is too large to review safely.'),
      findsOneWidget,
    );
    expect(find.text('No services returned.'), findsNothing);
    expect(find.text('No readable services.'), findsNothing);
    await tester.tap(reload);
    await tester.pump();
    await tester.tap(reload);
    expect(gateway.serviceReads, [node.name, node.name, node.name, node.name]);
    controller.setForeground(false);
    gateway.lateServices.complete(
      NodeServices.fromRows([
        {'service': 'late.service'},
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('late.service'), findsNothing);
    expect(
      find.textContaining('This node is no longer current.'),
      findsOneWidget,
    );
    expect(gateway.submissions + gateway.backupSubmissions, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ZFS is explicit, node-scoped and clears late data on network loss',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final status = ZfsPoolList.fromRows([
        {'name': 'tank', 'health': 'DEGRADED', 'size': 200, 'alloc': 50},
      ]);
      final oversized = ZfsPoolList.fromRows([
        {'name': 'unverified', 'health': 'ONLINE'},
        ...List.filled(ZfsPoolList.maxScanRows, null),
      ]);
      final late = Completer<ZfsPoolList>();
      final gateway = _ZfsObservationGateway();
      gateway.zfsReader = () => switch (gateway.zfsReads.length) {
        1 => status,
        2 => oversized,
        _ => late.future,
      };
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      expect(controller.zfsPoolScope('another-node'), isNull);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.zfsReads, isEmpty);
      await _selectNodeInspector(tester, 'open-zfs-pools');
      expect(gateway.zfsReads, [node.name]);
      expect(find.text('Reported health: DEGRADED'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Reload ZFS pools'));
      await tester.pumpAndSettle();
      expect(
        find.text('Too many ZFS pools to verify. No entries shown.'),
        findsOneWidget,
      );
      expect(find.text('No readable ZFS pools were returned.'), findsNothing);
      expect(find.text('unverified'), findsNothing);
      await tester.tap(find.byTooltip('Reload ZFS pools'));
      await tester.pump();
      expect(gateway.zfsReads, [node.name, node.name, node.name]);
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      late.complete(status);
      await tester.pumpAndSettle();
      expect(find.text('tank'), findsNothing);
      expect(
        find.textContaining('This node is no longer current'),
        findsOneWidget,
      );
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      controller.setForeground(false);
    },
  );

  test('ZFS discards an old authentication reply after resume', () async {
    final started = Completer<void>();
    final late = Completer<ZfsPoolList>();
    final gateway = _ZfsObservationGateway()
      ..zfsReader = () {
        started.complete();
        return late.future;
      };
    final controller = await _backupScanController(gateway);
    final node = controller.inventory!.nodes.single.name;
    final scope = controller.zfsPoolScope(node)!;
    final read = controller.inspectZfsPools(scope);
    await started.future;
    controller.setForeground(false);
    expect(controller.zfsPoolScope(node), isNull);
    controller.setForeground(true);
    await controller.refresh();
    expect(controller.zfsPoolScope(node), isNot(scope));
    final result = expectLater(read, completion(isNull));
    late.completeError(const PveFailure('Obsolete rejection', status: 401));
    await result;
    expect(controller.message, isNull);
    expect(controller.isInventoryFresh, isTrue);
    final resumed = controller.zfsPoolScope(node)!;
    expect(gateway.zfsReads, [node]);

    gateway.zfsReader = () =>
        throw const PveFailure('Current rejection', status: 401);
    expect(await controller.inspectZfsPools(resumed), isNull);
    expect(controller.message, 'Current rejection');
    expect(controller.zfsPoolScope(node), isNull);
    expect(gateway.zfsReads, [node, node]);
  });

  testWidgets(
    'ZFS clears displayed pools on background and requires reopening',
    (tester) async {
      final status = ZfsPoolList.fromRows([
        {'name': 'foreground-pool', 'health': 'ONLINE'},
      ]);
      final gateway = _ZfsObservationGateway()..zfsReader = () => status;
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.single;
      await tester.pumpWidget(
        MaterialApp(
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _selectNodeInspector(tester, 'open-zfs-pools');
      expect(find.text('foreground-pool'), findsOneWidget);

      controller.setForeground(false);
      await tester.pumpAndSettle();
      expect(find.text('foreground-pool'), findsNothing);
      expect(find.text('Node: ${node.name}'), findsNothing);
      expect(
        find.textContaining('This node is no longer current'),
        findsOneWidget,
      );

      controller.setForeground(true);
      await tester.pumpAndSettle();
      expect(find.text('foreground-pool'), findsNothing);
      final reload = tester.widget<IconButton>(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton && widget.tooltip == 'Reload ZFS pools',
        ),
      );
      expect(reload.onPressed, isNull);
      expect(gateway.zfsReads, [node.name]);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _selectNodeInspector(tester, 'open-zfs-pools');
      expect(find.text('foreground-pool'), findsOneWidget);
      expect(gateway.zfsReads, [node.name, node.name]);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      expect(tester.takeException(), isNull);
      controller.setForeground(false);
    },
  );

  testWidgets(
    'Maintenance review separates scoped workloads, ACL and exact HA flags',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final ha = HaStatusObservation.fromRows([
        {
          'type': 'lrm',
          'id': 'lrm:pve1',
          'node': 'pve1',
          'maintenance-requested': 0,
        },
        {
          'type': 'lrm',
          'id': 'lrm:pve2',
          'node': 'pve2',
          'maintenance-requested': 1,
          'maintenance-request-queued': 1,
        },
      ]);
      final conflictingHa = HaStatusObservation.fromRows([
        {
          'type': 'lrm',
          'id': 'lrm:pve1',
          'node': 'pve1',
          'maintenance-requested': 0,
        },
        ...List.filled(HaStatusObservation.maxRows - 1, null),
        {
          'type': 'lrm',
          'id': 'lrm:pve1',
          'node': 'pve2',
          'maintenance-requested': 1,
        },
      ]);
      final cluster = ClusterStatusObservation.fromRows([
        {'type': 'cluster', 'id': 'cluster', 'quorate': 0, 'nodes': 2},
        {'type': 'node', 'id': 'node/pve2', 'name': 'pve2', 'online': 1},
        {'type': 'node', 'id': 'node/pve1', 'name': 'pve1', 'online': 0},
        ...List.filled(ClusterStatusObservation.maxRows - 3, null),
        {'type': 'node', 'id': 'node/pve1', 'name': 'other-node', 'online': 1},
      ]);
      final firstHa = Completer<HaStatusObservation>();
      final late = Completer<HaStatusObservation>();
      final gateway = _HaObservationGateway()
        ..inventoryResources = [
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {'type': 'node', 'node': 'pve2', 'status': 'online'},
          {'type': 'qemu', 'node': 'pve1', 'vmid': 111, 'status': 'running'},
          {'type': 'lxc', 'node': 'pve1', 'vmid': 112, 'status': 'unknown'},
          {'type': 'qemu', 'node': 'pve2', 'vmid': 113, 'status': 'running'},
          {
            'type': 'qemu',
            'node': 'pve1',
            'vmid': 114,
            'template': 1,
            'status': 'stopped',
          },
        ];
      gateway.statusReader = () {
        if (gateway.reads == 2) {
          throw const PveFailure('Synthetic denial', status: 403);
        }
        return cluster;
      };
      gateway.haReader = () => switch (gateway.haReads) {
        1 => firstHa.future,
        2 => conflictingHa,
        _ => late.future,
      };
      final controller = await _backupScanController(gateway);
      final node = controller.inventory!.nodes.first;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: node,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.reads + gateway.haReads, 0);
      await _selectNodeInspector(tester, 'open-node-maintenance-review');
      expect(gateway.reads, 1);
      expect(gateway.haReads, 1);
      expect(find.text('Maintenance'), findsOneWidget);
      final scrollable = find.descendant(
        of: find.byKey(const Key('maintenance-review-list')),
        matching: find.byType(Scrollable),
      );
      final counts = find.text('Running: 1 · Stopped: 0 · Other or unknown: 1');
      await tester.scrollUntilVisible(
        counts.hitTestable(),
        120,
        scrollable: scrollable,
      );
      expect(counts, findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Server reports no quorum.').hitTestable(),
        120,
        scrollable: scrollable,
      );
      expect(
        find.text('This node was not reported in readable membership.'),
        findsOneWidget,
      );
      expect(find.text('Membership evidence is partial.'), findsOneWidget);
      expect(
        find.textContaining('reported offline in membership'),
        findsNothing,
      );
      expect(find.text('Maintenance requested: No'), findsNothing);
      expect(
        find.textContaining(RegExp(r'Cluster and HA requested .+ UTC\.')),
        findsOneWidget,
      );
      firstHa.complete(ha);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Maintenance request queued: Not reported').hitTestable(),
        120,
        scrollable: scrollable,
      );
      expect(find.text('Maintenance requested: No'), findsOneWidget);
      expect(find.text('Maintenance requested: Yes'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Reload maintenance evidence'));
      await tester.pumpAndSettle();
      expect(gateway.haReads, 2);
      await tester.scrollUntilVisible(
        find.text('HA evidence is partial.').hitTestable(),
        120,
        scrollable: scrollable,
      );
      expect(
        find.text('No readable local HA manager entry for this node.'),
        findsOneWidget,
      );
      expect(find.text('Maintenance requested: No'), findsNothing);
      expect(find.text('Maintenance requested: Yes'), findsNothing);

      await tester.scrollUntilVisible(
        find.text('Access denied for this connection.').hitTestable(),
        -120,
        scrollable: scrollable,
      );
      expect(find.text('Server reports no quorum.'), findsNothing);

      await tester.tap(find.byTooltip('Reload maintenance evidence'));
      await tester.pump();
      expect(gateway.haReads, 3);
      expect(find.text('Maintenance requested: No'), findsNothing);
      gateway.inventoryResources = [
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {'type': 'qemu', 'node': 'pve1', 'vmid': 111, 'status': 'stopped'},
      ];
      await controller.refresh();
      expect(controller.maintenanceReviewScope('pve1'), isNotNull);
      late.complete(ha);
      await tester.pumpAndSettle();
      expect(find.text('Maintenance requested: No'), findsNothing);
      expect(
        find.text('Running: 0 · Stopped: 1 · Other or unknown: 0'),
        findsNothing,
      );
      expect(
        find.textContaining('This review is no longer current'),
        findsOneWidget,
      );
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      controller.setForeground(false);
    },
  );

  test(
    'Maintenance review cannot combine two fresh inventory snapshots',
    () async {
      final gateway = _HaObservationGateway()
        ..inventoryResources = [
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {'type': 'qemu', 'node': 'pve1', 'vmid': 111, 'status': 'running'},
        ];
      final controller = await _backupScanController(gateway);
      final first = controller.maintenanceReviewScope('pve1')!;
      expect(controller.maintenanceWorkloads(first)?.running, 1);
      gateway.inventoryResources = [
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {'type': 'qemu', 'node': 'pve1', 'vmid': 111, 'status': 'stopped'},
      ];

      final refreshing = controller.refresh();
      expect(controller.maintenanceReviewScope('pve1'), isNull);
      await refreshing;
      final next = controller.maintenanceReviewScope('pve1')!;
      expect(next.session, first.session);
      expect(controller.maintenanceWorkloads(first), isNull);
      expect(controller.maintenanceWorkloads(next)?.stopped, 1);
      expect(gateway.reads + gateway.haReads, 0);
    },
  );

  test(
    'Maintenance review rejects ambiguous and invalidated node scopes',
    () async {
      final gateway = _HaObservationGateway();
      final controller = await _backupScanController(gateway);
      final session = controller.maintenanceReviewScope('pve1');
      expect(session, isNotNull);
      expect(controller.maintenanceReviewScope('PVE1'), isNull);
      expect(controller.maintenanceReviewScope(' pve1'), isNull);
      gateway.inventoryResources = [
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {'type': 'node', 'node': ' pve1', 'status': 'offline'},
      ];
      await controller.refresh();
      expect(controller.maintenanceWorkloads(session!), isNull);
      expect(gateway.reads + gateway.haReads, 0);
    },
  );

  test('cache never appears for TLS or authentication errors', () async {
    final prefs = await SharedPreferences.getInstance();
    final vault = _Vault();
    final repo = ProfileRepository(prefs, vault);
    final connected = AppController(
      repository: repo,
      gatewayFactory: (p, c) => _Gateway(),
    );
    await connected.initialize();
    await connected.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 's3cr3t',
    );
    final id = connected.active!.id;
    await connected.setOfflineOverviewEnabled(true);
    connected.dispose();

    final tls = AppController(
      repository: ProfileRepository(prefs, vault),
      gatewayFactory: (p, c) =>
          _Gateway()
            ..versionFailure = const PveFailure('TLS validation failed.'),
    );
    await tls.initialize();
    expect(tls.cachedOverview, isNull);
    final tlsGeneration = tls.connectionGeneration;
    expect(tls.canRefreshManually, isFalse);
    await tls.refreshManually();
    expect(tls.connectionGeneration, tlsGeneration);
    expect(repo.readOfflineOverview(id), isNotNull);
    tls.dispose();

    final revoked = AppController(
      repository: ProfileRepository(prefs, vault),
      gatewayFactory: (p, c) => _Gateway()
        ..versionFailure = const PveFailure(
          'Authentication failed.',
          status: 401,
        ),
    );
    addTearDown(revoked.dispose);
    await revoked.initialize();
    expect(revoked.cachedOverview, isNull);
    final revokedGeneration = revoked.connectionGeneration;
    expect(revoked.canRefreshManually, isFalse);
    await revoked.refreshManually();
    expect(revoked.connectionGeneration, revokedGeneration);
    expect(repo.readOfflineOverview(id), isNull);
  });

  test(
    'successful inventory with supplemental 401 erases stored counts',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      late _Gateway gateway;
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (p, c) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      final id = ctl.active!.id;
      await ctl.setOfflineOverviewEnabled(true);
      expect(repo.readOfflineOverview(id), isNotNull);
      gateway.storageFailure = const PveFailure(
        'Authentication failed.',
        status: 401,
      );
      await ctl.refresh();
      expect(repo.readOfflineOverview(id), isNull);
      expect(ctl.isInventoryWriteSafe, isFalse);
      expect(ctl.message, contains('Authentication failed'));
    },
  );

  test(
    'refresh transport failure restores counts without a live inventory',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      late _Gateway gateway;
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (p, c) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      final id = ctl.active!.id;
      await ctl.setOfflineOverviewEnabled(true);
      ctl.inventory = null;
      gateway.inventoryFailure = const PveFailure(
        'Connection timed out.',
        transportFailure: PveTransportFailure.connectTimeout,
      );
      await ctl.refresh();
      expect(ctl.cachedOverview?.totalNodes, 1);
      expect(ctl.inventory, isNull);
      expect(ctl.isInventoryWriteSafe, isFalse);

      await ctl.setOfflineOverviewEnabled(false);
      expect(repo.readOfflineOverview(id), isNull);
      expect(ctl.cachedOverview, isNull);
    },
  );

  test(
    'manual cache clear rejects a held inventory for caching but preserves live data',
    () async {
      final repo = ProfileRepository(
        await SharedPreferences.getInstance(),
        _Vault(),
      );
      final gw = _Gateway();
      final ctl = AppController(repository: repo, gatewayFactory: (_, _) => gw);
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'test',
      );
      await ctl.setOfflineOverviewEnabled(true);
      await ctl.setOfflineInventoryEnabled(true);
      final profile = ctl.active!;
      final review = ctl.reviewOfflineCacheClear(profile)!;
      final before = ctl.inventory!;
      final gate = gw.inventoryGate = Completer<Inventory>();
      final held = ctl.refresh();
      final calls = gw.inventoryCalls;
      expect(
        await ctl.clearReviewedOfflineCaches(review, routeCurrent: () => true),
        OfflineCacheClearResult.cleared,
      );
      expect(gw.inventoryCalls, calls);
      gate.complete(before);
      await held;
      expect(ctl.inventory, same(before));
      expect(ctl.isInventoryWriteSafe, isTrue);
      expect(repo.readOfflineOverview(profile.id), isNull);
      expect(repo.readOfflineInventory(profile.id), isNull);
      await ctl.setOfflineOverviewEnabled(true);
      await ctl.setOfflineInventoryEnabled(true);
      expect(repo.readOfflineOverview(profile.id), isNull);
      expect(repo.readOfflineInventory(profile.id), isNull);
      gw.inventoryGate = null;
      await ctl.refresh();
      expect(repo.readOfflineOverview(profile.id), isNotNull);
      expect(repo.readOfflineInventory(profile.id), isNotNull);
    },
  );

  test(
    'auth loss purges offline caches and rejects an older inventory response',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = ProfileRepository(prefs, _Vault());
      late _Gateway gateway;
      final ctl = AppController(
        repository: repo,
        gatewayFactory: (p, c) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );
      final id = ctl.active!.id;
      await ctl.setOfflineOverviewEnabled(true);
      await ctl.setOfflineInventoryEnabled(true);
      expect(repo.readOfflineOverview(id), isNotNull);
      expect(repo.readOfflineInventory(id), isNotNull);

      final previous = ctl.inventory!;
      final oldRead = gateway.inventoryGate = Completer<Inventory>();
      final refreshing = ctl.refresh();
      gateway.taskFailure = const PveFailure(
        'Authentication failed.',
        status: 401,
      );
      final result = await ctl.inspectTask(
        profileId: id,
        generation: ctl.connectionGeneration,
        node: 'pve1',
        upid: gateway.recentTaskResult.values.single.upid,
      );
      oldRead.complete(previous);
      await refreshing;
      expect(result, isNull);
      expect(ctl.taskInspectionSession, isNull);
      expect(gateway.taskLogCalls, 0);
      expect(repo.readOfflineOverview(id), isNull);
      expect(repo.readOfflineInventory(id), isNull);
      expect(ctl.message, contains('Authentication failed'));
      expect(ctl.isInventoryWriteSafe, isFalse);
    },
  );

  test(
    'Android network loss blocks writes and restores only after fresh GET',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'secret',
      );
      final guest = ctl.inventory!.guests.single;
      final profileId = ctl.active!.id;
      final before = gateway.inventoryCalls;
      expect(ctl.isInventoryWriteSafe, isTrue);

      ctl.setDeviceNetworkState(DeviceNetworkState.unavailable);
      expect(ctl.isInventoryWriteSafe, isFalse);
      await ctl.refresh();
      expect(gateway.inventoryCalls, before);
      await expectLater(
        ctl.runAction(guest, GuestAction.stop, profileId: profileId),
        throwsA(isA<PveFailure>()),
      );
      expect(gateway.submissions, 0);
      ctl.setDeviceNetworkState(DeviceNetworkState.unknown);
      expect(ctl.isInventoryWriteSafe, isFalse);

      ctl.setDeviceNetworkState(DeviceNetworkState.available);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(gateway.inventoryCalls, before + 1);
      expect(ctl.isInventoryWriteSafe, isTrue);
      expect(gateway.submissions, 0);
    },
  );

  test(
    'cold offline profile reopens only after default network returns',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final vault = _Vault();
      final repo = ProfileRepository(prefs, vault);
      final initial = AppController(
        repository: repo,
        gatewayFactory: (profile, credentials) => _Gateway(),
      );
      await initial.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'secret',
      );
      final id = initial.active!.id;
      initial.dispose();

      var gatewaysCreated = 0;
      final restored = AppController(
        repository: repo,
        gatewayFactory: (profile, credentials) {
          gatewaysCreated++;
          return _Gateway();
        },
      );
      addTearDown(restored.dispose);
      restored.setDeviceNetworkState(DeviceNetworkState.unavailable);
      await restored.initialize();
      expect(restored.active?.id, id);
      expect(restored.inventory, isNull);
      expect(gatewaysCreated, 0);

      restored.setDeviceNetworkState(DeviceNetworkState.available);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(gatewaysCreated, 1);
      expect(restored.inventory, isNotNull);
      expect(restored.isInventoryWriteSafe, isTrue);
    },
  );

  test(
    'network loss invalidates an in-flight GET even if it resolves after recovery',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'secret',
      );
      final before = gateway.inventoryCalls;
      final staleRead = Completer<Inventory>();
      final newRead = Completer<Inventory>();
      gateway.inventoryGate = staleRead;
      final oldRefresh = ctl.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(gateway.inventoryCalls, before + 1);

      ctl.setDeviceNetworkState(DeviceNetworkState.unavailable);
      ctl.setDeviceNetworkState(DeviceNetworkState.available);
      gateway.inventoryGate = newRead;
      staleRead.complete(ctl.inventory!);
      await oldRefresh;
      await Future<void>.delayed(Duration.zero);
      expect(gateway.inventoryCalls, before + 2);
      expect(ctl.isInventoryWriteSafe, isFalse);

      newRead.complete(
        Inventory.fromResources([
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {
            'type': 'qemu',
            'vmid': 101,
            'node': 'pve1',
            'name': 'Web',
            'status': 'running',
          },
        ]),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctl.isInventoryWriteSafe, isTrue);
      expect(gateway.submissions, 0);
    },
  );

  test(
    'template clone preflights capabilities and submits exactly once',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..inventoryResources = [
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
            {
              'type': 'qemu',
              'vmid': 900,
              'node': 'pve1',
              'name': 'ubuntu-template',
              'status': 'stopped',
              'template': 1,
            },
          ]
          ..clonePermissionResults[900] = const GuestPermissionSnapshot(
            privileges: {'VM.Clone'},
          )
          ..clonePermissionResults[901] = const GuestPermissionSnapshot(
            privileges: {'VM.Allocate'},
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );

      final source = ctl.inventory!.guests.single;
      expect(source.isTemplate, isTrue);
      expect(
        await ctl.suggestTemplateCloneVmid(
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
          source: source,
        ),
        901,
      );

      await ctl.runTemplateClone(
        source,
        const GuestCloneRequest(newVmid: 901, name: 'ubuntu-copy'),
        profileId: ctl.active!.id,
      );

      expect(gateway.clonePermissionVmids, [900, 901]);
      expect(gateway.assertedCloneVmids, [901]);
      expect(gateway.cloneSubmissions, 1);
      expect(ctl.tasks, hasLength(1));
      expect(ctl.tasks.single.title, contains('ubuntu-copy (901)'));
      expect(ctl.tasks.single.outcome, OperationOutcome.running);
      expect(ctl.isGuestActionBlocked(source), isTrue);
    },
  );

  test(
    'template clone stops before POST when destination allocation is absent',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..inventoryResources = [
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
            {
              'type': 'lxc',
              'vmid': 900,
              'node': 'pve1',
              'name': 'debian-template',
              'status': 'stopped',
              'template': 1,
            },
          ]
          ..clonePermissionResults[900] = const GuestPermissionSnapshot(
            privileges: {'VM.Clone'},
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runTemplateClone(
          source,
          const GuestCloneRequest(newVmid: 901, name: 'debian-copy'),
          profileId: ctl.active!.id,
        ),
        throwsA(
          isA<PveFailure>().having((failure) => failure.status, 'status', 403),
        ),
      );

      expect(gateway.clonePermissionVmids, [900, 901]);
      expect(gateway.assertedCloneVmids, isEmpty);
      expect(gateway.cloneSubmissions, 0);
      expect(ctl.isGuestActionBlocked(source), isFalse);
    },
  );

  test(
    'guest migration preflights VM.Migrate and submits exactly once',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..inventoryResources = [
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
            {'type': 'node', 'node': 'pve2', 'status': 'online'},
            {
              'type': 'qemu',
              'vmid': 101,
              'node': 'pve1',
              'name': 'Web',
              'status': 'running',
            },
          ]
          ..guestPermissionResult = const GuestPermissionSnapshot(
            privileges: {'VM.Migrate'},
          )
          ..migrationPreflightResult = const GuestMigrationPreflight(
            running: true,
            allowedNodes: ['pve2'],
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await ctl.runGuestMigration(
        source,
        const GuestMigrationRequest(targetNode: 'pve2'),
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
      );

      expect(gateway.guestPermissionCalls, 1);
      expect(gateway.migrationPreflightCalls, 1);
      expect(gateway.migrationSubmissions, 1);
      expect(gateway.lastMigratedGuest?.vmid, 101);
      expect(gateway.lastMigrationRequest?.targetNode, 'pve2');
      expect(ctl.tasks, hasLength(1));
      expect(ctl.tasks.single.title, contains('pve1 → pve2'));
      expect(ctl.tasks.single.outcome, OperationOutcome.running);
      expect(ctl.isGuestActionBlocked(source), isTrue);
      expect(ctl.isProvisioningTargetBlocked('qemu', 'pve2', 101), isTrue);
    },
  );

  test(
    'guest migration rejects missing VM.Migrate before server preflight',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) =>
            gateway = _Gateway()
              ..inventoryResources = [
                {'type': 'node', 'node': 'pve1', 'status': 'online'},
                {'type': 'node', 'node': 'pve2', 'status': 'online'},
                {
                  'type': 'qemu',
                  'vmid': 101,
                  'node': 'pve1',
                  'name': 'Web',
                  'status': 'running',
                },
              ],
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestMigration(
          source,
          const GuestMigrationRequest(targetNode: 'pve2'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 403),
        ),
      );

      expect(gateway.guestPermissionCalls, 1);
      expect(gateway.migrationPreflightCalls, 0);
      expect(gateway.migrationSubmissions, 0);
      expect(ctl.isGuestActionBlocked(source), isFalse);
    },
  );

  test(
    'QEMU migration rejects local disks or host resources before POST',
    () async {
      for (final preflight in [
        const GuestMigrationPreflight(
          running: true,
          allowedNodes: ['pve2'],
          localDiskCount: 1,
        ),
        const GuestMigrationPreflight(
          running: true,
          allowedNodes: ['pve2'],
          localResources: ['hostpci0'],
        ),
      ]) {
        final prefs = await SharedPreferences.getInstance();
        late _Gateway gateway;
        final ctl = AppController(
          repository: ProfileRepository(prefs, _Vault()),
          gatewayFactory: (profile, credentials) => gateway = _Gateway()
            ..inventoryResources = [
              {'type': 'node', 'node': 'pve1', 'status': 'online'},
              {'type': 'node', 'node': 'pve2', 'status': 'online'},
              {
                'type': 'qemu',
                'vmid': 101,
                'node': 'pve1',
                'name': 'Web',
                'status': 'running',
              },
            ]
            ..guestPermissionResult = const GuestPermissionSnapshot(
              privileges: {'VM.Migrate'},
            )
            ..migrationPreflightResult = preflight,
        );
        await ctl.initialize();
        await ctl.connect(
          name: 'Lab',
          address: 'https://pve.local',
          tokenId: 'me@pve!app',
          secret: 'synthetic',
        );
        final source = ctl.inventory!.guests.single;

        await expectLater(
          ctl.runGuestMigration(
            source,
            const GuestMigrationRequest(targetNode: 'pve2'),
            profileId: ctl.active!.id,
            generation: ctl.connectionGeneration,
          ),
          throwsA(
            isA<PveFailure>().having(
              (error) => error.message,
              'message',
              contains('shared storage'),
            ),
          ),
        );

        expect(gateway.migrationPreflightCalls, 1);
        expect(gateway.migrationSubmissions, 0);
        expect(ctl.isGuestActionBlocked(source), isFalse);
        ctl.dispose();
      }
    },
  );

  test(
    'ambiguous migration POST remains locked and cannot be retried',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..inventoryResources = [
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
            {'type': 'node', 'node': 'pve2', 'status': 'online'},
            {
              'type': 'lxc',
              'vmid': 202,
              'node': 'pve1',
              'name': 'API',
              'status': 'running',
            },
          ]
          ..guestPermissionResult = const GuestPermissionSnapshot(
            privileges: {'VM.Migrate'},
          )
          ..migrationPreflightResult = const GuestMigrationPreflight(
            running: true,
            allowedNodes: ['pve2'],
          )
          ..migrationSubmissionFailure = const PveFailure(
            'Response lost',
            mayHaveExecuted: true,
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestMigration(
          source,
          const GuestMigrationRequest(targetNode: 'pve2'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.mayHaveExecuted,
            'unknown outcome',
            isTrue,
          ),
        ),
      );
      expect(gateway.migrationSubmissions, 1);
      expect(ctl.isGuestActionBlocked(source), isTrue);

      await ctl.refresh();
      final refreshed = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestMigration(
          refreshed,
          const GuestMigrationRequest(targetNode: 'pve2'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(gateway.migrationSubmissions, 1);
      expect(ctl.isGuestActionBlocked(refreshed), isTrue);
    },
  );

  test(
    'guest deletion requires stopped guest VM.Allocate and submits exactly once',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..status = 'stopped'
          ..inventoryResources = [
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
            {
              'type': 'qemu',
              'vmid': 101,
              'node': 'pve1',
              'name': 'Web',
              'status': 'stopped',
            },
          ]
          ..guestPermissionResult = const GuestPermissionSnapshot(
            privileges: {'VM.Allocate'},
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await ctl.runGuestDeletion(
        source,
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
      );

      expect(gateway.guestPermissionCalls, 1);
      expect(gateway.deleteSubmissions, 1);
      expect(gateway.lastDeletedGuest?.vmid, 101);
      expect(ctl.tasks, hasLength(1));
      expect(ctl.tasks.single.title, contains('Delete Web (101)'));
      expect(ctl.tasks.single.outcome, OperationOutcome.running);
      expect(ctl.isGuestActionBlocked(source), isTrue);
    },
  );

  test(
    'guest deletion rejects a running guest before permission or DELETE',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) =>
            gateway = _Gateway()
              ..inventoryResources = [
                {'type': 'node', 'node': 'pve1', 'status': 'online'},
                {
                  'type': 'lxc',
                  'vmid': 202,
                  'node': 'pve1',
                  'name': 'API',
                  'status': 'running',
                },
              ],
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestDeletion(
          source,
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('Stop the guest'),
          ),
        ),
      );
      expect(gateway.guestPermissionCalls, 0);
      expect(gateway.deleteSubmissions, 0);
    },
  );

  test(
    'ambiguous deletion remains locked and cannot be retried after refresh',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..status = 'stopped'
          ..inventoryResources = [
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
            {
              'type': 'lxc',
              'vmid': 202,
              'node': 'pve1',
              'name': 'API',
              'status': 'stopped',
            },
          ]
          ..guestPermissionResult = const GuestPermissionSnapshot(
            privileges: {'VM.Allocate'},
          )
          ..deleteSubmissionFailure = const PveFailure(
            'Response lost',
            mayHaveExecuted: true,
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestDeletion(
          source,
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.mayHaveExecuted,
            'unknown outcome',
            isTrue,
          ),
        ),
      );
      expect(gateway.deleteSubmissions, 1);
      expect(ctl.isGuestActionBlocked(source), isTrue);

      await ctl.refresh();
      final refreshed = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestDeletion(
          refreshed,
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(gateway.deleteSubmissions, 1);
      expect(ctl.isGuestActionBlocked(refreshed), isTrue);
    },
  );

  test(
    'guest backup archive inspection requires current exact backup storage',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) =>
            gateway = _Gateway()
              ..storageResult = ReadCollection(
                values: const [
                  StoragePool(
                    node: 'pve1',
                    id: 'backup',
                    type: 'dir',
                    enabled: true,
                    active: true,
                    contentTypes: ['backup'],
                  ),
                ],
              ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final guest = ctl.inventory!.guests.single;
      final result = await ctl.inspectGuestBackupArchives(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        guest: guest,
        storage: 'backup',
      );

      expect(result?.archives, hasLength(1));
      expect(gateway.backupArchiveCalls, 1);
      expect(gateway.lastBackupArchiveGuest?.vmid, 101);
      expect(gateway.lastBackupArchiveStorage, 'backup');

      ctl.storages = const [];
      final stale = await ctl.inspectGuestBackupArchives(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        guest: guest,
        storage: 'backup',
      );
      expect(stale, isNull);
      expect(gateway.backupArchiveCalls, 1);
    },
  );

  test('archive reads expire across background and resume', () async {
    final (controller, gateway) = await _auditController();
    addTearDown(controller.dispose);
    final profileId = controller.active!.id;
    final generation = controller.connectionGeneration;
    final guest = controller.inventory!.guests.single;
    final gate = gateway.backupArchiveGate =
        Completer<GuestBackupArchiveInventory>();
    final before = controller.guestBackupArchiveSession(
      profileId: profileId,
      generation: generation,
      guest: guest,
      storage: 'backup',
    );
    Future<GuestBackupArchiveInventory?> read() =>
        controller.inspectGuestBackupArchives(
          profileId: profileId,
          generation: generation,
          guest: guest,
          storage: 'backup',
        );
    final old = read();
    final discarded = expectLater(old, completion(isNull));
    expect(gateway.backupArchiveCalls, 1);
    controller.setForeground(false);
    controller.setForeground(true);
    await controller.refresh();
    gate.complete(gateway.backupArchiveResult);
    await discarded;
    final after = controller.guestBackupArchiveSession(
      profileId: profileId,
      generation: generation,
      guest: guest,
      storage: 'backup',
    );
    expect(before, isNotNull);
    expect(after, isNotNull);
    expect(after, isNot(equals(before)));
    expect(gateway.backupArchiveCalls, 1);
    gateway.backupArchiveGate = null;
    expect(await read(), same(gateway.backupArchiveResult));
    expect(gateway.backupArchiveCalls, 2);
  });

  test('backup archive replies expire across network recovery', () async {
    for (final failWith401 in [false, true]) {
      final (controller, gateway) = await _auditController();
      final profileId = controller.active!.id;
      final generation = controller.connectionGeneration;
      final guest = controller.inventory!.guests.single;
      ForegroundReadSession? scope() => controller.guestBackupArchiveSession(
        profileId: profileId,
        generation: generation,
        guest: guest,
        storage: 'backup',
      );
      Future<GuestBackupArchiveInventory?> load() =>
          controller.inspectGuestBackupArchives(
            profileId: profileId,
            generation: generation,
            guest: guest,
            storage: 'backup',
          );
      final previous = scope();
      expect(previous, isNotNull);
      final gate = Completer<GuestBackupArchiveInventory>();
      gateway.backupArchiveGate = gate;
      final pending = load();
      controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
      expect(scope(), isNull);
      controller.setDeviceNetworkState(DeviceNetworkState.available);
      await controller.refresh();
      expect(scope(), isNotNull);
      expect(scope(), isNot(previous));
      if (failWith401) {
        gate.completeError(
          const PveFailure('Old authentication rejection', status: 401),
        );
      } else {
        gate.complete(gateway.backupArchiveResult);
      }
      expect(await pending, isNull);
      expect(controller.isInventoryWriteSafe, isTrue);
      gateway.backupArchiveGate = null;
      expect(await load(), same(gateway.backupArchiveResult));
      gateway.storageFailure = const PveFailure(
        'Storage unavailable',
        status: 503,
      );
      await controller.refresh();
      expect(scope(), isNull);
      expect(await load(), isNull);
      expect(gateway.backupArchiveCalls, 2);
      expect(gateway.backupSubmissions, 0);
    }
  });

  test(
    'restore plan preflight revalidates archive target storage and ACL hints without mutation',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..storageResult = ReadCollection(
            values: const [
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
                contentTypes: ['images', 'rootdir'],
                available: 10737418240,
              ),
            ],
          )
          ..clonePermissionResults[901] = const GuestPermissionSnapshot(
            privileges: {'VM.Allocate'},
          )
          ..pathPermissionResults['/storage/local-lvm'] =
              const GuestPermissionSnapshot(
                privileges: {'Datastore.AllocateSpace'},
              )
          ..pathPermissionResults['/vms/101'] = const GuestPermissionSnapshot(
            privileges: {'VM.Backup'},
          )
          ..pathPermissionResults['/storage/backup'] =
              const GuestPermissionSnapshot(
                privileges: {'Datastore.AllocateSpace'},
              ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final guest = ctl.inventory!.guests.single;
      final archive = gateway.backupArchiveResult.archives.single;
      final result = await ctl.inspectGuestRestorePlan(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        guest: guest,
        archive: archive,
        request: const GuestRestorePlanRequest(
          targetNode: 'pve1',
          targetVmid: 901,
          targetStorage: 'local-lvm',
        ),
      );

      expect(result, isNotNull);
      expect(result!.status, GuestRestorePlanStatus.preflightComplete);
      expect(result.sourceArchiveVisible, isTrue);
      expect(result.sourceStorageUsable, isTrue);
      expect(result.targetNodeOnline, isTrue);
      expect(result.targetVmidAvailable, isTrue);
      expect(result.targetStorageUsable, isTrue);
      expect(result.vmAllocateAvailable, isTrue);
      expect(result.datastoreAllocateSpaceAvailable, isTrue);
      expect(result.targetStorageAvailableBytes, 10737418240);
      expect(result.blockers, isEmpty);
      expect(gateway.backupArchiveCalls, 1);
      expect(gateway.clonePermissionVmids, [901]);
      expect(gateway.permissionPaths, [
        '/storage/local-lvm',
        '/vms/101',
        '/storage/backup',
      ]);
      expect(gateway.assertedCloneVmids, [901]);
      expect(gateway.submissions, 0);
      expect(gateway.backupSubmissions, 0);
      expect(gateway.qemuCreateSubmissions, 0);
      expect(gateway.lxcCreateSubmissions, 0);
      expect(ctl.tasks, isEmpty);
    },
  );

  test(
    'restore planning cannot confirm an archive in a truncated read',
    () async {
      final (controller, gateway) = await _auditController();
      final archive = gateway.backupArchiveResult.archives.single;
      gateway.backupArchiveResult = GuestBackupArchiveInventory(
        storage: archive.storage,
        archives: [archive],
        truncated: true,
      );
      final result = await _auditRestorePlan(controller, gateway);
      expect(result?.sourceArchiveVisible, isFalse);
      expect(result?.preflightComplete, isFalse);
      expect(
        result?.blockers,
        contains(contains('truncated fresh archive response')),
      );
      expect(gateway.submissions, 0);
      expect(gateway.backupSubmissions, 0);
    },
  );

  for (final issue in [
    'scan limit',
    'ambiguous volume',
    'changed creation time',
    'missing creation time',
  ]) {
    test('restore source evidence is blocked by: $issue', () async {
      final (controller, gateway) = await _auditController();
      final original = gateway.backupArchiveResult.archives.single;
      final observedAt = DateTime.utc(2026, 1, 1);
      GuestBackupArchive makeArchive({
        required DateTime? createdAt,
        String? node,
      }) => GuestBackupArchive(
        node: node ?? original.node,
        storage: original.storage,
        volid: original.volid,
        kind: original.kind,
        vmid: original.vmid,
        createdAt: createdAt,
      );
      final selected = makeArchive(createdAt: observedAt);
      gateway.backupArchiveResult = GuestBackupArchiveInventory(
        storage: original.storage,
        archives: [
          makeArchive(
            createdAt: switch (issue) {
              'changed creation time' => observedAt.add(
                const Duration(days: 1),
              ),
              'missing creation time' => null,
              _ => observedAt,
            },
          ),
          if (issue == 'ambiguous volume')
            makeArchive(createdAt: observedAt, node: 'pve2'),
        ],
        scanLimited: issue == 'scan limit',
      );

      final result = (await _auditRestorePlan(
        controller,
        gateway,
        archive: selected,
      ))!;
      expect(result.sourceArchiveVisible, isFalse);
      expect(result.preflightComplete, isFalse);
      expect(result.sourceArchive, same(selected));
      expect(result.targetVmidAvailable, isTrue);
      expect(result.targetStorageUsable, isTrue);
      expect(gateway.submissions + gateway.backupSubmissions, 0);
      expect(controller.tasks, isEmpty);
    });
  }

  test('restore plan preflight blocks an occupied target VMID', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (profile, credentials) => gateway = _Gateway()
        ..inventoryResources = [
          {'type': 'node', 'node': 'pve1', 'status': 'online'},
          {
            'type': 'qemu',
            'vmid': 101,
            'node': 'pve1',
            'name': 'Web',
            'status': 'running',
          },
          {
            'type': 'qemu',
            'vmid': 901,
            'node': 'pve1',
            'name': 'Existing',
            'status': 'stopped',
          },
        ]
        ..storageResult = ReadCollection(
          values: const [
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
          ],
        )
        ..clonePermissionResults[901] = const GuestPermissionSnapshot(
          privileges: {'VM.Allocate'},
        )
        ..pathPermissionResults['/storage/local-lvm'] =
            const GuestPermissionSnapshot(
              privileges: {'Datastore.AllocateSpace'},
            ),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 'synthetic',
    );

    final source = ctl.inventory!.guests.singleWhere(
      (guest) => guest.vmid == 101,
    );
    final result = await ctl.inspectGuestRestorePlan(
      profileId: ctl.active!.id,
      generation: ctl.connectionGeneration,
      guest: source,
      archive: gateway.backupArchiveResult.archives.single,
      request: const GuestRestorePlanRequest(
        targetNode: 'pve1',
        targetVmid: 901,
        targetStorage: 'local-lvm',
      ),
    );

    expect(result, isNotNull);
    expect(result!.status, GuestRestorePlanStatus.blocked);
    expect(result.targetVmidAvailable, isFalse);
    expect(result.blockers, contains(contains('already in use')));
    expect(gateway.backupArchiveCalls, 1);
    expect(gateway.submissions, 0);
    expect(gateway.backupSubmissions, 0);
    expect(gateway.qemuCreateSubmissions, 0);
    expect(ctl.tasks, isEmpty);
  });

  for (final denyVmid in [true, false]) {
    test('restore preflight preserves independent evidence when '
        '${denyVmid ? 'VMID' : 'storage'} permission read is denied', () async {
      final (controller, gateway) = await _auditController();
      const denied = PveFailure('Synthetic ACL refusal', status: 403);
      if (denyVmid) {
        gateway.vmidPermissionFailure = denied;
      } else {
        gateway.pathPermissionFailures['/storage/local-lvm'] = denied;
      }

      final result = (await _auditRestorePlan(controller, gateway))!;

      expect(result.status, GuestRestorePlanStatus.blocked);
      expect(result.sourceArchiveVisible, isTrue);
      expect(result.targetVmidAvailable, isTrue);
      expect(result.targetStorageUsable, isTrue);
      expect(result.vmAllocateAvailable, !denyVmid);
      expect(result.datastoreAllocateSpaceAvailable, denyVmid);
      expect(
        result.blockers.single,
        contains(
          denyVmid
              ? 'Permission check denied for target VMID 901'
              : 'Permission check denied for target storage "local-lvm"',
        ),
      );
      expect(gateway.clonePermissionVmids, [901]);
      expect(gateway.permissionPaths, [
        '/storage/local-lvm',
        '/vms/101',
        '/storage/backup',
      ]);
      expect(controller.isInventoryWriteSafe, isTrue);
      expect(controller.tasks, isEmpty);
      expect(gateway.backupSubmissions, 0);
    });
  }

  test('restore preflight distinguishes missing VMID ACL evidence', () async {
    final (controller, gateway) = await _auditController();
    final cases = <(GuestPermissionSnapshot, String)>[
      (
        const GuestPermissionSnapshot(
          // A grant outside the exact requested path cannot confirm a target.
          privileges: {'VM.Allocate'},
          exactPathReported: false,
        ),
        'No exact permission report',
      ),
      (
        const GuestPermissionSnapshot(privileges: {}, truncated: true),
        'Permission report incomplete',
      ),
      (
        const GuestPermissionSnapshot(privileges: {}, malformedPrivileges: 1),
        'Permission report incomplete',
      ),
      (
        const GuestPermissionSnapshot(privileges: {}),
        'The active token does not report VM.Allocate',
      ),
    ];
    for (final (report, message) in cases) {
      gateway.clonePermissionResults[901] = report;
      final result = (await _auditRestorePlan(controller, gateway))!;
      expect(result.status, GuestRestorePlanStatus.blocked);
      expect(result.blockers.single, contains(message));
      expect(result.vmAllocateAvailable, isFalse);
      expect(result.datastoreAllocateSpaceAvailable, isTrue);
    }
    expect(controller.tasks, isEmpty);
  });

  test(
    'restore preflight distinguishes incomplete storage ACL evidence',
    () async {
      final (controller, gateway) = await _auditController();
      gateway.pathPermissionResults['/storage/local-lvm'] =
          const GuestPermissionSnapshot(privileges: {}, truncated: true);

      final blocked = (await _auditRestorePlan(controller, gateway))!;
      expect(blocked.preflightComplete, isFalse);
      expect(blocked.vmAllocateAvailable, isTrue);
      expect(blocked.datastoreAllocateSpaceAvailable, isFalse);
      expect(blocked.blockers.single, contains('Permission report incomplete'));

      gateway.pathPermissionResults['/storage/local-lvm'] =
          const GuestPermissionSnapshot(
            privileges: {'Datastore.AllocateSpace'},
            malformedPrivileges: 1,
          );
      final reported = (await _auditRestorePlan(controller, gateway))!;
      expect(reported.preflightComplete, isTrue);
      expect(reported.datastoreAllocateSpaceAvailable, isTrue);
      expect(controller.tasks, isEmpty);
    },
  );

  test('restore preflight revokes access on a later ACL 401', () async {
    final (controller, gateway) = await _auditController();
    gateway.vmidPermissionFailure = const PveFailure('Denied', status: 403);
    gateway.pathPermissionFailure = const PveFailure(
      'Authentication failed',
      status: 401,
    );

    await expectLater(
      _auditRestorePlan(controller, gateway),
      throwsA(isA<PveFailure>().having((error) => error.status, 'status', 401)),
    );
    expect(controller.isInventoryWriteSafe, isFalse);
    expect(controller.tasks, isEmpty);
  });

  test(
    'duplicate cached source storage claims stop restore planning before reads',
    () async {
      final (controller, gateway) = await _auditController();
      controller.storages = [
        ...controller.storages,
        const StoragePool(
          node: 'pve1',
          id: 'backup',
          type: 'dir',
          enabled: false,
          active: false,
          contentTypes: ['backup'],
        ),
      ];
      final inventoryReads = gateway.inventoryCalls;
      expect(await _auditRestorePlan(controller, gateway), isNull);
      expect(gateway.inventoryCalls, inventoryReads);
      expect(gateway.backupArchiveCalls, 0);
      expect(gateway.permissionPaths, isEmpty);
    },
  );

  test('restore preflight refuses a conflicting source VMID', () async {
    final (controller, gateway) = await _auditController();
    gateway.inventoryResources = [
      ...gateway.inventoryResources!,
      {
        'type': 'lxc',
        'vmid': 101,
        'node': 'pve2',
        'name': 'Conflicting source',
        'status': 'stopped',
      },
    ];

    await expectLater(
      _auditRestorePlan(controller, gateway),
      throwsA(
        isA<PveFailure>().having(
          (error) => error.message,
          'message',
          contains('Live inventory verification is incomplete'),
        ),
      ),
    );
    expect(gateway.backupArchiveCalls, 0);
    expect(gateway.assertedCloneVmids, isEmpty);
    expect(controller.tasks, isEmpty);
  });

  test('restore preflight 401 invalidates live write safety', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (profile, credentials) =>
          gateway = _Gateway()
            ..storageResult = ReadCollection(
              values: const [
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
              ],
            ),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 'synthetic',
    );

    final source = ctl.inventory!.guests.single;
    gateway.backupArchiveFailure = const PveFailure(
      'Authentication failed. Check or rotate your API token.',
      status: 401,
    );
    await expectLater(
      ctl.inspectGuestRestorePlan(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        guest: source,
        archive: gateway.backupArchiveResult.archives.single,
        request: const GuestRestorePlanRequest(
          targetNode: 'pve1',
          targetVmid: 901,
          targetStorage: 'local-lvm',
        ),
      ),
      throwsA(isA<PveFailure>()),
    );

    expect(ctl.message, contains('Authentication failed'));
    expect(ctl.isInventoryWriteSafe, isFalse);
    expect(gateway.backupSubmissions, 0);
    expect(gateway.qemuCreateSubmissions, 0);
    expect(ctl.tasks, isEmpty);
  });

  test(
    'guest backup revalidates guest and storage permissions and tracks one task',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..guestPermissionResult = const GuestPermissionSnapshot(
            privileges: {'VM.Backup'},
          )
          ..pathPermissionResults['/storage/backup'] =
              const GuestPermissionSnapshot(
                privileges: {'Datastore.AllocateSpace'},
              ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await ctl.runGuestBackup(
        source,
        const GuestBackupRequest(storage: 'backup'),
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
      );

      expect(gateway.guestPermissionCalls, 1);
      expect(gateway.backupStorageCalls, 1);
      expect(gateway.permissionPaths, ['/storage/backup']);
      expect(gateway.backupSubmissions, 1);
      expect(gateway.lastBackupGuest?.vmid, 101);
      expect(gateway.lastBackupRequest?.storage, 'backup');
      expect(ctl.tasks, hasLength(1));
      expect(ctl.tasks.single.title, contains('Backup Web (101)'));
      expect(ctl.tasks.single.title, contains('backup'));
      expect(ctl.tasks.single.outcome, OperationOutcome.running);
      expect(ctl.isGuestActionBlocked(source), isTrue);
    },
  );

  test(
    'guest backup refuses missing VM.Backup before storage discovery',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..guestPermissionResult = const GuestPermissionSnapshot(
            privileges: {'VM.Audit'},
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestBackup(
          source,
          const GuestBackupRequest(storage: 'backup'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 403),
        ),
      );

      expect(gateway.backupStorageCalls, 0);
      expect(gateway.permissionPaths, isEmpty);
      expect(gateway.backupSubmissions, 0);
      expect(ctl.isGuestActionBlocked(source), isFalse);
    },
  );

  test(
    'guest backup requires selected storage to remain backup-capable',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..guestPermissionResult = const GuestPermissionSnapshot(
            privileges: {'VM.Backup'},
          )
          ..backupStorageResult = const ['other-backup'],
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestBackup(
          source,
          const GuestBackupRequest(storage: 'backup'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('not active and backup-capable'),
          ),
        ),
      );

      expect(gateway.backupStorageCalls, 1);
      expect(gateway.permissionPaths, isEmpty);
      expect(gateway.backupSubmissions, 0);
    },
  );

  test(
    'guest backup requires Datastore.AllocateSpace on selected storage',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..guestPermissionResult = const GuestPermissionSnapshot(
            privileges: {'VM.Backup'},
          )
          ..pathPermissionResults['/storage/backup'] =
              const GuestPermissionSnapshot(privileges: {'Datastore.Audit'}),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestBackup(
          source,
          const GuestBackupRequest(storage: 'backup'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 403),
        ),
      );

      expect(gateway.permissionPaths, ['/storage/backup']);
      expect(gateway.backupSubmissions, 0);
      expect(ctl.isGuestActionBlocked(source), isFalse);
    },
  );

  test('ambiguous backup POST remains locked and cannot be retried', () async {
    final prefs = await SharedPreferences.getInstance();
    late _Gateway gateway;
    final ctl = AppController(
      repository: ProfileRepository(prefs, _Vault()),
      gatewayFactory: (profile, credentials) => gateway = _Gateway()
        ..guestPermissionResult = const GuestPermissionSnapshot(
          privileges: {'VM.Backup'},
        )
        ..pathPermissionResults['/storage/backup'] =
            const GuestPermissionSnapshot(
              privileges: {'Datastore.AllocateSpace'},
            )
        ..backupSubmissionFailure = const PveFailure(
          'Response lost',
          mayHaveExecuted: true,
        ),
    );
    addTearDown(ctl.dispose);
    await ctl.initialize();
    await ctl.connect(
      name: 'Lab',
      address: 'https://pve.local',
      tokenId: 'me@pve!app',
      secret: 'synthetic',
    );

    final source = ctl.inventory!.guests.single;
    await expectLater(
      ctl.runGuestBackup(
        source,
        const GuestBackupRequest(storage: 'backup'),
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
      ),
      throwsA(
        isA<PveFailure>().having(
          (error) => error.mayHaveExecuted,
          'unknown outcome',
          isTrue,
        ),
      ),
    );
    expect(gateway.backupSubmissions, 1);
    expect(ctl.isGuestActionBlocked(source), isTrue);

    await ctl.refresh();
    final refreshed = ctl.inventory!.guests.single;
    await expectLater(
      ctl.runGuestBackup(
        refreshed,
        const GuestBackupRequest(storage: 'backup'),
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
      ),
      throwsA(isA<PveFailure>()),
    );
    expect(gateway.backupSubmissions, 1);
    expect(ctl.isGuestActionBlocked(refreshed), isTrue);
  });

  test(
    'guest snapshot creation revalidates permission and tracks one task',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await ctl.runGuestSnapshotCreate(
        source,
        const GuestSnapshotCreateRequest(name: 'pre-change'),
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
      );

      expect(gateway.guestPermissionCalls, 1);
      expect(gateway.guestSnapshotCalls, 1);
      expect(gateway.snapshotCreateSubmissions, 1);
      expect(gateway.lastSnapshotGuest?.vmid, 101);
      expect(gateway.lastSnapshotRequest?.name, 'pre-change');
      expect(ctl.tasks, hasLength(1));
      expect(ctl.tasks.single.title, contains('Snapshot Web (101)'));
      expect(ctl.tasks.single.title, contains('pre-change'));
      expect(ctl.tasks.single.outcome, OperationOutcome.running);
      expect(ctl.isGuestActionBlocked(source), isTrue);
    },
  );

  test(
    'guest snapshot creation rejects missing VM.Snapshot before snapshot read',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..guestPermissionResult = const GuestPermissionSnapshot(
            privileges: {'VM.Audit'},
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestSnapshotCreate(
          source,
          const GuestSnapshotCreateRequest(name: 'pre-change'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having((error) => error.status, 'status', 403),
        ),
      );

      expect(gateway.guestPermissionCalls, 1);
      expect(gateway.guestSnapshotCalls, 0);
      expect(gateway.snapshotCreateSubmissions, 0);
      expect(ctl.isGuestActionBlocked(source), isFalse);
    },
  );

  test(
    'guest snapshot creation refuses an existing exact snapshot name',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway(),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestSnapshotCreate(
          source,
          const GuestSnapshotCreateRequest(name: 'before-upgrade'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('already exists'),
          ),
        ),
      );

      expect(gateway.guestPermissionCalls, 1);
      expect(gateway.guestSnapshotCalls, 1);
      expect(gateway.snapshotCreateSubmissions, 0);
      expect(ctl.isGuestActionBlocked(source), isFalse);
    },
  );

  test(
    'ambiguous snapshot POST remains locked and cannot be retried',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..snapshotCreateFailure = const PveFailure(
            'Response lost',
            mayHaveExecuted: true,
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );

      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestSnapshotCreate(
          source,
          const GuestSnapshotCreateRequest(name: 'pre-change'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.mayHaveExecuted,
            'unknown outcome',
            isTrue,
          ),
        ),
      );
      expect(gateway.snapshotCreateSubmissions, 1);
      expect(ctl.isGuestActionBlocked(source), isTrue);

      await ctl.refresh();
      final refreshed = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestSnapshotCreate(
          refreshed,
          const GuestSnapshotCreateRequest(name: 'pre-change'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(gateway.snapshotCreateSubmissions, 1);
      expect(ctl.isGuestActionBlocked(refreshed), isTrue);
    },
  );

  test(
    'guest snapshot deletion submits once and tracks the delete task',
    () async {
      final (ctl, gateway) = await _auditController();
      addTearDown(ctl.dispose);
      final source = ctl.inventory!.guests.single;
      final snapshot = gateway.guestSnapshotResult.snapshots.singleWhere(
        (item) => item.name == 'before-upgrade',
      );

      await ctl.runGuestSnapshotDelete(
        source,
        snapshot,
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
      );

      expect(gateway.snapshotDeleteSubmissions, 1);
      expect(gateway.snapshotRollbackSubmissions, 0);
      expect(gateway.lastSnapshotMutation?.name, 'before-upgrade');
      expect(ctl.tasks.single.title, contains('Delete snapshot Web (101)'));
      expect(ctl.tasks.single.title, contains('before-upgrade'));
      expect(ctl.tasks.single.outcome, OperationOutcome.running);
      expect(ctl.isGuestActionBlocked(source), isTrue);
    },
  );

  test('stopped non-RAM snapshot rollback submits once', () async {
    final (ctl, gateway) = await _auditController(status: 'stopped');
    addTearDown(ctl.dispose);
    gateway.guestPermissionResult = const GuestPermissionSnapshot(
      privileges: {'VM.Snapshot.Rollback'},
    );
    final source = ctl.inventory!.guests.single;
    final snapshot = gateway.guestSnapshotResult.snapshots.singleWhere(
      (item) => item.name == 'before-upgrade',
    );

    await ctl.runGuestSnapshotRollback(
      source,
      snapshot,
      profileId: ctl.active!.id,
      generation: ctl.connectionGeneration,
    );

    expect(gateway.snapshotRollbackSubmissions, 1);
    expect(gateway.snapshotDeleteSubmissions, 0);
    expect(gateway.lastSnapshotMutation?.name, 'before-upgrade');
    expect(ctl.tasks.single.title, contains('Rollback Web (101)'));
    expect(ctl.tasks.single.outcome, OperationOutcome.running);
    expect(ctl.isGuestActionBlocked(source), isTrue);
  });

  test(
    'snapshot rollback rejects running and RAM-state targets before I/O',
    () async {
      final (running, runningGateway) = await _auditController();
      addTearDown(running.dispose);
      runningGateway.guestPermissionResult = const GuestPermissionSnapshot(
        privileges: {'VM.Snapshot.Rollback'},
      );
      final runningGuest = running.inventory!.guests.single;
      await expectLater(
        running.runGuestSnapshotRollback(
          runningGuest,
          const GuestSnapshot(name: 'before-upgrade'),
          profileId: running.active!.id,
          generation: running.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('Stop the guest'),
          ),
        ),
      );
      expect(runningGateway.snapshotRollbackSubmissions, 0);

      final (stopped, stoppedGateway) = await _auditController(
        status: 'stopped',
      );
      addTearDown(stopped.dispose);
      stoppedGateway.guestPermissionResult = const GuestPermissionSnapshot(
        privileges: {'VM.Snapshot.Rollback'},
      );
      final stoppedGuest = stopped.inventory!.guests.single;
      await expectLater(
        stopped.runGuestSnapshotRollback(
          stoppedGuest,
          const GuestSnapshot(name: 'before-upgrade', includesMemory: true),
          profileId: stopped.active!.id,
          generation: stopped.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('RAM state'),
          ),
        ),
      );
      expect(stoppedGateway.snapshotRollbackSubmissions, 0);
    },
  );

  test('snapshot mutation enforces rollback/delete privileges', () async {
    final (deleteController, deleteGateway) = await _auditController();
    addTearDown(deleteController.dispose);
    deleteGateway.guestPermissionResult = const GuestPermissionSnapshot(
      privileges: {'VM.Audit'},
    );
    final deleteGuest = deleteController.inventory!.guests.single;
    await expectLater(
      deleteController.runGuestSnapshotDelete(
        deleteGuest,
        const GuestSnapshot(name: 'before-upgrade'),
        profileId: deleteController.active!.id,
        generation: deleteController.connectionGeneration,
      ),
      throwsA(isA<PveFailure>().having((error) => error.status, 'status', 403)),
    );
    expect(deleteGateway.snapshotDeleteSubmissions, 0);
    expect(deleteGateway.guestSnapshotCalls, 0);

    final (rollbackController, rollbackGateway) = await _auditController(
      status: 'stopped',
    );
    addTearDown(rollbackController.dispose);
    rollbackGateway.guestPermissionResult = const GuestPermissionSnapshot(
      privileges: {'VM.Audit'},
    );
    final rollbackGuest = rollbackController.inventory!.guests.single;
    await expectLater(
      rollbackController.runGuestSnapshotRollback(
        rollbackGuest,
        const GuestSnapshot(name: 'before-upgrade'),
        profileId: rollbackController.active!.id,
        generation: rollbackController.connectionGeneration,
      ),
      throwsA(isA<PveFailure>().having((error) => error.status, 'status', 403)),
    );
    expect(rollbackGateway.snapshotRollbackSubmissions, 0);
    expect(rollbackGateway.guestSnapshotCalls, 0);

    // Upstream rollback accepts either VM.Snapshot or the dedicated
    // VM.Snapshot.Rollback privilege.
    rollbackGateway.guestPermissionResult = const GuestPermissionSnapshot(
      privileges: {'VM.Snapshot'},
    );
    await rollbackController.runGuestSnapshotRollback(
      rollbackGuest,
      const GuestSnapshot(name: 'before-upgrade'),
      profileId: rollbackController.active!.id,
      generation: rollbackController.connectionGeneration,
    );
    expect(rollbackGateway.snapshotRollbackSubmissions, 1);
    expect(rollbackGateway.guestSnapshotCalls, 1);
  });

  test(
    'snapshot mutation refuses missing or changed snapshot metadata',
    () async {
      final (missingController, missingGateway) = await _auditController();
      addTearDown(missingController.dispose);
      missingGateway.guestSnapshotResult = const GuestSnapshotInventory(
        snapshots: [GuestSnapshot(name: 'current')],
      );
      final missingGuest = missingController.inventory!.guests.single;
      await expectLater(
        missingController.runGuestSnapshotDelete(
          missingGuest,
          const GuestSnapshot(name: 'before-upgrade'),
          profileId: missingController.active!.id,
          generation: missingController.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('no longer exists'),
          ),
        ),
      );
      expect(missingGateway.snapshotDeleteSubmissions, 0);

      final (changedController, changedGateway) = await _auditController();
      addTearDown(changedController.dispose);
      final changedGuest = changedController.inventory!.guests.single;
      await expectLater(
        changedController.runGuestSnapshotDelete(
          changedGuest,
          GuestSnapshot(
            name: 'before-upgrade',
            createdAt: DateTime.utc(2026, 1, 1),
          ),
          profileId: changedController.active!.id,
          generation: changedController.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('changed during verification'),
          ),
        ),
      );
      expect(changedGateway.snapshotDeleteSubmissions, 0);
    },
  );

  test(
    'snapshot mutation rejects a renamed live guest before submission',
    () async {
      final (ctl, gateway) = await _auditController();
      addTearDown(ctl.dispose);
      gateway.inventoryResources = [
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {'type': 'node', 'node': 'pve2', 'status': 'online'},
        {
          'type': 'qemu',
          'vmid': 101,
          'node': 'pve1',
          'name': 'Renamed Web',
          'status': 'running',
        },
      ];
      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestSnapshotDelete(
          source,
          const GuestSnapshot(name: 'before-upgrade'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('renamed'),
          ),
        ),
      );
      expect(gateway.snapshotDeleteSubmissions, 0);
      expect(gateway.guestSnapshotCalls, 0);
    },
  );

  test(
    'ambiguous snapshot delete remains locked and cannot be retried',
    () async {
      final (ctl, gateway) = await _auditController();
      addTearDown(ctl.dispose);
      gateway.snapshotMutationFailure = const PveFailure(
        'Response lost',
        mayHaveExecuted: true,
      );
      final source = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestSnapshotDelete(
          source,
          const GuestSnapshot(name: 'before-upgrade'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.mayHaveExecuted,
            'unknown outcome',
            isTrue,
          ),
        ),
      );
      expect(gateway.snapshotDeleteSubmissions, 1);
      expect(ctl.isGuestActionBlocked(source), isTrue);

      await ctl.refresh();
      final refreshed = ctl.inventory!.guests.single;
      await expectLater(
        ctl.runGuestSnapshotDelete(
          refreshed,
          const GuestSnapshot(name: 'before-upgrade'),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(gateway.snapshotDeleteSubmissions, 1);
      expect(ctl.isGuestActionBlocked(refreshed), isTrue);
    },
  );

  test(
    'LXC create revalidates template, storage ACLs and submits exactly once',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..inventoryResources = [
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
          ]
          ..clonePermissionResults[901] = const GuestPermissionSnapshot(
            privileges: {
              'VM.Allocate',
              'VM.Config.CPU',
              'VM.Config.Memory',
              'VM.Config.Network',
              'VM.Config.Options',
            },
          )
          ..pathPermissionResults['/storage/local-lvm'] =
              const GuestPermissionSnapshot(
                privileges: {'Datastore.AllocateSpace'},
              )
          ..pathPermissionResults['/storage/local'] =
              const GuestPermissionSnapshot(privileges: {'Datastore.Audit'}),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );

      const request = LxcCreateRequest(
        node: 'pve1',
        vmid: 901,
        hostname: 'app-ct',
        cores: 2,
        memoryMiB: 512,
        templateVolid: 'local:vztmpl/debian-13.tar.zst',
        rootfsStorage: 'local-lvm',
      );
      final options = await ctl.inspectLxcCreateOptions(
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
        node: 'pve1',
      );
      expect(options?.supports(request), isTrue);

      gateway.lxcCreateOptionsResult = LxcCreateOptions(
        rootfsStorages: options!.rootfsStorages,
        templates: options.templates,
        incomplete: true,
      );
      await expectLater(
        ctl.runLxcCreate(
          request,
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>().having(
            (error) => error.message,
            'message',
            contains('could not be cleanly revalidated'),
          ),
        ),
      );
      expect(gateway.clonePermissionVmids, isEmpty);
      expect(gateway.permissionPaths, isEmpty);
      expect(gateway.lxcCreateSubmissions, 0);
      expect(ctl.tasks, isEmpty);
      gateway.lxcCreateOptionsResult = options;

      await ctl.runLxcCreate(
        request,
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
      );

      expect(gateway.clonePermissionVmids, [901]);
      expect(gateway.assertedCloneVmids, [901]);
      expect(gateway.lxcCreateSubmissions, 1);
      expect(gateway.lastLxcCreateRequest?.hostname, 'app-ct');
      expect(ctl.tasks.single.title, contains('Create LXC app-ct (901)'));
      expect(ctl.isProvisioningTargetBlocked('lxc', 'pve1', 901), isTrue);
      expect(ctl.isProvisioningTargetBlocked('qemu', 'pve2', 901), isTrue);
    },
  );

  test(
    'QEMU create preflights destination privileges and submits exactly once',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..inventoryResources = [
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
            {
              'type': 'qemu',
              'vmid': 101,
              'node': 'pve1',
              'name': 'existing',
              'status': 'stopped',
            },
          ]
          ..clonePermissionResults[901] = const GuestPermissionSnapshot(
            privileges: {
              'VM.Allocate',
              'VM.Config.CPU',
              'VM.Config.Memory',
              'VM.Config.Options',
            },
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );

      expect(
        await ctl.suggestQemuCreateVmid(
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        901,
      );
      const request = QemuCreateRequest(
        node: 'pve1',
        vmid: 901,
        name: 'app-vm',
        cores: 4,
        memoryMiB: 4096,
        onBoot: true,
      );

      await ctl.runQemuCreate(
        request,
        profileId: ctl.active!.id,
        generation: ctl.connectionGeneration,
      );

      expect(gateway.clonePermissionVmids, [901]);
      expect(gateway.assertedCloneVmids, [901]);
      expect(gateway.qemuCreateSubmissions, 1);
      expect(gateway.lastQemuCreateRequest?.name, 'app-vm');
      expect(ctl.tasks, hasLength(1));
      expect(ctl.tasks.single.title, contains('Create QEMU app-vm (901)'));
      expect(ctl.tasks.single.node, 'pve1');
      expect(ctl.isProvisioningTargetBlocked('qemu', 'pve1', 901), isTrue);
    },
  );

  test(
    'QEMU create stops before POST when a required destination privilege is absent',
    () async {
      final prefs = await SharedPreferences.getInstance();
      late _Gateway gateway;
      final ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (profile, credentials) => gateway = _Gateway()
          ..inventoryResources = [
            {'type': 'node', 'node': 'pve1', 'status': 'online'},
          ]
          ..clonePermissionResults[901] = const GuestPermissionSnapshot(
            privileges: {'VM.Allocate', 'VM.Config.CPU', 'VM.Config.Options'},
          ),
      );
      addTearDown(ctl.dispose);
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 's3cr3t',
      );

      await expectLater(
        ctl.runQemuCreate(
          const QemuCreateRequest(
            node: 'pve1',
            vmid: 901,
            name: 'app-vm',
            cores: 2,
            memoryMiB: 2048,
          ),
          profileId: ctl.active!.id,
          generation: ctl.connectionGeneration,
        ),
        throwsA(
          isA<PveFailure>()
              .having((failure) => failure.status, 'status', 403)
              .having(
                (failure) => failure.message,
                'message',
                contains('VM.Config.Memory'),
              ),
        ),
      );

      expect(gateway.clonePermissionVmids, [901]);
      expect(gateway.assertedCloneVmids, isEmpty);
      expect(gateway.qemuCreateSubmissions, 0);
      expect(ctl.isProvisioningTargetBlocked('qemu', 'pve1', 901), isFalse);
    },
  );

  group('QEMU create safety audit', () {
    late AppController ctl;
    late _Gateway gateway;
    late String profileId;
    late int generation;
    const privileges = GuestPermissionSnapshot(
      privileges: {
        'VM.Allocate',
        'VM.Config.CPU',
        'VM.Config.Memory',
        'VM.Config.Options',
      },
    );
    const request = QemuCreateRequest(
      node: 'pve1',
      vmid: 901,
      name: 'audit-vm',
      cores: 2,
      memoryMiB: 2048,
    );
    const resources = [
      {'type': 'node', 'node': 'pve1', 'status': 'online'},
      {'type': 'node', 'node': 'pve2', 'status': 'online'},
      {
        'type': 'qemu',
        'node': 'pve1',
        'vmid': 900,
        'template': 1,
        'name': 'template',
        'status': 'stopped',
      },
    ];
    Future<void> submit([QemuCreateRequest value = request]) =>
        ctl.runQemuCreate(value, profileId: profileId, generation: generation);

    setUp(() async {
      final prefs = await SharedPreferences.getInstance();
      ctl = AppController(
        repository: ProfileRepository(prefs, _Vault()),
        gatewayFactory: (_, _) => gateway = _Gateway()
          ..inventoryResources = resources
          ..clonePermissionResults[900] = const GuestPermissionSnapshot(
            privileges: {'VM.Clone'},
          )
          ..clonePermissionResults[901] = privileges,
      );
      await ctl.initialize();
      await ctl.connect(
        name: 'Lab',
        address: 'https://pve.local',
        tokenId: 'me@pve!app',
        secret: 'synthetic',
      );
      profileId = ctl.active!.id;
      generation = ctl.connectionGeneration;
    });
    tearDown(() => ctl.dispose());

    test(
      'rejects an old generation after reconnecting the same profile',
      () async {
        await ctl.activate(ctl.active!);
        await expectLater(submit(), throwsA(isA<PveFailure>()));
        expect(gateway.qemuCreateSubmissions, 0);
      },
    );

    for (final condition in [
      'stale',
      'malformed',
      'offline node',
      'duplicate node',
      'occupied lxc VMID',
      'background',
      'no network',
      'refreshing',
    ]) {
      test('rejects $condition before preflight', () async {
        switch (condition) {
          case 'stale':
            ctl.message = 'Read failed';
          case 'malformed':
            ctl.inventory = Inventory.fromResources([
              ...resources,
              {'type': 'qemu', 'vmid': 'bad'},
            ]);
          case 'offline node':
            ctl.inventory = Inventory.fromResources([
              {'type': 'node', 'node': 'pve1', 'status': 'offline'},
            ]);
          case 'duplicate node':
            ctl.inventory = Inventory.fromResources([
              ...resources,
              resources.first,
            ]);
          case 'occupied lxc VMID':
            ctl.inventory = Inventory.fromResources([
              ...resources,
              {'type': 'lxc', 'node': 'pve2', 'vmid': 901, 'status': 'stopped'},
            ]);
          case 'background':
            ctl.setForeground(false);
          case 'no network':
            ctl.setDeviceNetworkState(DeviceNetworkState.unavailable);
          case 'refreshing':
            ctl.refreshing = true;
        }
        final reads = gateway.inventoryCalls;
        await expectLater(submit(), throwsA(isA<PveFailure>()));
        expect(gateway.qemuCreateSubmissions, 0);
        expect(gateway.inventoryCalls, reads);
        expect(ctl.isProvisioningTargetBlocked('qemu', 'pve1', 901), isFalse);
      });
    }

    for (final change in [
      'collision',
      'offline node',
      'malformed',
      'duplicate node',
    ]) {
      test('rejects $change in the second live inventory', () async {
        gateway.inventoryResources = switch (change) {
          'collision' => [
            ...resources,
            {'type': 'lxc', 'node': 'pve2', 'vmid': 901, 'status': 'stopped'},
          ],
          'offline node' => [
            {'type': 'node', 'node': 'pve1', 'status': 'offline'},
          ],
          'malformed' => [
            ...resources,
            {'type': 'qemu', 'vmid': 'bad'},
          ],
          _ => [...resources, resources.first],
        };
        await expectLater(submit(), throwsA(isA<PveFailure>()));
        expect(gateway.qemuCreateSubmissions, 0);
        expect(gateway.clonePermissionVmids, isEmpty);
        expect(ctl.isProvisioningTargetBlocked('qemu', 'pve2', 901), isFalse);
      });
    }

    test(
      'reserves a cluster-wide VMID synchronously before any await',
      () async {
        final gate = gateway.inventoryGate = Completer<Inventory>();
        final first = submit();
        expect(ctl.isProvisioningTargetBlocked('qemu', 'pve2', 901), isTrue);
        await expectLater(
          submit(
            const QemuCreateRequest(
              node: 'pve2',
              vmid: 901,
              name: 'other',
              cores: 2,
              memoryMiB: 2048,
            ),
          ),
          throwsA(isA<PveFailure>()),
        );
        await expectLater(
          ctl.runTemplateClone(
            ctl.inventory!.guests.single,
            const GuestCloneRequest(newVmid: 901, name: 'clone'),
            profileId: profileId,
          ),
          throwsA(isA<PveFailure>()),
        );
        gate.complete(Inventory.fromResources(resources));
        await first;
        expect(gateway.qemuCreateSubmissions, 1);
        expect(gateway.cloneSubmissions, 0);
      },
    );

    test(
      'clone reserves its destination against create on another node',
      () async {
        await ctl.runTemplateClone(
          ctl.inventory!.guests.single,
          const GuestCloneRequest(newVmid: 901, name: 'clone'),
          profileId: profileId,
        );
        await expectLater(
          submit(
            const QemuCreateRequest(
              node: 'pve2',
              vmid: 901,
              name: 'other',
              cores: 2,
              memoryMiB: 2048,
            ),
          ),
          throwsA(isA<PveFailure>()),
        );
        expect(gateway.qemuCreateSubmissions, 0);
      },
    );

    test(
      'new clone destination cannot run power actions before clone completes',
      () async {
        await ctl.runTemplateClone(
          ctl.inventory!.guests.single,
          const GuestCloneRequest(newVmid: 901, name: 'clone'),
          profileId: profileId,
        );
        gateway.inventoryResources = [
          ...resources,
          {'type': 'qemu', 'node': 'pve2', 'vmid': 901, 'status': 'stopped'},
        ];
        await ctl.refresh();
        final destination = ctl.inventory!.guests.singleWhere(
          (g) => g.vmid == 901,
        );
        expect(ctl.isGuestActionBlocked(destination), isTrue);
        await expectLater(
          ctl.runAction(destination, GuestAction.start, profileId: profileId),
          throwsA(isA<PveFailure>()),
        );
        expect(gateway.submissions, 0);
      },
    );

    for (final stage in ['inventory', 'permissions', 'availability']) {
      for (final change in [
        'reconnect',
        'background',
        'inventory',
        'no network',
      ]) {
        test('cancels after $change during $stage preflight', () async {
          final oldGateway = gateway;
          final Completer<dynamic> gate;
          switch (stage) {
            case 'inventory':
              gate = gateway.inventoryGate = Completer<Inventory>();
            case 'permissions':
              gate = gateway.provisioningPermissionGate =
                  Completer<GuestPermissionSnapshot>();
            default:
              gate = gateway.availabilityGate = Completer<void>();
          }
          final result = expectLater(submit(), throwsA(isA<PveFailure>()));
          // Drain preflight's already-completed futures up to the chosen gate.
          await Future<void>.delayed(Duration.zero);
          switch (change) {
            case 'reconnect':
              await ctl.activate(ctl.active!);
            case 'background':
              ctl.setForeground(false);
            case 'no network':
              ctl.setDeviceNetworkState(DeviceNetworkState.unavailable);
            default:
              ctl.inventory = Inventory.fromResources(resources);
          }
          gate.complete(switch (stage) {
            'inventory' => Inventory.fromResources(resources),
            'permissions' => privileges,
            _ => null,
          });
          await result;
          expect(oldGateway.qemuCreateSubmissions, 0);
          expect(ctl.tasks, isEmpty);
        });
      }
    }

    test(
      'server-side VMID collision denies POST and releases reservations',
      () async {
        gateway.cloneAvailabilityFailure = const PveFailure('VMID occupied');
        await expectLater(submit(), throwsA(isA<PveFailure>()));
        expect(gateway.qemuCreateSubmissions, 0);
        expect(ctl.isProvisioningTargetBlocked('qemu', 'pve2', 901), isFalse);
      },
    );

    test(
      'ambiguous POST stays locked across nodes even after refresh',
      () async {
        gateway.qemuCreateSubmissionFailure = const PveFailure(
          'Response lost',
          mayHaveExecuted: true,
        );
        await expectLater(submit(), throwsA(isA<PveFailure>()));
        await ctl.refresh();
        await expectLater(
          submit(
            const QemuCreateRequest(
              node: 'pve2',
              vmid: 901,
              name: 'retry',
              cores: 2,
              memoryMiB: 2048,
            ),
          ),
          throwsA(isA<PveFailure>()),
        );
        expect(gateway.qemuCreateSubmissions, 1);
        expect(ctl.isProvisioningTargetBlocked('lxc', 'pve2', 901), isTrue);
      },
    );

    test('definitive POST denial releases reservations', () async {
      gateway.qemuCreateSubmissionFailure = const PveFailure(
        'Denied',
        status: 403,
      );
      await expectLater(submit(), throwsA(isA<PveFailure>()));
      expect(ctl.isProvisioningTargetBlocked('qemu', 'pve2', 901), isFalse);
    });

    test('late POST response cannot populate a reconnected session', () async {
      final old = gateway;
      final gate = gateway.createGate = Completer<String>();
      final result = expectLater(
        submit(),
        throwsA(
          isA<PveFailure>().having(
            (e) => e.mayHaveExecuted,
            'ambiguous',
            isTrue,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await ctl.activate(ctl.active!);
      gate.complete('UPID:pve1:1:2:3:qmcreate:901:user@pve:');
      await result;
      expect(old.qemuCreateSubmissions, 1);
      expect(ctl.tasks, isEmpty);
      expect(ctl.isProvisioningTargetBlocked('qemu', 'pve1', 901), isFalse);
    });

    for (final exitStatus in ['OK', 'ERROR']) {
      test(
        '$exitStatus task retains both locks until post-completion refresh',
        () async {
          final gate = gateway.taskGate = Completer<ServerTaskStatus>();
          await submit();
          final refreshGate = gateway.inventoryGate = Completer<Inventory>();
          gate.complete(
            ServerTaskStatus(status: 'stopped', exitStatus: exitStatus),
          );
          await Future<void>.delayed(Duration.zero);
          expect(
            ctl.tasks.single.outcome,
            exitStatus == 'OK'
                ? OperationOutcome.succeeded
                : OperationOutcome.failed,
          );
          expect(ctl.isProvisioningTargetBlocked('qemu', 'pve1', 901), isTrue);
          expect(ctl.isProvisioningTargetBlocked('lxc', 'pve2', 901), isTrue);
          refreshGate.complete(Inventory.fromResources(resources));
          await Future<void>.delayed(Duration.zero);
          expect(ctl.isProvisioningTargetBlocked('qemu', 'pve1', 901), isFalse);
          expect(ctl.isProvisioningTargetBlocked('lxc', 'pve2', 901), isFalse);
        },
      );
    }

    for (final code in [401, 403, 404]) {
      test(
        'unverifiable task HTTP $code retains the cluster VMID lock',
        () async {
          gateway.taskFailure = PveFailure('Task unavailable', status: code);
          await submit();
          await Future<void>.delayed(Duration.zero);
          expect(ctl.tasks.single.outcome, OperationOutcome.unknown);
          expect(ctl.isProvisioningTargetBlocked('lxc', 'pve2', 901), isTrue);
        },
      );
    }

    for (final failure in ['malformed', 'transport']) {
      test(
        'terminal task with $failure reconciliation remains locked',
        () async {
          final gate = gateway.taskGate = Completer<ServerTaskStatus>();
          await submit();
          if (failure == 'malformed') {
            gateway.inventoryResources = [
              ...resources,
              {'type': 'qemu', 'vmid': 'bad'},
            ];
          } else {
            gateway.inventoryFailure = const PveFailure('Read failed');
          }
          gate.complete(
            const ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
          );
          await Future<void>.delayed(Duration.zero);
          expect(ctl.isProvisioningTargetBlocked('lxc', 'pve2', 901), isTrue);
          gateway.inventoryFailure = null;
          gateway.inventoryResources = resources;
          await ctl.refresh();
          expect(ctl.isProvisioningTargetBlocked('lxc', 'pve2', 901), isTrue);
        },
      );
    }

    test(
      'terminal task cannot reconcile with an inventory read begun before completion',
      () async {
        final taskGate = gateway.taskGate = Completer<ServerTaskStatus>();
        await submit();
        final oldRead = gateway.inventoryGate = Completer<Inventory>();
        final refresh = ctl.refresh();
        final reads = gateway.inventoryCalls;
        taskGate.complete(
          const ServerTaskStatus(status: 'stopped', exitStatus: 'OK'),
        );
        await Future<void>.delayed(Duration.zero);
        final newRead = gateway.inventoryGate = Completer<Inventory>();
        oldRead.complete(Inventory.fromResources(resources));
        await refresh;
        await Future<void>.delayed(Duration.zero);
        expect(gateway.inventoryCalls, reads + 1);
        expect(ctl.isProvisioningTargetBlocked('lxc', 'pve2', 901), isTrue);
        newRead.complete(Inventory.fromResources(resources));
        await Future<void>.delayed(Duration.zero);
        expect(ctl.isProvisioningTargetBlocked('lxc', 'pve2', 901), isFalse);
      },
    );

    test(
      'suggestion ignores a late response from a reconnected profile',
      () async {
        final gate = gateway.nextVmidGate = Completer<int>();
        final result = ctl.suggestQemuCreateVmid(
          profileId: profileId,
          generation: generation,
        );
        await ctl.activate(ctl.active!);
        gate.complete(901);
        expect(await result, isNull);
      },
    );

    for (final privilege in privileges.privileges) {
      test(
        'denies missing $privilege before availability check or POST',
        () async {
          gateway.clonePermissionResults[901] = GuestPermissionSnapshot(
            privileges: privileges.privileges.difference({privilege}),
          );
          await expectLater(
            submit(),
            throwsA(
              isA<PveFailure>().having(
                (e) => e.status,
                'permission denied',
                403,
              ),
            ),
          );
          expect(gateway.assertedCloneVmids, isEmpty);
          expect(gateway.qemuCreateSubmissions, 0);
        },
      );
    }

    test('preflight authentication loss invalidates authorization', () async {
      gateway.inventoryFailure = const PveFailure('Revoked token', status: 401);
      await expectLater(submit(), throwsA(isA<PveFailure>()));
      expect(ctl.isInventoryWriteSafe, isFalse);
      expect(gateway.qemuCreateSubmissions, 0);
      expect(ctl.isProvisioningTargetBlocked('qemu', 'pve1', 901), isFalse);
    });

    test('invalid request cannot trigger any preflight I/O', () async {
      final reads = gateway.inventoryCalls;
      await expectLater(
        submit(
          const QemuCreateRequest(
            node: 'pve1',
            vmid: 901,
            name: 'valid',
            cores: 0,
            memoryMiB: 2048,
          ),
        ),
        throwsA(isA<PveFailure>()),
      );
      expect(gateway.inventoryCalls, reads);
      expect(gateway.qemuCreateSubmissions, 0);
    });

    test(
      'suggestion rejects a VMID occupied in the current inventory',
      () async {
        gateway.nextCloneVmid = 900;
        expect(
          await ctl.suggestQemuCreateVmid(
            profileId: profileId,
            generation: generation,
          ),
          isNull,
        );
      },
    );
  });
}
