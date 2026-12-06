import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/exercise.dart';

const _frameReport = bool.fromEnvironment('VIRTHELM_FRAME_REPORT');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'AC-15: scroll and search 200 synthetic guests',
    (tester) async {
      if (_frameReport && (!kProfileMode || !_isAndroidBenchmarkHost)) {
        fail('Frame reports require an Android profile-mode run.');
      }
      await exerciseGuestInventory(
        tester,
        trace: (action) async {
          if (!_frameReport) {
            await binding.traceAction(
              action,
              reportKey: 'guest_inventory_trace',
            );
            return;
          }

          // Warm the same interaction before collecting engine FrameTimings.
          await action();
          await binding.watchPerformance(() async {
            await action();
            // The engine batches completed timings. Give the last frames
            // time to arrive without pumping extra frames into the sample.
            await Future<void>.delayed(const Duration(seconds: 2));
          }, reportKey: 'guest_inventory_frames');
          binding.reportData!['guest_inventory_benchmark'] = {
            'schema': 1,
            'guest_count': guestFixtureCount,
            'mode': 'android-profile',
            'exercise': 'scroll-search-after-warmup',
          };
        },
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

bool get _isAndroidBenchmarkHost =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
