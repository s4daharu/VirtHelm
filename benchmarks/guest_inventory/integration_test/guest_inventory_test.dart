import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/exercise.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('AC-15 trace: scroll and search 200 synthetic guests', (tester) {
    return exerciseGuestInventory(
      tester,
      trace: (action) =>
          binding.traceAction(action, reportKey: 'guest_inventory_trace'),
    );
  });
}
