import 'package:flutter/material.dart';

/// اتجاه محتوى دروس OSCE Prep: المحتوى الطبي إنجليزي دائمًا (لا يُترجم)، حتى داخل
/// واجهة عربية؛ الأزرار والتنقّل وحدها تتبع لغة التطبيق.
const TextDirection prepContentDirection = TextDirection.ltr;

/// نص من محتوى الدرس: من اليسار لليمين ويملأ عرض السطر، فيبقى محاذى لليسار في
/// الاتجاهين (لا يقفز السطر القصير إلى اليمين في الواجهة العربية).
/// [textKey] على عنصر Text نفسه (للاختبارات).
class PrepContentText extends StatelessWidget {
  const PrepContentText(this.text, {super.key, this.style, this.textKey});
  final String text;
  final TextStyle? style;
  final Key? textKey;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: Text(text, key: textKey, style: style, textDirection: prepContentDirection),
      );
}
