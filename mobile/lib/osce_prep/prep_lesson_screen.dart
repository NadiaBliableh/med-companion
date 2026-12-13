import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../osce/osce_models.dart';
import '../osce/patient_station_screen.dart';
import '../profile/profile_theme.dart';
import 'prep_models.dart';
import 'prep_repository.dart';
import 'prep_screens.dart';

const Color _good = Color(0xFF34D399);
const Color _bad = Color(0xFFFF8A80);

String _norm(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// شاشة الدرس: الأقسام الثابتة ثم زر «تدرّب على محطة» ثم الكويز.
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
          return _content(lesson);
        },
      ),
    );
  }

  Widget _content(PrepLesson lesson) {
    final practice = lesson.practice;
    final practiceCase = _practiceCase;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        if (!lesson.summary.isEmpty) ...[
          Text(lesson.summary.text,
              style: const TextStyle(color: pMuted, fontSize: 15, height: 1.5)),
          const SizedBox(height: 16),
        ],
        _Section(
          key: const ValueKey('prep-section-objectives'),
          icon: Icons.flag_outlined,
          title: tr('أهداف التعلّم', 'Learning objectives'),
          children: [for (final o in lesson.objectives) _Bullet(o.text)],
        ),
        _Section(
          key: const ValueKey('prep-section-history'),
          icon: Icons.forum_outlined,
          title: tr('التاريخ المرضي المركّز', 'Focused history'),
          children: [
            for (final g in lesson.history) ...[
              _SubTitle(g.title.text),
              for (final item in g.items) _Bullet(item.text),
              const SizedBox(height: 6),
            ],
          ],
        ),
        _Section(
          key: const ValueKey('prep-section-examination'),
          icon: Icons.accessibility_new_outlined,
          title: tr('خطوات الفحص', 'Examination steps'),
          children: [
            for (var i = 0; i < lesson.examination.length; i++)
              _Step(number: i + 1, step: lesson.examination[i]),
          ],
        ),
        _Section(
          key: const ValueKey('prep-section-investigations'),
          icon: Icons.biotech_outlined,
          title: tr('الفحوصات', 'Investigations'),
          children: [
            for (var i = 0; i < lesson.investigations.length; i++)
              _Step(number: i + 1, step: lesson.investigations[i]),
          ],
        ),
        _Section(
          key: const ValueKey('prep-section-pitfalls'),
          icon: Icons.warning_amber_outlined,
          title: tr('الأخطاء الشائعة', 'Common mistakes'),
          children: [for (final p in lesson.pitfalls) _Bullet(p.text, color: _bad)],
        ),
        if (practice != null && practiceCase != null) ...[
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
                style: ElevatedButton.styleFrom(
                  backgroundColor: pTeal,
                  foregroundColor: const Color(0xFF04121A),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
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
          for (final s in lesson.sources)
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(s, style: const TextStyle(color: pMuted, fontSize: 12.5, height: 1.5)),
            ),
        ],
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({super.key, required this.icon, required this.title, required this.children});
  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: pTeal, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}

class _SubTitle extends StatelessWidget {
  const _SubTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6, top: 2),
        child: Text(text,
            style: const TextStyle(color: pTeal, fontSize: 14.5, fontWeight: FontWeight.w700)),
      );
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text, {this.color = pTeal});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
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
              child: Text(text,
                  style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.45)),
            ),
          ],
        ),
      );
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.step});
  final int number;
  final PrepStep step;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: pTeal.withValues(alpha: 0.12),
                shape: BoxShape.circle,
                border: Border.all(color: pTeal.withValues(alpha: 0.5)),
              ),
              child: Text('$number',
                  style: const TextStyle(
                      color: pTeal, fontSize: 13, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(step.title.text,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700)),
                  if (!step.detail.isEmpty) ...[
                    const SizedBox(height: 2),
                    Text(step.detail.text,
                        style: const TextStyle(color: pMuted, fontSize: 14, height: 1.45)),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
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

  int get _correct => _chosen.entries
      .where((e) => widget.questions[e.key].answer == e.value)
      .length;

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
          Row(
            children: [
              const Icon(Icons.quiz_outlined, color: pTeal, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tr('كويز سريع', 'Quick quiz'),
                    style: const TextStyle(
                        color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              InfoChip(label: tr('$total أسئلة', '$total questions')),
            ],
          ),
          const SizedBox(height: 14),
          for (var q = 0; q < total; q++) _question(q),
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

  Widget _question(int q) {
    final question = widget.questions[q];
    final chosen = _chosen[q];
    final answered = chosen != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${q + 1}. ${question.question.text}',
              style: const TextStyle(
                  color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700, height: 1.4)),
          const SizedBox(height: 10),
          for (var o = 0; o < question.options.length; o++)
            _option(q, o, question, chosen),
          if (answered)
            Container(
              key: ValueKey('quiz-${question.id}-explanation'),
              width: double.infinity,
              margin: const EdgeInsets.only(top: 4),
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
                    chosen == question.answer
                        ? tr('إجابة صحيحة', 'Correct')
                        : tr('إجابة غير صحيحة', 'Not correct'),
                    style: TextStyle(
                        color: chosen == question.answer ? _good : _bad,
                        fontSize: 14,
                        fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(question.explanation.text,
                      style: const TextStyle(color: pMuted, fontSize: 14, height: 1.45)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _option(int q, int o, PrepQuestion question, int? chosen) {
    final answered = chosen != null;
    final isAnswer = o == question.answer;
    final isChosen = o == chosen;
    // بعد الإجابة: الصحيح أخضر دائمًا، والمختار الخاطئ أحمر.
    final Color border = !answered
        ? pCardBorder
        : (isAnswer ? _good : (isChosen ? _bad : pCardBorder));
    final IconData? mark = !answered
        ? null
        : (isAnswer ? Icons.check_circle : (isChosen ? Icons.cancel : null));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('quiz-${question.id}-$o'),
          borderRadius: BorderRadius.circular(12),
          onTap: answered ? null : () => setState(() => _chosen[q] = o),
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
