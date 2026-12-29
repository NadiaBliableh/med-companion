import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../focus/focus_bar.dart';
import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import 'body_credits_screen.dart';
import 'body_explorer_view.dart';

/// تاب «الجسم»: شريط علوي، سطر المصادر، ثم العارض بكامل المساحة.
///
/// يبقى مركَّبًا بين التابات (المستضيف يبنيه عند أول فتح فقط) فلا يضيع مكان الطالب،
/// ويُحرَّر العارض إذا قلّت الذاكرة:
/// - التاب مخفي ⇒ فورًا، ويُحمَّل من جديد عند الرجوع.
/// - التاب ظاهر ⇒ عند مغادرته، حتى لا يختفي النموذج أثناء الاستعمال.
class BodyExplorerScreen extends StatefulWidget {
  const BodyExplorerScreen({super.key, required this.active});
  final bool active;

  @override
  State<BodyExplorerScreen> createState() => _BodyExplorerScreenState();
}

class _BodyExplorerScreenState extends State<BodyExplorerScreen>
    with WidgetsBindingObserver {
  late bool _loaded = widget.active;
  bool _releaseOnLeave = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant BodyExplorerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active) {
      _loaded = true;
    } else if (_releaseOnLeave) {
      _releaseOnLeave = false;
      _loaded = false;
    }
  }

  @override
  void didHaveMemoryPressure() {
    if (!_loaded) return;
    if (!widget.active) {
      setState(() => _loaded = false);
      return;
    }
    // أندرويد يرسل هذا التنبيه أيضًا عند كل خروج عادي للخلفية؛ لا نعدّه نقصًا.
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) {
      _releaseOnLeave = true;
    }
  }

  // opaque: false يُبقي العارض مرسومًا تحت الشاشة: المتصفّح يعيد تحميل أي iframe
  // يخرج من الصفحة.
  void _openCredits() => Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      pageBuilder: (_, _, _) => const BodyCreditsScreen(),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    // على الويب يبقى مرسومًا تحت التاب الظاهر (لنفس سبب الـiframe)، ومعطّلًا.
    return FocusBarZone(
      mode: FocusBarMode.slim,
      enabled: active,
      child: Offstage(
        offstage: !active && !kIsWeb,
        child: ExcludeSemantics(
          excluding: !active,
          child: ExcludeFocus(
            excluding: !active,
            child: IgnorePointer(
              ignoring: !active,
              child: TickerMode(
                enabled: active,
                child: Directionality(
                  textDirection: appTextDirection,
                  child: _scaffold(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _scaffold() => Scaffold(
    appBar: AppBar(
      backgroundColor: pBackground,
      surfaceTintColor: Colors.transparent,
      automaticallyImplyLeading: false,
      title: Text(
        tr('الجسم', 'Anatomy'),
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
      ),
      actions: [
        IconButton(
          key: const ValueKey('body-credits-button'),
          tooltip: tr('المصادر والتراخيص', 'Credits and licences'),
          onPressed: _openCredits,
          icon: const Icon(Icons.info_outline, color: pMuted),
        ),
      ],
    ),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ظاهر دائمًا: سطر المصادر داخل العارض مخفي خلف القائمة على الشاشات الصغيرة.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            tr(
              'النماذج: Z-Anatomy وHuman Reference Atlas. الأوصاف لم تتم مراجعتها طبيًا بعد.',
              'Models: Z-Anatomy and Human Reference Atlas. Descriptions are not medically reviewed yet.',
            ),
            key: const ValueKey('body-credit-line'),
            style: const TextStyle(color: pMuted, fontSize: 12, height: 1.35),
          ),
        ),
        Expanded(
          child: _loaded
              ? BodyExplorerView(
                  language: appLanguage.value,
                  active: widget.active,
                )
              : const SizedBox.shrink(),
        ),
      ],
    ),
  );
}
