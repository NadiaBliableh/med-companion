// شاشة نهاية الجلسة: الدقائق، الجديد في المدينة، «فتح مدينتي»، و«جلسة أخرى».
import 'package:flutter/material.dart';

import '../city/city_screen.dart';
import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'focus_button.dart';
import 'focus_controller.dart';
import 'focus_models.dart';

/// يعرض نتيجة الجلسة التي انتهت الآن، ثم يبدأ جلسة أخرى إن طُلبت.
Future<void> openFocusEnd(
  BuildContext context, {
  required FocusController controller,
  required ProfileApi api,
  required VoidCallback onSignedOut,
}) async {
  final again = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(
      builder: (context) => FocusEndScreen(
        controller: controller,
        // المدينة تنتظر وصول الجلسة التي انتهت الآن، فتظهر ساعاتها.
        onOpenCity: () => openCityScreen(context, api: api, onSignedOut: onSignedOut, after: controller.flush()),
      ),
    ),
  );
  if (again == true) {
    await controller.start();
  } else {
    controller.close();
  }
}

class FocusEndScreen extends StatefulWidget {
  const FocusEndScreen({super.key, required this.controller, required this.onOpenCity});
  final FocusController controller;
  final VoidCallback onOpenCity;

  @override
  State<FocusEndScreen> createState() => _FocusEndScreenState();
}

class _FocusEndScreenState extends State<FocusEndScreen> {
  // تبقى ظاهرة أثناء حركة الإغلاق، بعد أن يمسحها المتحكّم.
  late final FocusResult _r = widget.controller.result!;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([widget.controller, appLanguage]),
        builder: (context, _) => Directionality(
          textDirection: appTextDirection,
          child: Scaffold(
            backgroundColor: pBackground,
            body: GradientBackground(
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(pageMargin),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: PageWidth.form),
                      child: _content(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _content() {
    final short = _r.status == FocusSaveStatus.tooShort;
    final minutes = minutesLabel(_r.activeSeconds ~/ 60);
    return Column(
      key: const ValueKey('focus-done'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(short ? Icons.self_improvement : Icons.check_circle_outline, color: pTeal, size: 64),
        const SizedBox(height: 12),
        Text(short ? tr('لا بأس', "That's fine") : tr('عمل رائع! $minutes', 'Well done! $minutes'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (_r.limitReached) ...[
          _muted(
              'focus-limit',
              tr('توقّف المؤقّت عند 3 ساعات، وهو أطول وقت لجلسة واحدة. الوقت كله محسوب، والآن وقت مناسب للراحة.',
                  'The timer stopped at 3 hours, the longest a single session can be. All of it counts, and now is a good time to rest.')),
          const SizedBox(height: 8),
        ],
        _muted('focus-status', _status()),
        if (_r.newCities.isNotEmpty || _r.newItems.isNotEmpty) ...[const SizedBox(height: 16), _news()],
        const SizedBox(height: 6),
        if (!short)
          _wide(ElevatedButton(
            key: const ValueKey('focus-city'),
            onPressed: widget.onOpenCity,
            style: focusPrimary,
            child: Text(tr('فتح مدينتي', 'Open my city'), textAlign: TextAlign.center),
          )),
        _wide(OutlinedButton(
          key: const ValueKey('focus-another'),
          onPressed: () => Navigator.of(context).pop(true),
          style: focusOutline,
          child: Text(tr('جلسة أخرى', 'Another session'), textAlign: TextAlign.center),
        )),
        _wide(TextButton(
          key: const ValueKey('focus-close'),
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: pMuted, minimumSize: const Size(64, 48)),
          child: Text(tr('إغلاق', 'Close')),
        )),
      ],
    );
  }

  String _status() {
    final total = _r.totalSeconds;
    return switch (_r.status) {
      FocusSaveStatus.tooShort =>
        tr('الجلسة أقل من دقيقة، فلم تُحفظ.', 'The session was under a minute, so it was not saved.'),
      FocusSaveStatus.sending => tr('جارٍ الحفظ…', 'Saving…'),
      FocusSaveStatus.saved => total == null
          ? tr('تم الحفظ.', 'Saved.')
          : tr('تم الحفظ. مجموع وقت الدراسة: ${formatDuration(total)}',
              'Saved. Total study time: ${formatDuration(total)}'),
      FocusSaveStatus.queued => tr('محفوظة على هذا الجهاز، وتُرسل عند عودة الاتصال.',
          'Saved on this device. It will be sent when you are back online.'),
      FocusSaveStatus.refused => _r.refusal ?? tr('لم يقبل الخادم هذه الجلسة.', 'The server did not accept this session.'),
    };
  }

  Widget _muted(String key, String text) => Text(text,
      key: ValueKey(key),
      textAlign: TextAlign.center,
      style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4));

  Widget _wide(Widget button) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: SizedBox(width: double.infinity, child: button),
      );

  Widget _news() => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: cardDecoration(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final c in _r.newCities)
              _row('focus-new-city', Icons.location_city, tr('مدينة جديدة: ${c.text}', 'New city: ${c.text}')),
            if (_r.newItems.isNotEmpty)
              _row(
                'focus-new-items',
                Icons.auto_awesome,
                tr('جديد في المدينة: ${_r.newItems.map((i) => i.text).join('، ')}',
                    'New in your city: ${_r.newItems.map((i) => i.text).join(', ')}'),
              ),
          ],
        ),
      );

  Widget _row(String key, IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: pTeal, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  key: ValueKey(key), style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.35)),
            ),
          ],
        ),
      );
}
