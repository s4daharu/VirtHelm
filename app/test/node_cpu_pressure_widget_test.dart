import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/node_page.dart';
import 'package:virthelm/ui/theme.dart';

const _profile = ConnectionProfile(
  id: 'node-fixture',
  name: 'Synthetic node',
  endpoint: 'https://node-fixture.invalid',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!read-only',
  secret: 'synthetic',
);

final _review = find.byKey(const Key('open-node-cpu-pressure'));
const _reportTitle = 'High CPU readings';
const _expired = 'CPU review expired';

final class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;
  @override
  Future<void> store(String id, ApiCredentials value) async {}
  @override
  Future<void> remove(String id) async {}
}

final class _Gateway implements PveGateway {
  _Gateway({required this.ambiguous});

  final bool ambiguous;
  final calls = <String>[];
  bool rejectInventory = false;
  Completer<NodeMetricSeries>? pending;
  final hour = NodeMetricSeries(points: _points());

  static List<NodeMetricPoint> _points() {
    final sec = DateTime.now().millisecondsSinceEpoch ~/ 60000 * 60 - 10 * 60;
    return [
      for (final (i, cpu) in [0.85, 0.9, 0.95, 0.0, 0.92].indexed)
        NodeMetricPoint(
          timestamp: DateTime.fromMillisecondsSinceEpoch(
            (sec + i * 60) * 1000,
            isUtc: true,
          ),
          cpuFraction: cpu,
        ),
    ];
  }

  @override
  Future<String> version() async {
    calls.add('version');
    return '9.2.0';
  }

  @override
  Future<Inventory> inventory() async {
    calls.add('inventory');
    if (rejectInventory) {
      throw const PveFailure('fixture auth rejected', status: 401);
    }
    return Inventory.fromResources([
      {'type': 'node', 'node': 'pve-a', 'status': 'online'},
      if (ambiguous) {'type': 'node', 'node': 'PVE-A ', 'status': 'online'},
    ]);
  }

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async {
    calls.add('storage');
    return ReadCollection(values: const []);
  }

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async {
    calls.add('tasks');
    return ReadCollection(values: const []);
  }

  @override
  Future<NodeMetricSeries> nodeMetrics(
    String node,
    NodeMetricTimeframe timeframe,
  ) async {
    calls.add('metrics:$node:${timeframe.apiValue}');
    final wait = pending;
    return wait == null ? hour : await wait.future;
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected network call ${invocation.memberName}');
}

typedef _Fixture = ({
  AppController controller,
  _Gateway gateway,
  GlobalKey<NavigatorState> navigator,
});

void _nodeTest(
  String name,
  Future<void> Function(WidgetTester, _Fixture) exercise, {
  bool compact = false,
  bool ambiguous = false,
}) {
  testWidgets(name, (tester) async {
    if (compact) {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
    }
    SharedPreferences.setMockInitialValues({});
    final repository = ProfileRepository(
      await SharedPreferences.getInstance(),
      _Vault(),
    );
    await repository.save(_profile, _credentials);
    await repository.setActive(_profile.id);
    final gateway = _Gateway(ambiguous: ambiguous);
    final controller = AppController(
      repository: repository,
      gatewayFactory: (_, _) => gateway,
    );
    final navigator = GlobalKey<NavigatorState>();
    try {
      await controller.initialize();
      final node = controller.inventory!.nodes.firstWhere(
        (node) => node.name == 'pve-a',
      );
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: virthelmTheme(compact ? Brightness.dark : Brightness.light),
          builder: compact
              ? (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(2)),
                  child: child!,
                )
              : null,
          home: NodePage(
            controller: controller,
            node: node,
            profileId: _profile.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      if (compact) {
        await tester.tap(find.byKey(const Key('node-section-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('node-section-1')));
      } else {
        await tester.tap(find.byKey(const Key('node-metrics-tab')));
      }
      await tester.pumpAndSettle();
      await exercise(tester, (
        controller: controller,
        gateway: gateway,
        navigator: navigator,
      ));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      if (compact) tester.view.reset();
    }
  });
}

Finder _scroll(String key) => find
    .descendant(of: find.byKey(Key(key)), matching: find.byType(Scrollable))
    .first;

Future<void> _show(
  WidgetTester tester,
  Finder target,
  String scrollKey, {
  double step = 120,
}) async {
  await tester.scrollUntilVisible(
    target.hitTestable(),
    step,
    scrollable: _scroll(scrollKey),
  );
  await tester.pumpAndSettle();
}

Future<void> _load(WidgetTester tester) async {
  final load = find.text('Load history');
  await _show(tester, load, 'node-metrics-list');
  await tester.tap(load);
  await tester.pumpAndSettle();
}

Future<void> _openReview(WidgetTester tester) async {
  expect(_review, findsOneWidget);
  await _show(tester, _review, 'node-metrics-list');
  await tester.tap(_review);
  await tester.pumpAndSettle();
  expect(find.text(_reportTitle), findsOneWidget);
}

void main() {
  _nodeTest(
    'opens a bounded CPU review from loaded Node Metrics at 200% text',
    (tester, app) async {
      expect(_review, findsNothing);
      final before = app.gateway.calls.length;
      await _load(tester);
      expect(app.gateway.calls.skip(before), ['metrics:pve-a:hour']);
      await _openReview(tester);
      expect(find.textContaining('85%').hitTestable(), findsOneWidget);
      await _show(
        tester,
        find.text('3 consecutive high readings'),
        'node-cpu-pressure-scroll',
      );
      expect(
        find.text('3 consecutive high readings').hitTestable(),
        findsOneWidget,
      );
      expect(app.gateway.calls.skip(before), ['metrics:pve-a:hour']);
      expect(tester.takeException(), isNull);
    },
    compact: true,
  );

  _nodeTest(
    'a pending reload and a changed timeframe reject old review intent',
    (tester, app) async {
      await _load(tester);
      final stale = tester.widget<OutlinedButton>(_review).onPressed!;
      final pending = Completer<NodeMetricSeries>();
      app.gateway.pending = pending;
      final refresh = find.text('Refresh history');
      await _show(tester, refresh, 'node-metrics-list');
      await tester.tap(refresh);
      await tester.pump();
      stale();
      await tester.pump();
      expect(find.text(_reportTitle), findsNothing);
      expect(_review, findsNothing);
      pending.complete(app.gateway.hour);
      await tester.pumpAndSettle();
      stale();
      await tester.pumpAndSettle();
      expect(find.text(_reportTitle), findsNothing);
      final recent = tester.widget<OutlinedButton>(_review).onPressed!;
      final day = find.widgetWithText(ChoiceChip, '24 hours');
      await _show(tester, day, 'node-metrics-list', step: -120);
      expect(day.hitTestable(), findsOneWidget);
      await tester.tap(day);
      await tester.pumpAndSettle();
      recent();
      await tester.pumpAndSettle();
      expect(_review, findsNothing);
      expect(find.text(_reportTitle), findsNothing);
      expect(app.gateway.calls.where((call) => call.startsWith('metrics')), [
        'metrics:pve-a:hour',
        'metrics:pve-a:hour',
      ]);
    },
  );

  _nodeTest('a delayed load cannot bind CPU review to replacement inventory', (
    tester,
    app,
  ) async {
    final pending = Completer<NodeMetricSeries>();
    app.gateway.pending = pending;
    final load = find.text('Load history');
    await _show(tester, load, 'node-metrics-list');
    await tester.tap(load);
    await tester.pump();
    await app.controller.refresh();
    pending.complete(app.gateway.hour);
    await tester.pumpAndSettle();
    // Existing chart behavior is unchanged; only the new derived view is held.
    expect(find.text('Refresh history'), findsOneWidget);
    expect(_review, findsNothing);
    expect(app.gateway.calls.where((call) => call.startsWith('metrics')), [
      'metrics:pve-a:hour',
    ]);
  });

  _nodeTest('a same-frame cover permanently retires the opened CPU report', (
    tester,
    app,
  ) async {
    await _load(tester);
    await _openReview(tester);
    final nav = app.navigator.currentState!;
    nav.push<void>(
      MaterialPageRoute<void>(builder: (_) => const Text('Overlay')),
    );
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text(_expired), findsOneWidget);
    expect(find.text('3 consecutive high readings'), findsNothing);
  });

  for (final loss in [
    'replacement',
    'foreground',
    'network',
    'auth',
    'generation',
  ]) {
    _nodeTest('the CPU report expires on $loss', (tester, app) async {
      await _load(tester);
      await _openReview(tester);
      switch (loss) {
        case 'replacement':
          await app.controller.refresh();
        case 'foreground':
          app.controller.setForeground(false);
          app.controller.setForeground(true);
        case 'network':
          app.controller.setDeviceNetworkState(DeviceNetworkState.unavailable);
        case 'auth':
          app.gateway.rejectInventory = true;
          await app.controller.refresh();
        case 'generation':
          await app.controller.activate(_profile);
      }
      await tester.pumpAndSettle();
      expect(find.text(_expired), findsOneWidget);
      expect(find.textContaining('consecutive high readings'), findsNothing);
      expect(app.gateway.calls.where((call) => call.startsWith('metrics')), [
        'metrics:pve-a:hour',
      ]);
    });
  }

  _nodeTest(
    'a roster spelling alias withholds review without fetching again',
    (tester, app) async {
      await _load(tester);
      expect(_review, findsNothing);
      expect(app.gateway.calls.where((call) => call.startsWith('metrics')), [
        'metrics:pve-a:hour',
      ]);
    },
    ambiguous: true,
  );
}
