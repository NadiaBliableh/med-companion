import 'package:flutter/material.dart';

import '../ai_tutor/ai_tutor.dart';
import '../body_explorer/body_explorer_screen.dart';
import '../city/city_controller.dart';
import '../focus/focus_bar.dart';
import '../focus/focus_controller.dart';
import '../focus/focus_end_screen.dart';
import '../l10n/app_language.dart';
import '../learn/learn_home_screen.dart';
import '../osce/osce_library_screen.dart';
import '../profile/local_lessons.dart';
import '../profile/profile_api.dart';
import '../profile/profile_screen.dart';
import '../profile/profile_theme.dart';
import '../services/activity_reporter.dart';
import '../services/app_lock.dart';
import '../services/auth_service.dart';

/// الإطار الرئيسي بعد تسجيل الدخول: تابات Learn و OSCE و Anatomy و Profile.
/// (Home وPractice وAI Tutor تنضاف لما تجهز شاشاتها.)
class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.loginBuilder});

  /// ارجعي منه LoginScreen (موجودة بـ main.dart)
  final Widget Function() loginBuilder;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late final ProfileApi _api;
  late final FocusController _focus;
  bool _focusEndOpen = false;
  static const _anatomyTab = 2;
  int _index = 0; // 0 = Learn, 1 = Patient, 2 = Anatomy, 3 = Profile

  // تاب الجسم يُبنى عند أول فتح فقط، ثم يبقى مركَّبًا حتى لا يضيع مكان الطالب فيه.
  bool _anatomyOpened = false;

  @override
  void initState() {
    super.initState();
    _api = ProfileApi(
      baseUrl: AuthService.baseUrl,
      readToken: () async => AuthService.accessToken,
      // خروج أو جلسة منتهية: يُمسَح أيضًا التوكن المحفوظ خلف قفل البصمة.
      clearToken: () async {
        AuthService.accessToken = null;
        await AppLock.onSignedOut();
      },
    );
    // أحداث النشاط للـstreak: نفس التوكن، وما بقي في الطابور يُعاد إرساله الآن (لا ننتظره).
    final reporter = ActivityReporter(send: ActivityReporter.apiSender(_api));
    ActivityReporter.instance = reporter;
    reporter.flush().ignore();
    CityController.of(_api).flush().ignore(); // تخطيط مدينة لم يصل الخادم سابقًا
    // جلسة لم تنتهِ قبل إغلاق التطبيق تعود وحدها في شريط المؤقّت.
    _focus = FocusController.of(_api)..addListener(_showFocusEnd);
    FocusBarZone.current.addListener(_showFocusEnd);
    appLanguage.addListener(_onLanguageChanged);
  }

  /// انتهت جلسة تركيز: شاشة النهاية، بعد الخروج من المحطة أو المدينة أو شاشة القفل.
  void _showFocusEnd() {
    if (_focus.phase != FocusPhase.done || _focusEndOpen) return;
    // بعد الإطار التالي: شاشة القفل عند الرجوع من الخلفية تكون قد ظهرت.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) async {
        if (!mounted ||
            _focusEndOpen ||
            _focus.phase != FocusPhase.done ||
            FocusBarZone.current.value.index >= FocusBarMode.quiet.index) {
          return;
        }
        _focusEndOpen = true;
        await openFocusEnd(context, controller: _focus, api: _api, onSignedOut: _signedOut);
        _focusEndOpen = false;
      })
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    appLanguage.removeListener(_onLanguageChanged);
    FocusBarZone.current.removeListener(_showFocusEnd);
    _focus.removeListener(_showFocusEnd);
    FocusController.detach(_api);
    super.dispose();
  }

  void _onLanguageChanged() {
    if (mounted) setState(() {});
  }

  void _signedOut() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => widget.loginBuilder()),
      (route) => false,
    );
  }

  // الصفحة تنبني من جديد عند تبديل التاب، فالبيانات تنطلب كل مرة تنفتح الشاشة
  Widget _page() {
    switch (_index) {
      case 1:
        return OsceLibraryScreen(
            key: const ValueKey('osce'), api: _api, onSignedOut: _signedOut);
      case 3:
        return ProfileScreen(
            key: const ValueKey('profile'),
            api: _api,
            onSignedOut: _signedOut,
            localLessons: countLocalLessons);
      default:
        return LearnHomeScreen(
            key: const ValueKey('learn'), api: _api, onSignedOut: _signedOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_anatomyOpened)
              BodyExplorerScreen(
                key: const ValueKey('anatomy'),
                active: _index == _anatomyTab,
              ),
            if (_index != _anatomyTab) _page(),
          ],
        ),
        // المدرّس الذكي على تاب Learn فقط (لا فوق OSCE ولا Profile).
        floatingActionButton: _index == 0 ? AiTutorLauncher(api: _api) : null,
        bottomNavigationBar: NavigationBar(
          backgroundColor: pCard,
          indicatorColor: pTeal.withValues(alpha: 0.18),
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() {
            _index = i;
            if (i == _anatomyTab) _anatomyOpened = true;
          }),
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.menu_book_outlined, color: pMuted),
              selectedIcon: const Icon(Icons.menu_book, color: pTeal),
              label: tr('تعلّم', 'Learn'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.assignment_outlined, color: pMuted),
              selectedIcon: const Icon(Icons.assignment, color: pTeal),
              label: tr('OSCE', 'OSCE'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.accessibility_new_outlined, color: pMuted),
              selectedIcon: const Icon(Icons.accessibility_new, color: pTeal),
              label: tr('الجسم', 'Anatomy'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.person_outline, color: pMuted),
              selectedIcon: const Icon(Icons.person, color: pTeal),
              label: tr('الملف الشخصي', 'Profile'),
            ),
          ],
        ),
      ),
    );
  }
}
