import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/account_service.dart';
import '../profile/pair_device_screen.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import 'station_url.dart';

/// نافذة اختيار وضع المحطة قبل فتحها: تدريب أو اختبار.
/// تُرجع الوضع المختار، أو null إن أُغلقت بلا اختيار (لا تُفتح المحطة).
/// مع [api]: خيار ثالث «فتح على نظارة VR» يفتح شاشة ربط الجهاز الموجودة
/// (PairDeviceScreen: نفس /auth/device/lookup|approve|deny) ويُرجع null.
Future<StationMode?> showStationModeSheet(
  BuildContext context, {
  String? caseTitle,
  ProfileApi? api,
  VoidCallback? onSessionExpired,
}) {
  return showModalBottomSheet<StationMode>(
    context: context,
    backgroundColor: pCard,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => Directionality(
      textDirection: appTextDirection,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: Column(
            key: const ValueKey('station-mode-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('اختيار وضع المحطة', 'Choose the station mode'),
                  style: const TextStyle(color: pTeal, fontSize: 18, fontWeight: FontWeight.w700)),
              if (caseTitle != null && caseTitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(caseTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: pMuted, fontSize: 14)),
              ],
              const SizedBox(height: 14),
              _ModeOption(
                key: const ValueKey('station-mode-practice'),
                icon: Icons.school_outlined,
                title: tr('تدريب', 'Practice'),
                description: tr(
                    'نقاط التسمّع وأسماء المواقع ظاهرة، وبلا حدّ زمني. '
                        'يظهر الوقت المنقضي للمعلومة فقط.',
                    'Auscultation points and site names are shown, with no time limit. '
                        'Elapsed time is shown for information only.'),
                onTap: () => Navigator.of(ctx).pop(StationMode.practice),
              ),
              const SizedBox(height: 12),
              _ModeOption(
                key: const ValueKey('station-mode-exam'),
                icon: Icons.timer_outlined,
                title: tr('اختبار', 'Exam'),
                description: tr(
                    'بلا إرشاد، ووقت محدّد بعدّاد تنازلي. عند انتهاء الوقت '
                        'يُفتح نموذج الإجابة مع الحفاظ على ما كُتب.',
                    'No guides, and a fixed time with a countdown. When time is up, '
                        'the answer form opens and anything already typed is kept.'),
                onTap: () => Navigator.of(ctx).pop(StationMode.exam),
              ),
              if (api != null) ...[
                const SizedBox(height: 16),
                const Divider(color: pCardBorder, height: 1),
                const SizedBox(height: 16),
                _ModeOption(
                  key: const ValueKey('station-open-headset'),
                  icon: Icons.vrpano_outlined,
                  title: tr('فتح على نظارة VR', 'Open on a VR headset'),
                  description: tr(
                      'ربط النظارة بالحساب بكود قصير، بلا كتابة كلمة السر عليها.',
                      'Link the headset to this account with a short code, '
                          'without typing the password on it.'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => PairDeviceScreen(
                        service: AccountService(api),
                        onSessionExpired:
                            onSessionExpired ?? () => Navigator.of(context).popUntil((r) => r.isFirst),
                        intro: const HeadsetSteps(),
                      ),
                    ));
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// خطوات فتح المحطة على النظارة، فوق إدخال الكود في [PairDeviceScreen].
/// زرّ الصفحة على النظارة اسمه «الدخول عبر التطبيق» (واجهة المحطة بالعربية).
class HeadsetSteps extends StatelessWidget {
  const HeadsetSteps({super.key});

  @override
  Widget build(BuildContext context) {
    final address = stationBaseUri().toString();
    Widget step(String n, Widget child) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: pTeal, shape: BoxShape.circle),
                child: Text(n,
                    style: const TextStyle(
                        color: Color(0xFF04121A), fontSize: 13, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 10),
              Expanded(child: child),
            ],
          ),
        );
    const body = TextStyle(color: Colors.white, fontSize: 15, height: 1.4);
    return Container(
      key: const ValueKey('headset-steps'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pField,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: pCardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('على نظارة VR', 'On the VR headset'),
              style: const TextStyle(color: pTeal, fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          step(
            '1',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('فتح هذا العنوان في متصفّح النظارة:', 'Open this address in the headset browser:'),
                    style: body),
                const SizedBox(height: 4),
                SelectableText(address,
                    key: const ValueKey('headset-address'),
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                        color: pNeonCyan, fontSize: 15, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
          step(
              '2',
              Text(
                  tr('الضغط على «الدخول عبر التطبيق»، فيظهر كود من 8 أحرف.',
                      'Select «الدخول عبر التطبيق» (sign in with the app). An 8-letter code appears.'),
                  style: body)),
          step(
              '3',
              Text(
                  tr('كتابة الكود هنا ثم «موافق». بعدها تُختار الحالة على النظارة.',
                      'Type the code below, then Approve. The case is then chosen on the headset.'),
                  style: body)),
        ],
      ),
    );
  }
}

class _ModeOption extends StatelessWidget {
  const _ModeOption({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: pField,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: pCardBorder),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: pCard,
                  shape: BoxShape.circle,
                  border: Border.all(color: pCardBorder),
                ),
                child: Icon(icon, color: pTeal, size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(description,
                        style: const TextStyle(color: pMuted, fontSize: 13.5, height: 1.4)),
                  ],
                ),
              ),
              Icon(rtl ? Icons.chevron_left : Icons.chevron_right, color: pMuted),
            ],
          ),
        ),
      ),
    );
  }
}
