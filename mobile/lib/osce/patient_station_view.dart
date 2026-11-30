// فتح محطة المريض الافتراضي داخل iframe على الويب (نفس نمط heart_explorer).
// على غير الويب: بديل نصّي (مسار الموبايل مؤجّل).
export 'patient_station_view_stub.dart'
    if (dart.library.html) 'patient_station_view_web.dart';
