import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'guest_page.dart';
import 'node_page.dart';
import 'storage_page.dart';

String resourceLabel(Object target) => switch (target) {
  Node node => 'Node · ${node.name}',
  Guest guest =>
    '${guest.kind.toUpperCase()} ${guest.vmid} · ${guest.name} · ${guest.node}',
  StoragePool pool => 'Storage · ${pool.id} · ${pool.node}',
  _ => throw StateError('Unknown resource'),
};

void openCurrentResource(
  BuildContext context,
  AppController controller, {
  required String profileId,
  required int generation,
  required Inventory inventory,
  required List<StoragePool> storageRows,
  required Object target,
  MaterialPageRoute<void> Function(Widget page)? destinationRoute,
}) {
  if (controller.active?.id != profileId ||
      controller.connectionGeneration != generation ||
      !controller.isInventoryFresh ||
      controller.inventoryWarning != null ||
      controller.refreshing ||
      !identical(controller.inventory, inventory) ||
      !controller.containsCurrentResource(target)) {
    return;
  }

  final Widget page;
  switch (target) {
    case final Node node:
      page = NodePage(
        controller: controller,
        node: node,
        profileId: profileId,
        generation: generation,
      );
    case final Guest guest:
      page = GuestPage(
        controller: controller,
        guest: guest,
        profileId: profileId,
        generation: generation,
      );
    case final StoragePool storage:
      if (!controller.hasCurrentCapacityStorage ||
          !identical(controller.storages, storageRows)) {
        return;
      }
      page = StoragePage(
        controller: controller,
        storage: storage,
        profileId: profileId,
        generation: generation,
      );
    default:
      return;
  }
  Navigator.of(context).push(
    destinationRoute?.call(page) ??
        MaterialPageRoute<void>(builder: (_) => page),
  );
}
