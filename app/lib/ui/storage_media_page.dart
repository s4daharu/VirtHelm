import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/storage_media.dart';
import 'components.dart';

class StorageMediaPage extends StatefulWidget {
  const StorageMediaPage({
    super.key,
    required this.controller,
    required this.scope,
  });

  final AppController controller;
  final StorageMediaScope scope;

  @override
  State<StorageMediaPage> createState() => _StorageMediaPageState();
}

class _StorageMediaPageState extends State<StorageMediaPage> {
  StorageMediaKind? _selection;
  StorageMedia? _media;
  String? _error;
  bool _loading = false;
  bool _expired = false;
  final _pending = <StorageMediaKind>{};

  bool get _current =>
      !_expired &&
      widget.controller.storageMediaScope(
            widget.scope.storage.node,
            widget.scope.storage.id,
          ) ==
          widget.scope;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_checkScope);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkScope);
    super.dispose();
  }

  void _clearResult() {
    _media = null;
    _error = null;
  }

  void _checkScope() {
    if (_expired || _current) return;
    setState(() {
      _expired = true;
      _loading = false;
      _clearResult();
    });
  }

  Future<void> _read(StorageMediaKind kind) async {
    if (!_current || !_pending.add(kind)) return;
    setState(() {
      _selection = kind;
      _loading = true;
      _clearResult();
    });
    StorageMedia? media;
    String? error;
    try {
      media = await widget.controller.inspectStorageMedia(widget.scope, kind);
      if (media == null) error = 'No current result.';
    } on PveFailure catch (failure) {
      error = failure.status == 403
          ? 'Permission denied for this storage.'
          : 'Could not read media from this storage.';
    } catch (_) {
      error = 'Could not read media from this storage.';
    }
    if (!mounted || !_current) return;
    setState(() {
      _pending.remove(kind);
      if (_selection != kind) return;
      _media = media;
      _error = error;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final selection = _selection;
    final current = _current;
    final media = current ? _media : null;
    final count = media?.files.length ?? 0;
    final partial = media?.partial ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Installer media',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Reload installer media',
            onPressed: current && !_loading && selection != null
                ? () => unawaited(_read(selection))
                : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!current)
                      const MessageCard(
                        text:
                            'This storage is no longer current. Reopen Installer media from its overview.',
                      )
                    else ...[
                      Text(
                        '${widget.scope.storage.id} · ${widget.scope.storage.node}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final kind in StorageMediaKind.values)
                            if (widget.scope.storage.contentTypes.contains(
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
                                        if (selected) unawaited(_read(kind));
                                      },
                              ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_loading)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Reading installer media',
                        )
                      else if (_error case final message?)
                        MessageCard(text: message)
                      else if (selection != null) ...[
                        if (count == 0)
                          MessageCard(
                            text: partial
                                ? 'No readable entries.'
                                : 'No media of this type returned.',
                          ),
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
            if (count > 0)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.builder(
                  itemCount: count,
                  itemBuilder: (context, index) {
                    final file = media!.files[index];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              file.name,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              'Size: ${file.sizeBytes == null ? 'Not reported' : formatBytes(file.sizeBytes)}',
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
