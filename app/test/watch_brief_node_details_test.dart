import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/node_clock.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/node_page.dart';
import 'package:virthelm/ui/theme.dart';

const _node = Node(
  name: 'synthetic-node-with-long-observatory-name-42',
  status: 'online',
  cpu: 0.25,
  mem: 1073741824,
  maxMem: 68719476736,
  uptime: 928001,
);

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;

  @override
  Future<void> store(String id, ApiCredentials credentials) async {}

  @override
  Future<void> remove(String id) async {}
}

class _Controller extends AppController {
  _Controller(ProfileRepository repository) : super(repository: repository);

  final _configuration = Object();
  final reads = <String>[];
  bool clockAvailable = true;

  @override
  NodeObservationScope? nodeClockScope(String node) =>
      !clockAvailable || node != _node.name
      ? null
      : (
          session: (
            profileId: 'test',
            generation: connectionGeneration,
            networkEpoch: 0,
            authEpoch: 0,
            configuration: _configuration,
          ),
          observation: inventory!,
          node: node,
          foregroundEpoch: 0,
        );

  @override
  Future<NodeClock?> inspectNodeClock(NodeObservationScope scope) async {
    reads.add(scope.node);
    return NodeClock.fromApi({
      'time': 1760000000,
      'localtime': 1760019800,
      'timezone': 'Asia/Kolkata',
    });
  }
}

void main() {
  for (final (brightness, canvas, link) in [
    (Brightness.light, const Color(0xfffbf9f6), const Color(0xff3c5268)),
    (Brightness.dark, const Color(0xff151619), const Color(0xffb6c8db)),
  ]) {
    testWidgets('Watch Brief node detail is readable in ${brightness.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final repository = ProfileRepository(
        await SharedPreferences.getInstance(),
        _Vault(),
      );
      final controller = _Controller(repository)
        ..active = const ConnectionProfile(
          id: 'test',
          name: 'Synthetic',
          endpoint: 'https://fixture.invalid',
        )
        ..inventory = Inventory(
          nodes: const [_node],
          guests: const [],
          fetchedAt: DateTime.now(),
        );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: NodePage(
            controller: controller,
            node: _node,
            profileId: 'test',
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final overview = find.byKey(const Key('node-overview-list'));
      final hero = find.byKey(const Key('watch-node-masthead'));
      expect(hero, findsOneWidget);
      expect(
        Theme.of(tester.element(overview)).scaffoldBackgroundColor,
        canvas,
      );
      expect(
        Theme.of(
          tester.element(overview),
        ).extension<VirtHelmStatusColors>()!.positive,
        link,
      );
      expect(
        find.descendant(of: hero, matching: find.text(_node.name)),
        findsOneWidget,
      );
      expect(controller.reads, isEmpty);
      expect(tester.takeException(), isNull);

      final overviewScroll = find.descendant(
        of: overview,
        matching: find.byType(Scrollable),
      );
      final processor = find.text(formatPercent(_node.cpu));
      await tester.scrollUntilVisible(
        processor,
        120,
        scrollable: overviewScroll,
      );
      expect(processor, findsOneWidget);
      final ram = find.text(
        '${formatBytes(_node.mem)} / ${formatBytes(_node.maxMem)}',
      );
      await tester.scrollUntilVisible(ram, 120, scrollable: overviewScroll);
      expect(ram, findsOneWidget);

      final inspect = find.byKey(const Key('node-inspect-shortcut'));
      await tester.scrollUntilVisible(inspect, 125, scrollable: overviewScroll);
      await tester.ensureVisible(inspect);
      await tester.tap(inspect);
      await tester.pumpAndSettle();
      final clock = find.byKey(const ValueKey('open-node-clock'));
      expect(clock.hitTestable(), findsOneWidget);
      expect(controller.reads, isEmpty);
      await tester.tap(clock);
      await tester.pumpAndSettle();
      expect(controller.reads, [_node.name]);
      final leaf = find.byKey(const Key('watch-node-leaf-masthead'));
      expect(leaf, findsOneWidget);
      expect(Theme.of(tester.element(leaf)).scaffoldBackgroundColor, canvas);
      expect(
        find.descendant(of: leaf, matching: find.text(_node.name)),
        findsOneWidget,
      );
      final fact = find.text('UTC+05:30');
      await tester.scrollUntilVisible(
        fact,
        120,
        scrollable: find.byType(Scrollable).last,
      );
      expect(fact, findsOneWidget);
      expect(tester.takeException(), isNull);

      controller.clockAvailable = false;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(fact, findsNothing);
      expect(leaf, findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(clock, findsNothing);
      expect(controller.reads, [_node.name]);
      expect(tester.takeException(), isNull);
    });
  }
}
