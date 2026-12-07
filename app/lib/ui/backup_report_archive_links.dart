import '../core/app_controller.dart';
import '../core/models.dart';

/// Links report rows to the same foreground inventory and storage observations
/// that were present before the report began. Does not start a read.
class BackupReportArchiveLinks {
  BackupReportArchiveLinks._(
    this._controller,
    this._session,
    this._inventory,
    this._storages,
    this._uniqueGuests,
  );

  static BackupReportArchiveLinks? capture(
    AppController controller,
    BackupScheduleSession session,
  ) {
    final inventory = controller.inventory;
    if (controller.backupScheduleSession != session ||
        inventory == null ||
        !controller.isInventoryFresh ||
        controller.refreshing ||
        controller.inventoryWarning != null) {
      return null;
    }
    final guests = <int, Guest>{};
    final duplicates = <int>{};
    for (final guest in inventory.guests) {
      if (guests.containsKey(guest.vmid)) duplicates.add(guest.vmid);
      guests[guest.vmid] = guest;
    }
    guests.removeWhere((id, _) => duplicates.contains(id));
    return BackupReportArchiveLinks._(
      controller,
      session,
      inventory,
      controller.storages,
      guests,
    );
  }

  final AppController _controller;
  final BackupScheduleSession _session;
  final Inventory _inventory;
  final List<StoragePool> _storages;
  final Map<int, Guest> _uniqueGuests;

  bool get isCurrent =>
      _controller.backupScheduleSession == _session &&
      _controller.isInventoryFresh &&
      !_controller.refreshing &&
      _controller.inventoryWarning == null &&
      identical(_controller.inventory, _inventory) &&
      identical(_controller.storages, _storages);

  GuestBackupScanScope? scopeFor(String kind, int vmid) {
    if (!isCurrent || (kind != 'qemu' && kind != 'lxc')) return null;
    final guest = _uniqueGuests[vmid];
    if (guest == null || guest.kind != kind) return null;
    final connection = _session.connection;
    return _controller.guestBackupScanScope(
      profileId: connection.profileId,
      generation: connection.generation,
      guest: guest,
    );
  }
}
