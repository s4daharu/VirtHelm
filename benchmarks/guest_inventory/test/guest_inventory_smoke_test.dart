import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'exercise.dart';

void main() {
  testWidgets('benchmark exercise scrolls and searches the real guest list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await exerciseGuestInventory(tester);
    expect(tester.takeException(), isNull);
  });
}
