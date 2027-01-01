import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../services/account_scope.dart';
import 'ecg_models.dart';
import 'ecg_scoring.dart';

/// يقرأ التمارين والدليل من ملفات JSON في assets (لا محتوى داخل الكود).
class EcgRepository {
  EcgRepository({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  static const String exercisesAsset = '${EcgExercise.root}/exercises.json';
  static const String guideAsset = '${EcgExercise.root}/guide.json';

  final AssetBundle _bundle;
  List<EcgExercise>? _exercises;
  EcgGuide? _guide;

  Future<List<EcgExercise>> exercises() async => _exercises ??=
      EcgExercise.listFromJson(jsonDecode(await _bundle.loadString(exercisesAsset)));

  Future<EcgGuide> guide() async => _guide ??= EcgGuide.fromJson(
      jsonDecode(await _bundle.loadString(guideAsset)) as Map<String, dynamic>);
}

/// أين تُحفظ نتائج التمارين على الجهاز. يُستبدَل في الاختبارات.
abstract class EcgProgressStore {
  Future<Map<String, EcgAttempt>> load();
  Future<void> save(EcgAttempt attempt);
  Future<void> clear();
}

/// في الذاكرة فقط (للاختبارات، أو حين لا يعمل التخزين).
class MemoryEcgProgressStore implements EcgProgressStore {
  MemoryEcgProgressStore([Map<String, EcgAttempt>? initial]) : _data = {...?initial};
  final Map<String, EcgAttempt> _data;

  @override
  Future<Map<String, EcgAttempt>> load() async => Map.of(_data);

  @override
  Future<void> save(EcgAttempt attempt) async => _data[attempt.exerciseId] = attempt;

  @override
  Future<void> clear() async => _data.clear();
}

/// نفس التخزين الذي يستعمله التطبيق لمعرّف الجهاز (flutter_secure_storage)، فلا حزمة
/// جديدة. قيمة JSON واحدة: {id: محاولة}. النتائج على هذا الجهاز، لكل حساب مفتاحه (AccountScope).
class SecureEcgProgressStore implements EcgProgressStore {
  SecureEcgProgressStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'mc_ecg_trainer_progress_v1';
  static const _timeout = Duration(seconds: 2); // منصّة بلا دعم: لا نعلّق الشاشة

  final FlutterSecureStorage _storage;
  Map<String, EcgAttempt>? _cache;
  String? _cacheKey; // النسخة في الذاكرة لحساب واحد فقط

  @override
  Future<Map<String, EcgAttempt>> load() async {
    final key = await AccountScope.instance.keyFor(_key);
    final cached = _cache;
    if (cached != null && _cacheKey == key) return Map.of(cached);
    final out = <String, EcgAttempt>{};
    try {
      final raw = await _storage.read(key: key).timeout(_timeout);
      if (raw != null) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        for (final v in m.values) {
          try {
            final a = EcgAttempt.fromJson((v as Map).cast<String, dynamic>());
            out[a.exerciseId] = a;
          } catch (_) {} // محاولة تالفة واحدة لا تُسقط الباقي
        }
      }
    } catch (_) {}
    _cache = out;
    _cacheKey = key;
    return Map.of(out);
  }

  @override
  Future<void> save(EcgAttempt attempt) async {
    final all = await load()..[attempt.exerciseId] = attempt;
    _cache = all;
    try {
      await _storage
          .write(key: await AccountScope.instance.keyFor(_key), value: jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}))
          .timeout(_timeout);
    } catch (_) {}
  }

  @override
  Future<void> clear() async {
    _cache = {};
    try {
      final key = await AccountScope.instance.keyFor(_key);
      _cacheKey = key;
      await _storage.delete(key: key).timeout(_timeout);
    } catch (_) {}
  }
}
