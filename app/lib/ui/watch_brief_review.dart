import '../core/app_controller.dart';
import '../core/device_connectivity.dart';

/// Counts only observed, unacknowledged occurrences in the foreground session.
/// Limited evidence can establish a positive count, but never an empty inbox.
int? watchBriefReviewCount(AppController controller, int observed) {
  if (controller.incidentReviewSession == null ||
      controller.deviceNetworkState == DeviceNetworkState.unavailable) {
    return null;
  }
  if (observed > 0) return observed;
  final complete =
      controller.isInventoryFresh &&
      !controller.refreshing &&
      controller.inventory?.malformedGuestRecords == 0 &&
      controller.inventoryWarning == null &&
      controller.serverTaskMessage == null &&
      controller.storageMessage == null;
  return complete ? 0 : null;
}
