// جسر عرض مستكشف القلب 3D.
// على الويب: iframe حقيقي عبر HtmlElementView (heart_explorer_view_web.dart).
// على غير الويب: بديل نصّي (heart_explorer_view_stub.dart) — مسار الموبايل مؤجّل.
export 'heart_explorer_view_stub.dart'
    if (dart.library.html) 'heart_explorer_view_web.dart';
