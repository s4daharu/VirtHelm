import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/theme.dart';

class _Vault implements CredentialVault {
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;

  @override
  Future<void> store(String id, ApiCredentials credentials) async {}

  @override
  Future<void> remove(String id) async {}
}

const _name = 'Guest with an exceptionally long identity to wrap';

Future<void> _mount(WidgetTester tester, Brightness brightness) async {
  tester.view.physicalSize = const Size(320, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final now = tester.binding.clock.now;
  const profile = ConnectionProfile(
    id: 'watch-detail',
    name: 'Local fixture',
    endpoint: 'https://fixture.invalid',
  );
  final inventory = Inventory.fromResources([
    {'type': 'node', 'node': 'north', 'status': 'online'},
    {
      'type': 'qemu',
      'name': _name,
      'node': 'north',
      'vmid': 102,
      'status': 'running',
      'pool': 'Fixture workloads',
    },
  ], fetchedAt: now());
  final controller =
      AppController(
          repository: ProfileRepository(
            await SharedPreferences.getInstance(),
            _Vault(),
          ),
          inventoryClock: now,
        )
        ..active = profile
        ..inventory = inventory;
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: virthelmTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(2)),
        child: child!,
      ),
      home: GuestPage(
        controller: controller,
        guest: inventory.guests.single,
        profileId: profile.id,
        generation: controller.connectionGeneration,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _headingOf(Finder label) => find.ancestor(
  of: label,
  matching: find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.header == true,
  ),
);

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _reveal(WidgetTester tester, Finder target, Key listKey) async {
  final scroll = find
      .descendant(of: find.byKey(listKey), matching: find.byType(Scrollable))
      .first;
  await tester.scrollUntilVisible(target, 140, scrollable: scroll);
  await tester.pumpAndSettle();
}

void main() {
  for (final appearance in Brightness.values) {
    testWidgets(
      'guest detail presents its full identity on the page: ${appearance.name}',
      (tester) async {
        await _mount(tester, appearance);
        final identity = find.byKey(const Key('guest-overview-identity'));
        final name = find.descendant(of: identity, matching: find.text(_name));
        expect(_headingOf(name), findsOneWidget);
        expect(tester.widget<Text>(name).maxLines, isNull);
        expect(tester.widget(identity), isNot(isA<Card>()));
        expect(
          find.ancestor(of: name, matching: find.byType(Card)),
          findsNothing,
        );
        expect(
          find.descendant(
            of: identity,
            matching: find.textContaining('QEMU • VMID 102'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: identity, matching: find.text('running')),
          findsOneWidget,
        );
        final observation = find.text('Live inventory');
        await _reveal(tester, observation, const Key('guest-overview-list'));
        expect(observation.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const Key('guest-sections-menu')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'recovery chapters have visible headings and keep unavailable operations guarded',
    (tester) async {
      await _mount(tester, Brightness.dark);
      await _tap(tester, const Key('guest-sections-menu'));
      await _tap(tester, const ValueKey('guest-section-5'));
      final snapshotHeading = find.text('Guest snapshots');
      expect(snapshotHeading.hitTestable(), findsOneWidget);
      expect(_headingOf(snapshotHeading), findsOneWidget);
      final load = find.byKey(const Key('guest-load-snapshots'));
      await _reveal(tester, load, const Key('guest-recovery-list'));
      expect(tester.widget<FilledButton>(load).onPressed, isNull);
      await _tap(tester, const Key('guest-recovery-sections'));
      await _tap(tester, const ValueKey('guest-recovery-evidence'));
      final evidence = find.byKey(
        const Key('guest-backup-validation-confidence'),
      );
      expect(evidence, findsOneWidget);
      expect(tester.widget(evidence), isNot(isA<Card>()));
      expect(
        _headingOf(find.text('Backup validation confidence')),
        findsOneWidget,
      );
      expect(find.text('Plan restore'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
