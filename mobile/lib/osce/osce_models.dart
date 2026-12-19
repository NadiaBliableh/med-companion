/// حالة OSCE كما يرجّعها GET /osce/cases.
class OsceCase {
  OsceCase({
    required this.id,
    required this.title,
    required this.specialty,
    required this.difficulty,
    this.chiefComplaint,
    this.patientAge,
    this.patientSex,
    this.caseKey,
  });

  final int id;

  /// العنوان المعروض قبل التسليم: الشكوى فقط (display_title على الخادم)، بلا تشخيص.
  final String title;
  final String specialty; // مثل "Cardiology"
  final String difficulty; // easy | medium | hard
  final String? chiefComplaint;
  final int? patientAge;
  final String? patientSex; // male | female | ...

  /// مفتاح الحالة الثابت (اسم ملفها في backend/seeds). يصل فقط عند البحث به
  /// (GET /osce/cases?case_key=...)؛ القائمة العادية لا تحمله لأنه قد يذكر التشخيص.
  final String? caseKey;

  factory OsceCase.fromJson(Map<String, dynamic> j) => OsceCase(
        id: j['id'] as int,
        title: (j['title'] ?? '') as String,
        specialty: (j['specialty'] ?? '') as String,
        difficulty: (j['difficulty'] ?? 'medium') as String,
        chiefComplaint: j['chief_complaint'] as String?,
        patientAge: j['patient_age'] as int?,
        patientSex: j['patient_sex'] as String?,
        caseKey: j['case_key'] as String?,
      );

  /// مفتاح التجميع (تخصّص صغير الأحرف، آمن ضد الفراغ).
  String get specialtyKey => specialty.trim().toLowerCase();
}
