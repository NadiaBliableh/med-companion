import 'package:flutter/material.dart';

import '../l10n/app_language.dart';

/// بيانات عرض تخصّص OSCE: الاسم (عربي/إنجليزي) + أيقونة + ترتيب ثابت.
class SpecialtyMeta {
  const SpecialtyMeta(this.ar, this.en, this.icon, this.order);
  final String ar;
  final String en;
  final IconData icon;
  final int order;

  String get label => tr(ar, en);
}

const Map<String, SpecialtyMeta> _kSpecialties = {
  'cardiology': SpecialtyMeta('القلب', 'Cardiology', Icons.monitor_heart_outlined, 1),
  'respiratory': SpecialtyMeta('الرئة', 'Respiratory', Icons.air, 2),
  'pulmonology': SpecialtyMeta('الرئة', 'Respiratory', Icons.air, 2),
  'gastroenterology':
      SpecialtyMeta('الجهاز الهضمي', 'Gastrointestinal', Icons.lunch_dining_outlined, 3),
  'emergency':
      SpecialtyMeta('طوارئ عامة', 'General emergencies', Icons.emergency_outlined, 4),
  'endocrinology': SpecialtyMeta('الغدد', 'Endocrinology', Icons.science_outlined, 5),
  'neurology': SpecialtyMeta('الأعصاب', 'Neurology', Icons.psychology_outlined, 6),
  'general surgery':
      SpecialtyMeta('الجراحة العامة', 'General Surgery', Icons.healing_outlined, 7),
};

/// بيانات التخصّص بمفتاحه (صغير الأحرف)، مع بديل افتراضي لأي قيمة غير معروفة.
SpecialtyMeta specialtyMeta(String key) =>
    _kSpecialties[key.trim().toLowerCase()] ??
    SpecialtyMeta(key.isEmpty ? 'أخرى' : key, key.isEmpty ? 'Other' : key,
        Icons.medical_services_outlined, 99);
