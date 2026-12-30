import 'package:flutter/widgets.dart';

import 'body_bridge.dart';

export 'body_surface_stub.dart'
    if (dart.library.html) 'body_surface_web.dart';

/// المكان الذي تُرسم فيه صفحة العارض: iframe على الويب، WebView على الموبايل.
/// الحالة والرسائل والأخطاء كلها في BodyExplorerView، مشتركة بين الاثنين.
abstract class BodySurface {
  void load(Map<String, String> query);
  void send(String type, Map<String, Object?> payload);

  /// يضيف CSS إلى صفحة العارض بعد تحميلها (درس يخفي بطاقة المعلومات مثلًا). لا يغيّر ملفات العارض.
  void addStyle(String css);

  /// [shown]: التاب ظاهر. [interactive]: ولا توجد شاشة فوقه.
  void setState({required bool shown, required bool interactive});
  Widget build();
  void dispose();
}

typedef BodySurfaceFactory =
    BodySurface? Function({
      required ValueChanged<BodyMessage> onMessage,
      required VoidCallback onLoadError,
      required Color background,
    });
