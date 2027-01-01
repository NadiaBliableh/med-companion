import 'package:flutter/material.dart';

final ValueNotifier<String> appLanguage = ValueNotifier<String>('en');

bool get isEnglish => appLanguage.value == 'en';

TextDirection get appTextDirection =>
    isEnglish ? TextDirection.ltr : TextDirection.rtl;

/// سهم «ثم» داخل نص يُقرأ باتجاه اللغة: في العربية ← (النص من اليمين إلى اليسار).
String get flowArrow => isEnglish ? '→' : '←';

String tr(String arabic, String english) {
  return isEnglish ? english : arabic;
}

void changeAppLanguage(String languageCode) {
  if (languageCode != 'ar' && languageCode != 'en') {
    return;
  }

  appLanguage.value = languageCode;
}