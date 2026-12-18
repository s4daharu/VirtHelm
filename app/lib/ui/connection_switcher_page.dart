import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'components.dart';
import 'settings_ledger.dart';

enum ConnectionShortcut { manage, add }

typedef ConnectionChoice = ({
  ConnectionProfile? profile,
  ConnectionShortcut? shortcut,
});

class ConnectionSwitcherPage extends StatefulWidget {
  const ConnectionSwitcherPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<ConnectionSwitcherPage> createState() => _ConnectionSwitcherPageState();
}

class _ConnectionSwitcherPageState extends State<ConnectionSwitcherPage> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _shortcut(ConnectionShortcut shortcut) => Navigator.of(
    context,
  ).pop<ConnectionChoice>((profile: null, shortcut: shortcut));

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Connections')),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final active = controller.active;
            final query = _search.text.trim().toLowerCase();
            final matches = [
              for (final profile in controller.profiles)
                if (profile.id != active?.id &&
                    (profile.name.toLowerCase().contains(query) ||
                        profile.endpoint.toLowerCase().contains(query)))
                  profile,
            ];
            return CustomScrollView(
              key: const Key('connection-switcher-list'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (active != null) ...[
                          const SettingsCaption('Active connection'),
                          const SizedBox(height: 8),
                          _ConnectionChoiceEntry(
                            key: const Key('switcher-active-profile'),
                            profile: active,
                          ),
                          const SizedBox(height: 12),
                        ],
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            TextButton.icon(
                              onPressed: () =>
                                  _shortcut(ConnectionShortcut.manage),
                              icon: const Icon(Icons.tune_rounded),
                              label: const Text('Manage connections'),
                            ),
                            TextButton.icon(
                              onPressed: () =>
                                  _shortcut(ConnectionShortcut.add),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Add connection'),
                            ),
                          ],
                        ),
                        if (controller.profiles.any(
                          (item) => item.id != active?.id,
                        )) ...[
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('connection-switcher-search'),
                            controller: _search,
                            autocorrect: false,
                            textInputAction: TextInputAction.search,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Search saved connections',
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: _search.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear connection search',
                                      onPressed: () {
                                        _search.clear();
                                        setState(() {});
                                      },
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          SectionHeading(
                            title: active == null
                                ? 'Saved connections'
                                : 'Other saved connections',
                            trailing: '${matches.length} SHOWN',
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (matches.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    sliver: SliverToBoxAdapter(
                      child: MessageCard(
                        text: query.isEmpty
                            ? 'No other saved connections. Add a server to switch between connections.'
                            : 'No matches. Search by connection name or server address.',
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
                    sliver: SliverList.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final profile = matches[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _ConnectionChoiceEntry(
                            key: ValueKey('switcher-profile-${profile.id}'),
                            profile: profile,
                            onSelect: () =>
                                Navigator.of(context).pop<ConnectionChoice>((
                                  profile: profile,
                                  shortcut: null,
                                )),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ConnectionChoiceEntry extends StatelessWidget {
  const _ConnectionChoiceEntry({
    super.key,
    required this.profile,
    this.onSelect,
  });

  final ConnectionProfile profile;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SettingsRule(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(profile.name, style: theme.textTheme.titleMedium),
            ),
            const SizedBox(height: 4),
            Text(
              profile.endpoint,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.secondary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              profile.allowInvalidCertificates
                  ? 'TLS UNVERIFIED'
                  : 'TLS verification required',
              style: theme.textTheme.labelMedium?.copyWith(
                color: profile.allowInvalidCertificates
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (onSelect != null) ...[
              const SizedBox(height: 8),
              FilledButton.tonal(
                onPressed: onSelect,
                child: const Text('Use connection'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
