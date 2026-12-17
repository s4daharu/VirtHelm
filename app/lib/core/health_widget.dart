import 'package:flutter/services.dart';

import 'models.dart';
import 'offline_overview.dart';

/// A one-way, delivery-only channel. No profile or guest object crosses it.
/// Android processes calls synchronously in the order sent on this channel.
abstract final class AndroidHealthWidget {
  static const _channel = MethodChannel('com.s4daharu.virthelm/health_widget');

  static bool canSummarize(Inventory inventory) {
    if (inventory.malformedGuestRecords != 0 ||
        inventory.nodes.isEmpty ||
        inventory.nodes.length > 2048 ||
        inventory.guests.length > 100000) {
      return false;
    }
    final seen = <String>{};
    for (final node in inventory.nodes) {
      if (node.name.trim().isEmpty ||
          node.name == 'Unknown' ||
          node.name.trim() != node.name ||
          !seen.add(node.name)) {
        return false;
      }
    }
    return true;
  }

  static Future<bool> replace(Inventory? inventory) async {
    try {
      if (inventory == null) {
        return await _channel.invokeMethod<bool>('clear') == true;
      }
      final summary = OfflineOverview.fromInventory(inventory);
      return await _channel.invokeMethod<bool>('publish', {
            'observedAtMs': summary.fetchedAt.millisecondsSinceEpoch,
            'onlineNodes': summary.onlineNodes,
            'totalNodes': summary.totalNodes,
            'runningGuests': summary.runningGuests,
            'totalGuests': summary.totalGuests,
          }) ==
          true;
    } catch (_) {
      return false;
    }
  }
}
