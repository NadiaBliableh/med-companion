import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import '../services/auth_service.dart';
import 'patient_station_view.dart';

/// شاشة المقابلة (OSCE) — تُفتح لحالة محدّدة فتبدأ جلستها مباشرة داخل iframe.
/// تمرّر توكن الطالب وعنوان الباك-إند و[caseId] للصفحة فتدخل المقابلة بلا اختيار.
class PatientStationScreen extends StatelessWidget {
  const PatientStationScreen({super.key, required this.caseId, this.caseTitle});

  final int caseId;
  final String? caseTitle;

  @override
  Widget build(BuildContext context) {
    final rtl = appTextDirection == TextDirection.rtl;
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 10, 16, 6),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: Icon(rtl ? Icons.arrow_forward : Icons.arrow_back,
                            color: Colors.white),
                        tooltip: tr('رجوع', 'Back'),
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        child: Text(
                          caseTitle ?? tr('مقابلة المريض', 'Patient interview'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: patientStationView(
                        token: AuthService.accessToken,
                        apiBase: AuthService.baseUrl,
                        caseId: caseId,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
