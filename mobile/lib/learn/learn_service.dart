import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import 'learn_models.dart';
import 'lesson_models.dart';

class LearnService {
  LearnService(this.api);
  final ProfileApi api;

  /// GET /learning/subjects  (لا مواد -> قائمة فاضية)
  Future<List<Subject>> getSubjects() async {
    final json = await api.getJson('/learning/subjects') as Map<String, dynamic>;
    return ((json['subjects'] as List?) ?? const [])
        .map((e) => Subject.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// GET /learning/subjects/{id}/outline  (id يجي من getSubjects، لا نفترض رقم)
  Future<SubjectOutline> getOutline(int subjectId) async {
    final json = await api.getJson(
      '/learning/subjects/$subjectId/outline',
      notFoundMessage: tr('المادة غير موجودة أو غير منشورة.', 'Subject not found or not published.'),
    ) as Map<String, dynamic>;
    return SubjectOutline.fromJson(json);
  }

  /// GET /learning/lessons/{id}  (الدرس غير المتاح/غير الموجود -> 404)
  Future<LessonDetail> getLesson(int lessonId) async {
    final json = await api.getJson(
      '/learning/lessons/$lessonId',
      notFoundMessage: tr('الدرس غير متاح.', 'Lesson not available.'),
    ) as Map<String, dynamic>;
    return LessonDetail.fromJson(json);
  }

  /// POST /learning/lessons/{id}/progress  — يعلّم الدرس مكتملًا، يرجّع الحالة.
  Future<String> markCompleted(int lessonId) async {
    final json = await api.postJson(
      '/learning/lessons/$lessonId/progress',
      body: const {'status': 'completed'},
      notFoundMessage: tr('الدرس غير متاح.', 'Lesson not available.'),
    );
    final map = json is Map<String, dynamic> ? json : const {};
    return (map['status'] ?? 'completed') as String;
  }

  /// POST /learning/lessons/{id}/progress: records an explicit lesson start.
  Future<String> markInProgress(int lessonId) async {
    final json = await api.postJson(
      '/learning/lessons/$lessonId/progress',
      body: const {'status': 'in_progress'},
      notFoundMessage: tr('الدرس غير متاح.', 'Lesson not available.'),
    );
    final map = json is Map<String, dynamic> ? json : const {};
    return (map['status'] ?? 'in_progress') as String;
  }
}
