#!/usr/bin/env python3
"""Offline source structure/security assertions; not a replacement for Flutter tests."""
from pathlib import Path
import re
root = Path(__file__).resolve().parents[1]
required = [
  'app/pubspec.yaml','app/pubspec.lock','app/lib/main.dart','app/lib/core/models.dart',
  'app/lib/core/profile_repository.dart','app/lib/core/pve_api.dart',
  'app/lib/core/app_controller.dart','app/lib/core/app_preferences.dart',
  'app/lib/core/offline_overview.dart','app/lib/core/offline_inventory.dart',
  'app/lib/core/capacity_review.dart','app/lib/ui/capacity_review_section.dart',
  'app/test/capacity_review_test.dart','app/test/capacity_review_widget_test.dart',
  'app/lib/core/storage_history_review.dart','app/lib/ui/storage_history_review_card.dart',
  'app/test/storage_history_review_test.dart','app/test/storage_history_review_widget_test.dart',
  'app/lib/core/storage_runway.dart','app/test/storage_runway_test.dart','app/test/storage_runway_widget_test.dart',
  'app/lib/core/node_history_comparison.dart','app/test/node_history_comparison_test.dart',
  'app/test/node_history_comparison_widget_test.dart',
  'app/lib/core/guest_history_comparison.dart','app/test/guest_history_comparison_test.dart',
  'app/test/guest_history_comparison_widget_test.dart',
  'app/lib/core/device_connectivity.dart',
  'app/lib/core/guest_list_filter.dart','app/lib/core/task_history_filter.dart',
  'app/lib/core/guest_saved_view.dart','app/lib/core/alert_rules.dart',
  'app/lib/core/incident_center.dart','app/lib/core/incident_triage.dart',
  'app/lib/core/incident_history.dart','app/lib/core/foreground_notifications.dart',
  'app/lib/core/background_checks.dart','app/lib/core/notification_navigation.dart',
  'app/lib/ui/theme.dart',
  'app/lib/ui/components.dart',
  'app/lib/core/app_info.dart',
  'app/lib/ui/connect_page.dart','app/lib/ui/connections_page.dart','app/lib/ui/shell.dart',
  'app/lib/ui/background_checks_page.dart','app/lib/ui/settings_page.dart',
  'app/lib/ui/guest_page.dart','app/lib/ui/node_page.dart','app/lib/ui/storage_page.dart',
  'app/lib/ui/inventory_browser_page.dart','app/lib/ui/node_browser_page.dart',
  'app/lib/ui/resource_navigation.dart','app/lib/ui/resource_search_page.dart',
  'app/lib/core/inventory_search.dart','app/test/resource_search_widget_test.dart',
  'app/lib/ui/cached_guests_panel.dart','app/lib/ui/cached_resource_details.dart',
  'app/lib/ui/storage_browser_page.dart',
  'app/lib/ui/alert_rules_page.dart','app/lib/ui/incident_center_tab.dart',
  'app/lib/ui/task_details_page.dart','app/lib/ui/template_clone_page.dart',
  'app/lib/ui/qemu_create_page.dart',
  'app/lib/ui/lxc_create_page.dart',
  'app/lib/ui/provisioning_confirmation_dialog.dart',
  'app/test/provisioning_page_test.dart','app/test/lxc_create_test.dart',
  'app/test/guest_deletion_test.dart','app/test/guest_snapshot_create_test.dart',
  'app/test/models_test.dart',
  'app/test/controller_test.dart','app/test/pve_api_test.dart',
  'app/test/guest_migration_test.dart',
  'app/test/guest_operation_dialog_test.dart',
  'app/test/widget_test.dart','app/test/pve_tls_test.dart',
  'app/test/incident_center_test.dart','app/test/incident_triage_test.dart',
  'app/test/incident_triage_widget_test.dart','app/test/incident_triage_batch_test.dart',
  'app/test/incident_history_test.dart','app/test/foreground_notifications_test.dart',
  'app/test/notification_privacy_test.dart',
  'app/test/notification_navigation_test.dart',
  'app/test/notification_deduplication_test.dart',
  'app/test/notification_maintenance_test.dart',
  'app/test/background_failed_task_checks_test.dart',
  'app/test/background_node_cpu_threshold_checks_test.dart',
  'app/test/background_guest_cpu_threshold_checks_test.dart',
  'app/test/background_storage_usage_threshold_checks_test.dart',
  'app/test/background_incident_correlation_test.dart',
  'app/test/alert_rules_test.dart',
  'app/test/alert_rules_widget_test.dart',
  'app/test/ui_components_test.dart',
  'app/test/guest_list_filter_test.dart','app/test/task_history_filter_test.dart',
  'app/test/saved_guest_view_test.dart',
  'app/test/app_preferences_test.dart','app/test/offline_overview_test.dart',
  'app/test/offline_inventory_test.dart',
  'scripts/bootstrap_android.sh','scripts/harden_android.py',
  'scripts/check_android_generated.py','scripts/android/BackgroundIncidentWorker.kt',
  'scripts/android/ScheduledThresholdSamples.kt','scripts/tests/kotlin/ScheduledThresholdSamplesTest.kt',
  'scripts/android/ScheduledTaskIdentities.kt','scripts/tests/kotlin/ScheduledTaskIdentitiesTest.kt',
  'scripts/android/MainActivity.kt',
  'scripts/android/launcher/drawable/virthelm_icon_background.xml',
  'scripts/android/launcher/drawable/virthelm_icon_foreground.xml',
  'scripts/android/launcher/drawable/virthelm_notification.xml',
  'scripts/android/launcher/mipmap-anydpi-v26/ic_launcher.xml',
  'scripts/android/launcher/mipmap-anydpi-v26/ic_launcher_round.xml',
  'docs/37-implementation-m1.md','docs/38-implementation-m2-read-cockpit.md',
  'docs/39-implementation-audit.md','docs/40-profile-tls-option.md',
  'docs/41-cross-check-audit.md','docs/42-merge-readiness-cross-check.md',
  'docs/44-implementation-m2-saved-guest-views.md',
  'docs/45-full-implementation-cross-check.md',
  'docs/46-implementation-p0-profile-editing.md',
  'docs/47-implementation-p0-server-version.md',
  'docs/48-implementation-p0-read-retries.md',
  'docs/49-whole-repository-audit-2026-11-04.md',
  'docs/50-implementation-p0-local-preferences.md',
  'docs/51-implementation-p0-task-details.md',
  'docs/52-implementation-p0-transport-errors.md',
  'docs/53-implementation-p0-offline-overview.md',
   'docs/54-implementation-p0-android-connectivity.md',
   'docs/55-implementation-f09-task-log-pages.md',
   'docs/56-implementation-f09-task-history-filters.md',
   'docs/57-implementation-guest-io-counters.md',
   'docs/58-premerge-whole-repository-audit-2026-11-05.md',
   'docs/59-implementation-guest-rrd-history.md',
   'docs/60-implementation-tag-pool-browsing.md',
   'docs/61-implementation-node-rrd-history.md',
   'docs/62-whole-repository-cross-check-2026-11-06.md',
   'docs/63-implementation-storage-rrd-history.md',
   'docs/64-implementation-alert-incident-inbox.md',
   'docs/65-implementation-foreground-threshold-alert-rules.md',
   'docs/66-implementation-alert-duration-hysteresis.md',
   'docs/67-ui-overhaul-foundation.md',
   'docs/68-screen-polish-followup.md',
   'docs/69-guest-detail-tabs-actions.md',
   'docs/70-node-storage-detail-tabs.md',
   'docs/71-guest-filter-sheet.md',
   'docs/72-task-summary-compact-rows.md',
   'docs/73-threshold-rule-editor.md',
   'docs/74-premerge-ui-cross-check-2026-11-07.md',
   'docs/75-connection-management-onboarding.md',
   'docs/76-accessibility-theme-completion.md',
   'docs/77-whole-repository-cross-check-2026-11-08.md',
   'docs/78-implementation-guest-recovery-readonly.md',
   'docs/79-implementation-guest-configuration-read.md',
   'docs/80-implementation-guest-permission-hints.md',
   'docs/81-implementation-template-discovery.md',
   'docs/82-implementation-template-clone.md',
   'docs/83-implementation-qemu-create.md',
   'docs/84-qemu-create-branch-cross-check-2026-11-09.md',
   'docs/85-implementation-lxc-create.md',
   'docs/86-implementation-guest-migration.md',
   'docs/87-implementation-guest-deletion.md',
   'docs/88-implementation-guest-snapshot-create.md',
   'docs/89-implementation-guest-backup-start.md',
   'docs/90-implementation-guest-backup-archive-read.md',
   'docs/91-implementation-backup-validation-confidence.md',
    'docs/92-implementation-restore-plan-preflight.md',
    'docs/93-whole-repository-cross-check-2026-11-11.md',
    'docs/94-implementation-guest-snapshot-lifecycle.md',
    'docs/96-implementation-mobile-incident-workflow.md',
    'docs/97-implementation-durable-incident-history.md',
    'docs/98-implementation-foreground-alert-notifications.md',
    'docs/99-implementation-android-periodic-alert-checks.md',
    'docs/100-implementation-notification-lock-screen-privacy.md',
    'docs/101-implementation-notification-incident-deep-link.md',
    'docs/102-implementation-offline-stale-inventory.md',
    'docs/103-implementation-cross-mode-notification-deduplication.md',
    'docs/104-implementation-background-failed-task-checks.md',
    'docs/105-implementation-scheduled-node-cpu-thresholds.md',
    'docs/106-implementation-scheduled-guest-cpu-thresholds.md',
    'docs/107-implementation-scheduled-storage-usage-thresholds.md',
    'docs/108-implementation-cross-mode-incident-correlation.md',
    'docs/109-implementation-notification-incident-targets.md',
    'docs/110-implementation-scheduled-notification-targets.md',
    'docs/112-implementation-same-node-incident-context.md',
    'docs/113-implementation-maintenance-notification-silence.md',
  'docs/114-implementation-local-capacity-review.md',
  'docs/115-implementation-storage-history-review.md',
  'docs/116-implementation-storage-runway-scenario.md',
  'docs/117-implementation-node-history-comparison.md',
  'docs/118-implementation-guest-history-comparison.md',
  'docs/119-implementation-cross-node-guest-history-comparison.md',
   'app/test/guest_backup_start_test.dart',
   'app/test/guest_snapshot_lifecycle_test.dart',
   'app/lib/ui/snapshot_action_dialog.dart',
   'app/lib/ui/snapshot_create_dialog.dart',
   'app/lib/ui/operation_review_dialog.dart']
assert all((root/p).is_file() for p in required), 'Required app source missing'
files = {p: (root/p).read_text(encoding='utf-8') for p in required}
version_match = re.search(r'^version: (\d+\.\d+\.\d+)\+', files['app/pubspec.yaml'], re.MULTILINE)
assert version_match, 'pubspec version missing'
assert f"virthelmDisplayVersion = '{version_match.group(1)}'" in files['app/lib/core/app_info.dart'], 'display version drift'
assert 'class CapacityReview' in files['app/lib/core/capacity_review.dart']
assert 'maxSignals = 5' in files['app/lib/core/capacity_review.dart']
assert 'class StorageHistoryReview' in files['app/lib/core/storage_history_review.dart']
assert 'maxSamples = 1500' in files['app/lib/core/storage_history_review.dart']
assert 'class GuestHistoryComparison' in files['app/lib/core/guest_history_comparison.dart']
assert 'NodeHistoryComparison.evaluate(' in files['app/lib/core/guest_history_comparison.dart']
assert 'includeOtherNodes' in files['app/lib/core/guest_history_comparison.dart']
assert 'comparisonPeerNode == peerNode' in files['app/lib/ui/guest_page.dart']
assert 'GuestHistoryComparison.evaluate(' in files['app/lib/ui/guest_page.dart']
assert "Key('load-guest-comparison')" in files['app/lib/ui/guest_page.dart']
assert 'class NodeHistoryComparison' in files['app/lib/core/node_history_comparison.dart']
assert 'NodeHistoryComparison.evaluate(' in files['app/lib/ui/node_page.dart']
assert "Key('load-node-comparison')" in files['app/lib/ui/node_page.dart']
assert 'class StorageRunway' in files['app/lib/core/storage_runway.dart']
assert 'StorageHistoryReview.evaluate(' in files['app/lib/core/storage_runway.dart']
assert 'maximumHours = 90 * 24' in files['app/lib/core/storage_runway.dart']
assert "Key('storage-runway')" in files['app/lib/ui/storage_history_review_card.dart']
assert "Key('storage-history-review')" in files['app/lib/ui/storage_history_review_card.dart']
assert 'StorageHistoryReviewCard(' in files['app/lib/ui/storage_page.dart']
assert 'elevatedUsageFraction = 0.85' in files['app/lib/core/capacity_review.dart']
assert 'controller.isInventoryFresh &&' in files['app/lib/ui/shell.dart']
assert 'controller.storageMessage == null' in files['app/lib/ui/shell.dart']
assert "Key('capacity-review')" in files['app/lib/ui/capacity_review_section.dart']
assert 'bounded local capacity review' in files['docs/114-implementation-local-capacity-review.md'].lower()
assert 'class VirtHelmStatusColors' in files['app/lib/ui/theme.dart']
assert 'class SparklineCard' in files['app/lib/ui/components.dart']
assert "Key('overview-incident-summary')" in files['app/lib/ui/shell.dart']
assert 'class IncidentTriageLedger' in files['app/lib/core/incident_triage.dart']
assert 'setIncidentAcknowledged' in files['app/lib/core/app_controller.dart']
assert 'acknowledgeIncidents' in files['app/lib/core/app_controller.dart']
assert 'incident-bulk-acknowledge' in files['app/lib/ui/incident_center_tab.dart']
assert 'incident-triage-view' in files['app/lib/ui/incident_center_tab.dart']
assert 'class ForegroundNotificationPolicy' in files['app/lib/core/foreground_notifications.dart']
assert 'showIncidentSummary' in files['app/lib/core/foreground_notifications.dart']
assert 'IncidentNotificationLockScreenPrivacy' in files['app/lib/core/foreground_notifications.dart']
assert 'setLockScreenPrivacy' in files['app/lib/core/foreground_notifications.dart']
assert 'setNotificationLockScreenPrivacy' in files['app/lib/core/app_controller.dart']
assert 'notificationLockScreenPrivacy' in files['app/lib/core/profile_repository.dart']
assert 'com.s4daharu.virthelm/incident_navigation' in files['app/lib/core/notification_navigation.dart']
assert 'takePendingIncidentIntent' in files['app/lib/core/notification_navigation.dart']
assert 'maxIncidentNavigationCandidates = 128' in files['app/lib/core/notification_navigation.dart']
assert 'resolveIncidentTarget' in files['app/lib/core/notification_navigation.dart']
assert 'class IncidentNavigationCandidate' in files['app/lib/core/notification_navigation.dart']
assert "'candidates': payload" in files['app/lib/core/notification_navigation.dart']
assert 'IncidentNavigationCandidate(' in files['app/lib/core/app_controller.dart']
assert 'source: incident.source.name' in files['app/lib/core/app_controller.dart']
assert 'requestIncidentCenter' in files['app/lib/core/app_controller.dart']
assert 'takeIncidentCenterNavigationRequest' in files['app/lib/core/app_controller.dart']
assert 'takeIncidentCenterNavigationRequest' in files['app/lib/ui/shell.dart']
assert 'setForegroundNotificationPolicy' in files['app/lib/core/app_controller.dart']
assert 'maxIncidentMaintenanceMinutes = 24 * 60' in files['app/lib/core/foreground_notifications.dart']
assert 'IncidentMaintenanceNotifier' in files['app/lib/core/foreground_notifications.dart']
assert "'setMaintenanceUntil'" in files['app/lib/core/foreground_notifications.dart']
assert 'incident_notification_maintenance_v1' in files['app/lib/core/profile_repository.dart']
assert 'setIncidentNotificationMaintenanceUntil' in files['app/lib/core/app_controller.dart']
assert 'isIncidentMaintenanceActive(incidentNotificationMaintenanceUntil, now)' in files['app/lib/core/app_controller.dart']
assert "Key('incident-maintenance-24h')" in files['app/lib/ui/settings_page.dart']
assert 'MAINTENANCE_PREFIX = "maintenance-until:"' in files['scripts/android/BackgroundIncidentWorker.kt']
assert 'maintenanceActive(storage, profileKey, nowMs)' in files['scripts/android/BackgroundIncidentWorker.kt']
assert '"setMaintenanceUntil"' in files['scripts/android/MainActivity.kt']
assert 'bounded operator-started maintenance notification silence' in files['docs/113-implementation-maintenance-notification-silence.md'].lower()
assert 'cross-mode notification delivery deduplication' in files['docs/103-implementation-cross-mode-notification-deduplication.md'].lower()
assert "'profileId': profileId" in files['app/lib/core/foreground_notifications.dart']
assert "'cooldownMinutes': cooldownMinutes" in files['app/lib/core/foreground_notifications.dart']
assert "'incidentKey': ?target" in files['app/lib/core/foreground_notifications.dart']
assert 'profileId: profileId' in files['app/lib/core/app_controller.dart']
assert 'cooldownMinutes: policy.cooldownMinutes' in files['app/lib/core/app_controller.dart']
assert 'incidentKey: targetIncidentKey' in files['app/lib/core/app_controller.dart']
assert "Key('notification-target-focus')" in files['app/lib/ui/incident_center_tab.dart']
assert 'bounded opaque incident notification target' in files['docs/109-implementation-notification-incident-targets.md'].lower()
assert 'bounded scheduled incident notification target' in files['docs/110-implementation-scheduled-notification-targets.md'].lower()
assert "Key('foreground-incident-notifications')" in files['app/lib/ui/settings_page.dart']
assert "Key('incident-notification-quiet-hours')" in files['app/lib/ui/settings_page.dart']
assert "Key('incident-notification-cooldown')" in files['app/lib/ui/settings_page.dart']
assert "Key('incident-notification-lock-screen-privacy')" in files['app/lib/ui/settings_page.dart']
assert 'class BackgroundCheckPolicy' in files['app/lib/core/background_checks.dart']
assert 'minimumBackgroundCheckIntervalMinutes = 15' in files['app/lib/core/background_checks.dart']
assert 'com.s4daharu.virthelm/background_checks' in files['app/lib/core/background_checks.dart']
assert "Key('periodic-incident-checks')" in files['app/lib/ui/background_checks_page.dart']
assert "Key('periodic-check-interval')" in files['app/lib/ui/background_checks_page.dart']
assert "Key('periodic-failed-task-checks')" in files['app/lib/ui/background_checks_page.dart']
assert 'failedTaskChecksEnabled' in files['app/lib/core/background_checks.dart']
assert 'nodeCpuThresholdChecksEnabled' in files['app/lib/core/background_checks.dart']
assert 'guestCpuThresholdChecksEnabled' in files['app/lib/core/background_checks.dart']
assert 'storageUsageThresholdChecksEnabled' in files['app/lib/core/background_checks.dart']
assert 'syncThresholdRules' in files['app/lib/core/background_checks.dart']
assert 'IncidentCorrelationBackgroundCheckScheduler' in files['app/lib/core/background_checks.dart']
assert 'correlateIncidents' in files['app/lib/core/background_checks.dart']
assert 'maxScheduledIncidentCorrelationCandidates = 128' in files['app/lib/core/background_checks.dart']
assert 'scheduled_observed_at' in files['app/lib/core/incident_history.dart']
assert 'scheduledObservations: scheduledObservations' in files['app/lib/core/app_controller.dart']
assert 'bounded cross-mode incident correlation' in files['docs/108-implementation-cross-mode-incident-correlation.md'].lower()
assert 'class IncidentNodeContext' in files['app/lib/core/incident_center.dart']
assert 'maxCurrentIncidentCorrelationCandidates = 128' in files['app/lib/core/incident_center.dart']
assert 'buildCurrentIncidentNodeContexts' in files['app/lib/core/incident_center.dart']
assert 'Shared node is context only; it does not prove causality.' in files['app/lib/ui/incident_center_tab.dart']
assert 'bounded same-node incident context' in files['docs/112-implementation-same-node-incident-context.md'].lower()
assert "Key('periodic-node-cpu-threshold-checks')" in files['app/lib/ui/background_checks_page.dart']
assert "Key('periodic-guest-cpu-threshold-checks')" in files['app/lib/ui/background_checks_page.dart']
assert 'scheduled node cpu thresholds' in files['docs/105-implementation-scheduled-node-cpu-thresholds.md'].lower()
assert 'scheduled guest cpu thresholds' in files['docs/106-implementation-scheduled-guest-cpu-thresholds.md'].lower()
assert 'background failed-task checks' in files['docs/104-implementation-background-failed-task-checks.md'].lower()
assert 'BackgroundCheckScheduler' in files['app/lib/core/app_controller.dart']
assert 'clearPolicy: true' in files['app/lib/core/app_controller.dart']
assert 'AndroidBackgroundCheckScheduler' in files['app/lib/ui/background_checks_page.dart']
assert '--platforms=android' in files['scripts/bootstrap_android.sh']
assert 'android:allowBackup' in files['scripts/harden_android.py']
assert 'android:usesCleartextTraffic' in files['scripts/harden_android.py']
assert 'android.permission.INTERNET' in files['scripts/harden_android.py']
assert 'android.permission.POST_NOTIFICATIONS' in files['scripts/harden_android.py']
assert 'androidx.work:work-runtime:2.12.0' in files['scripts/harden_android.py']
assert 'minSdk = 26' in files['scripts/harden_android.py']
assert 'debug release signing' in files['scripts/harden_android.py']
assert "launcher_resources = root / 'scripts/android/launcher'" in files['scripts/harden_android.py']
assert "('android:roundIcon', '@mipmap/ic_launcher_round')" in files['scripts/harden_android.py']
assert '#00B8AF' in files['scripts/android/launcher/drawable/virthelm_icon_foreground.xml']
assert '@drawable/virthelm_icon_foreground' in files['scripts/android/launcher/mipmap-anydpi-v26/ic_launcher.xml']
assert '@drawable/virthelm_icon_background' in files['scripts/android/launcher/mipmap-anydpi-v26/ic_launcher_round.xml']
assert 'PVEAPIToken=' in files['app/lib/core/models.dart']
assert 'options.followRedirects = false' in files['app/lib/core/pve_api.dart']
assert 'SecureCredentialVault' in files['app/lib/core/profile_repository.dart']
assert re.search(
    r'Future<void>\s+update\s*\(\s*ConnectionProfile\s+profile\s*,\s*'
    r'ApiCredentials\s+credentials\s*,\s*\{\s*Object\?\s+expectedCredentialScope\s*,',
    files['app/lib/core/profile_repository.dart'],
)
assert 'Future<void> updateConnection' in files['app/lib/core/app_controller.dart']
assert 'verifyConnectionConfiguration' in files['app/lib/core/app_controller.dart']
assert 'testSavedConnection' in files['app/lib/core/app_controller.dart']
assert 'class ConnectionCheckResult' in files['app/lib/core/models.dart']
assert 'class ConnectionsPage' in files['app/lib/ui/connections_page.dart']
assert "Key('manage-connections')" in files['app/lib/ui/settings_page.dart']
assert 'lastServerVersion' in files['app/lib/core/models.dart']
assert 'Future<void> updateMetadata' in files['app/lib/core/profile_repository.dart']
assert "last observed" in files['app/lib/ui/connections_page.dart']
offline_inventory = files['app/lib/core/offline_inventory.dart']
assert 'Duration(hours: 24)' in offline_inventory
assert 'maxOfflineInventoryNodes = 256' in offline_inventory
assert 'maxOfflineInventoryGuests = 5000' in offline_inventory
assert 'maxOfflineInventorySerializedBytes = 512 * 1024' in offline_inventory
assert 'Inventory.fromResources' not in offline_inventory
offline_guest_json = offline_inventory.split('Map<String, Object> toJson() => {', 2)[2].split('};', 1)[0]
for forbidden in ("'cpu'", "'mem'", "'disk'", "'tags'", "'pool'", "'upid'", "'endpoint'", "'credentials'"):
    assert forbidden not in offline_guest_json
assert 'offline_inventory_enabled_v1:' in files['app/lib/core/profile_repository.dart']
assert 'clearOfflineInventory' in files['app/lib/core/profile_repository.dart']
assert 'cachedInventory = null' in files['app/lib/core/app_controller.dart']
assert 'repository.clearOfflineInventory(' in files['app/lib/core/app_controller.dart']
assert 'repository.clearOfflineCaches(profileId, scope: scope)' in files['app/lib/core/app_controller.dart']
assert "Key('offline-inventory-preference')" in files['app/lib/ui/settings_page.dart']
assert "Key('offline-inventory-banner')" in files['app/lib/ui/cached_guests_panel.dart']
assert 'class CachedGuestTile' in files['app/lib/ui/cached_guests_panel.dart']
assert 'NodeInventoryTile.cached' in files['app/lib/ui/shell.dart']
assert 'NodeInventoryTile.cached' in files['app/lib/ui/node_browser_page.dart']
assert 'scope.openNode(context, cached)' in files['app/lib/ui/node_browser_page.dart']
cached_details = files['app/lib/ui/cached_resource_details.dart']
assert 'identical(controller.cachedInventory, snapshot)' in cached_details
assert 'controller.inventory == null' in cached_details
assert 'controller.offlineInventoryEnabled' in cached_details
for forbidden in ('controller.refresh(', 'PveGateway', 'GuestPage(', 'NodePage('):
    assert forbidden not in cached_details
assert 'Live actions unavailable.' in files['app/lib/ui/cached_guests_panel.dart']
assert 'mayHaveExecuted' in files['app/lib/core/pve_api.dart']
assert 'setThemePreference' in files['app/lib/core/app_controller.dart']
assert 'AppThemePreference.amoled' in files['app/lib/main.dart']
assert 'setHighContrast' in files['app/lib/core/app_controller.dart']
assert 'setReduceMotion' in files['app/lib/core/app_controller.dart']
assert "Key('high-contrast-preference')" in files['app/lib/ui/settings_page.dart']
assert "Key('reduce-motion-preference')" in files['app/lib/ui/settings_page.dart']
assert 'View data table' in files['app/lib/ui/components.dart']
assert '_scheduleAutoRefresh' in files['app/lib/core/app_controller.dart']
assert 'setShowNodeMetrics' in files['app/lib/core/profile_repository.dart']
assert 'themeMode: switch' in files['app/lib/main.dart']
assert 'OfflineOverview.fromInventory' in files['app/lib/core/app_controller.dart']
assert 'Keep offline overview counts' in files['app/lib/ui/settings_page.dart']
assert 'offlineOverviewEnabled' in files['app/lib/core/profile_repository.dart']
assert 'enum PveTransportFailure' in files['app/lib/core/models.dart']
assert '_transportFailure' in files['app/lib/core/pve_api.dart']
assert "test('GET transport diagnoses show safe, distinct guidance'" in files['app/test/pve_api_test.dart']
assert '_shouldRetryRead' in files['app/lib/core/pve_api.dart']
assert 'attempt >= 2' in files['app/lib/core/pve_api.dart']
assert "test('transient POST failure is never automatically retried'" in files['app/test/pve_api_test.dart']
assert 'storageOverview' in files['app/lib/core/pve_api.dart']
assert 'recentTasks' in files['app/lib/core/pve_api.dart']
assert 'TaskHistoryIndex(serverTasks)' in files['app/lib/ui/shell.dart']
assert 'task-actor-filter' in files['app/lib/ui/shell.dart']
assert "actor: _taskActor(json['user'], json['tokenid'])" in files['app/lib/core/models.dart']
assert '_guestByteCounter' in files['app/lib/core/models.dart']
assert 'Guest I/O counters' in files['app/lib/ui/guest_page.dart']
assert 'GuestMetricTimeframe' in files['app/lib/core/models.dart']
assert 'Future<GuestMetricSeries> guestMetrics' in files['app/lib/core/pve_api.dart']
assert "'cf': 'AVERAGE'" in files['app/lib/core/pve_api.dart']
assert 'inspectGuestMetrics' in files['app/lib/core/app_controller.dart']
controller = files['app/lib/core/app_controller.dart']
task_inspection = controller.split('Future<TaskInspection?> inspectTask', 1)[1].split('Future<GuestMetricSeries?> inspectGuestMetrics', 1)[0]
assert 'taskInspectionSession == session' in task_inspection
assert 'get taskInspectionSession => _foregroundReadSession' in controller
assert '_recordAuthenticatedReadLoss' in controller
assert 'Performance history' in files['app/lib/ui/guest_page.dart']
assert 'class GuestSnapshot' in files['app/lib/core/models.dart']
assert 'class GuestSnapshotInventory' in files['app/lib/core/models.dart']
assert 'Future<GuestSnapshotInventory> guestSnapshots' in files['app/lib/core/pve_api.dart']
assert "'${_guestPath(guest)}/snapshot'" in files['app/lib/core/pve_api.dart']
assert 'inspectGuestSnapshots' in files['app/lib/core/app_controller.dart']
assert "Key('guest-recovery-tab')" in files['app/lib/ui/guest_page.dart']
assert 'Snapshots are not backups' in files['app/lib/ui/guest_page.dart']
assert 'Archive visibility is not a checksum' in files['app/lib/ui/guest_page.dart']
assert 'class GuestConfiguration' in files['app/lib/core/models.dart']
assert 'Future<GuestConfiguration> guestConfiguration' in files['app/lib/core/pve_api.dart']
assert "'${_guestPath(guest)}/config'" in files['app/lib/core/pve_api.dart']
assert 'inspectGuestConfiguration' in files['app/lib/core/app_controller.dart']
assert "Key('guest-configuration-tab')" in files['app/lib/ui/guest_page.dart']
assert 'only reviewed allowlisted fields' in files['app/lib/ui/guest_page.dart']
assert 'Configuration editing remains disabled.' in files['app/lib/ui/guest_page.dart']
assert 'class GuestPermissionSnapshot' in files['app/lib/core/models.dart']
assert 'abstract class GuestPermissionGateway' in files['app/lib/core/pve_api.dart']
assert "'/access/permissions'" in files['app/lib/core/pve_api.dart']
assert "queryParameters: {'path': '/vms/$vmid'}" in files['app/lib/core/pve_api.dart']
assert 'inspectGuestPermissions' in files['app/lib/core/app_controller.dart']
assert "Key('guest-access-tab')" in files['app/lib/ui/guest_page.dart']
assert 'capability hints only' in files['app/lib/ui/guest_page.dart']
assert 'NodeMetricTimeframe' in files['app/lib/core/models.dart']
assert 'Future<NodeMetricSeries> nodeMetrics' in files['app/lib/core/pve_api.dart']
assert "'/nodes/${_segment(normalizedNode)}/rrddata'" in files['app/lib/core/pve_api.dart']
assert 'inspectNodeMetrics' in files['app/lib/core/app_controller.dart']
assert 'class NodePage' in files['app/lib/ui/node_page.dart']
assert 'openCurrentResource(' in files['app/lib/ui/shell.dart']
assert 'ResourceSearchPage(' in files['app/lib/ui/shell.dart']
assert 'openCurrentResource(' in files['app/lib/ui/resource_search_page.dart']
assert 'NodePage(' in files['app/lib/ui/resource_navigation.dart']
assert 'StorageMetricTimeframe' in files['app/lib/core/models.dart']
assert 'Future<StorageMetricSeries> storageMetrics' in files['app/lib/core/pve_api.dart']
assert "'/nodes/${_segment(normalizedNode)}/storage/'" in files['app/lib/core/pve_api.dart']
assert "'${_segment(normalizedStorage)}/rrddata'" in files['app/lib/core/pve_api.dart']
assert 'inspectStorageMetrics' in files['app/lib/core/app_controller.dart']
assert 'class StoragePage' in files['app/lib/ui/storage_page.dart']
assert 'StoragePage(' in files['app/lib/ui/shell.dart']
assert 'buildCockpitIncidents' in files['app/lib/core/incident_center.dart']
assert '_retainedServerTaskIncidents' in files['app/lib/core/app_controller.dart']
assert 'class IncidentCenterTab' in files['app/lib/ui/incident_center_tab.dart']
assert "label: 'Incidents'" in files['app/lib/ui/shell.dart']
assert 'INCIDENT DATA MAY BE STALE' in files['app/lib/ui/incident_center_tab.dart']
assert "Key('incident-inbox-list')" in files['app/lib/ui/incident_center_tab.dart']
assert 'class ForegroundThresholdAlertRule' in files['app/lib/core/alert_rules.dart']
assert 'ForegroundThresholdAlertEngine' in files['app/lib/core/incident_center.dart']
assert 'readThresholdAlertRules' in files['app/lib/core/profile_repository.dart']
assert 'saveThresholdAlertRule' in files['app/lib/core/app_controller.dart']
assert 'class ForegroundThresholdAlertRulesPage' in files['app/lib/ui/alert_rules_page.dart']
assert 'consecutiveSamples' in files['app/lib/core/alert_rules.dart']
assert 'clearThresholdFraction' in files['app/lib/core/alert_rules.dart']
assert 'reconcileRules' in files['app/lib/core/incident_center.dart']
assert "Key('threshold-rule-consecutive-samples')" in files['app/lib/ui/alert_rules_page.dart']
assert "Key('threshold-rule-hysteresis-slider')" in files['app/lib/ui/alert_rules_page.dart']
assert "Key('threshold-rule-minimum-duration')" in files['app/lib/ui/alert_rules_page.dart']
assert 'minimum_duration_seconds' in files['app/lib/core/alert_rules.dart']
assert 'maxThresholdMinimumDurationSeconds = 60 * 60' in files['app/lib/core/alert_rules.dart']
assert "'minimumDurationSeconds': rule.minimumDurationSeconds" in files['app/lib/core/background_checks.dart']
assert 'PendingThresholdConfirmation' in files['app/lib/core/incident_center.dart']
assert 'elapsedMs < rule.minimumDurationSeconds * 1000' in files['app/lib/core/incident_center.dart']
assert "Key('manage-threshold-rules')" in files['app/lib/ui/incident_center_tab.dart']
assert 'final bool isTemplate' in files['app/lib/core/models.dart']
assert "final template = asFlag(json['template']);" in files['app/lib/core/models.dart']
assert "json.containsKey('template') && template == null" in files['app/lib/core/models.dart']
assert 'if (!vmids.add(guest.vmid)) malformedGuestRecords++;' in files['app/lib/core/models.dart']
assert 'updateConfigurationMetadata' in files['app/lib/core/profile_repository.dart']
assert "'templates' => guest.isTemplate" in files['app/lib/core/guest_list_filter.dart']
assert "'templates': 'Templates'" in files['app/lib/ui/shell.dart']
assert 'Templates cannot use power actions.' in files['app/lib/core/app_controller.dart']
assert 'class GuestCloneRequest' in files['app/lib/core/models.dart']
assert 'abstract class GuestCloneGateway' in files['app/lib/core/pve_api.dart']
assert "'/cluster/nextid'" in files['app/lib/core/pve_api.dart']
assert "'${_guestPath(source)}/clone'" in files['app/lib/core/pve_api.dart']
assert 'runTemplateClone' in files['app/lib/core/app_controller.dart']
assert 'suggestTemplateCloneVmid' in files['app/lib/core/app_controller.dart']
assert "Key('guest-clone-template')" in files['app/lib/ui/guest_page.dart']
assert "keyPrefix: 'clone'" in files['app/lib/ui/template_clone_page.dart']
assert 'Datastore.AllocateSpace' in files['docs/82-implementation-template-clone.md']
assert 'SDN.Use' in files['docs/82-implementation-template-clone.md']
assert 'class QemuCreateRequest' in files['app/lib/core/models.dart']
assert 'abstract class GuestCreateGateway' in files['app/lib/core/pve_api.dart']
assert 'abstract class LxcCreateGateway' in files['app/lib/core/pve_api.dart']
assert "parts[5] != 'vzcreate'" in files['app/lib/core/pve_api.dart']
assert "'unprivileged': 1" in files['app/lib/core/pve_api.dart']
assert 'Future<String> createQemu' in files['app/lib/core/pve_api.dart']
assert 'runQemuCreate' in files['app/lib/core/app_controller.dart']
assert 'suggestQemuCreateVmid' in files['app/lib/core/app_controller.dart']
assert "Key('guest-provision-button')" in files['app/lib/ui/shell.dart']
assert "_GuestProvisioning.qemu => QemuCreatePage(" in files['app/lib/ui/shell.dart']
assert "_GuestProvisioning.lxc => LxcCreatePage(" in files['app/lib/ui/shell.dart']
assert "keyPrefix: 'qemu-create'" in files['app/lib/ui/qemu_create_page.dart']
assert "keyPrefix: 'lxc-create'" in files['app/lib/ui/lxc_create_page.dart']
assert 'default 4 GiB' in files['app/lib/ui/lxc_create_page.dart']
assert "Key('${widget.keyPrefix}-confirm-vmid')" in files['app/lib/ui/provisioning_confirmation_dialog.dart']
assert 'OperationReviewExpired(' in files['app/lib/ui/provisioning_confirmation_dialog.dart']
assert 'Confirmation expired' in files['app/lib/ui/operation_review_dialog.dart']
assert 'animation: widget.controller' in files['app/lib/ui/provisioning_confirmation_dialog.dart']
assert "'provision:$vmid'" in files['app/lib/core/app_controller.dart']
assert 'No disk, NIC, storage, ISO, start, HA, pool or restore fields' in files['app/lib/ui/qemu_create_page.dart']
assert 'VM.Config.CPU' in files['docs/83-implementation-qemu-create.md']
assert 'Datastore.AllocateSpace' in files['docs/83-implementation-qemu-create.md']
assert 'Datastore.AllocateSpace' in files['docs/85-implementation-lxc-create.md']
assert 'VM.Config.Network' in files['docs/85-implementation-lxc-create.md']
assert 'class GuestMigrationRequest' in files['app/lib/core/models.dart']
assert 'abstract class GuestMigrationGateway' in files['app/lib/core/pve_api.dart']
assert "data['restart'] = 1" in files['app/lib/core/pve_api.dart']
assert 'runGuestMigration' in files['app/lib/core/app_controller.dart']
assert 'VM.Migrate' in files['app/lib/core/app_controller.dart']
assert "Key('guest-migrate')" in files['app/lib/ui/guest_page.dart']
assert 'typed source VMID confirmation' in files['docs/86-implementation-guest-migration.md']
assert "test('mismatched migration UPID is treated as an uncertain outcome'" in files['app/test/guest_migration_test.dart']
assert 'abstract class GuestDeleteGateway' in files['app/lib/core/pve_api.dart']
assert 'deleteMutation: true' in files['app/lib/core/pve_api.dart']
assert 'runGuestDeletion' in files['app/lib/core/app_controller.dart']
assert 'VM.Allocate' in files['app/lib/core/app_controller.dart']
assert "Key('guest-delete')" in files['app/lib/ui/guest_page.dart']
assert "Key('guest-delete-backup-ack')" in files['app/lib/ui/guest_page.dart']
assert 'named guest + VMID confirmation' in files['docs/87-implementation-guest-deletion.md']
assert "test('QEMU deletion uses one DELETE and validates qmdestroy UPID'" in files['app/test/guest_deletion_test.dart']
assert 'class GuestSnapshotCreateRequest' in files['app/lib/core/models.dart']
assert 'abstract class GuestSnapshotCreateGateway' in files['app/lib/core/pve_api.dart']
assert "'snapname': normalized.name" in files['app/lib/core/pve_api.dart']
assert 'runGuestSnapshotCreate' in files['app/lib/core/app_controller.dart']
assert 'VM.Snapshot' in files['app/lib/core/app_controller.dart']
assert "Key('guest-create-snapshot')" in files['app/lib/ui/guest_page.dart']
assert 'GuestSnapshotCreateDialog(' in files['app/lib/ui/guest_page.dart']
assert "Key('guest-snapshot-create-submit')" in files['app/lib/ui/snapshot_create_dialog.dart']
assert 'inspectGuestSnapshotCreateReadiness(' in files['app/lib/ui/snapshot_create_dialog.dart']
assert 'create-only snapshots' in files['docs/88-implementation-guest-snapshot-create.md']
assert 'QEMU snapshot creation posts only snapname' in files['app/test/guest_snapshot_create_test.dart']
assert 'abstract class GuestSnapshotMutationGateway' in files['app/lib/core/pve_api.dart']
assert "'qmdelsnapshot'" in files['app/lib/core/pve_api.dart']
assert "'vzdelsnapshot'" in files['app/lib/core/pve_api.dart']
assert "'qmrollback'" in files['app/lib/core/pve_api.dart']
assert "'vzrollback'" in files['app/lib/core/pve_api.dart']
assert 'runGuestSnapshotDelete' in files['app/lib/core/app_controller.dart']
assert 'runGuestSnapshotRollback' in files['app/lib/core/app_controller.dart']
assert 'VM.Snapshot.Rollback' in files['app/lib/core/app_controller.dart']
assert 'was renamed' in files['app/lib/core/app_controller.dart']
assert 'snapstate' in files['app/lib/core/models.dart']
assert 'normalizedName' in files['app/lib/core/pve_api.dart']
assert "Key('guest-snapshot-delete-action')" in files['app/lib/ui/guest_page.dart']
assert "Key('$prefix-submit')" in files['app/lib/ui/snapshot_action_dialog.dart']
assert 'RAM-state' in files['docs/94-implementation-guest-snapshot-lifecycle.md']
assert 'QEMU snapshot deletion uses one DELETE' in files['app/test/guest_snapshot_lifecycle_test.dart']
assert 'class GuestBackupRequest' in files['app/lib/core/models.dart']
assert 'abstract class GuestBackupGateway' in files['app/lib/core/pve_api.dart']
assert "'mode': 'snapshot'" in files['app/lib/core/pve_api.dart']
assert "parts[5] != 'vzdump'" in files['app/lib/core/pve_api.dart']
assert 'runGuestBackup' in files['app/lib/core/app_controller.dart']
assert 'VM.Backup' in files['app/lib/core/app_controller.dart']
assert 'Datastore.AllocateSpace' in files['app/lib/core/app_controller.dart']
assert "Key('guest-start-backup')" in files['app/lib/ui/guest_page.dart']
assert "Key('guest-backup-submit')" in files['app/lib/ui/guest_page.dart']
assert 'no pruning' in files['docs/89-implementation-guest-backup-start.md'].lower()
assert 'QEMU backup posts only vmid storage and snapshot mode' in files['app/test/guest_backup_start_test.dart']
assert 'class GuestBackupArchive' in files['app/lib/core/models.dart']
assert 'class GuestBackupArchiveInventory' in files['app/lib/core/models.dart']
assert 'Future<GuestBackupArchiveInventory> guestBackupArchives' in files['app/lib/core/pve_api.dart']
assert "'content': 'backup', 'vmid': guest.vmid" in files['app/lib/core/pve_api.dart']
assert 'inspectGuestBackupArchives' in files['app/lib/core/app_controller.dart']
assert "Key('guest-load-backup-archives')" in files['app/lib/ui/guest_page.dart']
assert 'integrity verification' in files['docs/90-implementation-guest-backup-archive-read.md'].lower()
assert 'backup archive listing is exact-guest scoped and newest first' in files['app/test/guest_backup_start_test.dart']
assert 'class GuestBackupValidationAssessment' in files['app/lib/core/models.dart']
assert 'BackupValidationConfidence.partial' in files['app/lib/core/models.dart']
assert "Key('guest-backup-validation-confidence')" in files['app/lib/ui/guest_page.dart']
assert "Key('guest-backup-validation-headline')" in files['app/lib/ui/guest_page.dart']
assert 'No PBS verification result' in files['app/lib/ui/guest_page.dart']
assert 'never authorizes restore' in files['app/lib/ui/guest_page.dart']
assert 'There is intentionally no `verified`' in files['docs/91-implementation-backup-validation-confidence.md']
assert 'backup validation confidence stays evidence-limited' in files['app/test/models_test.dart']
assert 'class GuestRestorePlanRequest' in files['app/lib/core/models.dart']
assert 'class GuestRestorePlanPreflight' in files['app/lib/core/models.dart']
assert 'inspectGuestRestorePlan' in files['app/lib/core/app_controller.dart']
assert 'createGateway.assertVmidAvailable(normalized.targetVmid)' in files['app/lib/core/app_controller.dart']
assert '_verifyGuestStatusBeforeMutation' in files['app/lib/core/app_controller.dart']
assert '_showGuestDialog' in files['app/lib/ui/guest_page.dart']
assert 'revision != _restorePlanRevision' in files['app/lib/ui/guest_page.dart']
assert "Key('guest-restore-plan-preflight')" in files['app/lib/ui/guest_page.dart']
assert "ValueKey<String>('guest-plan-restore-$index')" in files['app/lib/ui/guest_page.dart']
assert 'No restore request has been submitted' in files['app/lib/ui/guest_page.dart']
assert 'No new mutation endpoint is implemented.' in files['docs/92-implementation-restore-plan-preflight.md']
assert 'restore plan preflight revalidates archive target storage and ACL hints without mutation' in files['app/test/controller_test.dart']
assert '_guestTags' in files['app/lib/core/models.dart']
assert 'final List<String> tags' in files['app/lib/core/models.dart']
assert 'String? tag' in files['app/lib/core/guest_list_filter.dart']
assert 'String? pool' in files['app/lib/core/guest_saved_view.dart']
assert "Key('guest-filter-button')" in files['app/lib/ui/shell.dart']
assert "Key('guest-filter-apply')" in files['app/lib/ui/shell.dart']
assert "keyName: 'tag'" in files['app/lib/ui/shell.dart']
assert "keyName: 'pool'" in files['app/lib/ui/shell.dart']
assert '_currentSession' in files['app/lib/ui/guest_page.dart']
assert 'generation: generation' in files['app/lib/ui/shell.dart']
assert 'ServerTaskStateFilter' in files['app/lib/core/task_history_filter.dart']
assert 'Future<TaskLogResult> taskLog' in files['app/lib/core/pve_api.dart']
assert "'limit': 100" in files['app/lib/core/pve_api.dart']
assert 'generation == _generation' in files['app/lib/core/app_controller.dart']
assert 'taskInspectionSession == _session' in files['app/lib/ui/task_details_page.dart']
assert 'GuestAction.stop' in files['app/lib/core/app_controller.dart'] or 'GuestAction' in files['app/lib/core/app_controller.dart']
for p in (root/'app/lib').rglob('*.dart'):
    data = p.read_text(encoding='utf-8')
    # The sole exception is the profile-local, exact-origin native gateway.
    if 'badCertificateCallback' in data:
        assert p == root/'app/lib/core/pve_api.dart'
        assert 'if (profile.allowInvalidCertificates)' in data
        assert 'host == origin.host && port == origin.port' in data
    assert 'HttpOverrides.' not in data
    assert 'SecurityContext(withTrustedRoots: false)' not in data
assert 'this.allowInvalidCertificates = false' in files['app/lib/core/models.dart']
assert 'Disable certificate verification?' in files['app/lib/ui/connect_page.dart']
assert 'DeviceNetworkState.unavailable' in files['app/lib/core/app_controller.dart']
assert 'deviceNetworkChanges().listen' in files['app/lib/main.dart']
assert 'registerDefaultNetworkCallback' in (root/'scripts/android/MainActivity.kt').read_text()
assert 'com.s4daharu.virthelm/incident_notifications' in (root/'scripts/android/MainActivity.kt').read_text()
assert 'Open VirtHelm to review current incidents.' in (root/'scripts/android/MainActivity.kt').read_text()
assert 'setLockScreenPrivacy' in (root/'scripts/android/MainActivity.kt').read_text()
assert 'IncidentNotificationPrivacy.visibility' in (root/'scripts/android/MainActivity.kt').read_text()
main_activity = (root/'scripts/android/MainActivity.kt').read_text()
assert 'Notification.VISIBILITY_PUBLIC' not in main_activity
assert 'com.s4daharu.virthelm/incident_navigation' in main_activity
assert 'onNewIntent' in main_activity
assert 'takePendingIncidentNavigation' in main_activity
assert 'resolveIncidentTarget' in main_activity
assert 'call.argument<List<*>>("candidates")' in main_activity
assert 'rawCandidates = candidates' in main_activity
assert 'pendingIncidentTargetHash' in main_activity
assert 'incidentNavigationSequence' in main_activity
assert 'IncidentNotificationNavigation.contentIntent(this, targetHash)' in main_activity
assert 'IncidentNotificationDeliveryLedger.profileKey(profileId)' in main_activity
assert 'cooldownMinutes = cooldownMinutes' in main_activity
worker = files['scripts/android/BackgroundIncidentWorker.kt']
sample_policy = files['scripts/android/ScheduledThresholdSamples.kt']
for method in ('nodeCpu', 'guestCpu', 'storageUsage'):
    assert f'fun {method}(' in sample_policy
    consumer = sample_policy if method in ('nodeCpu', 'guestCpu') else worker
    assert consumer.count(f'ScheduledThresholdSamples.{method}(') == 1
assert worker.count('ScheduledThresholdProgress.advance(') == 3
assert worker.count('ScheduledThresholdProgress.restore(') == 1
assert 'val guestCpuSamples = ScheduledGuestCpuSamples()' in worker
assert worker.count('readOptionalScheduledEvidence(') == 3
assert 'val cpuByGuest = guestCpuSamples.snapshot()' in worker
assert 'PeriodicWorkRequest.Builder' in worker
assert 'NetworkType.CONNECTED' in worker
assert 'MIN_BACKGROUND_INTERVAL_MINUTES = 15' in worker
assert 'AndroidKeyStore' in worker
assert 'Notification.VISIBILITY_SECRET' in worker
assert 'Notification.VISIBILITY_PRIVATE' in worker
assert 'IncidentNotificationPrivacy.visibility' in worker
assert 'Notification.VISIBILITY_PUBLIC' not in worker
assert 'ACTION_OPEN_INCIDENTS' in worker
assert 'PendingIntent.FLAG_IMMUTABLE' in worker
assert 'IncidentNotificationNavigation.contentIntent(context, targetHash)' in worker
assert 'newIncidentTargetHash(' in worker
assert 'scheduledTargetHash(' in worker
assert 'newRuleIds.add(rule.id)' in worker
assert 'newRuleIds = newRuleIds' in worker
assert 'newIncidentTaskIds' in worker
assert 'taskNewComplete' in worker
assert 'taskNewIds' in worker
assert 'nodeRuleNewIds' in worker
assert 'guestRuleNewIds' in worker
assert 'storageRuleNewIds' in worker
target_fn = worker.split('private fun newIncidentTargetHash(', 1)[1].split(
    'private fun isAppForeground', 1
)[0]
assert 'if (!result.complete) return null' in target_fn
assert 'nodeRuleNewIds' in target_fn
assert 'guestRuleNewIds' in target_fn
assert 'storageRuleNewIds' in target_fn
assert 'activeRuleIds' not in target_fn
assert 'incidentTaskIds' not in target_fn
assert 'taskNewIds' in target_fn
assert 'internal object IncidentNotificationDeliveryLedger' in worker
assert 'virthelm_incident_delivery_v1' in worker
assert 'Context.MODE_PRIVATE' in worker
assert 'synchronized(lock)' in worker
assert 'IncidentNotificationDeliveryLedger.clearKey(context, key)' in worker
assert 'cooldownMinutes = policy.cooldownMinutes' in worker
assert 'failedTaskChecksEnabled' in worker
assert 'MAX_BACKGROUND_TASK_NODES = 16' in worker
node_read = worker.split('private fun readNodeState(', 1)[1].split(
    'private fun readFailedTaskState(', 1
)[0]
assert 'ScheduledNodeStateSamples()' in node_read
assert 'samples.snapshot() ?: return NodeStateReadResult(' in node_read
assert 'complete = false' in node_read
node_marker = worker.split('if (result.nodeComplete) {', 1)[1].split(
    'if (result.taskComplete)', 1
)[0]
assert '.remove(legacyIncidentKey(key))' in node_marker
assert 'value != "."' in worker and 'value != ".."' in worker
assert '/tasks?limit=${ScheduledTaskIdentities.MAX_ROWS}&source=all' in worker
task_read = worker.split('private fun readFailedTaskState(', 1)[1].split('private fun readLimited(', 1)[0]
assert 'data.length() > ScheduledTaskIdentities.MAX_ROWS' in task_read
assert task_read.index('identities.claim(') < task_read.index('ScheduledTaskEvidence.parse(') < task_read.index('maxOf(watermarkSeconds')
assert 'const val MAX_ROWS = 20' in files['scripts/android/ScheduledTaskIdentities.kt']
assert 'task-incident-active:' in worker
assert 'task-watermark:' in worker
assert 'endTimeSeconds > previousWatermarkSeconds' in worker
assert 'MAX_BACKGROUND_NODE_CPU_RULES = 32' in worker
assert 'MAX_BACKGROUND_GUEST_CPU_RULES = 32' in worker
assert 'MAX_BACKGROUND_STORAGE_RULE_NODES = 16' in worker
assert 'nodeCpuThresholdChecksEnabled' in worker
assert 'guestCpuThresholdChecksEnabled' in worker
assert 'storageUsageThresholdChecksEnabled' in worker
status_policy = worker.split('fun status(context: Context, profileId: String)', 1)[1].split('val secretAvailable', 1)[0]
assert 'guestCpuThresholdChecksEnabled = false' in status_policy
assert 'storageUsageThresholdChecksEnabled = false' in status_policy
assert 'nodeCpuThresholdRules' in worker
assert 'guestCpuThresholdRules' in worker
assert 'storageUsageThresholdRules' in worker
assert 'node-cpu-threshold-state:' in worker
assert 'guest-cpu-threshold-state:' in worker
assert 'storage-usage-threshold-state:' in worker
assert 'evaluateNodeCpuThresholds' in worker
assert 'evaluateGuestCpuThresholds' in worker
assert 'evaluateStorageUsageThresholds' in worker
assert '/api2/json/cluster/resources?type=vm' in worker
assert '/api2/json/nodes/$node/storage' in worker
assert 'fun syncThresholdRules(' in worker
assert 'nodeRules.size + guestRules.size + storageRules.size <=' in worker
assert 'thresholdPercent - hysteresisPercent' in sample_policy
assert '(previous.pendingSamples + 1).coerceAtMost(consecutiveSamples)' in sample_policy
assert 'minimumDurationSeconds in 0..3600' in worker
assert '.put("minimumDurationSeconds", minimumDurationSeconds)' in worker
assert 'minimumDurationSeconds = map["minimumDurationSeconds"] as? Int' in worker
assert 'json.optInt("minimumDurationSeconds", 0)' in worker
assert 'item.optLong("pendingSinceMs", 0L)' in worker
assert 'item.optLong("lastSampleMs", 0L)' in worker
assert '.put("pendingSinceMs", state.pendingSinceMs)' in worker
assert '.put("lastSampleMs", state.lastSampleMs)' in worker
assert 'nowMs > previous.lastSampleMs' in sample_policy
assert 'nowMs = nowMs,' in worker
assert 'IncidentNotificationDeliveryLedger.profileKey(ruleId)' in worker
threshold_state = worker.split('private fun encodeThresholdState', 1)[1].split('private fun reconcileThresholdState', 1)[0]
assert '.put("node"' not in threshold_state
assert '.put("vmid"' not in threshold_state
assert '.put("guestKind"' not in threshold_state
assert '.put("storageId"' not in threshold_state
assert '.put("thresholdPercent"' not in threshold_state
assert '.put("pending"' in threshold_state and '.put("active"' in threshold_state
assert 'stateJson = null' in worker
assert 'MAX_CORRELATION_CANDIDATES = 128' in worker
assert 'incident-correlation:' in worker
assert 'fun correlateIncidents(' in worker
assert 'correlationHash(' in worker
assert 'item.opt("upid")' in task_read
correlation_storage = worker.split('private fun updateCorrelationEvidence', 1)[1].split('fun correlateIncidents', 1)[0]
assert '.put("observedAtMs"' in correlation_storage
assert '.put("hashes"' in correlation_storage
for forbidden in ('.put("identity"', '.put("node"', '.put("vmid"', '.put("storageId"', '.put("ruleId"', '.put("upid"', '.put("thresholdPercent"'):
    assert forbidden not in correlation_storage, f'Correlation preference must not persist raw identity field: {forbidden}'
navigation_intent = worker.split('internal object IncidentNotificationNavigation', 1)[1].split('internal data class ScheduledPolicy', 1)[0]
assert 'EXTRA_TARGET_HASH' in navigation_intent
assert 'fun targetHash(profileId: String, incidentKey: String)' in navigation_intent
assert 'fun scheduledTargetHash(' in navigation_intent
assert 'MessageDigest.getInstance("SHA-256")' in navigation_intent
assert '|notification|' in navigation_intent
assert '|scheduled|' in navigation_intent
assert 'fun resolveTarget(' in navigation_intent
assert 'rawCandidates: List<*>' in navigation_intent
assert 'scheduledSourcePattern' in navigation_intent
intent_payload = navigation_intent.split('fun contentIntent', 1)[1].split('fun targetsIncidents', 1)[0]
assert intent_payload.count('putExtra(') == 1
assert 'putExtra(EXTRA_TARGET_HASH, targetHash ?: "")' in intent_payload
for forbidden in ('profileId', 'incidentKey', '"node"', '"vmid"', '"upid"', '"ruleId"', '"storageId"'):
    assert forbidden not in intent_payload, f'Notification intent must not contain raw resource field: {forbidden}'
assert 'instanceFollowRedirects = false' in worker
assert 'requestMethod = "GET"' in worker
assert 'PVEAPIToken=' in worker
assert 'Open VirtHelm to review current incidents.' in worker
assert '.setContentTitle("VirtHelm scheduled incident")' in worker
assert 'requestMethod = "POST"' not in worker
assert 'requestMethod = "PUT"' not in worker
assert 'requestMethod = "DELETE"' not in worker
assert 'taskUpid' not in (root/'scripts/android/MainActivity.kt').read_text()
assert 'TlsWarning' not in files['app/lib/ui/shell.dart']
assert 'TlsWarning' not in files['app/lib/ui/guest_page.dart']
print('App source smoke checks passed (not a Dart compile or device test).')
