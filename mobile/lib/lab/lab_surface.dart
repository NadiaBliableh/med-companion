import 'package:flutter/widgets.dart';

import 'lab_bridge.dart';
import 'lab_url.dart' show LabEngine;

export 'lab_surface_stub.dart' if (dart.library.html) 'lab_surface_web.dart';

/// المكان الذي تُرسم فيه صفحة المختبر: iframe على الويب، WebView على الموبايل (نفس نمط القلب
/// والجسم والمدينة). الحالة والرسائل والأخطاء في LabLessonScreen، مشتركة بين الاثنين.
abstract class LabSurface {
  /// [engine] يختار الصفحة (مختبر التوصيل أو مختبر أصوات القلب).
  void load(LabEngine engine, Map<String, String> query);

  /// يطلب من الصفحة إيقاف صوتها (قفل الشاشة، مغادرة التطبيق، شاشة فوق الدرس).
  void stopSound();

  /// هل تستقبل الصفحة اللمس؟ على الويب يصلها حتى لو رسم Flutter فوقها.
  void setInteractive(bool on);
  Widget build();
  void dispose();
}

typedef LabSurfaceFactory = LabSurface? Function({
  required ValueChanged<LabMessage> onMessage,
  required VoidCallback onLoadError,
  required Color background,
});
