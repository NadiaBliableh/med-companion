import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_cards.dart';
import '../profile/profile_theme.dart';
import 'ecg_caliper_strip.dart';
import 'ecg_learn.dart';
import 'ecg_models.dart';
import 'ecg_scoring.dart';
import 'ecg_screens.dart';
import '../services/activity_reporter.dart';

/// هيكل شاشات ECG العريضة: نفس خلفية التطبيق، ورأس AppBar حقيقي (يحترم شريط الحالة
/// ونتوء الشاشة ويقلب سهم الرجوع في RTL)، وعرض حتى 1100 ليستفيد الشريط من الوضع الأفقي.
class _WideScaffold extends StatelessWidget {
  const _WideScaffold({required this.title, required this.child, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget child;

  static const double maxWidth = 1100;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        backgroundColor: pBackground,
        appBar: AppBar(
          backgroundColor: const Color(0xFF020914),
          surfaceTintColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          toolbarHeight: subtitle == null ? kToolbarHeight : 64,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: pMuted, fontSize: 12.5),
                ),
            ],
          ),
        ),
        body: GradientBackground(
          child: SafeArea(
            top: false, // الـAppBar أخذ الحافة العليا
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: maxWidth),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// صورة على خلفية بيضاء مع تكبير بإصبعين (InteractiveViewer).
class EcgZoomImage extends StatelessWidget {
  const EcgZoomImage({super.key, required this.asset, this.aspectRatio});
  final String asset;
  final double? aspectRatio; // null = يملأ المساحة المتاحة

  @override
  Widget build(BuildContext context) {
    final viewer = InteractiveViewer(
      minScale: 1,
      maxScale: 8,
      child: Image.asset(
        asset,
        fit: BoxFit.contain,
        width: double.infinity,
        errorBuilder: (_, _, _) =>
            const Center(child: Icon(Icons.broken_image_outlined, color: Colors.black38, size: 40)),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: ColoredBox(
        color: Colors.white,
        child: aspectRatio == null ? viewer : AspectRatio(aspectRatio: aspectRatio!, child: viewer),
      ),
    );
  }
}

/// عرض صورة بملء الشاشة (مفيد بتدوير الهاتف أفقيًا).
class _FullScreenImage extends StatelessWidget {
  const _FullScreenImage({required this.asset});
  final String asset;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(child: EcgZoomImage(asset: asset)),
            PositionedDirectional(
              top: 4,
              end: 4,
              child: IconButton(
                key: const ValueKey('ecg-fullscreen-close'),
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, color: Colors.black87),
                tooltip: tr('إغلاق', 'Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// تمرين واحد: الشريط، ثم المعدل، ثم النظم، ثم التصحيح والشرح.
class EcgExerciseScreen extends StatefulWidget {
  const EcgExerciseScreen({super.key, required this.session, required this.index, this.scoring});
  final EcgSession session;
  final int index;
  final EcgScoring? scoring;

  @override
  State<EcgExerciseScreen> createState() => _EcgExerciseScreenState();
}

class _EcgExerciseScreenState extends State<EcgExerciseScreen> {
  late int _index = widget.index;
  late final EcgScoring _scoring =
      widget.scoring ?? EcgScoring(hrToleranceBpm: widget.session.guide.hrToleranceBpm);
  final _hr = TextEditingController();
  EcgRhythm? _rhythm;
  bool _hint = false;
  String? _error;
  EcgAttempt? _result;

  EcgSession get _s => widget.session;
  EcgExercise get _e => _s.exercises[_index];

  @override
  void dispose() {
    _hr.dispose();
    super.dispose();
  }

  void _reset({int? index}) {
    setState(() {
      if (index != null) _index = index;
      _hr.clear();
      _rhythm = null;
      _hint = false;
      _error = null;
      _result = null;
    });
  }

  Future<void> _check() async {
    final hr = EcgScoring.parseHeartRate(_hr.text);
    final rhythm = _rhythm;
    if (hr == null) {
      setState(() => _error = tr('المعدل المطلوب: رقم بين 1 و400.', 'Heart rate: a number from 1 to 400.'));
      return;
    }
    if (rhythm == null) {
      setState(() => _error = tr('اختيار النظم مطلوب.', 'Choose a rhythm.'));
      return;
    }
    FocusScope.of(context).unfocus();
    final attempt = _scoring.grade(_e, hr, rhythm);
    setState(() {
      _error = null;
      _result = attempt;
    });
    await _s.store.save(attempt);
    _s.attempts = {..._s.attempts, attempt.exerciseId: attempt};
    ActivityReporter.record(ActivityKind.ecgExercise, attempt.exerciseId); // للـstreak، لا يُنتظر
  }

  @override
  Widget build(BuildContext context) {
    final total = _s.exercises.length;
    return _WideScaffold(
      title: tr('${ecgExerciseTitle(_index)} من $total', '${ecgExerciseTitle(_index)} of $total'),
      subtitle: _s.guide.stripInfo.text,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 720;
          final steps = [_step1(), _step2()];
          return ListView(
            key: const ValueKey('ecg-exercise-list'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              // الشريط مع المسطرة (اختيارية، لا تغيّر التصحيح). المفتاح بالتمرين: حالة المسطرة
              // تبدأ من جديد مع كل تمرين.
              EcgCaliperStrip(
                key: ValueKey('ecg-strip-${_e.id}'),
                exercise: _e,
                guide: _s.guide,
                compareEnabled: _result != null,
                below: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      const Icon(Icons.pinch_outlined, color: pMuted, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          tr('للتكبير: إصبعان على الصورة', 'Pinch the strip to zoom'),
                          style: const TextStyle(color: pMuted, fontSize: 12.5),
                        ),
                      ),
                      TextButton.icon(
                        key: const ValueKey('ecg-fullscreen'),
                        onPressed: () => Navigator.of(
                          context,
                        ).push(MaterialPageRoute(builder: (_) => _FullScreenImage(asset: _e.stripAsset))),
                        style: TextButton.styleFrom(foregroundColor: pTeal),
                        icon: const Icon(Icons.fullscreen, size: 20),
                        label: Text(tr('ملء الشاشة', 'Full screen')),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: steps[0]),
                    const SizedBox(width: 12),
                    Expanded(child: steps[1]),
                  ],
                )
              else ...[
                steps[0],
                const SizedBox(height: 12),
                steps[1],
              ],
              const SizedBox(height: 12),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _error!,
                    key: const ValueKey('ecg-error'),
                    style: const TextStyle(color: ecgBad, fontSize: 14),
                  ),
                ),
              if (_result == null) _checkButton() else _feedback(_result!),
              const SizedBox(height: 14),
              Text(
                tr(
                  'المصدر: ${_e.source} · السجل ${_e.ecgId} (CC BY 4.0)',
                  'Source: ${_e.source} · record ${_e.ecgId} (CC BY 4.0)',
                ),
                style: const TextStyle(color: pMuted, fontSize: 12),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _card({required String title, required List<Widget> children, Key? key}) => Container(
    key: key,
    padding: const EdgeInsets.all(14),
    decoration: cardDecoration(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        ...children,
      ],
    ),
  );

  Widget _step1() {
    final locked = _result != null;
    return _card(
      title: tr('الخطوة 1: معدل القلب', 'Step 1: heart rate'),
      children: [
        TextField(
          key: const ValueKey('ecg-hr-input'),
          controller: _hr,
          enabled: !locked,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(color: Colors.white, fontSize: 18),
          decoration: InputDecoration(
            filled: true,
            fillColor: pField,
            hintText: tr('مثلًا 75', 'e.g. 75'),
            hintStyle: const TextStyle(color: pMuted),
            suffixText: tr('نبضة/دقيقة', 'bpm'),
            suffixStyle: const TextStyle(color: pMuted),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: pCardBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: pCardBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: pTeal),
            ),
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        const SizedBox(height: 6),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('ecg-hint'),
            onPressed: () => setState(() => _hint = !_hint),
            style: TextButton.styleFrom(foregroundColor: pTeal),
            icon: Icon(_hint ? Icons.lightbulb : Icons.lightbulb_outline, size: 18),
            label: Text(tr('تلميح', 'Hint')),
          ),
        ),
        if (_hint)
          Container(
            key: const ValueKey('ecg-hint-text'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: pTeal.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: pTeal.withValues(alpha: 0.45)),
            ),
            child: Text(
              _s.guide.hrHint.text,
              style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.5),
            ),
          ),
      ],
    );
  }

  Widget _step2() {
    final locked = _result != null;
    return _card(
      title: tr('الخطوة 2: النظم', 'Step 2: rhythm'),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final r in EcgRhythm.values)
              ChoiceChip(
                key: ValueKey('ecg-rhythm-${r.code}'),
                label: Text(r.label),
                selected: _rhythm == r,
                onSelected: locked
                    ? null
                    : (_) => setState(() {
                        _rhythm = r;
                        _error = null;
                      }),
                showCheckmark: false,
                backgroundColor: pField,
                selectedColor: pTeal.withValues(alpha: 0.25),
                disabledColor: pField,
                side: BorderSide(color: _rhythm == r ? pTeal : pCardBorder),
                labelStyle: TextStyle(color: _rhythm == r ? pTeal : Colors.white, fontSize: 14),
              ),
          ],
        ),
      ],
    );
  }

  Widget _primary({
    required Key key,
    required String label,
    required IconData icon,
    VoidCallback? onPressed,
  }) => TealGlow(
    radius: 12,
    opacity: 0.30,
    blur: 22,
    child: SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton.icon(
        key: key,
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: pTeal,
          foregroundColor: const Color(0xFF04121A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: Icon(icon),
        label: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
    ),
  );

  Widget _checkButton() => _primary(
    key: const ValueKey('ecg-check'),
    label: tr('التحقق من الإجابة', 'Check the answer'),
    icon: Icons.fact_check_outlined,
    onPressed: _check,
  );

  Widget _verdict(bool ok, String title, String body, Key key) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(ok ? Icons.check_circle : Icons.cancel, color: ok ? ecgGood : ecgBad, size: 22),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(color: ok ? ecgGood : ecgBad, fontSize: 15, fontWeight: FontWeight.w700),
              ),
              Text(body, style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.4)),
            ],
          ),
        ),
      ],
    ),
  );

  /// خطأ في خطوة: رابط إلى بطاقة «تعلّم ECG» التي تشرحها («مراجعة البطاقة ②»).
  Widget _review(int n) => LearnReviewLink(
    buttonKey: ValueKey('ecg-review-card-$n'),
    number: n,
    onPressed: () => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EcgLearnScreen(
          session: _s,
          initialIndex: n - 1,
          finishLabel: tr('العودة للتمرين', 'Back to the exercise'),
          onFinish: (ctx) => Navigator.of(ctx).pop(),
        ),
      ),
    ),
  );

  Widget _feedback(EcgAttempt a) {
    final e = _e;
    final tol = ecgBpm(_scoring.hrToleranceBpm);
    final last = _index == _s.exercises.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card(
          key: const ValueKey('ecg-feedback'),
          title: tr('النتيجة: ${a.score} من 2', 'Result: ${a.score} of 2'),
          children: [
            _verdict(
              a.hrCorrect,
              tr('معدل القلب', 'Heart rate'),
              tr(
                'الإجابة: ${ecgBpm(a.hrAnswer)} · الصحيح: ${ecgBpm(e.hrTrue)} نبضة/دقيقة (المقبول ±$tol)',
                'Answered: ${ecgBpm(a.hrAnswer)} · correct: ${ecgBpm(e.hrTrue)} bpm (accepted ±$tol)',
              ),
              const ValueKey('ecg-verdict-hr'),
            ),
            if (!a.hrCorrect) _review(ecgLearnRateCard),
            _verdict(
              a.rhythmCorrect,
              tr('النظم', 'Rhythm'),
              tr(
                'الإجابة: ${a.rhythmAnswer.label} · الصحيح: ${e.rhythm.label}',
                'Answered: ${a.rhythmAnswer.label} · correct: ${e.rhythm.label}',
              ),
              const ValueKey('ecg-verdict-rhythm'),
            ),
            if (!a.rhythmCorrect) _review(ecgLearnRhythmCard),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: pField,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: pCardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('لماذا؟', 'Why?'),
                    style: const TextStyle(color: pTeal, fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    e.reason.text,
                    key: const ValueKey('ecg-reason'),
                    style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.5),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr(
                      'قراءة النظام من الصورة: ${ecgBpm(e.hrImage)} نبضة/دقيقة',
                      'The system read ${ecgBpm(e.hrImage)} bpm from the image',
                    ),
                    style: const TextStyle(color: pMuted, fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('ecg-stages'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => EcgStageViewerScreen(exercise: e, guide: _s.guide),
            ),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: pTeal,
            side: const BorderSide(color: pTeal),
            minimumSize: const Size.fromHeight(46),
          ),
          icon: const Icon(Icons.auto_awesome_motion_outlined, size: 20),
          label: Text(tr('كيف قرأها النظام؟', 'How did the system read it?')),
        ),
        const SizedBox(height: 10),
        _primary(
          key: const ValueKey('ecg-next'),
          label: last ? tr('العودة للقائمة', 'Back to the list') : tr('التمرين التالي', 'Next exercise'),
          icon: last ? Icons.list_alt : Icons.skip_next_rounded,
          onPressed: last ? () => Navigator.of(context).maybePop() : () => _reset(index: _index + 1),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          key: const ValueKey('ecg-retry'),
          onPressed: _reset,
          style: TextButton.styleFrom(foregroundColor: pMuted),
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(tr('إعادة المحاولة', 'Try again')),
        ),
      ],
    );
  }
}

/// كيف قرأ النظام الصورة: صفحة لكل مرحلة، الصورة بعرض الصفحة في الوسط مع تكبير بإصبعين،
/// وشرحها تحتها مباشرة. الصفحة تُمرَّر عموديًا فقط إذا لم تتسع للشاشة (هاتف أفقي)، فلا
/// يختفي الشرح أبدًا.
class EcgStageViewerScreen extends StatefulWidget {
  const EcgStageViewerScreen({super.key, required this.exercise, required this.guide});
  final EcgExercise exercise;
  final EcgGuide guide;

  @override
  State<EcgStageViewerScreen> createState() => _EcgStageViewerScreenState();
}

class _EcgStageViewerScreenState extends State<EcgStageViewerScreen> {
  final _pages = PageController();
  int _page = 0;

  // المساحة المحجوزة فوق الصورة وتحتها حين نصغّرها لتتسع الصفحة كلها
  static const double _titleSpace = 44;
  static const double _captionSpace = 96;
  static const double _minImageHeight = 120;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int to) =>
      _pages.animateToPage(to, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);

  Widget _stagePage(int i, BoxConstraints box) {
    final e = widget.exercise;
    final file = e.stages[i];
    final title = widget.guide.stage(file)?.title.text ?? file;
    final caption = e.caption(file, widget.guide);
    // عرض الصفحة كاملًا (مع هامش)، والارتفاع من نسبة الصورة؛ إن لم يتسع نصغّرها ونبقيها في الوسط
    final width = box.maxWidth - 32;
    final aspect = e.aspect(file);
    final fits = (box.maxHeight - _titleSpace - _captionSpace).clamp(_minImageHeight, double.infinity);
    final height = (width / aspect).clamp(0.0, fits).toDouble();
    return SingleChildScrollView(
      key: ValueKey('ecg-stage-page-$i'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: ConstrainedBox(
        // إن اتسعت الصفحة: المحتوى في وسطها عموديًا أيضًا، لا ملتصقًا بالأعلى
        constraints: BoxConstraints(minHeight: (box.maxHeight - 24).clamp(0.0, double.infinity)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Center(
              child: SizedBox(
                width: (height * aspect).clamp(0.0, width).toDouble(),
                height: height,
                child: EcgZoomImage(key: ValueKey('ecg-stage-image-$i'), asset: e.asset(file)),
              ),
            ),
            const SizedBox(height: 10),
            if (caption != null)
              Text(
                caption.text,
                key: ValueKey('ecg-stage-caption-$i'),
                style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.5),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stages = widget.exercise.stages;
    final rtl = appTextDirection == TextDirection.rtl;
    return _WideScaffold(
      title: tr('كيف قرأها النظام', 'How the system read it'),
      subtitle: tr('من الصورة إلى المعدل والنظم', 'From the image to rate and rhythm'),
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => PageView.builder(
                key: const ValueKey('ecg-stage-pages'),
                controller: _pages,
                itemCount: stages.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (_, i) => _stagePage(i, box),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: _page > 0 ? () => _go(_page - 1) : null,
                  icon: Icon(rtl ? Icons.chevron_right : Icons.chevron_left),
                  color: pTeal,
                  tooltip: tr('السابق', 'Previous'),
                ),
                Text(
                  '${_page + 1} / ${stages.length}',
                  key: const ValueKey('ecg-stage-counter'),
                  textDirection: TextDirection.ltr, // «3 / 5» لا «5 / 3» في RTL
                  style: const TextStyle(color: pMuted, fontSize: 14),
                ),
                IconButton(
                  key: const ValueKey('ecg-stage-next'),
                  onPressed: _page < stages.length - 1 ? () => _go(_page + 1) : null,
                  icon: Icon(rtl ? Icons.chevron_left : Icons.chevron_right),
                  color: pTeal,
                  tooltip: tr('التالي', 'Next'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
