import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/guest_terminal_fixture_text.dart';

/// Reads two fixed samples, only from the standalone debug fixture target.
final class GuestTerminalFixtureView extends StatefulWidget {
  const GuestTerminalFixtureView({super.key});

  @override
  State<GuestTerminalFixtureView> createState() =>
      _GuestTerminalFixtureViewState();
}

enum _Sample {
  unicode('Synthetic terminal sample\r\nReady · Café 日本語 😀'),
  controls('\x1b[32m color label\x07\r\n\u202eDisplayed as text');

  const _Sample(this.bytesAsText);
  final String bytesAsText;
}

class _GuestTerminalFixtureViewState extends State<GuestTerminalFixtureView>
    with WidgetsBindingObserver {
  ModalRoute<Object?>? _route;
  GuestTerminalFixtureText? _reader;
  _Sample? _sample;
  Object _action = Object();
  bool _resumed = false;
  bool _visible = false;

  bool _accepts(Object action) =>
      mounted &&
      identical(action, _action) &&
      _resumed &&
      _visible &&
      _route?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _resumed =
        (binding.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    binding.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _visible =
        ModalRoute.isCurrentOf(context) == true &&
        TickerMode.valuesOf(context).enabled;
    if (!_visible) _drop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed) return;
    setState(() {
      _resumed = resumed;
      if (!resumed) _drop();
    });
  }

  void _showNext(Object action) {
    if (!_accepts(action)) return;
    final sample = _sample == _Sample.unicode
        ? _Sample.controls
        : _Sample.unicode;
    setState(() {
      _drop();
      _reader = _decode(sample);
      if (_reader != null) _sample = sample;
    });
  }

  void _clear(Object action) {
    if (_accepts(action)) setState(_drop);
  }

  void _drop() {
    _action = Object();
    _reader?.close();
    _reader = null;
    _sample = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final action = _action;
    final enabled = _accepts(action);
    final text = _reader?.text;
    final status = text ?? 'No sample loaded';
    return PopScope<void>(
      onPopInvokedWithResult: (popped, _) {
        if (popped && mounted) setState(_drop);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Terminal preview')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text('Synthetic output only. No terminal input.'),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: enabled ? () => _showNext(action) : null,
                        child: Text(
                          text == null
                              ? 'Load terminal sample'
                              : 'Next terminal sample',
                        ),
                      ),
                      if (text != null)
                        OutlinedButton(
                          onPressed: enabled ? () => _clear(action) : null,
                          child: const Text('Clear output'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Semantics(
                    container: true,
                    label: 'Synthetic terminal output',
                    value: status,
                    child: ExcludeSemantics(
                      child: ColoredBox(
                        color: const Color(0xff17212a),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            status,
                            style: const TextStyle(
                              color: Color(0xfff4f7f9),
                              fontFamily: 'monospace',
                            ),
                            overflow: TextOverflow.clip,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

GuestTerminalFixtureText? _decode(_Sample sample) {
  final bytes = utf8.encode(sample.bytesAsText);
  final reader = GuestTerminalFixtureText();
  try {
    // Chunk the fixture irrespective of character and CRLF boundaries.
    for (var start = 0; start < bytes.length; start += 9) {
      if (!reader.add(
        Uint8List.sublistView(bytes, start, min(start + 9, bytes.length)),
      )) {
        return null;
      }
    }
    return reader.finish() ? reader : null;
  } finally {
    bytes.fillRange(0, bytes.length, 0);
  }
}
