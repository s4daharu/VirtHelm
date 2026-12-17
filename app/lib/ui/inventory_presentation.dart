import 'package:flutter/widgets.dart';

import '../core/app_controller.dart';
import '../core/device_connectivity.dart';

extension InventoryPresentation on AppController {
  // Only a detail route that actually reached the foreground counts.
  void rememberVisibleResource(
    BuildContext context,
    Object target, {
    required String profileId,
    required int generation,
  }) {
    final scope = recentResourceScope;
    if (scope == null ||
        scope.session.connection.profileId != profileId ||
        scope.session.connection.generation != generation) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
        rememberResource(scope, target);
      }
    });
  }

  bool get isDeviceOffline =>
      deviceNetworkState == DeviceNetworkState.unavailable;

  String get inventoryLabel => inventory == null
      ? 'No live snapshot'
      : isInventoryFresh
      ? 'Live snapshot'
      : 'Last observed snapshot';

  String? get inventoryNotice => isDeviceOffline
      ? 'No default network. Check Wi-Fi or VPN.'
      : inventory != null && !isInventoryFresh
      ? 'Refresh inventory for current data.'
      : null;

  String utilizationLabel({required bool hasTarget}) => !hasTarget
      ? 'Utilization unavailable'
      : isInventoryFresh
      ? 'Live utilization'
      : 'Last observed utilization';
}
