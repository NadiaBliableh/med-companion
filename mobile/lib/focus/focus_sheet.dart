// زر «جلسة تركيز» وورقة البدء. ضغطتان على الأكثر: الزر، ثم «بدء» بآخر اختيار.
import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'focus_controller.dart';
import 'focus_models.dart';
import 'focus_screen.dart';

const Color focusInk = Color(0xFF04121A);

final ButtonStyle focusPrimary = ElevatedButton.styleFrom(
  backgroundColor: pTeal,
  foregroundColor: focusInk,
  disabledBackgroundColor: pTrack,
  disabledForegroundColor: pMuted,
  minimumSize: const Size(64, 48),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

final ButtonStyle focusOutline = OutlinedButton.styleFrom(
  foregroundColor: pTeal,
  side: const BorderSide(color: pTeal),
  minimumSize: const Size(64, 48),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

/// زر البدء في Learn وخطة الدراسة والملف الشخصي.
class FocusEntryButton extends StatefulWidget {
  const FocusEntryButton({super.key, required this.api, required this.onSignedOut, this.onClosed, this.controller});
  final ProfileApi api;
  final VoidCallback onSignedOut;

  /// بعد إغلاق شاشة الجلسة (لتحديث وقت الدراسة).
  final VoidCallback? onClosed;
  final FocusController? controller; // للاختبارات

  @override
  State<FocusEntryButton> createState() => _FocusEntryButtonState();
}

class _FocusEntryButtonState extends State<FocusEntryButton> {
  Future<void> _open() => startFocus(context,
      api: widget.api, onSignedOut: widget.onSignedOut, onClosed: widget.onClosed, controller: widget.controller);

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: const ValueKey('focus-entry'),
          onPressed: _open,
          style: focusOutline,
          icon: const Icon(Icons.timer_outlined),
          label: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              tr('جلسة تركيز', 'Focus session'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      );
}

/// زر «جلسة تركيز»، وزر «بدء» في بطاقة المدينة الفارغة.
Future<void> startFocus(
  BuildContext context, {
  required ProfileApi api,
  required VoidCallback onSignedOut,
  VoidCallback? onClosed,
  FocusController? controller,
}) async {
  final c = controller ?? FocusController.of(api);
  await c.ready;
  if (!context.mounted) return;
  // جلسة لم تنتهِ أو نتيجة لم تُعرض: الرجوع إليها أولًا.
  if (c.phase == FocusPhase.idle) {
    final choice = await showFocusSheet(context, c);
    if (choice == null) return;
    await c.start(choice);
    if (!context.mounted) return;
  }
  await openFocusScreen(context, controller: c, api: api, onSignedOut: onSignedOut);
  if (context.mounted) onClosed?.call();
}

Future<FocusChoice?> showFocusSheet(BuildContext context, FocusController controller) =>
    showModalBottomSheet<FocusChoice>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pCard,
      constraints: const BoxConstraints(maxWidth: PageWidth.form + 2 * pageMargin),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Directionality(textDirection: appTextDirection, child: _FocusSheet(controller)),
    );

class _FocusSheet extends StatefulWidget {
  const _FocusSheet(this.controller);
  final FocusController controller;

  @override
  State<_FocusSheet> createState() => _FocusSheetState();
}

class _FocusSheetState extends State<_FocusSheet> {
  late FocusActivity _activity = widget.controller.last.activity;
  late int _minutes = widget.controller.last.minutes;
  late bool _custom = !FocusLength.presets.contains(_minutes);
  late bool _alerts = widget.controller.alerts;

  static const _icons = {
    FocusActivity.plan: Icons.event_repeat_outlined,
    FocusActivity.lesson: Icons.menu_book_outlined,
    FocusActivity.cards: Icons.style_outlined,
    FocusActivity.quiz: Icons.quiz_outlined,
    FocusActivity.body: Icons.accessibility_new_outlined,
    FocusActivity.outside: Icons.local_library_outlined,
  };

  Widget _chip(String key, String label, bool selected, VoidCallback onTap, {IconData? icon}) => ChoiceChip(
        key: ValueKey(key),
        avatar: icon == null ? null : Icon(icon, size: 18, color: selected ? pTeal : pMuted),
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(onTap),
        showCheckmark: false,
        backgroundColor: pField,
        selectedColor: pTeal.withValues(alpha: 0.25),
        side: BorderSide(color: selected ? pTeal : pCardBorder),
        labelStyle: TextStyle(color: selected ? pTeal : Colors.white, fontSize: 14.5),
      );

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(text, style: const TextStyle(color: pMuted, fontSize: 14)),
      );

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('جلسة تركيز', 'Focus session'),
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 16),
                  _heading(tr('ماذا ندرس؟', 'What to study?')),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final a in FocusActivity.values)
                        _chip('focus-activity-${a.code}', a.label, _activity == a, () => _activity = a,
                            icon: _icons[a]),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _heading(tr('المدة', 'Length')),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final m in FocusLength.presets)
                        _chip('focus-minutes-$m', minutesLabel(m), !_custom && _minutes == m, () {
                          _custom = false;
                          _minutes = m;
                        }),
                      _chip('focus-minutes-custom', tr('مدة أخرى', 'Custom'), _custom, () => _custom = true),
                    ],
                  ),
                  if (_custom)
                    Row(
                      children: [
                        Expanded(
                          child: Slider(
                            key: const ValueKey('focus-slider'),
                            value: _minutes.toDouble(),
                            min: FocusLength.min.toDouble(),
                            max: FocusLength.max.toDouble(),
                            divisions: (FocusLength.max - FocusLength.min) ~/ FocusLength.step,
                            activeColor: pTeal,
                            inactiveColor: pTrack,
                            semanticFormatterCallback: (v) => minutesLabel(v.round()),
                            onChanged: (v) => setState(() => _minutes = v.round()),
                          ),
                        ),
                        Text(minutesLabel(_minutes),
                            key: const ValueKey('focus-custom-label'),
                            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      key: const ValueKey('focus-alerts'),
                      contentPadding: EdgeInsets.zero,
                      activeThumbColor: pTeal,
                      title: Text(tr('صوت واهتزاز عند النهاية', 'Sound and vibration at the end'),
                          style: const TextStyle(color: Colors.white, fontSize: 14.5)),
                      value: _alerts,
                      onChanged: (v) {
                        setState(() => _alerts = v);
                        widget.controller.setAlerts(v);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          // ظاهر دائمًا، مهما كبر الخط.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: ElevatedButton.icon(
              key: const ValueKey('focus-start'),
              onPressed: () => Navigator.of(context).pop(FocusChoice(activity: _activity, minutes: _minutes)),
              style: focusPrimary,
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(tr('بدء', 'Start'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      );
}
