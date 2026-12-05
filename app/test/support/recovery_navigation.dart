import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> selectRecoverySection(WidgetTester tester, String section) async {
  final picker = find.byKey(const Key('guest-recovery-sections'));
  expect(picker.hitTestable(), findsOneWidget);
  await tester.tap(picker);
  await tester.pumpAndSettle();
  final entry = find.byKey(ValueKey('guest-recovery-$section'));
  await tester.tap(entry);
  await tester.pumpAndSettle();
}
