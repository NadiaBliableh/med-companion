// يُحمَّل تلقائيًا قبل كل ملف اختبار في هذا المجلد.
// التخزين الآمن (flutter_secure_storage) لا يعمل في بيئة الاختبار، فمعرّف الجهاز
// يُحفَظ في الذاكرة. اختبار معرّف الجهاز نفسه في connected_devices_test.dart.
import 'dart:async';

import 'package:mobile/services/device_identity.dart';

class _MemoryDeviceIdStore implements DeviceIdStore {
  String? _value;

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async => _value = value;
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  DeviceIdentity.store = _MemoryDeviceIdStore();
  await testMain();
}
