// آخر سنة دراسية عُرفت للطالب، محفوظة على الجهاز لكل حساب (AccountScope)، فتفتح صفحة Learn
// على سنته بلا إنترنت. المصدر يبقى الملف الشخصي على الخادم؛ هذه نسخة للقراءة فقط.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../profile/profile_theme.dart' show parseStudyYear;
import '../services/account_scope.dart';

/// أين تُحفظ السنة. يُستبدَل في الاختبارات.
abstract class LearnYearStore {
  /// year_1 … year_6 أو intern؛ null = لم تُعرف بعد.
  Future<String?> load();

  /// null يمسح المحفوظ (الطالب أزال السنة من ملفه).
  Future<void> save(String? year);
}

class MemoryLearnYearStore implements LearnYearStore {
  MemoryLearnYearStore([this._year]);
  String? _year;

  @override
  Future<String?> load() async => _year;

  @override
  Future<void> save(String? year) async => _year = year;
}

/// نفس التخزين الآمن الذي تستعمله بقية مخازن التقدّم، بمفتاح لكل حساب.
class SecureLearnYearStore implements LearnYearStore {
  SecureLearnYearStore({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  static const key = 'mc_learn_year_v1';
  static const _timeout = Duration(seconds: 2); // منصّة بلا دعم: لا نعلّق الشاشة

  final FlutterSecureStorage _storage;

  @override
  Future<String?> load() async {
    try {
      return parseStudyYear(await _storage.read(key: await AccountScope.instance.keyFor(key)).timeout(_timeout));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(String? year) async {
    try {
      final k = await AccountScope.instance.keyFor(key);
      await (year == null ? _storage.delete(key: k) : _storage.write(key: k, value: year)).timeout(_timeout);
    } catch (_) {}
  }
}
