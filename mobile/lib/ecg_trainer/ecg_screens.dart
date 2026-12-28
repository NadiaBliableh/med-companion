import 'package:flutter/material.dart';

import '../abg_trainer/abg_screens.dart';
import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../osce_prep/prep_screens.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'ecg_exercise_screen.dart';
import 'ecg_learn.dart';
import 'ecg_models.dart';
import 'ecg_repository.dart';
import 'ecg_scoring.dart';

const Color ecgGood = Color(0xFF34D399);
const Color ecgBad = Color(0xFFFF8A80);

String ecgExerciseTitle(int index) => tr('تمرين ${index + 1}', 'Exercise ${index + 1}');

String ecgBpm(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

/// «تفسير الفحوصات»: ECG وABG.
class InterpretationHubScreen extends StatelessWidget {
  const InterpretationHubScreen({super.key, this.repository, this.store});
  final EcgRepository? repository;
  final EcgProgressStore? store;

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      maxWidth: PageWidth.grid,
      title: tr('تفسير الفحوصات', 'Test interpretation'),
      subtitle: tr('قراءة التخطيط والفحوصات خطوة بخطوة.', 'Read tracings and results step by step.'),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        children: [
          AdaptiveGrid(children: [
            PrepCard(
              key: const ValueKey('interp-ecg'),
              icon: Icons.monitor_heart_outlined,
              title: 'ECG',
              subtitle: tr('12 تمرينًا: المعدل والنظم من شريط حقيقي',
                  '12 exercises: rate and rhythm from a real strip'),
              highlight: true,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => EcgExerciseListScreen(repository: repository, store: store),
              )),
            ),
            PrepCard(
              key: const ValueKey('interp-abg'),
              icon: Icons.science_outlined,
              title: 'ABG',
              subtitle: tr('حالات غير محدودة: pH، الاضطراب، التعويض، الفجوة الأنيونية',
                  'Unlimited cases: pH, disorder, compensation, anion gap'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const AbgHomeScreen(),
              )),
            ),
          ]),
        ],
      ),
    );
  }
}

/// كل ما تحتاجه شاشات ECG معًا.
class EcgSession {
  EcgSession(this.exercises, this.guide, this.store, this.attempts);
  final List<EcgExercise> exercises;
  final EcgGuide guide;
  final EcgProgressStore store;
  Map<String, EcgAttempt> attempts;

  EcgSummary get summary => EcgSummary.of(exercises, attempts);

  Future<void> reload() async => attempts = await store.load();
}

/// قائمة التمارين الاثني عشر مع حالة كل تمرين.
class EcgExerciseListScreen extends StatefulWidget {
  const EcgExerciseListScreen({super.key, this.repository, this.store});
  final EcgRepository? repository; // null = ملفات التطبيق
  final EcgProgressStore? store; // null = التخزين الآمن على الجهاز

  @override
  State<EcgExerciseListScreen> createState() => _EcgExerciseListScreenState();
}

class _EcgExerciseListScreenState extends State<EcgExerciseListScreen> {
  late final EcgRepository _repo = widget.repository ?? EcgRepository();
  late final EcgProgressStore _store = widget.store ?? SecureEcgProgressStore();
  late Future<EcgSession> _future = _load();

  Future<EcgSession> _load() async {
    final exercises = await _repo.exercises();
    final guide = await _repo.guide();
    return EcgSession(exercises, guide, _store, await _store.load());
  }

  Future<void> _open(EcgSession s, int index, {bool fromSummary = false}) async {
    final before = s.summary.allDone;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => EcgExerciseScreen(session: s, index: index),
    ));
    await s.reload();
    if (!mounted) return;
    setState(() {});
    // انتهت التمارين كلها للتو: الملخص يظهر وحده (إلا إذا فُتح التمرين من الملخص نفسه)
    if (!before && s.summary.allDone && !fromSummary) _openSummary(s);
  }

  /// «تعلّم أولًا»، وزر النهاية يفتح التمرين الأول.
  Future<void> _learn(EcgSession s) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => EcgLearnScreen(
        session: s,
        finishLabel: tr('ابدأ التمرين 1', 'Start exercise 1'),
        onFinish: (ctx) {
          Navigator.of(ctx).pop();
          if (mounted) _open(s, 0);
        },
      ),
    ));
  }

  void _openSummary(EcgSession s) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          EcgSummaryScreen(session: s, onOpen: (i) => _open(s, i, fromSummary: true)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      maxWidth: PageWidth.grid,
      title: tr('تمارين ECG', 'ECG exercises'),
      subtitle: tr('معدل القلب والنظم من شريط القناة II.', 'Heart rate and rhythm from a lead II strip.'),
      child: FutureBuilder<EcgSession>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: pTeal));
          }
          final s = snap.data;
          if (snap.hasError || s == null) {
            return ErrorRetry(
              message: tr('تعذّر تحميل التمارين.', 'Could not load the exercises.'),
              retryLabel: tr('إعادة المحاولة', 'Retry'),
              onRetry: () => setState(() => _future = _load()),
            );
          }
          final sum = s.summary;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            children: [
              // تعلّم أولًا (مقترح في البداية)؛ التمارين تُفتح مباشرةً أيضًا
              PrepCard(
                key: const ValueKey('ecg-learn'),
                icon: Icons.school_outlined,
                title: tr('تعلّم أولًا', 'Learn first'),
                subtitle: tr('بطاقات قصيرة بصور من التمارين: الورق، المعدل، الانتظام، النظم.',
                    'Short cards with strips from the exercises: paper, rate, regularity, rhythms.'),
                highlight: sum.done == 0,
                onTap: () => _learn(s),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      InfoChip(
                          key: const ValueKey('ecg-done'),
                          label: tr('المنجز: ${sum.done} من ${s.exercises.length}',
                              'Done: ${sum.done} of ${s.exercises.length}')),
                      InfoChip(
                          highlight: sum.done > 0,
                          label: tr('النتيجة: ${sum.score} من ${sum.maxScore}',
                              'Score: ${sum.score} of ${sum.maxScore}')),
                    ]),
                  ),
                  TextButton.icon(
                    key: const ValueKey('ecg-summary'),
                    onPressed: () => _openSummary(s),
                    style: TextButton.styleFrom(foregroundColor: pTeal),
                    icon: const Icon(Icons.insights_outlined, size: 18),
                    label: Text(tr('الملخص', 'Summary')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AdaptiveGrid(children: [for (var i = 0; i < s.exercises.length; i++) _card(s, i)]),
            ],
          );
        },
      ),
    );
  }

  Widget _card(EcgSession s, int i) {
    final e = s.exercises[i];
    final a = s.attempts[e.id];
    final String status;
    final IconData icon;
    if (a == null) {
      status = tr('لم يُحلّ بعد', 'Not done yet');
      icon = Icons.monitor_heart_outlined;
    } else {
      status = tr('النتيجة ${a.score} من 2', 'Score ${a.score} of 2');
      icon = a.allCorrect ? Icons.check_circle_outline : Icons.error_outline;
    }
    return PrepCard(
      key: ValueKey('ecg-card-${e.id}'),
      icon: icon,
      title: ecgExerciseTitle(i),
      subtitle: status,
      highlight: a == null,
      onTap: () => _open(s, i),
    );
  }
}

/// الملخص: النتيجة، دقة كل نظم، والتمارين التي فيها خطأ.
class EcgSummaryScreen extends StatefulWidget {
  const EcgSummaryScreen({super.key, required this.session, this.onOpen});
  final EcgSession session;
  final Future<void> Function(int index)? onOpen; // يفتح التمرين ويعود بعد حفظ المحاولة

  @override
  State<EcgSummaryScreen> createState() => _EcgSummaryScreenState();
}

class _EcgSummaryScreenState extends State<EcgSummaryScreen> {
  EcgSession get session => widget.session;

  @override
  Widget build(BuildContext context) {
    final sum = session.summary;
    final pct = sum.maxScore == 0 ? 0 : (100 * sum.score / sum.maxScore).round();
    return PrepScaffold(
      title: tr('ملخص تمارين ECG', 'ECG summary'),
      subtitle: tr('المنجز: ${sum.done} من ${sum.exercises.length}',
          'Done: ${sum.done} of ${sum.exercises.length}'),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        children: [
          Container(
            key: const ValueKey('ecg-summary-score'),
            padding: const EdgeInsets.all(16),
            decoration: cardDecoration(glow: true),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('النتيجة: ${sum.score} من ${sum.maxScore}', 'Score: ${sum.score} of ${sum.maxScore}'),
                    style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(tr('$pct% · نقطة للمعدل ونقطة للنظم في كل تمرين',
                        '$pct% · one point for the rate and one for the rhythm in each exercise'),
                    style: const TextStyle(color: pMuted, fontSize: 13.5)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(tr('الدقة حسب النظم', 'Accuracy by rhythm'),
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: cardDecoration(),
            child: Column(children: [
              for (final r in EcgRhythm.values) _rhythmRow(sum.byRhythm[r]!),
            ]),
          ),
          const SizedBox(height: 16),
          Text(tr('تمارين فيها خطأ', 'Exercises with a mistake'),
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (sum.wrong.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: cardDecoration(),
              child: Text(
                  sum.done == 0
                      ? tr('لا توجد محاولات بعد.', 'No attempts yet.')
                      : tr('لا أخطاء في التمارين المنجزة.', 'No mistakes in the exercises done.'),
                  style: const TextStyle(color: pMuted, fontSize: 14.5)),
            )
          else
            for (final e in sum.wrong) ...[
              _wrongCard(context, e, sum.attempts[e.id]!),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }

  Widget _rhythmRow(EcgRhythmStats s) {
    final acc = s.rhythmAccuracy;
    return Padding(
      key: ValueKey('ecg-rhythm-${s.rhythm.code}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(s.rhythm.label,
                style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
          ),
          Text(
            s.attempted == 0
                ? tr('لم يُحلّ', 'Not done')
                : tr('النظم ${s.rhythmCorrect}/${s.attempted} · المعدل ${s.hrCorrect}/${s.attempted}',
                    'Rhythm ${s.rhythmCorrect}/${s.attempted} · Rate ${s.hrCorrect}/${s.attempted}'),
            style: TextStyle(
                color: acc == null ? pMuted : (acc == 1 ? ecgGood : (acc == 0 ? ecgBad : pTeal)),
                fontSize: 13.5),
          ),
        ],
      ),
    );
  }

  Widget _wrongCard(BuildContext context, EcgExercise e, EcgAttempt a) {
    final index = session.exercises.indexOf(e);
    final lines = <String>[
      if (!a.hrCorrect)
        tr('المعدل: الإجابة ${ecgBpm(a.hrAnswer)} · الصحيح ${ecgBpm(e.hrTrue)}',
            'Rate: answered ${ecgBpm(a.hrAnswer)} · correct ${ecgBpm(e.hrTrue)}'),
      if (!a.rhythmCorrect)
        tr('النظم: الإجابة ${a.rhythmAnswer.label} · الصحيح ${e.rhythm.label}',
            'Rhythm: answered ${a.rhythmAnswer.label} · correct ${e.rhythm.label}'),
    ];
    return PrepCard(
      key: ValueKey('ecg-wrong-${e.id}'),
      icon: Icons.error_outline,
      title: ecgExerciseTitle(index),
      subtitle: lines.join('\n'),
      onTap: () async {
        final open = widget.onOpen;
        if (open == null) return;
        await open(index);
        if (mounted) setState(() {});
      },
    );
  }
}
