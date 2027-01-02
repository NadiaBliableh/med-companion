// خاتمة واحدة لكل الدروس (المريض أولًا، المختبرات، OSCE Prep، دروس cv_*): تم + اسم الدرس،
// ما تعلّمته (نقاط الدرس نفسها حرفيًا)، ما أُضيف إلى المراجعة، زر الخطوة التالية، ورابط المادة.
// تأتي بعد ما يعرضه كل درس في نهايته (النتيجة، العودة إلى اللغز...) ولا تكرّر شيئًا منه.
import 'package:flutter/material.dart';

import '../curriculum/learn_kind.dart';
import '../curriculum/learn_nav.dart';
import '../curriculum/learn_path.dart';
import '../curriculum/spiral_models.dart';
import '../curriculum/spiral_screens.dart' show spiralLinkTitle;
import '../l10n/app_language.dart';
import '../osce_prep/prep_content_text.dart';
import '../osce_prep/prep_models.dart';
import '../osce_prep/prep_progress.dart';
import '../osce_prep/prep_repository.dart';
import '../profile/profile_theme.dart';
import '../study/card_bank.dart';
import '../study/study_screens.dart' show StudyServices;

/// أكثر ما يُعرض من نقاط الدرس.
const int lessonEndingMaxPoints = 3;

/// «بطاقة واحدة»، «بطاقتان»، «5 بطاقات»، «12 بطاقة».
String reviewCardsLabel(int n) => tr(
      switch (n) {
        1 => 'بطاقة واحدة',
        2 => 'بطاقتان',
        >= 3 && <= 10 => '$n بطاقات',
        _ => '$n بطاقة',
      },
      n == 1 ? '1 card' : '$n cards',
    );

/// يسجّل فتح درس cv_* (وإنهاءه) في مخزن تقدّم الدروس نفسه، لصفحة Learn وبطاقة «المتابعة».
Future<void> recordServerLesson(String? lessonKey, {bool finished = false, PrepProgressStore? store}) async {
  if (lessonKey == null || lessonKey.isEmpty) return;
  try {
    final s = store ?? LearnNav.fallback.prep;
    final all = await s.load();
    final p = all.of(lessonKey)..markOpened();
    if (finished) p.completed = true;
    await s.save(all);
  } catch (_) {} // علامة على الجهاز فقط: لا توقف الدرس
}

class _Loaded {
  const _Loaded({required this.cards, this.catalog, this.item, this.next});
  final int cards;
  final PrepCatalog? catalog;
  final LearnItem? item; // مكان الدرس في المنهج؛ null = غير مربوط
  final LearnNext? next;
}

class LessonEnding extends StatefulWidget {
  const LessonEnding({
    super.key,
    required this.lessonId,
    required this.title,
    this.keyPoints = const [],
    this.stationIsMain = false,
    this.store,
    this.bundle,
  });

  /// مفتاح الدرس في مخزن التقدّم وفي المنهج (id الدرس، أو lesson_key لدروس الخادم).
  final String lessonId;
  final String title;

  /// نقاط الدرس كما هي في ملفه. فارغة ⇒ لا يظهر «ما تعلّمته» (الدرس بلا نقاط، أو يعرضها هو
  /// في شاشة نهايته فلا تتكرّر).
  final List<String> keyPoints;

  /// للدرس زر محطة أساسي يعرضه هو (من السنة الرابعة): زر الخطوة التالية هنا يصير ثانويًا.
  final bool stationIsMain;

  final PrepProgressStore? store; // مخزن الدرس نفسه؛ null = تخزين الجهاز
  final AssetBundle? bundle; // null = ملفات التطبيق

  @override
  State<LessonEnding> createState() => _LessonEndingState();
}

class _LessonEndingState extends State<LessonEnding> {
  static CardBankLoader? _appBank; // بنك ملفات التطبيق يُبنى مرة واحدة
  _Loaded? _data;
  bool _started = false;

  LearnOrigin? get _origin => LearnOrigin.maybeOf(context);
  LearnNav get _nav => _origin?.nav ?? LearnNav.fallback;

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_onLanguage);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    appLanguage.removeListener(_onLanguage);
    super.dispose();
  }

  void _onLanguage() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final nav = _nav;
    final subjectId = _origin?.subjectId;
    final bundle = widget.bundle ?? nav.bundle;
    var cards = 0;
    try {
      final loader = bundle == null ? (_appBank ??= CardBankLoader()) : CardBankLoader(bundle: bundle);
      cards = (await loader.load()).cards.where((c) => c.lessonId == widget.lessonId).length;
    } catch (_) {} // بلا بنك: لا يظهر سطر المراجعة
    _Loaded data = _Loaded(cards: cards);
    try {
      final curriculum = await SpiralRepository(bundle: bundle).load();
      final catalog = await PrepRepository(bundle: bundle).catalog();
      final progress = await SpiralLocalProgress.load(
        prepStore: widget.store ?? nav.prep,
        ecgStore: nav.ecgStore ?? StudyServices.defaultEcgStore(),
        abgStore: nav.abgStore ?? StudyServices.defaultAbgStore(),
      );
      final item = learnLocate(curriculum, widget.lessonId, subjectId: subjectId);
      data = _Loaded(
        cards: cards,
        catalog: catalog,
        item: item,
        next: item == null ? const LearnNext.allSubjects() : learnNext(curriculum, item, progress),
      );
    } catch (_) {
      data = _Loaded(cards: cards, next: const LearnNext.allSubjects());
    }
    if (mounted) setState(() => _data = data);
  }

  void _openNext(_Loaded d) {
    final next = d.next!;
    final nav = _nav;
    final catalog = d.catalog;
    switch (next.kind) {
      case LearnNextKind.item when catalog != null:
        final item = next.item!;
        openLearnLink(context,
            nav: nav,
            subject: item.subject,
            link: item.link,
            title: spiralLinkTitle(item.link, catalog),
            fromSubject: _origin?.fromSubject ?? false,
            replace: true);
      case LearnNextKind.subject when catalog != null:
        openLearnSubject(context, nav: nav, subject: next.subject!, catalog: catalog, replace: true);
      default:
        openAllSubjects(context, nav: nav, replace: true);
    }
  }

  void _openSubject(_Loaded d) {
    final subject = d.item!.subject;
    final origin = _origin;
    // شاشة المادة تحت الدرس (أو المادة درس واحد): رجوع فقط، بلا شاشة مكرّرة.
    if ((origin != null && origin.fromSubject && origin.subjectId == subject.id) || subject.links.length == 1) {
      Navigator.of(context).maybePop();
    } else {
      openLearnSubject(context, nav: _nav, subject: subject, catalog: d.catalog!, replace: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final points = widget.keyPoints.take(lessonEndingMaxPoints).toList();
    return Directionality(
      textDirection: appTextDirection,
      child: Container(
        key: const ValueKey('lesson-ending'),
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: cardDecoration(glow: true),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle, color: learnFinishedColor, size: 22),
                const SizedBox(width: 8),
                Text(tr('تم', 'Done'),
                    key: const ValueKey('ending-done'),
                    style: const TextStyle(color: learnFinishedColor, fontSize: 15, fontWeight: FontWeight.w800)),
              ],
            ),
            const SizedBox(height: 6),
            Text(widget.title,
                key: const ValueKey('ending-title'),
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
            if (points.isNotEmpty) ...[
              const SizedBox(height: 16),
              _heading(tr('ما تعلّمته', 'What you learned')),
              const SizedBox(height: 8),
              Column(
                key: const ValueKey('ending-learned'),
                children: [
                  for (var i = 0; i < points.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        textDirection: prepContentDirection, // محتوى الدرس إنجليزي: النقطة عن يساره
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 7),
                            child: Icon(Icons.circle, color: pTeal, size: 7),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: PrepContentText(points[i],
                                textKey: ValueKey('ending-point-$i'),
                                style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.45)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            if (d != null && d.cards > 0) ...[
              const SizedBox(height: 10),
              Row(
                key: const ValueKey('ending-cards'),
                children: [
                  const Icon(Icons.event_repeat_outlined, color: pTeal, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr('أُضيف إلى مراجعتك: ${reviewCardsLabel(d.cards)}',
                          'Added to your review: ${reviewCardsLabel(d.cards)}'),
                      style: const TextStyle(color: Colors.white, fontSize: 14.5),
                    ),
                  ),
                ],
              ),
            ],
            if (d != null && d.next != null) ...[
              const SizedBox(height: 18),
              _heading(tr('الخطوة التالية', 'Next step')),
              const SizedBox(height: 8),
              _nextButton(d),
              if (d.item != null && d.catalog != null) ...[
                const SizedBox(height: 4),
                Center(
                  child: TextButton(
                    key: const ValueKey('ending-subject'),
                    onPressed: () => _openSubject(d),
                    style: TextButton.styleFrom(foregroundColor: pTeal, minimumSize: const Size(48, 48)),
                    child: Text(
                      tr('العودة إلى ${d.item!.subject.title.text}', 'Back to ${d.item!.subject.title.text}'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _heading(String text) =>
      Text(text, style: const TextStyle(color: pTeal, fontSize: 13.5, fontWeight: FontWeight.w800));

  Widget _nextButton(_Loaded d) {
    final next = d.next!;
    final catalog = d.catalog;
    final IconData icon;
    final String label;
    switch (next.kind) {
      case LearnNextKind.item when catalog != null:
        final link = next.item!.link;
        icon = link.learnKind.icon;
        label = '${link.learnKind.label}: ${spiralLinkTitle(link, catalog)}';
      case LearnNextKind.subject when catalog != null:
        icon = Icons.school_outlined;
        label = tr('المادة التالية: ${next.subject!.title.text}', 'Next subject: ${next.subject!.title.text}');
      default:
        icon = Icons.grid_view_outlined;
        label = tr('كل المواد', 'All subjects');
    }
    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 8),
        Flexible(
          child: Text(label,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
        ),
      ],
    );
    const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 13);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return SizedBox(
      width: double.infinity,
      child: widget.stationIsMain
          // للدرس زر محطة أساسي فوق: هذا ثانوي.
          ? OutlinedButton(
              key: const ValueKey('ending-next'),
              onPressed: () => _openNext(d),
              style: OutlinedButton.styleFrom(
                  foregroundColor: pTeal,
                  side: const BorderSide(color: pTeal),
                  padding: padding,
                  minimumSize: const Size(48, 48),
                  shape: shape),
              child: child,
            )
          : ElevatedButton(
              key: const ValueKey('ending-next'),
              onPressed: () => _openNext(d),
              style: ElevatedButton.styleFrom(
                  backgroundColor: pTeal,
                  foregroundColor: const Color(0xFF04121A),
                  padding: padding,
                  minimumSize: const Size(48, 48),
                  shape: shape),
              child: child,
            ),
    );
  }
}
