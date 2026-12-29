import 'package:flutter/widgets.dart';

import 'city_bridge.dart';

export 'city_surface_stub.dart' if (dart.library.html) 'city_surface_web.dart';

/// المكان الذي تُرسم فيه صفحة المدينة: iframe على الويب، WebView على الموبايل (نفس نمط
/// القلب والجسم). الحالة والرسائل والأخطاء في CityScreen، مشتركة بين الاثنين.
abstract class CitySurface {
  void load(Map<String, String> query);
  void send(String type, Map<String, Object?> payload);

  /// هل تستقبل الصفحة اللمس؟ على الويب يصلها حتى لو رسم Flutter فوقها.
  void setInteractive(bool on);
  Widget build();

  /// يحرّر الصفحة: about:blank وإيقاف الرسم.
  void dispose();
}

typedef CitySurfaceFactory = CitySurface? Function({
  required ValueChanged<CityMessage> onMessage,
  required VoidCallback onLoadError,
  required Color background,
});
