// ألوان وتوقيت القلب النابض (صفحة الدخول والافتتاحية). المكان الوحيد لهذه القيم.
import 'dart:ui' show Color;

/// لون الضوء المتحرّك على القلب وعلى خط النبض، في صفحة الدخول وفي الافتتاحية.
/// لتغيير اللون يكفي تغيير هذا السطر: لا صورة تُعاد ولا ملف آخر.
const Color kHeartbeatLightColor = Color(0xFFC8001E);

/// مدة دورة واحدة في صفحة الدخول (الضوء يعبر من اليسار إلى اليمين، والقلب ينبض مرتين).
const Duration kHeartbeatLoop = Duration(milliseconds: 3400);

/// مدة الافتتاحية عند بدء التطبيق.
const Duration kOpeningLength = Duration(milliseconds: 4200);

/// بعد الافتتاحية: القلب يصعد إلى مكانه، والنصوص والحقول تظهر بالتتابع.
const Duration kEntranceMove = Duration(milliseconds: 1200);
const Duration kEntranceFade = Duration(milliseconds: 900);

/// تأخير ظهور كل مجموعة (العنوان، الجملة، الحقل الأول، الثاني، الباقي).
const List<Duration> kEntranceDelays = [
  Duration.zero,
  Duration(milliseconds: 250),
  Duration(milliseconds: 400),
  Duration(milliseconds: 550),
  Duration(milliseconds: 700),
];

/// لمسة تتخطّى الافتتاحية: الصورة تكتمل بسرعة ثم تظهر الصفحة.
const Duration kOpeningSkipFade = Duration(milliseconds: 220);

/// الافتتاحية إلى شاشة القفل بالبصمة: تختفي فوقها.
const Duration kOpeningFadeOut = Duration(milliseconds: 300);
