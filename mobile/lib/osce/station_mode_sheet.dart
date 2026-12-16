import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import 'station_url.dart';

/// نافذة اختيار وضع المحطة قبل فتحها: تدريب أو اختبار.
/// تُرجع الوضع المختار، أو null إن أُغلقت بلا اختيار (لا تُفتح المحطة).
Future<StationMode?> showStationModeSheet(BuildContext context, {String? caseTitle}) {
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
            ],
          ),
        ),
      ),
    ),
  );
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
