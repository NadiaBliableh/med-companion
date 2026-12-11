import 'profile_theme.dart';

class StudentProfile {
  const StudentProfile({
    required this.fullName,
    required this.email,
    required this.preferredLanguage,
    this.university,
    this.studyYear,
  });

  final String fullName;
  final String email; // للعرض فقط
  final String? university;
  final String? studyYear; // year_1 … year_6 | intern
  final String preferredLanguage; // 'ar' | 'en'

  factory StudentProfile.fromJson(Map<String, dynamic> json) {
    // في حال كان الرد ملفوفًا داخل مفتاح student
    final data = json['student'] is Map<String, dynamic>
        ? json['student'] as Map<String, dynamic>
        : json;
    return StudentProfile(
      fullName: (data['full_name'] ?? '') as String,
      email: (data['email'] ?? '') as String,
      university: data['university'] as String?,
      studyYear: parseStudyYear(data['study_year']),
      preferredLanguage: (data['preferred_language'] ?? 'ar') as String,
    );
  }
}
