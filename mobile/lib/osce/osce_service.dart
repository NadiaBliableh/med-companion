import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import 'osce_models.dart';

class OsceService {
  OsceService(this.api);
  final ProfileApi api;

  /// GET /osce/cases — الحالات الفعّالة (لها نسخة غير مؤرشفة).
  Future<List<OsceCase>> getCases() async {
    final json = await api.getJson(
      '/osce/cases',
      notFoundMessage: tr('لا توجد حالات متاحة.', 'No cases available.'),
    ) as Map<String, dynamic>;
    return ((json['cases'] as List?) ?? const [])
        .map((e) => OsceCase.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}
