import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/device_connectivity.dart';
import 'package:virthelm/core/home_layout.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/components.dart';
import 'package:virthelm/ui/shell.dart';
import 'package:virthelm/ui/theme.dart';

import 'home_layout_test.dart' show DelayedRepo, NoVault;

class _PostWriteRepo extends ProfileRepository {
  _PostWriteRepo(super.prefs, super.vault);
  final gate = Completer<void>();
  @override
  Future<bool> saveHomeOrder(
    HomePreviewOrder value, {
    required bool Function() authorize,
  }) async {
    final saved = await super.saveHomeOrder(value, authorize: authorize);
    await gate.future;
    return saved;
  }
}

class ObservedHome extends AppController {
  ObservedHome(ProfileRepository repository, this.now)
    : super(
        repository: repository,
        inventoryClock: () => now,
        gatewayFactory: (_, _) => fail('layout must not open a connection'),
      );
  final DateTime now;
  int refreshes = 0;
  @override
  Future<void> refreshManually() async {
    refreshes++;
  }
}

Finder key(String id) => find.byKey(Key(id));

List<String> previews(WidgetTester tester) =>
    (tester.widget<ListView>(key('home-overview-list')).childrenDelegate
            as SliverChildListDelegate)
        .children
        .whereType<SectionHeading>()
        .map((s) => s.title)
        .where({'Nodes', 'Workloads', 'Storage'}.contains)
        .toList();

Future<void> tapVisible(
  WidgetTester t,
  Finder f, {
  required Finder list,
}) async {
  final scroll = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  await t.scrollUntilVisible(
    f.hitTestable(),
    120,
    scrollable: scroll,
    maxScrolls: 80,
  );
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<ObservedHome> mount(
  WidgetTester t, {
  bool offline = false,
  bool holdWrite = false,
  bool holdAcknowledgement = false,
  double scale = 1,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repository = holdAcknowledgement
      ? _PostWriteRepo(prefs, NoVault())
      : holdWrite
      ? DelayedRepo(prefs, NoVault())
      : ProfileRepository(prefs, NoVault());
  final now = DateTime.utc(2026, 12, 1);
  final c = ObservedHome(repository, now)
    ..active = const ConnectionProfile(
      id: 'fixture',
      name: 'North Lab',
      endpoint: 'https://fixture.invalid',
    )
    ..inventory = Inventory(
      nodes: const [Node(name: 'node', status: 'online')],
      guests: const [],
      fetchedAt: now.subtract(const Duration(days: 1)),
    )
    ..storageMessage = 'Storage permission not confirmed.';
  if (offline) c.setDeviceNetworkState(DeviceNetworkState.unavailable);
  addTearDown(c.dispose);
  t.view.physicalSize = Size(scale == 1 ? 412 : 320, 850);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      theme: virthelmTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: AnimatedBuilder(
        animation: c,
        builder: (_, _) => ShellPage(controller: c),
      ),
    ),
  );
  await t.pumpAndSettle();
  return c;
}

void main() {
  testWidgets(
    'a saved layout that finishes behind another route cannot dismiss that route',
    (t) async {
      final c = await mount(t, holdAcknowledgement: true);
      final editor = key('home-layout-editor-list');
      await tapVisible(
        t,
        key('customize-home'),
        list: key('home-overview-list'),
      );
      await tapVisible(t, find.byTooltip('Move Storage up'), list: editor);
      await tapVisible(t, find.text('Save order'), list: editor);
      final nav = Navigator.of(t.element(editor));
      unawaited(
        nav.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Other route')),
          ),
        ),
      );
      await t.pumpAndSettle();
      (c.repository as _PostWriteRepo).gate.complete();
      await t.pumpAndSettle();
      expect(find.text('Other route'), findsOneWidget);
      nav.pop();
      await t.pumpAndSettle();
      expect(find.text('Order saved.'), findsOneWidget);
      await tapVisible(t, find.text('Close'), list: editor);
      expect(previews(t), ['Nodes', 'Storage', 'Workloads']);
      expect(c.refreshes, 0);
    },
  );
  for (final leave in [false, true]) {
    testWidgets(
      'unconfirmed save never changes Home or silently dismisses another page: leave=$leave',
      (t) async {
        final c = await mount(t, holdWrite: true);
        final repo = c.repository as DelayedRepo;
        final editor = key('home-layout-editor-list');
        await tapVisible(
          t,
          key('customize-home'),
          list: key('home-overview-list'),
        );
        await tapVisible(t, find.byTooltip('Move Storage up'), list: editor);
        await tapVisible(t, find.text('Save order'), list: editor);
        if (leave) {
          await t.pageBack();
          await t.pumpAndSettle();
        } else {
          repo.fail = true;
        }
        repo.gate.complete();
        await t.pumpAndSettle();
        if (!leave) {
          expect(find.textContaining('wasn’t confirmed'), findsOneWidget);
          await tapVisible(t, find.text('Cancel'), list: editor);
        }
        expect(previews(t), ['Nodes', 'Workloads', 'Storage']);
        expect(
          (await SharedPreferences.getInstance()).containsKey(
            'ui_home_preview_order_v1',
          ),
          false,
        );
        expect(c.refreshes, 0);
      },
    );
  }
  for (final scale in [1.0, 2.0]) {
    testWidgets('preview, cancel and save from actual Home at scale $scale', (
      t,
    ) async {
      final c = await mount(t, scale: scale, offline: scale == 2);
      final home = key('home-overview-list'),
          editor = key('home-layout-editor-list');
      expect(previews(t), ['Nodes', 'Workloads', 'Storage']);
      await tapVisible(t, key('customize-home'), list: home);
      expect(find.textContaining('all connections'), findsOneWidget);
      await tapVisible(t, find.byTooltip('Move Storage up'), list: editor);
      expect(previewsBehind(t), ['Nodes', 'Workloads', 'Storage']);
      await tapVisible(t, find.text('Cancel'), list: editor);
      expect(previews(t), ['Nodes', 'Workloads', 'Storage']);
      await t.ensureVisible(key('customize-home'));
      await t.tap(key('customize-home'));
      await t.pumpAndSettle();
      await tapVisible(t, find.byTooltip('Move Storage up'), list: editor);
      await tapVisible(t, find.text('Save order'), list: editor);
      expect(previews(t), ['Nodes', 'Storage', 'Workloads']);
      if (scale == 2) expect(key('device-network-unavailable'), findsOneWidget);
      final children =
          (t.widget<ListView>(home).childrenDelegate as SliverChildListDelegate)
              .children;
      final warning = children.indexWhere(
        (w) =>
            w is MessageCard && w.text == 'Storage permission not confirmed.',
      );
      expect(warning, greaterThanOrEqualTo(0));
      expect(
        warning,
        lessThan(
          children.indexWhere((w) => w is SectionHeading && w.title == 'Nodes'),
        ),
      );
      await t.ensureVisible(key('customize-home'));
      await t.tap(key('customize-home'));
      await t.pumpAndSettle();
      await tapVisible(t, find.text('Reset to default'), list: editor);
      await tapVisible(t, find.text('Save order'), list: editor);
      expect(previews(t), ['Nodes', 'Workloads', 'Storage']);
      expect(c.refreshes, 0);
      expect(t.takeException(), isNull);
    });
  }
}

List<String> previewsBehind(WidgetTester t) =>
    (t
                .widget<ListView>(
                  find.byKey(
                    const Key('home-overview-list'),
                    skipOffstage: false,
                  ),
                )
                .childrenDelegate
            as SliverChildListDelegate)
        .children
        .whereType<SectionHeading>()
        .map((s) => s.title)
        .where({'Nodes', 'Workloads', 'Storage'}.contains)
        .toList();
