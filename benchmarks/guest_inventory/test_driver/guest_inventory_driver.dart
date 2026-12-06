import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  responseDataCallback: (data) => writeResponseData(
    data,
    testOutputFilename: data?.containsKey('guest_inventory_frames') == true
        ? 'guest_inventory_frames'
        : 'guest_inventory_trace',
  ),
);
