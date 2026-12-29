// زر «بدء التركيز»: ضغطة واحدة تبدأ العدّ، بلا أي اختيار. الباقي في شريط المؤقّت.
import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import 'focus_controller.dart';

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

/// زر البدء في Learn وخطة الدراسة والملف الشخصي. أثناء جلسة: لا شيء (المؤقّت في الأعلى).
class FocusEntryButton extends StatefulWidget {
  const FocusEntryButton({super.key, required this.api, this.margin = EdgeInsets.zero});
  final ProfileApi api;
  final EdgeInsets margin;

  @override
  State<FocusEntryButton> createState() => _FocusEntryButtonState();
}

class _FocusEntryButtonState extends State<FocusEntryButton> {
  late final FocusController _c = FocusController.of(widget.api);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _c,
        builder: (_, _) => _c.active != null
            ? const SizedBox.shrink()
            : Padding(
                padding: widget.margin,
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('focus-entry'),
                    onPressed: _c.start,
                    style: focusOutline,
                    icon: const Icon(Icons.timer_outlined),
                    label: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        tr('بدء التركيز', 'Start focus'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              ),
      );
}
