// يُحمَّل تلقائيًا قبل كل ملف اختبار في هذا المجلد.
// التخزين الآمن (flutter_secure_storage) لا يعمل في بيئة الاختبار، فمعرّف الجهاز
// يُحفَظ في الذاكرة. اختبار معرّف الجهاز نفسه في connected_devices_test.dart.
import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart' show setUp;
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/city/city_controller.dart';
import 'package:mobile/city/city_store.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_store.dart';
import 'package:mobile/learn/learn_home_screen.dart';
import 'package:mobile/learn/learn_year_store.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/services/account_scope.dart';
import 'package:mobile/services/app_lock.dart';
import 'package:mobile/services/device_identity.dart';
import 'package:mobile/study/study_screens.dart';
import 'package:mobile/study/study_store.dart';
import 'package:mobile/ui/heartbeat/heartbeat_art.dart';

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

/// لكل حساب مفتاحه (AccountScope) يقرأ التخزين الآمن ويسأل الخادم؛ لا شيء منهما يعمل هنا،
/// فالمفتاح يبقى كما هو. اختباره نفسه في account_scope_test.dart.
class _NoAccountScope extends AccountScope {
  @override
  Future<String> keyFor(String base) async => base;

  @override
  Future<void> remember(String? token, Object? accountId) async {}
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  DeviceIdentity.store = _MemoryDeviceIdStore();
  AccountScope.instance = _NoAccountScope();
  AppLock.store = MemoryAppLockStore();
  // خطة الدراسة (بطاقة «مراجعة اليوم» في Learn): نفس السبب، تخزين في الذاكرة.
  StudyServices.defaultStore = MemoryStudyStore.new;
  StudyServices.defaultPrepStore = MemoryPrepProgressStore.new;
  StudyServices.defaultEcgStore = MemoryEcgProgressStore.new;
  StudyServices.defaultAbgStore = MemoryAbgProgressStore.new;
  FocusController.defaultStore = MemoryFocusStore.new;
  // صفحة Learn: آخر سنة دراسية معروفة، لنفس السبب.
  LearnHomeScreen.defaultYearStore = MemoryLearnYearStore.new;
  CityController.defaultStore = MemoryCityStore.new;
  LocalAuthPlatform.instance = _NoBiometrics();
  // القلب النابض حركة بلا نهاية تعلّق pumpAndSettle، والافتتاحية تؤخّر كل اختبار 4 ثوانٍ:
  // مطفآن هنا. اختبارهما (login_heartbeat_test.dart) يشغّلهما بنفسه.
  HeartbeatMotion.enabled = false;
  // صفحة Learn تقرأ ملف المنهج من rootBundle، وهو يحتفظ بنتيجة الاختبار السابق فلا تكتمل في
  // التالي (كل اختبار له ساعته الوهمية). يُفرَّغ قبل كل اختبار، كأن التطبيق فُتح من جديد.
  setUp(rootBundle.clear);
  await testMain();
}
