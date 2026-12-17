import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/connect_page.dart';

class _UnusedVault extends Fake implements CredentialVault {}

class _Controller extends AppController {
  _Controller(SharedPreferences prefs)
    : super(repository: ProfileRepository(prefs, _UnusedVault()));

  int checks = 0;

  @override
  Future<ConnectionCheckResult> verifyConnectionConfiguration({
    required String name,
    required String address,
    String tokenId = '',
    String secret = '',
    bool allowInvalidCertificates = false,
    String? existingProfileId,
  }) async {
    checks++;
    if (checks == 1) throw StateError('synthetic failure');
    return const ConnectionCheckResult(
      serverVersion: '9.2',
      certificateVerificationEnabled: true,
      inventoryAccessible: false,
      inventoryStatus: 403,
    );
  }
}

Future<_Controller> _launch(WidgetTester tester, {double scale = 1}) async {
  SharedPreferences.setMockInitialValues({});
  final controller = _Controller(await SharedPreferences.getInstance());
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: ConnectPage(controller: controller),
    ),
  );
  await tester.enterText(find.byKey(const Key('connection-name')), 'Lab');
  await tester.enterText(
    find.byKey(const Key('connection-url')),
    'https://pve.example',
  );
  // Wait for the focused URL field to scroll into view before opening help.
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  final guide = find.byKey(const Key('connection-vpn-guide'));
  testWidgets(
    'private VPN help is local, scrollable and keeps strict TLS and form data',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = await _launch(tester, scale: 2);
      await _tap(tester, guide);
      expect(find.textContaining('authorized private VPN'), findsOneWidget);
      expect(find.textContaining('Never expose'), findsOneWidget);
      expect(find.textContaining('DNS'), findsOneWidget);
      expect(
        find.textContaining('certificate verification on'),
        findsOneWidget,
      );
      final permissions = find.textContaining('403');
      await tester.ensureVisible(permissions);
      await tester.pumpAndSettle();
      expect(permissions.hitTestable(), findsOneWidget);
      await _tap(tester, find.text('Close'));
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('connection-tls-toggle')),
            )
            .value,
        isFalse,
      );
      expect(find.text('https://pve.example'), findsOneWidget);
      expect(controller.checks, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed test and limited inventory offer help without retrying or saving',
    (tester) async {
      final controller = await _launch(tester);
      final next = find.byKey(const Key('connection-next'));
      await _tap(tester, next);
      await tester.enterText(
        find.byKey(const Key('connection-token-id')),
        'me@pve!test',
      );
      await tester.enterText(
        find.byKey(const Key('connection-token-secret')),
        'synthetic-secret',
      );
      await _tap(tester, next);
      expect(guide, findsNothing);
      for (var attempts = 1; attempts <= 2; attempts++) {
        await _tap(tester, find.byKey(const Key('connection-test')));
        await _tap(tester, guide);
        expect(find.textContaining('synthetic-secret'), findsNothing);
        await _tap(tester, find.text('Close'));
        expect(controller.checks, attempts);
        expect(find.byKey(const Key('connection-save')), findsNothing);
        expect(find.byKey(const Key('connection-test')), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );
}
