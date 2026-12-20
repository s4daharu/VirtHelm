import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/guest_list_filter.dart';
import '../core/guest_saved_view.dart';
import '../core/models.dart';
import '../core/portable_guest_filter.dart';
import 'app_lock_screen.dart';

class GuestPresetRoute extends MaterialPageRoute<void> {
  GuestPresetRoute({
    required this.app,
    required this.access,
    required this.lock,
    required this.ownsSource,
  }) : super(builder: (_) => const _PresetPage()) {
    app.addListener(_check);
    lock?.addListener(_check);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) retire();
      },
    );
  }
  late final AppLifecycleListener _lifecycle;
  final AppController app;
  final (ConnectionProfile, int, int, Object) access;
  final AppLockController? lock;
  final bool Function() ownsSource;
  final changed = ValueNotifier(false);
  bool _retired = false, _disposed = false;
  bool get usable {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!_disposed &&
        !_retired &&
        (app.guestPresetAccess != access ||
            !ownsSource() ||
            lock?.accessible == false ||
            (lifecycle != null && lifecycle != AppLifecycleState.resumed))) {
      retire();
    }
    return !_retired && !_disposed && isCurrent;
  }

  void _check() {
    if (!usable) return;
  }

  void retire() {
    if (_retired || _disposed) return;
    _retired = true;
    scheduleMicrotask(() {
      if (!_disposed) changed.value = true;
    });
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) retire();
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    _disposed = true;
    _lifecycle.dispose();
    app.removeListener(_check);
    lock?.removeListener(_check);
    changed.dispose();
    super.dispose();
  }
}

class _PresetPage extends StatefulWidget {
  const _PresetPage();
  @override
  State<_PresetPage> createState() => _PresetPageState();
}

class _PresetPageState extends State<_PresetPage> {
  final _paste = TextEditingController(), _name = TextEditingController();
  PortableGuestFilter? _preview;
  Object? _revision;
  String? _reviewedName, _notice;
  bool _busy = false, _import = false;
  Object _selection = Object();
  GuestPresetRoute? _owner;
  String get _id => _owner!.access.$1.id;
  bool get _allowed => mounted && (_owner?.usable ?? false);
  Object? get _currentRevision =>
      _owner!.app.repository.portableGuestRevision(_id);

  void _reset([String? notice]) {
    _preview = null;
    _reviewedName = null;
    _revision = null;
    _selection = Object();
    _notice = notice;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _owner = ModalRoute.of(context)! as GuestPresetRoute;
    if (!identical(_owner!.lock, AppLockScope.maybeOf(context))) {
      _owner!.retire();
    }
  }

  void _select(SavedGuestView view, Object? displayed) {
    if (!_allowed ||
        _busy ||
        _import ||
        displayed == null ||
        displayed != _currentRevision) {
      return;
    }
    final preset = PortableGuestFilter.fromView(view);
    setState(() {
      _reset(
        preset == null
            ? 'This view uses a local scope or favorites and cannot be transferred.'
            : null,
      );
      _preview = preset;
      _revision = displayed;
    });
  }

  void _reviewImport() {
    if (!_allowed || _busy || !_import) return;
    final preset = PortableGuestFilter.parse(_paste.text),
        name = _name.text.trim();
    final revision = _currentRevision;
    final rows = _owner!.app.repository.readGuestViews(_id);
    final nameKey = PortableGuestFilter.localNameKey(name);
    if (preset == null) _paste.clear();
    setState(() {
      _reset();
      if (preset == null) {
        _notice = 'Not a supported v1 filter preset.';
        return;
      }
      if (revision == null) {
        _notice = 'Saved views could not be verified.';
        return;
      }
      if (rows.length >= maxSavedGuestViews) {
        _notice = 'Saved view limit reached.';
        return;
      }
      if (nameKey == null ||
          rows.any((v) => PortableGuestFilter.sameLocalName(v.name, nameKey))) {
        _notice = 'Enter a new, unique local name (1–40 characters).';
        return;
      }
      _preview = preset;
      _revision = revision;
      _reviewedName = name;
    });
  }

  Future<void> _finish(
    Object selected,
    PortableGuestFilter preset,
    Object revision,
  ) async {
    if (!_allowed ||
        _busy ||
        !identical(selected, _selection) ||
        !identical(_preview, preset)) {
      return;
    }
    if (revision != _currentRevision) {
      setState(() => _reset('Saved views changed. Preview again.'));
      return;
    }
    final importing = _import, name = _reviewedName, route = _owner!;
    if (importing &&
        (name == null ||
            name != _name.text.trim() ||
            _paste.text != preset.document)) {
      return;
    }
    bool current() =>
        _allowed && identical(_selection, selected) && identical(_owner, route);
    setState(() {
      _busy = true;
      _notice = null;
    });
    var confirmed = false;
    try {
      if (importing) {
        confirmed = await route.app.addGuestPreset(
          preset,
          name!,
          access: route.access,
          revision: revision,
          authorize: current,
        );
      } else {
        await Clipboard.setData(ClipboardData(text: preset.document));
        confirmed = true;
      }
    } catch (_) {
      /* Never echo private input or platform errors. */
    }
    if (!current()) return;
    if (importing && confirmed) {
      _paste.clear();
      _name.clear();
    }
    setState(() {
      _busy = false;
      _reset(
        !confirmed
            ? 'The action was not confirmed. Check saved views before retrying.'
            : importing
            ? 'Preset added to saved views. Current filters are unchanged.'
            : 'Filter preset copied.',
      );
    });
  }

  @override
  void dispose() {
    _paste.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final route = _owner!;
    return Scaffold(
      appBar: AppBar(title: const Text('Filter transfer')),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: Listenable.merge([route.app, route.changed]),
          builder: (context, _) {
            if (!_allowed) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Review expired. Reopen from Guests.'),
              );
            }
            final revision = _currentRevision,
                selected = _selection,
                preset = _preview;
            final reviewed = revision != null && _revision == revision;
            final rows = revision == null
                ? const <SavedGuestView>[]
                : route.app.repository.readGuestViews(_id);
            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final mode in [false, true])
                        ChoiceChip(
                          label: Text(mode ? 'Import' : 'Export'),
                          selected: _import == mode,
                          onSelected: _busy
                              ? null
                              : (_) {
                                  if (!_allowed || mode == _import) return;
                                  _paste.clear();
                                  _name.clear();
                                  setState(() {
                                    _import = mode;
                                    _reset();
                                  });
                                },
                        ),
                    ],
                  ),
                  if (_import) ...[
                    const Text(
                      'Paste a v1 preset yourself. Choose a new name on this device; no existing view is replaced.',
                    ),
                    TextField(
                      key: const Key('guest-preset-paste'),
                      controller: _paste,
                      enabled: !_busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                      decoration: const InputDecoration(
                        labelText: 'Preset code',
                      ),
                      onChanged: (value) {
                        final over =
                            value.length > PortableGuestFilter.maxLength;
                        if (over) _paste.clear();
                        setState(
                          () => _reset(
                            over ? 'Preset too long; input discarded.' : null,
                          ),
                        );
                      },
                    ),
                    TextField(
                      key: const Key('guest-preset-name'),
                      controller: _name,
                      enabled: !_busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                      decoration: const InputDecoration(
                        labelText: 'New local name',
                      ),
                      onChanged: (value) {
                        final over = value.length > maxSavedGuestViewNameLength;
                        if (over) _name.clear();
                        setState(
                          () => _reset(
                            over
                                ? 'Name too long; enter up to 40 characters.'
                                : null,
                          ),
                        );
                      },
                    ),
                    OutlinedButton(
                      onPressed: _busy ? null : _reviewImport,
                      child: const Text('Preview import'),
                    ),
                  ] else ...[
                    const Text(
                      'Choose one saved view. Search, node, tag, pool, and favorite-based filtering or sorting cannot be transferred.',
                    ),
                    if (revision == null)
                      const Text('Saved views could not be verified.')
                    else if (rows.isEmpty)
                      const Text('No saved views on this connection.'),
                    for (final row in rows)
                      OutlinedButton(
                        onPressed: _busy ? null : () => _select(row, revision),
                        child: Text(row.name),
                      ),
                  ],
                  if (preset != null && reviewed) ...[
                    const Divider(),
                    Text(
                      'Status: ${preset.status}\nType: ${preset.kind.name}\nSort: ${preset.sort.label}',
                    ),
                    if (_import)
                      Text(
                        'Destination: ${route.access.$1.name}\nNew local view: $_reviewedName',
                      )
                    else
                      Text(preset.document),
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _finish(selected, preset, revision),
                      child: Text(_import ? 'Add saved view' : 'Copy preset'),
                    ),
                  ] else if (preset != null && !_busy)
                    const Text('Saved views changed. Preview again.'),
                  if (_notice != null)
                    Semantics(liveRegion: true, child: Text(_notice!)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
