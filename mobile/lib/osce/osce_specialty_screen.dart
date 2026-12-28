import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'osce_models.dart';
import 'osce_specialty.dart';
import 'patient_station_screen.dart';
import 'station_mode_sheet.dart';

/// قائمة حالات تخصّص واحد: كل حالة بطاقة (صورة المريض + العنوان + العمر/الجنس).
class OsceSpecialtyScreen extends StatelessWidget {
  const OsceSpecialtyScreen({
    super.key,
    required this.specialtyKey,
    required this.cases,
    this.api,
    this.onSignedOut,
  });
  final String specialtyKey;
  final List<OsceCase> cases;

  /// لخيار «فتح على نظارة VR» في نافذة الوضع (ربط الجهاز بكود). null = بلا الخيار.
  final ProfileApi? api;
  final VoidCallback? onSignedOut;

  @override
  Widget build(BuildContext context) {
    final meta = specialtyMeta(specialtyKey);
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: PageWidth.grid),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Header(title: meta.label),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        children: [
                          AdaptiveGrid(children: [
                            for (final c in cases)
                              _CaseCard(
                                osceCase: c,
                                onTap: () => _openCase(context, c,
                                    api: api, onSignedOut: onSignedOut),
                              ),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// الحالة ← اختيار الوضع (تدريب/اختبار) ← المحطة مع `?mode=`. إغلاق النافذة = لا شيء.
/// [OsceCase.title] = الشكوى فقط (لا تشخيص قبل التسليم).
Future<void> _openCase(BuildContext context, OsceCase c,
    {ProfileApi? api, VoidCallback? onSignedOut}) async {
  final mode = await showStationModeSheet(context,
      caseTitle: c.title, api: api, onSessionExpired: onSignedOut);
  if (mode == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => PatientStationScreen(caseId: c.id, caseTitle: c.title, mode: mode),
  ));
}

class _Header extends StatelessWidget {
  const _Header({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 16, 12),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(rtl ? Icons.arrow_forward : Icons.arrow_back, color: Colors.white),
            tooltip: tr('رجوع', 'Back'),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Text(title,
                style: const TextStyle(
                    color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }
}

/// نص وصف المريض: "رجل · ٥٧ سنة" / "Man · 57 years".
String _patientDesc(OsceCase c) {
  final sex = (c.patientSex ?? '').toLowerCase();
  final who = sex.startsWith('m') || sex.contains('ذكر')
      ? tr('رجل', 'Man')
      : sex.startsWith('f') || sex.contains('أنث')
          ? tr('امرأة', 'Woman')
          : tr('مريض', 'Patient');
  if (c.patientAge == null) return who;
  return '$who · ${tr('${c.patientAge} سنة', '${c.patientAge} years')}';
}

class _CaseCard extends StatelessWidget {
  const _CaseCard({required this.osceCase, required this.onTap});
  final OsceCase osceCase;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final sex = (osceCase.patientSex ?? '').toLowerCase();
    final isFemale = sex.startsWith('f') || sex.contains('أنث');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: pCard,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: pCardBorder),
          ),
          child: Row(
            children: [
              // صورة المريض — عنصر نائب الآن؛ تُستبدل بصورة/أفاتار الحالة لاحقًا.
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: pField,
                  shape: BoxShape.circle,
                  border: Border.all(color: pCardBorder),
                ),
                child: Icon(
                  isFemale ? Icons.face_3_outlined : Icons.face_6_outlined,
                  color: pMuted,
                  size: 30,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(osceCase.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(_patientDesc(osceCase),
                        style: const TextStyle(color: pMuted, fontSize: 13.5)),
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
