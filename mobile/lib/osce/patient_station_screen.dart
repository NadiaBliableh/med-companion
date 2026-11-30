import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import '../services/auth_service.dart';
import 'patient_station_view.dart';

/// شاشة محطة المريض الافتراضي (OSCE) داخل التطبيق.
/// تمرّر توكن الطالب وعنوان الباك-إند للصفحة فتبدأ الجلسة بلا تسجيل دخول ثانٍ.
class PatientStationScreen extends StatelessWidget {
  const PatientStationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: pBackground,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  const Icon(Icons.local_hospital_outlined, color: pTeal),
                  const SizedBox(width: 8),
                  Text(
                    tr('المريض الافتراضي', 'Virtual Patient'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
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
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
