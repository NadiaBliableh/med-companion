import 'package:flutter/widgets.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';

/// خارج الويب لا iframe: لا رسائل ولا لمس يُوقَف.
class StationFrameLink {
  StationFrameLink(void Function(String message) onMessage);
  void setInteractive(bool on) {}
  void dispose() {}
}

/// بديل غير-ويب: محطة المريض تعمل داخل iframe على الويب فقط حاليًا.
Widget patientStationView({String? token, String? apiBase, int? caseId, String? mode}) =>
    Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.all(20),
      child: Text(
        tr('محطة المريض الافتراضي متاحة على نسخة الويب حاليًا.',
            'The virtual patient station is available on the web build for now.'),
        textAlign: TextAlign.center,
        style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4),
      ),
    );
