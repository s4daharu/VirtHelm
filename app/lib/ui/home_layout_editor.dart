import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/home_layout.dart';
import 'app_lock_screen.dart';

class HomeLayoutEditor extends StatefulWidget {
  const HomeLayoutEditor({
    super.key,
    required this.controller,
    required this.initial,
    required this.scope,
    required this.ownsHome,
  });
  final AppController controller;
  final HomePreviewOrder initial;
  final HomeLayoutScope scope;
  final bool Function() ownsHome;

  @override
  State<HomeLayoutEditor> createState() => _HomeLayoutEditorState();
}

class _HomeLayoutEditorState extends State<HomeLayoutEditor> {
  late HomePreviewOrder _draft = widget.initial;
  bool _saving = false, _saved = false;
  String? _error;

  void _preview(HomePreviewOrder value) {
    if (_saving || _saved) return;
    setState(() {
      _draft = value;
      _error = null;
    });
  }

  Future<void> _save() async {
    bool visible() =>
        mounted &&
        widget.ownsHome() &&
        ModalRoute.of(context)?.isCurrent == true &&
        AppLockScope.maybeOf(context)?.accessible != false;
    if (_saving || _saved || !visible() || _draft == widget.initial) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await widget.controller.saveHomeOrder(
      _draft,
      widget.scope,
      authorize: visible,
    );
    if (!mounted) return;
    if (saved && visible()) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _saving = false;
      // The platform may finish after another route covers the editor. Report
      // the acknowledged save, but never pop that unrelated route.
      _saved = saved;
      if (saved) return;
      _error = widget.controller.homeLayoutScope != widget.scope
          ? 'This preview is out of date. Return to Home and reopen it.'
          : 'The new order wasn’t confirmed. Your current Home layout is unchanged.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Customize Home')),
      body: SafeArea(
        child: ListView(
          key: const Key('home-layout-editor-list'),
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Preview order',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'Choose the order of these three Home previews for all connections on this device. Connection status, warnings, and navigation stay available.',
            ),
            const SizedBox(height: 16),
            for (final (i, section) in _draft.sections.indexed) ...[
              Row(
                key: ValueKey(section),
                children: [
                  Expanded(child: Text('${i + 1}. ${section.label}')),
                  IconButton(
                    tooltip: 'Move ${section.label} up',
                    icon: const Icon(Icons.arrow_upward_rounded),
                    onPressed: i > 0 && !_saving && !_saved
                        ? () => _preview(_draft.move(section, -1))
                        : null,
                  ),
                  IconButton(
                    tooltip: 'Move ${section.label} down',
                    icon: const Icon(Icons.arrow_downward_rounded),
                    onPressed:
                        i < _draft.sections.length - 1 && !_saving && !_saved
                        ? () => _preview(_draft.move(section, 1))
                        : null,
                  ),
                ],
              ),
              const Divider(),
            ],
            if (_saved)
              Semantics(liveRegion: true, child: const Text('Order saved.')),
            if (_error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: !_saving && !_saved && _draft != widget.initial
                  ? _save
                  : null,
              child: Text(_saving ? 'Saving…' : 'Save order'),
            ),
            TextButton(
              onPressed:
                  !_saving && !_saved && _draft != HomePreviewOrder.standard
                  ? () => _preview(HomePreviewOrder.standard)
                  : null,
              child: const Text('Reset to default'),
            ),
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: Text(_saved ? 'Close' : 'Cancel'),
            ),
          ],
        ),
      ),
    );
  }
}
