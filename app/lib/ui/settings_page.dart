import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_info.dart';
import '../core/app_preferences.dart';
import '../core/foreground_notifications.dart';
import 'connections_page.dart';
import 'local_security_card.dart';
import 'settings_portability_page.dart';

enum _SettingsSection {
  appearance('Appearance & accessibility', Icons.palette_outlined),
  home('Refresh & Home', Icons.refresh_rounded),
  notifications('Notifications', Icons.notifications_outlined),
  offline('Offline data', Icons.save_outlined),
  privacy('Security & privacy', Icons.shield_outlined),
  about('About VirtHelm', Icons.info_outline_rounded);

  const _SettingsSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

class SettingsTab extends StatefulWidget {
  const SettingsTab({
    super.key,
    required this.controller,
    required this.selected,
  });

  final AppController controller;
  final bool selected;

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  final _overviewScroll = ScrollController();
  _SettingsSection? _section;
  double _overviewOffset = 0;
  AppController get controller => widget.controller;

  void _open(_SettingsSection section) {
    _overviewOffset = _overviewScroll.offset;
    setState(() => _section = section);
  }

  void _back() {
    setState(() => _section = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_overviewScroll.hasClients) return;
      _overviewScroll.jumpTo(
        _overviewOffset.clamp(0.0, _overviewScroll.position.maxScrollExtent),
      );
    });
  }

  @override
  void dispose() {
    _overviewScroll.dispose();
    super.dispose();
  }

  Future<void> _updateTheme(
    BuildContext context,
    AppThemePreference value,
  ) async {
    try {
      await controller.setThemePreference(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateRefresh(
    BuildContext context,
    AutoRefreshPreference value,
  ) async {
    try {
      await controller.setAutoRefreshPreference(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateNodeMetrics(BuildContext context, bool value) async {
    try {
      await controller.setShowNodeMetrics(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateHighContrast(BuildContext context, bool value) async {
    try {
      await controller.setHighContrast(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateReduceMotion(BuildContext context, bool value) async {
    try {
      await controller.setReduceMotion(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateOfflineOverview(BuildContext context, bool value) async {
    try {
      await controller.setOfflineOverviewEnabled(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateOfflineInventory(BuildContext context, bool value) async {
    try {
      await controller.setOfflineInventoryEnabled(value);
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateForegroundNotificationPolicy(
    BuildContext context,
    ForegroundNotificationPolicy policy,
  ) async {
    final profileId = controller.active?.id;
    if (profileId == null) return;
    try {
      final accepted = await controller.setForegroundNotificationPolicy(
        policy,
        expectedProfileId: profileId,
      );
      if (!accepted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Notifications remain off. Android notification permission was not granted.',
            ),
          ),
        );
      }
    } on FormatException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Quiet-hour start and end times must be different.'),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateNotificationLockScreenPrivacy(
    BuildContext context,
    IncidentNotificationLockScreenPrivacy value,
  ) async {
    try {
      final applied = await controller.setNotificationLockScreenPrivacy(value);
      if (!applied && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not apply the Android lock-screen privacy setting.',
            ),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _updateIncidentMaintenance(
    BuildContext context,
    Duration? duration,
  ) async {
    final profileId = controller.active?.id;
    if (profileId == null) return;
    final until = duration == null
        ? null
        : DateTime.now().toUtc().add(duration);
    try {
      final applied = await controller.setIncidentNotificationMaintenanceUntil(
        until,
        expectedProfileId: profileId,
      );
      if (!applied && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not apply maintenance notification silence.'),
          ),
        );
      }
    } on FormatException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Maintenance silence must end within 24 hours.'),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) _showPreferenceError(context);
    }
  }

  Future<void> _pickQuietTime(
    BuildContext context, {
    required bool start,
  }) async {
    final profileId = controller.active?.id;
    final generation = controller.connectionGeneration;
    if (profileId == null) return;
    int minuteOf(ForegroundNotificationPolicy policy) =>
        start ? policy.quietStartMinute : policy.quietEndMinute;
    final minute = minuteOf(controller.foregroundNotificationPolicy);
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
      helpText: start ? 'Quiet hours start' : 'Quiet hours end',
    );
    if (selected == null ||
        !context.mounted ||
        !widget.selected ||
        _section != _SettingsSection.notifications ||
        controller.active?.id != profileId ||
        controller.connectionGeneration != generation) {
      return;
    }
    final policy = controller.foregroundNotificationPolicy;
    if (!policy.enabled ||
        !policy.quietHoursEnabled ||
        minuteOf(policy) != minute) {
      return;
    }
    final nextMinute = selected.hour * 60 + selected.minute;
    final next = start
        ? policy.copyWith(quietStartMinute: nextMinute)
        : policy.copyWith(quietEndMinute: nextMinute);
    await _updateForegroundNotificationPolicy(context, next);
  }

  List<int> _cooldownOptions(int current) {
    final values = <int>{0, 15, 30, 60, 120, 240, current}.toList()..sort();
    return values;
  }

  String _cooldownLabel(int minutes) {
    if (minutes == 0) return 'No cooldown';
    if (minutes < 60) return '$minutes minutes';
    if (minutes == 60) return '1 hour';
    if (minutes % 60 == 0) return '${minutes ~/ 60} hours';
    return '$minutes minutes';
  }

  String _formatMinute(BuildContext context, int minute) =>
      MaterialLocalizations.of(
        context,
      ).formatTimeOfDay(TimeOfDay(hour: minute ~/ 60, minute: minute % 60));

  String _formatMaintenanceUntil(BuildContext context, DateTime value) {
    final local = value.toLocal();
    final material = MaterialLocalizations.of(context);
    return '${material.formatMediumDate(local)} '
        '${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  void _showPreferenceError(BuildContext context) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save local setting.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final section = _section;
    return PopScope<void>(
      canPop: !widget.selected || section == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.selected && _section != null) _back();
      },
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: section == null
              ? _overview(context)
              : _detail(context, section),
        ),
      ),
    );
  }

  Widget _overview(BuildContext context) => ListView(
    key: const Key('settings-list'),
    controller: _overviewScroll,
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
    children: [
      const _GroupLabel('Workspace'),
      Card(
        child: _SettingsDestination(
          key: const Key('manage-connections'),
          icon: Icons.dns_outlined,
          title: 'Manage connections',
          summary: switch (controller.profiles.length) {
            0 => 'Add a Proxmox VE server.',
            1 => '1 saved connection',
            final count => '$count saved connections',
          },
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ConnectionsPage(controller: controller),
            ),
          ),
        ),
      ),
      const SizedBox(height: 16),
      const _GroupLabel('Preferences'),
      Card(
        child: Column(
          children: [
            _destination(
              _SettingsSection.appearance,
              switch (controller.themePreference) {
                AppThemePreference.system => 'Device theme',
                AppThemePreference.light => 'Light',
                AppThemePreference.dark => 'Dark',
                AppThemePreference.amoled => 'AMOLED black',
              },
            ),
            const Divider(height: 1),
            _destination(
              _SettingsSection.home,
              switch (controller.autoRefreshPreference) {
                AutoRefreshPreference.off => 'Manual refresh',
                AutoRefreshPreference.every30Seconds =>
                  'Refresh every 30 seconds',
                AutoRefreshPreference.every60Seconds => 'Refresh every minute',
                AutoRefreshPreference.every120Seconds =>
                  'Refresh every 2 minutes',
              },
            ),
            const Divider(height: 1),
            _destination(
              _SettingsSection.notifications,
              controller.incidentNotificationMaintenanceActive
                  ? 'Maintenance silence is active'
                  : 'Incident alerts, quiet hours and privacy',
            ),
            const Divider(height: 1),
            _destination(
              _SettingsSection.offline,
              'Saved counts and last-known inventory',
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      const _GroupLabel('App information'),
      Card(
        child: Column(
          children: [
            _destination(
              _SettingsSection.privacy,
              'Connection safety and preview limits',
            ),
            const Divider(height: 1),
            _destination(
              _SettingsSection.about,
              'Version $virthelmDisplayVersion and licenses',
            ),
          ],
        ),
      ),
    ],
  );

  Widget _destination(_SettingsSection section, String summary) =>
      _SettingsDestination(
        key: ValueKey('settings-open-${section.name}'),
        icon: section.icon,
        title: section.label,
        summary: summary,
        onTap: () => _open(section),
      );

  Widget _detail(BuildContext context, _SettingsSection section) {
    final theme = Theme.of(context);
    return Column(
      key: ValueKey(section),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: theme.colorScheme.surface,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 16, 4),
            child: Row(
              children: [
                IconButton(
                  key: const Key('settings-back'),
                  tooltip: 'Back to Settings',
                  onPressed: _back,
                  icon: const Icon(Icons.arrow_back),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      section.label,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            key: const Key('settings-detail-list'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            children: switch (section) {
              _SettingsSection.appearance => [_appearance(context)],
              _SettingsSection.home => [_home(context)],
              _SettingsSection.offline => [
                _scopeNote('Offline data applies only to this connection.'),
                _offline(context),
              ],
              _SettingsSection.notifications => _notifications(context),
              _SettingsSection.privacy => [const LocalSecurityCard(), _privacy],
              _SettingsSection.about => [_about(context)],
            },
          ),
        ),
      ],
    );
  }

  Widget _scopeNote(String description) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
    child: Text(
      controller.active == null
          ? 'No active connection. Connect to a server to change its settings.'
          : '${controller.active!.name} • $description',
    ),
  );

  void _openAppearancePortability(BuildContext context) {
    final owner = controller;
    unawaited(
      Navigator.of(context).push<void>(
        SettingsPortabilityRoute(
          builder: (_) => AnimatedBuilder(
            animation: owner,
            builder: (_, _) => SettingsPortabilityPage(
              current: owner.displayPreferences,
              currentKnown: owner.displayPreferencesKnown,
              currentRevision: owner.displayPreferenceRevision,
              displayBusy: owner.displayPreferencesBusy,
              readCurrent: owner.readPortableUiPreferences,
              onApply: owner.applyPortableUiSetting,
            ),
          ),
        ),
      ),
    );
  }

  Widget _appearance(BuildContext context) => _SettingsCard(
    children: [
      const Text('Theme'),
      DropdownButton<AppThemePreference>(
        key: const Key('theme-preference'),
        value: controller.themePreference,
        isExpanded: true,
        itemHeight: null,
        items: const [
          DropdownMenuItem(
            value: AppThemePreference.system,
            child: Text('Device theme'),
          ),
          DropdownMenuItem(
            value: AppThemePreference.light,
            child: Text('Light'),
          ),
          DropdownMenuItem(value: AppThemePreference.dark, child: Text('Dark')),
          DropdownMenuItem(
            value: AppThemePreference.amoled,
            child: Text('AMOLED black'),
          ),
        ],
        onChanged: (value) {
          if (value != null) {
            unawaited(_updateTheme(context, value));
          }
        },
      ),
      const Divider(),
      SwitchListTile(
        key: const Key('high-contrast-preference'),
        contentPadding: EdgeInsets.zero,
        title: const Text('High contrast'),
        subtitle: const Text(
          'Stronger borders and status contrast. Respects Android settings.',
        ),
        value: controller.highContrast,
        onChanged: (value) => unawaited(_updateHighContrast(context, value)),
      ),
      const Divider(),
      SwitchListTile(
        key: const Key('reduce-motion-preference'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Reduce motion'),
        subtitle: const Text('Fewer animations. Respects Android settings.'),
        value: controller.reduceMotion,
        onChanged: (value) => unawaited(_updateReduceMotion(context, value)),
      ),
      const Divider(),
      ListTile(
        key: const Key('settings-appearance-portability'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.import_export_rounded),
        title: const Text('Export or preview settings'),
        subtitle: const Text(
          'Appearance and display only. No connection data.',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _openAppearancePortability(context),
      ),
    ],
  );

  Widget _home(BuildContext context) => _SettingsCard(
    children: [
      const Text('Automatic read refresh'),
      DropdownButton<AutoRefreshPreference>(
        key: const Key('refresh-preference'),
        value: controller.autoRefreshPreference,
        isExpanded: true,
        itemHeight: null,
        items: const [
          DropdownMenuItem(
            value: AutoRefreshPreference.off,
            child: Text('Manual only'),
          ),
          DropdownMenuItem(
            value: AutoRefreshPreference.every30Seconds,
            child: Text('Every 30 seconds'),
          ),
          DropdownMenuItem(
            value: AutoRefreshPreference.every60Seconds,
            child: Text('Every minute'),
          ),
          DropdownMenuItem(
            value: AutoRefreshPreference.every120Seconds,
            child: Text('Every 2 minutes'),
          ),
        ],
        onChanged: (value) {
          if (value != null) {
            unawaited(_updateRefresh(context, value));
          }
        },
      ),
      const Text(
        'Reads only while the app is open. Pauses on inventory or sign-in errors.',
      ),
      const Divider(),
      SwitchListTile(
        key: const Key('node-metrics-preference'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Show node metrics'),
        subtitle: const Text('CPU, memory and uptime on Home.'),
        value: controller.showNodeMetrics,
        onChanged: (value) => unawaited(_updateNodeMetrics(context, value)),
      ),
      const Divider(),
      _healthWidget(context),
    ],
  );

  Widget _healthWidget(BuildContext context) {
    final session = controller.healthWidgetSession;
    final enabled = controller.healthWidgetEnabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const Key('health-widget-preference'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Home screen widget'),
          subtitle: const Text(
            'Share counts for this connection session only.',
          ),
          value: enabled,
          onChanged: enabled || session != null
              ? (value) => controller.setHealthWidgetEnabled(
                  value,
                  expectedSession: session,
                )
              : null,
        ),
        const Text(
          'Add the VirtHelm summary from Android’s widget picker. Anyone who '
          'can see your home screen can see the last observed node and guest '
          'counts, even when VirtHelm is locked. No names or background reads.',
        ),
        const SizedBox(height: 8),
        Text(
          controller.healthWidgetError ??
              (!enabled && session == null
                  ? 'Refresh a certificate-verified connection to enable sharing.'
                  : 'Counts expire after 30 minutes. Android may delay clearing '
                        'the display. Reconnecting turns sharing off.'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _offline(BuildContext context) => _SettingsCard(
    children: [
      SwitchListTile(
        key: const Key('offline-overview-preference'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Keep offline overview counts'),
        subtitle: const Text(
          'Optional per-connection storage of timestamped node and '
          'guest counts only. No names, VMIDs or task logs. '
          'Turn off to erase this connection’s cached counts.',
        ),
        value: controller.offlineOverviewEnabled,
        onChanged: controller.active == null
            ? null
            : (value) => unawaited(_updateOfflineOverview(context, value)),
      ),
      const Divider(),
      SwitchListTile(
        key: const Key('offline-inventory-preference'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Keep offline inventory list'),
        subtitle: const Text(
          'Separate opt-in: stores node names plus guest name, VMID, '
          'type, node and last-known status for up to 24 hours. '
          'No metrics, tags, pools, storage/config/task data or credentials. '
          'Cached entries are display-only; turn off to erase them.',
        ),
        value: controller.offlineInventoryEnabled,
        onChanged: controller.active == null
            ? null
            : (value) => unawaited(_updateOfflineInventory(context, value)),
      ),
    ],
  );

  List<Widget> _notifications(BuildContext context) => [
    _scopeNote('Alert delivery and maintenance apply only to this connection.'),
    _SettingsCard(
      children: [
        const _GroupLabel('While VirtHelm is open'),
        SwitchListTile(
          key: const Key('foreground-incident-notifications'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Foreground incident notifications'),
          subtitle: const Text(
            'Opt in to a generic Android notification when a new '
            'incident occurrence is observed while VirtHelm is open.',
          ),
          value: controller.foregroundNotificationPolicy.enabled,
          onChanged: controller.active == null
              ? null
              : (value) => unawaited(
                  _updateForegroundNotificationPolicy(
                    context,
                    controller.foregroundNotificationPolicy.copyWith(
                      enabled: value,
                    ),
                  ),
                ),
        ),
        if (controller.foregroundNotificationPolicy.enabled) ...[
          const Divider(),
          SwitchListTile(
            key: const Key('incident-notification-quiet-hours'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Quiet hours'),
            subtitle: const Text(
              'Suppress Android delivery only. Incidents remain visible '
              'and continue to count toward current health.',
            ),
            value: controller.foregroundNotificationPolicy.quietHoursEnabled,
            onChanged: (value) => unawaited(
              _updateForegroundNotificationPolicy(
                context,
                controller.foregroundNotificationPolicy.copyWith(
                  quietHoursEnabled: value,
                ),
              ),
            ),
          ),
          if (controller.foregroundNotificationPolicy.quietHoursEnabled) ...[
            ListTile(
              key: const Key('incident-notification-quiet-start'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Starts'),
              subtitle: Text(
                _formatMinute(
                  context,
                  controller.foregroundNotificationPolicy.quietStartMinute,
                ),
              ),
              onTap: () => unawaited(_pickQuietTime(context, start: true)),
            ),
            ListTile(
              key: const Key('incident-notification-quiet-end'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Ends'),
              subtitle: Text(
                _formatMinute(
                  context,
                  controller.foregroundNotificationPolicy.quietEndMinute,
                ),
              ),
              onTap: () => unawaited(_pickQuietTime(context, start: false)),
            ),
          ],
          const Divider(),
          const Text('Notification cooldown'),
          DropdownButton<int>(
            key: const Key('incident-notification-cooldown'),
            value: controller.foregroundNotificationPolicy.cooldownMinutes,
            isExpanded: true,
            itemHeight: null,
            items:
                _cooldownOptions(
                      controller.foregroundNotificationPolicy.cooldownMinutes,
                    )
                    .map(
                      (minutes) => DropdownMenuItem<int>(
                        value: minutes,
                        child: Text(_cooldownLabel(minutes)),
                      ),
                    )
                    .toList(),
            onChanged: (value) {
              if (value != null) {
                unawaited(
                  _updateForegroundNotificationPolicy(
                    context,
                    controller.foregroundNotificationPolicy.copyWith(
                      cooldownMinutes: value,
                    ),
                  ),
                );
              }
            },
          ),
          const Text(
            'Quiet hours use this device’s local time. The foreground '
            'cooldown is checked against the last successful foreground '
            'or scheduled notification for this connection. Suppressed '
            'notifications are not queued for later delivery.',
          ),
        ],
      ],
    ),
    const SizedBox(height: 10),
    _SettingsCard(
      children: [
        const _GroupLabel('Maintenance silence'),
        Text(
          controller.incidentNotificationMaintenanceActive
              ? 'Active until ${_formatMaintenanceUntil(context, controller.incidentNotificationMaintenanceUntil!)}.'
              : 'Off. Start a bounded local silence window when planned work would otherwise create expected alerts.',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              key: const Key('incident-maintenance-1h'),
              onPressed: controller.active == null
                  ? null
                  : () => unawaited(
                      _updateIncidentMaintenance(
                        context,
                        const Duration(hours: 1),
                      ),
                    ),
              child: const Text('1 hour'),
            ),
            OutlinedButton(
              key: const Key('incident-maintenance-4h'),
              onPressed: controller.active == null
                  ? null
                  : () => unawaited(
                      _updateIncidentMaintenance(
                        context,
                        const Duration(hours: 4),
                      ),
                    ),
              child: const Text('4 hours'),
            ),
            OutlinedButton(
              key: const Key('incident-maintenance-12h'),
              onPressed: controller.active == null
                  ? null
                  : () => unawaited(
                      _updateIncidentMaintenance(
                        context,
                        const Duration(hours: 12),
                      ),
                    ),
              child: const Text('12 hours'),
            ),
            OutlinedButton(
              key: const Key('incident-maintenance-24h'),
              onPressed: controller.active == null
                  ? null
                  : () => unawaited(
                      _updateIncidentMaintenance(
                        context,
                        const Duration(hours: 24),
                      ),
                    ),
              child: const Text('24 hours'),
            ),
            if (controller.incidentNotificationMaintenanceActive)
              TextButton(
                key: const Key('incident-maintenance-end'),
                onPressed: () =>
                    unawaited(_updateIncidentMaintenance(context, null)),
                child: const Text('End now'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Starts immediately and suppresses only Android incident delivery for this connection, in both foreground and scheduled modes. Incidents, health, history and scheduled reads continue normally; suppressed occurrences are not queued for later.',
        ),
      ],
    ),
    const SizedBox(height: 10),
    _SettingsCard(
      children: [
        const _GroupLabel('Lock-screen privacy'),
        DropdownButton<IncidentNotificationLockScreenPrivacy>(
          key: const Key('incident-notification-lock-screen-privacy'),
          value: controller.notificationLockScreenPrivacy,
          isExpanded: true,
          itemHeight: null,
          items: const [
            DropdownMenuItem(
              value: IncidentNotificationLockScreenPrivacy.hidden,
              child: Text('Hide on secure lock screen'),
            ),
            DropdownMenuItem(
              value: IncidentNotificationLockScreenPrivacy.generic,
              child: Text('Show generic VirtHelm alert'),
            ),
          ],
          onChanged: (value) {
            if (value != null) {
              unawaited(_updateNotificationLockScreenPrivacy(context, value));
            }
          },
        ),
        Text(
          controller.notificationLockScreenPrivacy ==
                  IncidentNotificationLockScreenPrivacy.hidden
              ? 'Default: Android is asked to reveal no part of VirtHelm incident notifications on a secure lock screen.'
              : 'Only the generic VirtHelm incident title/icon may appear; infrastructure names, VMIDs, task IDs and logs remain excluded.',
        ),
        const Text(
          'This device setting applies to both foreground and scheduled incident notifications. Android system/channel settings can further restrict lock-screen visibility.',
        ),
      ],
    ),
    const SizedBox(height: 10),
    _SettingsCard(
      children: [
        const _GroupLabel('How incident alerts work'),
        const Text(
          'Notification text is generic and excludes profile names, '
          'infrastructure names, VMIDs, task IDs and task logs. '
          'Tapping an incident notification opens the Incidents tab; '
          'when exactly one current incident matches, that card is focused '
          'using only an opaque profile-scoped digest. The Android intent '
          'carries no raw profile or resource selector. '
          'Scheduled monitoring, when enabled for a connection, uses the same lock-screen privacy setting.',
        ),
        const SizedBox(height: 8),
        const Text(
          'To set up scheduled checks, open Manage connections and choose Scheduled checks for the server.',
        ),
      ],
    ),
  ];

  Widget get _privacy => const Card(
    child: Padding(
      padding: EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Protected by design',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          SizedBox(height: 8),
          Text(
            'HTTPS certificate verification by default (per-connection insecure opt-in available) • encrypted token storage • no automatic write retries • no analytics backend',
          ),
          SizedBox(height: 12),
          Text(
            'Preview build: no console, unattended guest actions, critical-paging guarantee, or automatic write retries. Scheduled checks are best-effort and inexact. Use VPN for remote access.',
          ),
        ],
      ),
    ),
  );

  Widget _about(BuildContext context) => Card(
    child: Column(
      children: [
        ListTile(
          leading: const Icon(Icons.info_outline_rounded),
          title: Text('$virthelmDisplayName $virthelmDisplayVersion'),
          subtitle: const Text(
            'Independent, unofficial Proxmox VE client. '
            'Preview build for Android phones.',
          ),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: const Text('Open-source licenses'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => showLicensePage(
            context: context,
            applicationName: virthelmDisplayName,
            applicationVersion: virthelmDisplayVersion,
          ),
        ),
      ],
    ),
  );
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
    child: Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

class _SettingsDestination extends StatelessWidget {
  const _SettingsDestination({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListTile(
      contentPadding: const EdgeInsetsDirectional.fromSTEB(12, 4, 10, 4),
      leading: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(icon, size: 20, color: colors.onSecondaryContainer),
          ),
        ),
      ),
      title: Text(title, style: theme.textTheme.titleSmall),
      subtitle: Text(summary),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: onTap,
    );
  }
}
