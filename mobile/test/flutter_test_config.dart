// يُحمَّل تلقائيًا قبل كل ملف اختبار في هذا المجلد.
// التخزين الآمن (flutter_secure_storage) لا يعمل في بيئة الاختبار، فمعرّف الجهاز
// يُحفَظ في الذاكرة. اختبار معرّف الجهاز نفسه في connected_devices_test.dart.
import 'dart:async';

import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:mobile/services/app_lock.dart';
import 'package:mobile/services/device_identity.dart';

/// حالة قفل البصمة في الذاكرة (القفل معطّل ما لم يفعّله الاختبار).
class MemoryAppLockStore implements AppLockStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _MemoryDeviceIdStore implements DeviceIdStore {
  String? _value;

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async => _value = value;
}

/// local_auth بلا قناة منصّة في الاختبار: جهاز بلا بصمة، فصف القفل لا يظهر.
/// اختبار القفل نفسه (app_lock_test.dart) يضع بديله الخاص.
class _NoBiometrics extends LocalAuthPlatform {
  @override
  Future<bool> authenticate({
    required String localizedReason,
    required Iterable<AuthMessages> authMessages,
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async =>
      false;

  @override
  Future<bool> deviceSupportsBiometrics() async => false;

  @override
  Future<bool> isDeviceSupported() async => false;

  @override
  Future<List<BiometricType>> getEnrolledBiometrics() async => const [];

  @override
  Future<bool> stopAuthentication() async => false;
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  DeviceIdentity.store = _MemoryDeviceIdStore();
  AppLock.store = MemoryAppLockStore();
  LocalAuthPlatform.instance = _NoBiometrics();
  await testMain();
}
