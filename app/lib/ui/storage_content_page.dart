import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/app_lock.dart';
import '../core/models.dart';
import '../core/storage_content.dart';
import '../core/storage_volume_match.dart';
import 'app_lock_screen.dart';
import 'backup_ledger_row.dart';
import 'components.dart';
import 'storage_volume_match_view.dart';

typedef StorageVolumeOrigin = ({
  TabController tabs,
  ValueListenable<Object> owner,
  Object stamp,
});

/// Covers invalidate a pairing even when pushed and popped in one frame.
final class StorageVolumeRoute extends MaterialPageRoute<void> {
  StorageVolumeRoute({required super.builder});
  VoidCallback? _onCover;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null) _onCover?.call();
    super.didChangeNext(nextRoute);
  }
}

class StorageContentPage extends StatefulWidget {
  const StorageContentPage({
    super.key,
    required this.controller,
    required this.scope,
    this.installer = true,
    this.volumeOrigin,
  });

  final AppController controller;
  final StorageContentScope scope;
  final bool installer;
  final StorageVolumeOrigin? volumeOrigin;

  @override
  State<StorageContentPage> createState() => _StorageContentPageState();
}

class _StorageContentPageState extends State<StorageContentPage> {
  StorageContentKind? _selection;
  StorageContent? _media;
  String? _error;
  bool _loading = false;
  bool _expired = false;
  final _pending = <StorageContentKind>{};
  final _filter = TextEditingController();

  StorageVolumeRoute? _volumeRoute;
  AppLockController? _lock;
  Timer? _volumeExpiry;
  StorageVolumeMatch? _report;
  DateTime? _checkedAt;
  bool _showReport = false;
  int _reportEpoch = 0;

  bool get _canReview {
    final origin = widget.volumeOrigin;
    return origin != null &&
        identical(origin.owner.value, origin.stamp) &&
        origin.tabs.index == 0 &&
        _volumeRoute?.isCurrent == true &&
        _lock?.accessible != false;
  }

  void _forgetReport() {
    _reportEpoch++;
    _volumeExpiry?.cancel();
    _volumeExpiry = null;
    _report = null;
    _checkedAt = null;
    _showReport = false;
  }

  void _hideReport() {
    _forgetReport();
    // Cover, tab and owner changes may arrive during Navigator mutation.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _reviewSourceChanged() {
    if (!_canReview) _hideReport();
  }

  bool _reviewCurrent() {
    final report = _report, last = _checkedAt;
    if (report == null) return false;
    final checked = _canReview
        ? widget.controller.storageVolumeEvidence(widget.scope)
        : null;
    if (checked == null || last == null || checked.at.isBefore(last)) {
      _hideReport();
      return false;
    }
    _checkedAt = checked.at;
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.volumeOrigin == null) return;
    final route = ModalRoute.of(context);
    final volume = route is StorageVolumeRoute ? route : null;
    if (!identical(_volumeRoute, volume)) {
      _volumeRoute?._onCover = null;
      _forgetReport();
      _volumeRoute = volume;
      volume?._onCover = _hideReport;
    }
    final lock = AppLockScope.maybeOf(context);
    if (!identical(lock, _lock)) {
      _lock?.removeListener(_reviewSourceChanged);
      _forgetReport();
      _lock = lock;
      lock?.addListener(_reviewSourceChanged);
    }
  }

  @override
  void didUpdateWidget(covariant StorageContentPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_checkScope);
      widget.controller.addListener(_checkScope);
    }
    if (oldWidget.volumeOrigin != widget.volumeOrigin) {
      _listenOrigin(oldWidget.volumeOrigin, listen: false);
      _listenOrigin(widget.volumeOrigin, listen: true);
    }
    if (!identical(oldWidget.controller, widget.controller) ||
        oldWidget.scope != widget.scope ||
        oldWidget.volumeOrigin != widget.volumeOrigin) {
      _forgetReport();
    }
  }

  void _listenOrigin(StorageVolumeOrigin? origin, {required bool listen}) {
    if (listen) {
      origin?.owner.addListener(_reviewSourceChanged);
      origin?.tabs.addListener(_reviewSourceChanged);
    } else {
      origin?.owner.removeListener(_reviewSourceChanged);
      origin?.tabs.removeListener(_reviewSourceChanged);
    }
  }

  String get _title => widget.installer ? 'Installer media' : 'Guest volumes';

  bool get _current =>
      !_expired &&
      widget.controller.storageContentScope(
            widget.scope.storage.node,
            widget.scope.storage.id,
            installer: widget.installer,
          ) ==
          widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
    _listenOrigin(widget.volumeOrigin, listen: true);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkScope);
    _listenOrigin(widget.volumeOrigin, listen: false);
    _lock?.removeListener(_reviewSourceChanged);
    _volumeRoute?._onCover = null;
    _forgetReport();
    _filter.dispose();
    super.dispose();
  }

  void _clearResult() {
    _media = null;
    _error = null;
    _filter.clear();
  }

  void _checkScope() {
    if (_expired) return;
    if (_current) {
      _reviewCurrent();
      return;
    }
    setState(() {
      _expired = true;
      _forgetReport();
      _loading = false;
      _clearResult();
    });
  }

  Future<void> _read(StorageContentKind kind) async {
    if (!_current || !_pending.add(kind)) return;
    setState(() {
      _selection = kind;
      _forgetReport();
      _loading = true;
      _clearResult();
    });
    final epoch = _reportEpoch;
    final controller = widget.controller, scope = widget.scope;
    final start = !kind.installer && _canReview
        ? controller.storageVolumeEvidence(scope)?.at
        : null;
    StorageContent? media;
    String? error;
    try {
      media = await controller.inspectStorageContent(scope, kind);
      if (media == null) error = 'No current result.';
    } on PveFailure catch (failure) {
      error = failure.status == 403
          ? 'Permission denied for this storage.'
          : 'Could not read this storage content.';
    } catch (_) {
      error = 'Could not read this storage content.';
    }
    if (!mounted ||
        !_current ||
        !identical(controller, widget.controller) ||
        scope != widget.scope) {
      return;
    }
    setState(() {
      _pending.remove(kind);
      if (_selection != kind) return;
      _media = media;
      _error = error;
      _loading = false;
      if (start != null &&
          media != null &&
          media.reportedGuestIds.isNotEmpty &&
          epoch == _reportEpoch &&
          _canReview) {
        final receipt = controller.storageVolumeEvidence(scope);
        if (receipt != null && !receipt.at.isBefore(start)) {
          _report = StorageVolumeMatch.evaluate(
            volumeList: media,
            inventory: scope.node.observation,
            storage: scope.storage.id,
            node: scope.storage.node,
            kind: kind,
            volumeReadAt: receipt.at,
          );
          if (_report != null) {
            _checkedAt = receipt.at;
            _volumeExpiry = Timer(receipt.remaining, _hideReport);
          }
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final selection = _selection;
    final current = _current;
    final media = current ? _media : null;
    final entries = media?.entries ?? const <StorageContentEntry>[];
    final query = _filter.text.trim().toLowerCase();
    final matches = query.isEmpty
        ? entries
        : entries
              .where((entry) => entry.name.toLowerCase().contains(query))
              .toList();
    final partial = media?.partial ?? false;
    final report = current && _reviewCurrent() ? _report : null;
    final epoch = _reportEpoch;
    void request(StorageContentKind kind) {
      if (!mounted ||
          (!widget.installer && (_reportEpoch != epoch || !_canReview))) {
        return;
      }
      unawaited(_read(kind));
    }

    void showReview(bool show) {
      if (!mounted ||
          _reportEpoch != epoch ||
          report == null ||
          !identical(_report, report) ||
          !_reviewCurrent()) {
        return;
      }
      setState(() {
        _reportEpoch++;
        _showReport = show;
      });
    }

    if (report != null && _showReport) {
      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) showReview(false);
        },
        child: StorageVolumeMatchView(
          report: report,
          storage: widget.scope.storage,
          close: () => showReview(false),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Reload ${_title.toLowerCase()}',
            onPressed: current && !_loading && selection != null
                ? () => request(selection)
                : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: CustomScrollView(
          key: const Key('storage-content-list'),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!current)
                      MessageCard(
                        text:
                            'This storage is no longer current. Reopen $_title from its overview.',
                      )
                    else ...[
                      BackupBriefLead(
                        icon: widget.installer
                            ? Icons.folder_open_outlined
                            : Icons.storage_outlined,
                        eyebrow: 'STORAGE / CATALOG',
                        title: _title,
                        description:
                            '${widget.scope.storage.id} · ${widget.scope.storage.node}',
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final kind in StorageContentKind.values)
                            if (kind.installer == widget.installer &&
                                widget.scope.storage.contentTypes.contains(
                                  kind.content,
                                ))
                              ChoiceChip(
                                label: Text(kind.label),
                                selected: selection == kind,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.padded,
                                onSelected: _pending.contains(kind)
                                    ? null
                                    : (selected) {
                                        if (selected) request(kind);
                                      },
                              ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_loading)
                        LinearProgressIndicator(
                          semanticsLabel: 'Reading ${_title.toLowerCase()}',
                        )
                      else if (_error case final message?)
                        MessageCard(text: message)
                      else if (media?.overLimit == true)
                        const MessageCard(
                          text:
                              'Too many entries to check for duplicates. No entries shown.',
                        )
                      else if (selection != null) ...[
                        if (report != null)
                          OutlinedButton.icon(
                            key: const Key('match-reported-volume-guest-ids'),
                            onPressed: () => showReview(true),
                            icon: const Icon(Icons.compare_arrows_outlined),
                            label: const Text('Match reported guest IDs'),
                          ),
                        if (entries.length > 1) ...[
                          TextField(
                            key: const Key('storage-content-filter'),
                            controller: _filter,
                            autocorrect: false,
                            enableSuggestions: false,
                            enableIMEPersonalizedLearning: false,
                            maxLength: 160,
                            textInputAction: TextInputAction.search,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Filter loaded names',
                              prefixIcon: const Icon(Icons.search_rounded),
                              counterText: '',
                              suffixIcon: _filter.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear filter',
                                      onPressed: () => setState(_filter.clear),
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (entries.isEmpty)
                          MessageCard(
                            text: partial
                                ? 'No readable entries.'
                                : widget.installer
                                ? 'No media of this type returned.'
                                : 'No visible volumes of this type returned.',
                          ),
                        if (entries.isNotEmpty && matches.isEmpty)
                          const MessageCard(
                            text: 'No matches in loaded results.',
                          ),
                        if (!widget.installer && matches.isNotEmpty)
                          const Text('Reported sizes are not used space.'),
                        if (partial)
                          const Text(
                            'Partial list: some entries were invalid, ambiguous or beyond the display limit.',
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            if (matches.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.builder(
                  itemCount: matches.length,
                  itemBuilder: (context, index) {
                    final file = matches[index];
                    return BackupLedgerRow(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 16,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              file.name,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              '${widget.installer ? 'Size' : 'Reported size'}: ${file.sizeBytes == null ? 'Not reported' : formatBytes(file.sizeBytes)}',
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
