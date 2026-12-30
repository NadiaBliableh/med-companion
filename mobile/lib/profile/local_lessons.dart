// دروس «المريض أولًا» والمختبرات التفاعلية تحفظ تقدّمها على الجهاز (مخزن OSCE Prep)، لا على الخادم،
// فلا يعدّها الخادم في «الدروس المكتملة». هنا عددها ليُضاف إلى رقم الخادم في الملف الشخصي.
// التقدّم على هذا الجهاز لا على الحساب (مثل علامات «تعلّم»)، وبلا أي تغيير في قاعدة البيانات.
import 'package:flutter/services.dart';

import '../lab/lab_models.dart';
import '../osce_prep/prep_progress.dart';
import '../patient_first/pf_models.dart';

/// [done] المنتهية (وصل الطالب شاشة النهاية مرة على الأقل) من [total] المتاحة.
class LocalLessonCount {
  const LocalLessonCount(this.done, this.total);
  final int done;
  final int total;
}

typedef LocalLessonCounter = Future<LocalLessonCount> Function();

/// يعدّ دروس «المريض أولًا» والمختبرات المتاحة في الفهرسين، والمنتهي منها في مخزن التقدّم.
/// فهرس لا يُقرأ = لا يُعدّ (لا نكسر الملف الشخصي بسببه).
Future<LocalLessonCount> countLocalLessons({AssetBundle? bundle, PrepProgressStore? store}) async {
  final ids = <String>{};
  try {
    final catalog = await PfRepository(bundle: bundle).catalog();
    ids.addAll([for (final l in catalog.lessons) if (l.available) l.id]);
  } catch (_) {}
  try {
    final catalog = await LabRepository(bundle: bundle).catalog();
    ids.addAll([for (final l in catalog.lessons) if (l.available) l.id]);
  } catch (_) {}
  if (ids.isEmpty) return const LocalLessonCount(0, 0);
  final progress = await (store ?? SecurePrepProgressStore()).load();
  return LocalLessonCount(ids.where((id) => progress.peek(id)?.completed == true).length, ids.length);
}
