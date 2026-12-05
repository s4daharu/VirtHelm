import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/connection_switcher_page.dart';
import 'package:virthelm/ui/shell.dart';

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

class _Controller extends AppController {
  _Controller(ProfileRepository repository) : super(repository: repository);
  final selections = <ConnectionProfile>[];

  @override
  Future<void> activate(
    ConnectionProfile profile, {
    String? knownServerVersion,
  }) async {
    selections.add(profile);
    active = profile;
    notifyListeners();
  }
}

class _OnChoicePop extends NavigatorObserver {
  _OnChoicePop(this.onChoice);
  final VoidCallback onChoice;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is MaterialPageRoute<ConnectionChoice>) onChoice();
    super.didPop(route, previousRoute);
  }
}

const _primary = ConnectionProfile(
  id: 'primary',
  name: 'Atlas',
  endpoint: 'https://first.example:8006',
);
const _secondary = ConnectionProfile(
  id: 'secondary',
  name: 'Atlas',
  endpoint: 'https://second.example:8443',
  allowInvalidCertificates: true,
);

Future<_Controller> _controller() async {
  SharedPreferences.setMockInitialValues({});
  final controller =
      _Controller(
          ProfileRepository(await SharedPreferences.getInstance(), _Vault()),
        )
        ..profiles = [_secondary, _primary]
        ..active = _primary;
  addTearDown(controller.dispose);
  return controller;
}

void main() {
  testWidgets('same-name connections show exact endpoints at 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _controller();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: AnimatedBuilder(
          animation: controller,
          builder: (_, _) => ShellPage(controller: controller),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Switch connection'));
    await tester.pumpAndSettle();
    final active = find.byKey(const Key('switcher-active-profile'));
    expect(
      find.descendant(of: active, matching: find.text(_primary.endpoint)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: active, matching: find.text('Use connection')),
      findsNothing,
    );
    final list = find.byKey(const Key('connection-switcher-list'));
    final scroll = find
        .descendant(of: list, matching: find.byType(Scrollable))
        .first;
    final search = find.byKey(const Key('connection-switcher-search'));
    await tester.scrollUntilVisible(search, 120, scrollable: scroll);
    await tester.enterText(search, 'SECOND.EXAMPLE');
    await tester.pumpAndSettle();
    final second = find.byKey(const ValueKey('switcher-profile-secondary'));
    await tester.scrollUntilVisible(second, 150, scrollable: scroll);
    expect(
      find.descendant(of: second, matching: find.text(_secondary.endpoint)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: second, matching: find.text('TLS UNVERIFIED')),
      findsOneWidget,
    );
    final choose = find.descendant(
      of: second,
      matching: find.text('Use connection'),
    );
    await tester.ensureVisible(choose);
    await tester.pumpAndSettle();
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(controller.selections, [_secondary]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'switcher refuses selection if saved endpoint changed on return',
    (tester) async {
      final controller = await _controller();
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [
            _OnChoicePop(() {
              controller.profiles = [
                _primary,
                const ConnectionProfile(
                  id: 'secondary',
                  name: 'Atlas',
                  endpoint: 'https://changed.example:8443',
                  allowInvalidCertificates: true,
                ),
              ];
            }),
          ],
          home: ShellPage(controller: controller),
        ),
      );
      await tester.tap(find.byTooltip('Switch connection'));
      await tester.pumpAndSettle();
      final choose = find.text('Use connection');
      await tester.ensureVisible(choose);
      await tester.pumpAndSettle();
      await tester.tap(choose);
      await tester.pumpAndSettle();
      expect(controller.selections, isEmpty);
      expect(controller.active, _primary);
      expect(
        find.text('Connections changed. Reopen the switcher to review.'),
        findsOneWidget,
      );
    },
  );
}
