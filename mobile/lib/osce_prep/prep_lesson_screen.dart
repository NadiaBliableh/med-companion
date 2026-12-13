import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../osce/osce_models.dart';
import '../osce/patient_station_screen.dart';
import '../profile/profile_theme.dart';
import 'prep_models.dart';
import 'prep_repository.dart';
import 'prep_screens.dart';
import 'prep_values.dart';

const Color _good = Color(0xFF34D399);
const Color _bad = Color(0xFFFF8A80);

const TextStyle _titleStyle =
    TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700);
const TextStyle _bodyStyle = TextStyle(color: Colors.white, fontSize: 15, height: 1.45);
const TextStyle _detailStyle = TextStyle(color: pMuted, fontSize: 14, height: 1.45);

String _norm(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// شاشة الدرس: سؤال افتتاحي، ثم «أهم النقاط»، ثم الأقسام كبطاقات قابلة للطي،
/// ثم زر «تدرّب على محطة» والكويز.
class PrepLessonScreen extends StatefulWidget {
  const PrepLessonScreen({
    super.key,
    required this.lessonRef,
    required this.repository,
    this.loadCases,
  });
  final PrepLessonRef lessonRef;
  final PrepRepository repository;
  final PrepCaseLoader? loadCases;

  @override
  State<PrepLessonScreen> createState() => _PrepLessonScreenState();
}

class _PrepLessonScreenState extends State<PrepLessonScreen> {
  late Future<PrepLesson> _future = _load();
  OsceCase? _practiceCase; // الحالة المرتبطة إن وُجدت على الخادم

  // حالة الجلسة فقط (لا حفظ): السؤال الافتتاحي، الأقسام المفتوحة، خطوات الفحص المعلَّمة.
  int? _preChosen;
  bool _started = false;
  final Set<String> _open = {'objectives'};
  final Set<String> _checked = {};

  Future<PrepLesson> _load() async {
    final lesson = await widget.repository.lesson(widget.lessonRef);
    _findPracticeCase(lesson); // لا ننتظرها: الدرس يظهر فورًا
    return lesson;
  }

  // فشل الجلب أو غياب الحالة ⇒ لا زر. الدرس نفسه لا يحتاج الخادم.
  Future<void> _findPracticeCase(PrepLesson lesson) async {
    final practice = lesson.practice;
    final load = widget.loadCases;
    if (practice == null || load == null) return;
    try {
      final want = _norm(practice.caseTitle);
      for (final c in await load()) {
        if (_norm(c.title) == want) {
          if (mounted) setState(() => _practiceCase = c);
          return;
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      title: widget.lessonRef.title.text,
      child: FutureBuilder<PrepLesson>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: pTeal));
          }
          final lesson = snap.data;
          if (snap.hasError || lesson == null) {
            return ErrorRetry(
              message: tr('تعذّر تحميل الدرس.', 'Could not load the lesson.'),
              retryLabel: tr('إعادة المحاولة', 'Retry'),
              onRetry: () => setState(() => _future = _load()),
            );
          }
          final pre = lesson.preQuestion;
          return pre != null && !_started ? _intro(lesson, pre) : _content(lesson);
        },
      ),
    );
  }

  Widget _summary(PrepLesson lesson) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text(lesson.summary.text,
            style: const TextStyle(color: pMuted, fontSize: 15, height: 1.5)),
      );

  /// السؤال الافتتاحي وحده: الإجابة، ثم التصحيح والشرح، ثم «ابدأ الدرس».
  Widget _intro(PrepLesson lesson, PrepQuestion pre) {
    final answered = _preChosen != null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        if (!lesson.summary.isEmpty) _summary(lesson),
        Container(
          key: const ValueKey('prep-pre-question'),
          padding: const EdgeInsets.all(16),
          decoration: cardDecoration(glow: true),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CardHeader(
                icon: Icons.lightbulb_outline,
                title: tr('سؤال قبل البدء', 'Before you start'),
              ),
              const SizedBox(height: 6),
              Text(
                tr('محاولة الإجابة قبل القراءة تساعد على تثبيت المعلومة.',
                    'Trying to answer before reading helps the lesson stick.'),
                style: const TextStyle(color: pMuted, fontSize: 13.5, height: 1.4),
              ),
              const SizedBox(height: 14),
              _QuestionBlock(
                keyPrefix: 'prep-pre',
                question: pre,
                chosen: _preChosen,
                onChoose: (o) => setState(() => _preChosen = o),
              ),
              if (answered) ...[
                const SizedBox(height: 14),
                TealGlow(
                  radius: 12,
                  opacity: 0.30,
                  blur: 22,
                  child: SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      key: const ValueKey('prep-start'),
                      onPressed: () => setState(() => _started = true),
                      style: _primaryButton,
                      child: Text(tr('ابدأ الدرس', 'Start the lesson'),
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  void _toggle(String id) =>
      setState(() => _open.contains(id) ? _open.remove(id) : _open.add(id));

  Widget _section(
    String id, {
    required IconData icon,
    required String title,
    required String badge,
    Key? badgeKey,
    double? progress,
    required List<Widget> Function() children,
  }) =>
      _SectionCard(
        key: ValueKey('prep-section-$id'),
        id: id,
        icon: icon,
        title: title,
        badge: badge,
        badgeKey: badgeKey,
        progress: progress,
        open: _open.contains(id),
        onToggle: () => _toggle(id),
        children: children,
      );

  Widget _content(PrepLesson lesson) {
    final practice = lesson.practice;
    final practiceCase = _practiceCase;
    final exam = lesson.examination;
    final examDone = exam.where((s) => _checked.contains(s.id)).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        if (!lesson.summary.isEmpty) _summary(lesson),
        if (lesson.keyPoints.isNotEmpty) _KeyPoints(points: lesson.keyPoints),
        _section(
          'objectives',
          icon: Icons.flag_outlined,
          title: tr('أهداف التعلّم', 'Learning objectives'),
          badge: '${lesson.objectives.length}',
          children: () => [for (final o in lesson.objectives) _Bullet(o)],
        ),
        _section(
          'history',
          icon: Icons.forum_outlined,
          title: tr('التاريخ المرضي المركّز', 'Focused history'),
          badge: '${lesson.history.fold<int>(0, (n, g) => n + g.items.length)}',
          children: () => [
            for (final g in lesson.history) ...[
              _SubTitle(g.title.text),
              for (final item in g.items) _Bullet(item),
              const SizedBox(height: 6),
            ],
          ],
        ),
        _section(
          'examination',
          icon: Icons.accessibility_new_outlined,
          title: tr('خطوات الفحص', 'Examination steps'),
          badge: '$examDone/${exam.length}',
          badgeKey: const ValueKey('prep-exam-progress'),
          progress: exam.isEmpty ? null : examDone / exam.length,
          children: () => [
            for (final s in exam)
              _CheckStep(
                step: s,
                checked: _checked.contains(s.id),
                onToggle: () => setState(
                    () => _checked.contains(s.id) ? _checked.remove(s.id) : _checked.add(s.id)),
              ),
          ],
        ),
        _section(
          'investigations',
          icon: Icons.biotech_outlined,
          title: tr('الفحوصات', 'Investigations'),
          badge: '${lesson.investigations.length}',
          children: () => [
            for (var i = 0; i < lesson.investigations.length; i++)
              _NumberedStep(number: i + 1, step: lesson.investigations[i]),
          ],
        ),
        _section(
          'pitfalls',
          icon: Icons.warning_amber_outlined,
          title: tr('الأخطاء الشائعة', 'Common mistakes'),
          badge: '${lesson.pitfalls.length}',
          children: () => [for (final p in lesson.pitfalls) _Bullet(p, color: _bad)],
        ),
        if (practice != null && practiceCase != null) ...[
          const SizedBox(height: 4),
          TealGlow(
            radius: 12,
            opacity: 0.30,
            blur: 22,
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                key: const ValueKey('prep-practice'),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => PatientStationScreen(
                    caseId: practiceCase.id,
                    caseTitle: practice.stationTitle.isEmpty
                        ? tr('محطة تدريب', 'Practice station')
                        : practice.stationTitle.text,
                  ),
                )),
                style: _primaryButton,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(tr('تدرّب على محطة', 'Practise on a station'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (lesson.quiz.isNotEmpty) PrepQuiz(questions: lesson.quiz),
        if (lesson.sources.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(tr('المصادر', 'Sources'),
              style: const TextStyle(color: pMuted, fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          for (final s in lesson.sources) _LatinLine(s, fontSize: 12.5),
        ],
      ],
    );
  }
}

final ButtonStyle _primaryButton = ElevatedButton.styleFrom(
  backgroundColor: pTeal,
  foregroundColor: const Color(0xFF04121A),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

/// سطر بحروف لاتينية (اسم مصدر) يبقى مقروءًا من اليسار داخل صفحة عربية،
/// ويُحاذى إلى بداية السطر في الاتجاهين.
class _LatinLine extends StatelessWidget {
  const _LatinLine(this.text, {this.fontSize = 12});
  final String text;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(text,
            textDirection: TextDirection.ltr,
            style: TextStyle(color: pMuted, fontSize: fontSize, height: 1.5)),
      );
}

/// مربّع الأيقونة بأسلوب بطاقات Learn.
class _IconBox extends StatelessWidget {
  const _IconBox(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: pField,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: pCardBorder),
        ),
        child: Icon(icon, color: pTeal, size: 23),
      );
}

/// شارة صغيرة (عدد البنود أو التقدّم). الأرقام تُقرأ من اليسار في الاتجاهين.
class _Badge extends StatelessWidget {
  const _Badge(this.label, {super.key, this.lit = false});
  final String label;
  final bool lit;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: lit ? pTeal.withValues(alpha: 0.16) : pField,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: lit ? pTeal.withValues(alpha: 0.6) : pCardBorder),
        ),
        child: Text(label,
            textDirection: TextDirection.ltr,
            style: TextStyle(
                color: lit ? pTeal : pMuted, fontSize: 12.5, fontWeight: FontWeight.w700)),
      );
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.icon, required this.title, this.trailing});
  final IconData icon;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          _IconBox(icon),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: _titleStyle)),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      );
}

/// قسم قابل للطي: رأس (أيقونة + عنوان + شارة + سهم) ومحتوى يُبنى عند الفتح فقط.
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    super.key,
    required this.id,
    required this.icon,
    required this.title,
    required this.badge,
    required this.open,
    required this.onToggle,
    required this.children,
    this.badgeKey,
    this.progress,
  });
  final String id;
  final IconData icon;
  final String title;
  final String badge;
  final Key? badgeKey;
  final double? progress; // شريط تقدّم تحت الرأس (خطوات الفحص)
  final bool open;
  final VoidCallback onToggle;
  final List<Widget> Function() children;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    final p = progress;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: pCard,
        borderRadius: radius,
        border: Border.all(color: open ? pTeal.withValues(alpha: 0.55) : pCardBorder),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: open,
              child: InkWell(
                key: ValueKey('prep-section-$id-header'),
                onTap: onToggle,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: _CardHeader(
                    icon: icon,
                    title: title,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Badge(badge, key: badgeKey, lit: p != null && p > 0),
                        const SizedBox(width: 6),
                        AnimatedRotation(
                          turns: open ? 0.5 : 0,
                          duration: const Duration(milliseconds: 180),
                          child: const Icon(Icons.expand_more, color: pMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (p != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: p,
                    minHeight: 4,
                    backgroundColor: pTrack,
                    valueColor: const AlwaysStoppedAnimation(pTeal),
                  ),
                ),
              ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.topCenter,
              child: open
                  ? Padding(
                      padding: EdgeInsets.fromLTRB(14, p != null ? 14 : 2, 14, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: children(),
                      ),
                    )
                  : SizedBox(width: double.infinity, height: p != null ? 12 : 0),
            ),
          ],
        ),
      ),
    );
  }
}

/// بطاقة «أهم النقاط»: بارزة ومفتوحة دائمًا.
class _KeyPoints extends StatelessWidget {
  const _KeyPoints({required this.points});
  final List<PrepText> points;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('prep-key-points'),
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
              colors: [pTeal.withValues(alpha: 0.20), pCard],
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd),
          border: Border.all(color: pTeal.withValues(alpha: 0.55)),
          boxShadow: [
            BoxShadow(color: pTeal.withValues(alpha: 0.16), blurRadius: 22, spreadRadius: -4)
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardHeader(icon: Icons.star_outline, title: tr('أهم النقاط', 'Key points')),
            const SizedBox(height: 14),
            for (var i = 0; i < points.length; i++)
              Padding(
                padding: EdgeInsets.only(bottom: i == points.length - 1 ? 0 : 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _NumberDot(i + 1),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ValueText(
                          text: points[i].text, source: points[i].source, style: _bodyStyle),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
}

class _NumberDot extends StatelessWidget {
  const _NumberDot(this.number);
  final int number;

  @override
  Widget build(BuildContext context) => Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: pTeal.withValues(alpha: 0.12),
          shape: BoxShape.circle,
          border: Border.all(color: pTeal.withValues(alpha: 0.5)),
        ),
        child: Text('$number',
            style: const TextStyle(color: pTeal, fontSize: 13, fontWeight: FontWeight.w700)),
      );
}

/// نص قد يحمل قيمًا رقمية لها مصدر: القيم تُبرز داخل النص، وتُعرض تحته
/// كبطاقات صغيرة ملوّنة مع اسم المصدر. بلا مصدر: نص عادي.
class _ValueText extends StatelessWidget {
  const _ValueText({required this.text, required this.source, required this.style});
  final String text;
  final String? source;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final src = source;
    // الأرقام المفردة بلا وحدة (type 2، 8 أسئلة) ليست قيمًا تستحق الإبراز.
    final values = src == null
        ? const <PrepValue>[]
        : prepValues(text).where((v) => v.chip).toList();
    if (values.isEmpty) return Text(text, style: style);

    final spans = <TextSpan>[];
    var at = 0;
    for (final v in values) {
      if (v.start > at) spans.add(TextSpan(text: text.substring(at, v.start)));
      spans.add(TextSpan(
          text: v.label, style: const TextStyle(color: pTeal, fontWeight: FontWeight.w700)));
      at = v.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));

    final chips = <String>[];
    for (final v in values) {
      if (!chips.contains(v.label)) chips.add(v.label);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(TextSpan(children: spans), style: style),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [for (final c in chips) _ValueChip(c)],
        ),
        const SizedBox(height: 4),
        _LatinLine(src!, fontSize: 11.5),
      ],
    );
  }
}

class _ValueChip extends StatelessWidget {
  const _ValueChip(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        key: ValueKey('prep-value-$label'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: pTeal.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: pTeal.withValues(alpha: 0.55)),
        ),
        child: Text(label,
            style: const TextStyle(
                color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
      );
}

class _SubTitle extends StatelessWidget {
  const _SubTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 4),
        child: Text(text,
            style: const TextStyle(color: pTeal, fontSize: 14.5, fontWeight: FontWeight.w700)),
      );
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.item, {this.color = pTeal});
  final PrepText item;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
                child: _ValueText(text: item.text, source: item.source, style: _bodyStyle)),
          ],
        ),
      );
}

Widget _stepText(PrepStep step, {bool done = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(step.title.text,
            style: TextStyle(
                color: done ? pTeal : Colors.white,
                fontSize: 15.5,
                fontWeight: FontWeight.w700)),
        if (!step.detail.isEmpty) ...[
          const SizedBox(height: 2),
          _ValueText(text: step.detail.text, source: step.source, style: _detailStyle),
        ],
      ],
    );

class _NumberedStep extends StatelessWidget {
  const _NumberedStep({required this.number, required this.step});
  final int number;
  final PrepStep step;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _NumberDot(number),
            const SizedBox(width: 10),
            Expanded(child: _stepText(step)),
          ],
        ),
      );
}

/// خطوة فحص مع مربّع تعليم: الضغط على الصف كله يعلّمها أو يلغي تعليمها.
class _CheckStep extends StatelessWidget {
  const _CheckStep({required this.step, required this.checked, required this.onToggle});
  final PrepStep step;
  final bool checked;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Semantics(
          checked: checked,
          child: InkWell(
            key: ValueKey('prep-check-${step.id}'),
            borderRadius: BorderRadius.circular(12),
            onTap: onToggle,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: checked ? pTeal.withValues(alpha: 0.08) : pTrack.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: checked ? pTeal.withValues(alpha: 0.55) : pCardBorder),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: checked ? pTeal : Colors.transparent,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: checked ? pTeal : pMuted, width: 1.6),
                    ),
                    child: checked
                        ? const Icon(Icons.check, size: 18, color: Color(0xFF04121A))
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: _stepText(step, done: checked)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// سؤال اختيار من متعدد: الخيارات، ثم التصحيح والشرح فور الاختيار.
/// يُستعمل للسؤال الافتتاحي ولأسئلة الكويز.
class _QuestionBlock extends StatelessWidget {
  const _QuestionBlock({
    required this.keyPrefix,
    required this.question,
    required this.chosen,
    required this.onChoose,
    this.number,
  });
  final String keyPrefix;
  final PrepQuestion question;
  final int? chosen;
  final ValueChanged<int> onChoose;
  final int? number;

  @override
  Widget build(BuildContext context) {
    final answered = chosen != null;
    final right = chosen == question.answer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (number != null) ...[_NumberDot(number!), const SizedBox(width: 10)],
            Expanded(
              child: Text(question.question.text,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      height: 1.4)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (var o = 0; o < question.options.length; o++) _option(o),
        if (answered)
          Container(
            key: ValueKey('$keyPrefix-explanation'),
            width: double.infinity,
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: pField,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: (right ? _good : _bad).withValues(alpha: 0.6)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(right ? Icons.check_circle_outline : Icons.highlight_off,
                        color: right ? _good : _bad, size: 18),
                    const SizedBox(width: 6),
                    Text(
                      right ? tr('إجابة صحيحة', 'Correct') : tr('إجابة غير صحيحة', 'Not correct'),
                      style: TextStyle(
                          color: right ? _good : _bad,
                          fontSize: 14,
                          fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(question.explanation.text, style: _detailStyle),
              ],
            ),
          ),
      ],
    );
  }

  Widget _option(int o) {
    final answered = chosen != null;
    final isAnswer = o == question.answer;
    final isChosen = o == chosen;
    // بعد الإجابة: الصحيح أخضر دائمًا، والمختار الخاطئ أحمر.
    final Color border =
        !answered ? pCardBorder : (isAnswer ? _good : (isChosen ? _bad : pCardBorder));
    final IconData? mark =
        !answered ? null : (isAnswer ? Icons.check_circle : (isChosen ? Icons.cancel : null));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('$keyPrefix-$o'),
          borderRadius: BorderRadius.circular(12),
          onTap: answered ? null : () => onChoose(o),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: answered && (isAnswer || isChosen)
                  ? border.withValues(alpha: 0.10)
                  : pTrack.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(question.options[o].text,
                      style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.4)),
                ),
                if (mark != null) ...[
                  const SizedBox(width: 8),
                  Icon(mark, color: border, size: 20),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// كويز نهاية الدرس: اختيار من متعدد، التصحيح والشرح يظهران فور الاختيار.
class PrepQuiz extends StatefulWidget {
  const PrepQuiz({super.key, required this.questions});
  final List<PrepQuestion> questions;

  @override
  State<PrepQuiz> createState() => _PrepQuizState();
}

class _PrepQuizState extends State<PrepQuiz> {
  final Map<int, int> _chosen = {}; // رقم السؤال -> الخيار المختار

  int get _correct =>
      _chosen.entries.where((e) => widget.questions[e.key].answer == e.value).length;

  @override
  Widget build(BuildContext context) {
    final total = widget.questions.length;
    final done = _chosen.length == total;
    return Container(
      key: const ValueKey('prep-section-quiz'),
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(glow: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: Icons.quiz_outlined,
            title: tr('كويز سريع', 'Quick quiz'),
            trailing: _Badge('${_chosen.length}/$total',
                key: const ValueKey('prep-quiz-progress'), lit: _chosen.isNotEmpty),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : _chosen.length / total,
              minHeight: 4,
              backgroundColor: pTrack,
              valueColor: const AlwaysStoppedAnimation(pTeal),
            ),
          ),
          const SizedBox(height: 16),
          for (var q = 0; q < total; q++)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: _QuestionBlock(
                keyPrefix: 'quiz-${widget.questions[q].id}',
                number: q + 1,
                question: widget.questions[q],
                chosen: _chosen[q],
                onChoose: (o) => setState(() => _chosen[q] = o),
              ),
            ),
          if (done) ...[
            Container(
              key: const ValueKey('prep-quiz-score'),
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: pTeal.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: pTeal.withValues(alpha: 0.5)),
              ),
              child: Text(
                tr('النتيجة: $_correct من $total', 'Score: $_correct of $total'),
                style: const TextStyle(
                    color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('prep-quiz-retry'),
              onPressed: () => setState(_chosen.clear),
              style: OutlinedButton.styleFrom(
                  foregroundColor: pTeal, side: const BorderSide(color: pTeal)),
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(tr('إعادة الكويز', 'Retry the quiz')),
            ),
          ],
        ],
      ),
    );
  }
}
