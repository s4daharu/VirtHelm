import 'package:flutter/services.dart';

enum DeviceUnlockTest { verified, cancelled, unavailable }

abstract interface class LocalSecurityPlatform {
  Future<bool> screenProtected();
  Future<bool> setScreenProtected(bool enabled);
  Future<bool> probeAvailable();
  Future<DeviceUnlockTest> testDeviceUnlock();
}

class AndroidLocalSecurity implements LocalSecurityPlatform {
  const AndroidLocalSecurity();

  static const _channel = MethodChannel('com.s4daharu.virthelm/local_security');

  @override
  Future<bool> screenProtected() async =>
      (await _channel.invokeMethod<bool>('screenProtected')) ??
      (throw const FormatException('Missing screen protection status.'));

  @override
  Future<bool> setScreenProtected(bool enabled) async =>
      (await _channel.invokeMethod<bool>('setScreenProtected', {
        'enabled': enabled,
      })) ??
      (throw const FormatException('Missing screen protection status.'));

  @override
  Future<bool> probeAvailable() async =>
      await _channel.invokeMethod<bool>('probeAvailable') == true;

  @override
  Future<DeviceUnlockTest> testDeviceUnlock() async =>
      switch (await _channel.invokeMethod<String>('testDeviceUnlock')) {
        'verified' => DeviceUnlockTest.verified,
        'cancelled' => DeviceUnlockTest.cancelled,
        _ => DeviceUnlockTest.unavailable,
      };
}
