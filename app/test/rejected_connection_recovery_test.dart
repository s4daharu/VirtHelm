import 'package:flutter_test/flutter_test.dart';

import 'support/rejected_connection_recovery_cases.dart';

void main() {
  for (final entry in recoveryCases.entries) {
    test(entry.key, entry.value);
  }
}
