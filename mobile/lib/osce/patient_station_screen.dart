import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../focus/focus_bar.dart';
import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import '../services/auth_service.dart';
import 'patient_station_view.dart';
import 'station_url.dart';
import 'station_webview.dart';

/// شاشة المقابلة (OSCE) — تُفتح لحالة محدّدة فتبدأ جلستها مباشرة.
/// أندرويد/iOS: WebView داخل التطبيق بملء الشاشة ([StationWebViewScreen]).
/// الويب: iframe كما كان (+ زر فتح في تبويب جديد). غير ذلك (ديسكتوب، أو WebView
/// غير متوفّر): زر فتح المحطة في المتصفّح.
class PatientStationScreen extends StatelessWidget {
  const PatientStationScreen({
    super.key,
    required this.caseId,
    this.caseTitle,
    this.mode = StationMode.practice,
  });

  final int caseId;
  final String? caseTitle;

  /// يُختار من [showStationModeSheet] قبل فتح المحطة؛ يُمرَّر للصفحة في `?mode=`.
  final StationMode mode;

  static bool get _inAppWebView =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) &&
      WebViewPlatform.instance != null;

  /// فتح المحطة في المتصفّح. على الويب نفس المتصفّح (تبويب جديد) فيمرّ التوكن في
  /// الـfragment كما في الـiframe؛ خارجه لا يُسلَّم توكن الحساب لتطبيق آخر.
  Future<void> _openInBrowser() {
    final uri = buildStationUri(
      base: stationBaseUri(),
      caseId: caseId,
      mode: mode,
      apiBase: AuthService.baseUrl,
      token: kIsWeb ? AuthService.accessToken : null,
    );
    return launchUrl(uri,
        mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
        webOnlyWindowName: '_blank');
  }

  @override
  Widget build(BuildContext context) => FocusBarZone(mode: FocusBarMode.quiet, child: _station(context));

  Widget _station(BuildContext context) {
    if (_inAppWebView) return StationWebViewScreen(caseId: caseId, mode: mode);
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
                      if (kIsWeb)
                        IconButton(
                          key: const ValueKey('station-open-tab'),
                          onPressed: _openInBrowser,
                          icon: const Icon(Icons.open_in_new_rounded, color: pMuted),
                          tooltip: tr('فتح في تبويب جديد', 'Open in a new tab'),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: kIsWeb
                          ? patientStationView(
                              token: AuthService.accessToken,
                              apiBase: AuthService.baseUrl,
                              caseId: caseId,
                              mode: mode.param,
                            )
                          : _BrowserFallback(onOpen: _openInBrowser),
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

/// بلا WebView (ديسكتوب): المحطة تُفتح في المتصفّح.
class _BrowserFallback extends StatelessWidget {
  const _BrowserFallback({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr('تُفتح محطة المريض الافتراضي في المتصفّح على هذا الجهاز.',
                'On this device the virtual patient station opens in the browser.'),
            key: const ValueKey('station-browser-fallback'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: onOpen,
            style: ElevatedButton.styleFrom(
              backgroundColor: pTeal,
              foregroundColor: const Color(0xFF04121A),
              minimumSize: const Size(160, 46),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.open_in_new_rounded),
            label: Text(tr('فتح في المتصفّح', 'Open in browser'),
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}
