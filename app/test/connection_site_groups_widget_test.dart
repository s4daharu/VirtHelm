import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/connections_page.dart';
import 'package:virthelm/ui/connection_switcher_page.dart';

class _NoVault implements CredentialVault {
  int calls = 0;
  @override
  Future<void> store(String id, ApiCredentials credentials) async {
    calls++;
  }

  @override
  Future<ApiCredentials?> retrieve(String id) async {
    calls++;
    return null;
  }

  @override
  Future<void> remove(String id) async {
    calls++;
  }
}

const _one = ConnectionProfile(
  id: 'one',
  name: 'Atlas',
  endpoint: 'https://one.example:8006',
);
const _two = ConnectionProfile(
  id: 'two',
  name: 'Atlas',
  endpoint: 'https://two.example:8006',
);
void main() {
  testWidgets(
    'open editor is retired after source owner replacement even if it switches back',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'profile_metadata_v1': jsonEncode([_one.toJson(), _two.toJson()]),
      });
      final vault = _NoVault(),
          repo = ProfileRepository(
            await SharedPreferences.getInstance(),
            vault,
          );
      final a = AppController(repository: repo)..profiles = repo.readProfiles();
      final b = AppController(repository: repo)..profiles = repo.readProfiles();
      final owner = ValueNotifier<AppController>(a);
      addTearDown(owner.dispose);
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder(
            valueListenable: owner,
            builder: (context, controller, _) =>
                ConnectionsPage(controller: controller),
          ),
        ),
      );
      final open = find.byKey(const ValueKey('connection-actions-one'));
      await tester.tap(open);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit site group'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('site-group-input')),
        'Stale',
      );
      owner.value = b;
      await tester.pump();
      owner.value = a;
      await tester.pump();
      await tester.tap(find.text('Save group'));
      await tester.pumpAndSettle();
      expect(repo.connectionSites.groupOf(_one), isNull);
      expect(vault.calls, 0);
    },
  );
  testWidgets(
    'manager assigns site offline then quick switch filters without activating',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'profile_metadata_v1': jsonEncode([_one.toJson(), _two.toJson()]),
      });
      final vault = _NoVault();
      final repo = ProfileRepository(
        await SharedPreferences.getInstance(),
        vault,
      );
      final c = AppController(repository: repo)..profiles = repo.readProfiles();
      addTearDown(c.dispose);
      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Widget app(Widget home) => MaterialApp(
        home: home,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(app(ConnectionsPage(controller: c)));
      await tap(find.byKey(const ValueKey('connection-actions-one')));
      expect(find.text('Edit site group'), findsOneWidget);
      await tap(find.text('Edit site group'));
      await tester.enterText(
        find.byKey(const Key('site-group-input')),
        'North campus',
      );
      await tap(find.text('Save group'));
      expect(find.text('Site: North campus'), findsOneWidget);
      await tap(find.byKey(const Key('site-group-filter')));
      await tap(find.text('Site: North campus').last);
      expect(find.byKey(const ValueKey('connection-card-one')), findsOneWidget);
      expect(find.byKey(const ValueKey('connection-card-two')), findsNothing);
      await tester.pumpWidget(app(ConnectionSwitcherPage(controller: c)));
      await tester.pumpAndSettle();
      await tap(find.byKey(const Key('site-group-filter')));
      await tap(find.text('Ungrouped').last);
      expect(find.byKey(const ValueKey('switcher-profile-one')), findsNothing);
      final target = find.byKey(const ValueKey('switcher-profile-two'));
      await tester.scrollUntilVisible(
        target,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(target, findsOneWidget);
      expect(c.active, isNull);
      expect(vault.calls, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
