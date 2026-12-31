// شاشات خطة الدراسة: بطاقة «مراجعة اليوم» في Learn، شاشة الخطة، وشاشة الاختبار المتداخل.
// تعيد استعمال واجهات OSCE Prep (PrepScaffold، PrepCard، PrepQuestionBlock، PrepRateButton)
// وألوان التطبيق. الأزرار والتنقّل بلغة التطبيق (عربي بأسماء لا أفعال أمر)، ومحتوى الدروس
// إنجليزي دائمًا (PrepText.text)، والمدرّبان (ECG، ABG) يعرضان نصوصهما كما في شاشاتهما.
// كل شيء يعمل بلا اتصال عدا تحديث المجالات الضعيفة من الخادم (تبقى آخر نسخة).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../abg_trainer/abg_generator.dart';
import '../abg_trainer/abg_interpreter.dart';
import '../abg_trainer/abg_models.dart';
import '../abg_trainer/abg_repository.dart';
import '../abg_trainer/abg_scoring.dart';
import '../abg_trainer/abg_screens.dart' show AbgHomeScreen;
import '../curriculum/spiral_destinations.dart' show SpiralOsceCasesScreen;
import '../curriculum/spiral_models.dart';
import '../ecg_trainer/ecg_models.dart';
import '../ecg_trainer/ecg_repository.dart';
import '../ecg_trainer/ecg_screens.dart' show EcgExerciseListScreen;
import '../ecg_trainer/ecg_scoring.dart';
import '../focus/focus_button.dart';
import '../l10n/app_language.dart';
import '../learn/learn_cards.dart' show learnBad, learnGood;
import '../learn/learn_widgets.dart';
import '../osce/osce_library_screen.dart' show OsceLibraryScreen;
import '../osce/osce_service.dart';
import '../osce_prep/prep_activities.dart' show VivaRating;
import '../osce_prep/prep_activity_widgets.dart' show PrepRateButton;
import '../osce_prep/prep_content_text.dart';
import '../osce_prep/prep_lesson_link.dart' show PrepLessonByIdScreen;
import '../osce_prep/prep_lesson_screen.dart' show PrepQuestionBlock;
import '../osce_prep/prep_models.dart';
import '../osce_prep/prep_progress.dart';
import '../osce_prep/prep_screens.dart' show PrepCard, PrepScaffold;
import '../lab/lab_models.dart' show LabCatalog;
import '../lab/lab_screen.dart' show LabLessonScreen;
import '../patient_first/pf_lesson_screen.dart' show PatientFirstLessonByIdScreen;
import '../patient_first/pf_models.dart' show PfCatalog;
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import '../services/activity_reporter.dart';
import 'card_bank.dart';
import 'leitner.dart';
import 'local_weak_areas.dart';
import 'quiz_builder.dart';
import 'study_plan.dart';
import 'study_store.dart';

const Color _amber = Color(0xFFFBBF24);
const Color _ink = Color(0xFF04121A);

final ButtonStyle _primary = ElevatedButton.styleFrom(
  backgroundColor: pTeal,
  foregroundColor: _ink,
  disabledBackgroundColor: pTrack,
  disabledForegroundColor: pMuted,
  minimumSize: const Size.fromHeight(48),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

final ButtonStyle _outline = OutlinedButton.styleFrom(
  foregroundColor: pTeal,
  side: const BorderSide(color: pTeal),
  minimumSize: const Size.fromHeight(44),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

BoxDecoration _box({Color? border}) => BoxDecoration(
  color: pCard,
  borderRadius: BorderRadius.circular(18),
  border: Border.all(color: border ?? pCardBorder),
);

/// عنوان القسم (تنقّل، بلغة التطبيق).
String studySectionLabel(String section) => switch (section) {
  StudySection.history => tr('التاريخ المرضي', 'History'),
  StudySection.examination => tr('الفحص السريري', 'Examination'),
  StudySection.investigations => tr('الفحوصات', 'Investigations'),
  StudySection.pitfalls => tr('الأخطاء الشائعة', 'Pitfalls'),
  StudySection.management => tr('التشخيص والخطة', 'Diagnosis and management'),
  StudySection.general => tr('أسئلة عامة', 'General questions'),
  StudySection.viva => tr('أسئلة الممتحن', 'Examiner questions'),
  StudySection.ecg => tr('تفسير ECG', 'ECG interpretation'),
  StudySection.abg => tr('تفسير ABG', 'ABG interpretation'),
  StudySection.lab => tr('مختبر تفاعلي', 'Interactive lab'),
  'communication' => tr('التواصل', 'Communication'),
  'safety' => tr('السلامة', 'Safety'),
  _ => tr('أخرى', 'Other'),
};

String _evidenceKind(String kind) => switch (kind) {
  'osce_rubric' => tr('بند فائت في محطة OSCE', 'Missed item in an OSCE station'),
  'osce_critical' => tr('بند حرج فائت في محطة OSCE', 'Missed critical item in an OSCE station'),
  'osce_probe' => tr('نقطة فائتة في أسئلة ما بعد المحطة', 'Missed point in the post-station questions'),
  'ecg_trainer' => tr('إجابة خاطئة في مدرّب ECG', 'Wrong answer in the ECG trainer'),
  'abg_trainer' => tr('خطوات خاطئة في مدرّب ABG', 'Wrong steps in the ABG trainer'),
  'prep_answer' => tr('إجابة خاطئة في درس OSCE Prep', 'Wrong answer in an OSCE Prep lesson'),
  'viva_review' => tr('سؤال ممتحن في قائمة المراجعة', 'Examiner question on the review list'),
  'study_card' => tr('بطاقة خاطئة في المراجعة', 'Wrong card in a review'),
  'study_card_correct' => tr('بطاقة صحيحة بعد خطأ', 'Card right after a mistake'),
  _ => kind,
};

// ── الخدمات والحالة المحمّلة ────────────────────────────────────────────────

typedef StudyActivityRecorder = void Function(String kind, String ref);

/// تبعيات الشاشات (تُستبدل في الاختبارات).
class StudyServices {
  StudyServices({
    AssetBundle? bundle,
    StudyStore? store,
    PrepProgressStore? prepStore,
    EcgProgressStore? ecgStore,
    AbgProgressStore? abgStore,
    this.fetchWeak,
    this.api,
    this.onSignedOut,
    DateTime Function()? clock,
    StudyActivityRecorder? recordActivity,
  }) : bundle = bundle ?? rootBundle,
       store = store ?? defaultStore(),
       prepStore = prepStore ?? defaultPrepStore(),
       ecgStore = ecgStore ?? defaultEcgStore(),
       abgStore = abgStore ?? defaultAbgStore(),
       clock = clock ?? DateTime.now,
       recordActivity = recordActivity ?? ActivityReporter.record,
       bankLoader = CardBankLoader(bundle: bundle);

  /// المخازن الافتراضية (التخزين الآمن). التخزين الآمن لا يعمل في بيئة الاختبار، فيضع
  /// test/flutter_test_config.dart مخازن في الذاكرة بدلها (كما في DeviceIdentity.store).
  static StudyStore Function() defaultStore = SecureStudyStore.new;
  static PrepProgressStore Function() defaultPrepStore = SecurePrepProgressStore.new;
  static EcgProgressStore Function() defaultEcgStore = SecureEcgProgressStore.new;
  static AbgProgressStore Function() defaultAbgStore = SecureAbgProgressStore.new;

  /// مع الخادم: المجالات الضعيفة من GET /students/me/weak-areas، وزر المحطة.
  factory StudyServices.forApi(ProfileApi api, {VoidCallback? onSignedOut}) => StudyServices(
    api: api,
    onSignedOut: onSignedOut,
    fetchWeak: (days) async {
      final j = await api.getJson('/students/me/weak-areas?days=$days');
      return ((j as Map)['items'] as List?) ?? const [];
    },
  );

  final AssetBundle bundle;
  final StudyStore store;
  final PrepProgressStore prepStore;
  final EcgProgressStore ecgStore;
  final AbgProgressStore abgStore;
  final WeakRowsFetcher? fetchWeak;
  final ProfileApi? api;
  final VoidCallback? onSignedOut;
  final DateTime Function() clock;
  final StudyActivityRecorder recordActivity;
  final CardBankLoader bankLoader;

  Future<T?> _safe<T>(Future<T> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return null; // تقدّم غير مقروء لا يوقف الخطة
    }
  }

  /// يحمّل كل شيء. أول مرة: استيراد التقدّم الموجود. [sync]: تحديث المجالات من الخادم.
  Future<StudyContext> load({bool sync = false}) async {
    final all = await bankLoader.load();
    final state = await store.load();
    final prep = await _safe(prepStore.load);
    final bank = all.openedBy({
      for (final e in (prep?.lessons ?? const <String, PrepLessonProgress>{}).entries)
        if (e.value.completed) e.key,
    });
    final ecg = await _safe(ecgStore.load);
    final abg = await _safe(abgStore.load);
    final guide = await _safe(AbgRepository(bundle: bundle).guide);
    final now = clock();
    var dirty = false;
    if (!state.imported) {
      importExistingProgress(state: state, bank: bank, today: studyDay(now), prep: prep, ecg: ecg, abg: abg);
      dirty = true;
    }
    var synced = false;
    if (sync) {
      synced = await syncWeakRows(state, fetchWeak, now: now);
      dirty = dirty || synced;
    }
    if (dirty) await store.save(state);
    return StudyContext(
      services: this,
      bank: bank,
      topicMap: bankLoader.topicMap ?? const TopicMap(),
      catalog: bankLoader.catalog,
      pfCatalog: bankLoader.pfCatalog,
      labCatalog: bankLoader.labCatalog,
      spiral: bankLoader.spiral,
      state: state,
      prep: prep,
      ecg: ecg ?? const {},
      abg: abg,
      abgGuide: guide,
      synced: synced,
    )..recompute();
  }
}

class StudyContext {
  StudyContext({
    required this.services,
    required this.bank,
    required this.topicMap,
    required this.state,
    required this.ecg,
    this.catalog,
    this.pfCatalog,
    this.labCatalog,
    this.spiral,
    this.prep,
    this.abg,
    this.abgGuide,
    this.synced = false,
  });

  final StudyServices services;
  final CardBank bank;
  final TopicMap topicMap;
  final PrepCatalog? catalog;
  final PfCatalog? pfCatalog; // دروس «المريض أولًا» (بطاقاتها في البنك نفسه)
  final LabCatalog? labCatalog; // المختبرات التفاعلية
  final SpiralCurriculum? spiral;
  final StudyState state;
  final PrepProgress? prep;
  final Map<String, EcgAttempt> ecg;
  final AbgProgress? abg;
  final AbgGuide? abgGuide;
  final bool synced;

  late List<WeakArea> weakAreas;
  late StudyPlan plan;
  late int today;
  late int seed;

  AbgUnit get unit => abg?.unit ?? AbgUnit.mmHg;

  void recompute() {
    final now = services.clock();
    today = studyDay(now);
    seed = studySeed(state.salt, today);
    weakAreas = detectWeakAreas(
      bank: bank,
      topicMap: topicMap,
      inputs: WeakAreaInputs(server: state.weakRows, ecg: ecg, abg: abg, prep: prep, log: state.log),
      now: now,
    );
    plan = buildStudyPlan(bank: bank, state: state, weakAreas: weakAreas, today: today, seed: seed);
  }

  Future<void> save() => services.store.save(state);

  String systemTitle(String id) {
    for (final s in spiral?.systems ?? const <SpiralSystem>[]) {
      if (s.id == id) return s.title.text;
    }
    return id == studyGeneralSystem ? tr('مواد عامة', 'General') : id;
  }

  /// اسم الدرس (محتوى ⇒ إنجليزي دائمًا).
  String lessonTitle(String? id) =>
      id == null ? '' : (catalog?.lessonById(id)?.title.text ?? pfCatalog?.byId(id)?.title ?? labCatalog?.byId(id)?.title ?? id);

  bool isPatientFirst(String? id) => id != null && pfCatalog?.byId(id) != null;

  bool isLab(String? id) => id != null && labCatalog?.byId(id) != null;

  /// شاشة الدرس بمعرّفه: مختبر تفاعلي أو درس «المريض أولًا» أو درس OSCE Prep.
  Widget lessonScreen(String id) {
    final api = services.api;
    if (isLab(id)) {
      return LabLessonScreen(
        lessonId: id,
        progressStore: services.prepStore,
        stationLibraryBuilder:
            api == null ? null : (_) => OsceLibraryScreen(api: api, onSignedOut: services.onSignedOut),
      );
    }
    return isPatientFirst(id)
        ? PatientFirstLessonByIdScreen(
            lessonId: id,
            progressStore: services.prepStore,
            stationLibraryBuilder:
                api == null ? null : (_) => OsceLibraryScreen(api: api, onSignedOut: services.onSignedOut),
          )
        : PrepLessonByIdScreen(lessonId: id, loadCases: api == null ? null : OsceService(api).getCases);
  }

  /// سطر مصدر البطاقة.
  String cardOrigin(StudyCard c) => switch (c.source) {
    CardSource.ecg => tr('مدرّب ECG', 'ECG trainer'),
    CardSource.abg => tr('مدرّب ABG · المستوى ${c.abgLevel?.number}', 'ABG trainer · level ${c.abgLevel?.number}'),
    _ => lessonTitle(c.lessonId),
  };
}

// ── بطاقة «مراجعة اليوم» في Learn ───────────────────────────────────────────

class StudyPlanEntryCard extends StatefulWidget {
  const StudyPlanEntryCard({super.key, required this.services});
  final StudyServices services;

  @override
  State<StudyPlanEntryCard> createState() => _StudyPlanEntryCardState();
}

class _StudyPlanEntryCardState extends State<StudyPlanEntryCard> {
  StudyContext? _ctx;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final ctx = await widget.services.load(); // بلا شبكة: الأرقام من الجهاز
      if (mounted) setState(() => _ctx = ctx);
    } catch (_) {}
  }

  String get _subtitle {
    final ctx = _ctx;
    if (ctx == null) return tr('مراجعة متباعدة ومتداخلة', 'Spaced, interleaved review');
    final p = ctx.plan;
    final due = tr('بطاقات مستحقة: ${p.dueTotal}', 'Due cards: ${p.dueTotal}');
    final exam = p.exam;
    if (exam == null) return due;
    return '$due · ${tr('أيام حتى الامتحان: ${exam.daysLeft}', 'Days to the exam: ${exam.daysLeft}')}';
  }

  @override
  Widget build(BuildContext context) => PrepCard(
    icon: Icons.event_repeat_outlined,
    title: tr('مراجعة اليوم', "Today's review"),
    subtitle: _subtitle,
    onTap: () async {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudyPlanScreen(services: widget.services)));
      _load();
    },
  );
}

// ── شاشة الخطة ───────────────────────────────────────────────────────────────

class StudyPlanScreen extends StatefulWidget {
  const StudyPlanScreen({super.key, required this.services});
  final StudyServices services;

  @override
  State<StudyPlanScreen> createState() => _StudyPlanScreenState();
}

class _StudyPlanScreenState extends State<StudyPlanScreen> {
  late Future<StudyContext> _future = widget.services.load(sync: true);
  bool _whyOpen = false; // «سبب الاختيار» يبقى مفتوحًا عند الدوران

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_onLanguage);
  }

  @override
  void dispose() {
    appLanguage.removeListener(_onLanguage);
    super.dispose();
  }

  void _onLanguage() {
    if (mounted) setState(() {});
  }

  Future<void> _change(StudyContext ctx, void Function(StudyState s) edit) async {
    edit(ctx.state);
    ctx.recompute();
    setState(() {});
    await ctx.save();
  }

  Future<void> _startQuiz(StudyContext ctx, List<StudyCard> cards) async {
    if (cards.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('لا توجد بطاقات ضمن هذا النطاق حاليًا.', 'No cards in this scope right now.'))),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudyQuizScreen(context: ctx, cards: cards, seed: ctx.seed),
      ),
    );
    if (mounted) setState(() => ctx.recompute());
  }

  Future<void> _pickExam(StudyContext ctx) async {
    final now = widget.services.clock();
    final first = DateTime(now.year, now.month, now.day);
    final current = ctx.state.examDay;
    final initial = current == null || current < ctx.today
        ? first.add(const Duration(days: 30))
        : DateTime.fromMillisecondsSinceEpoch(current * Duration.millisecondsPerDay, isUtc: true);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: first,
      lastDate: first.add(const Duration(days: 365)),
      helpText: tr('موعد الامتحان', 'Exam date'),
    );
    if (picked != null) await _change(ctx, (s) => s.examDay = studyDay(picked));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<StudyContext>(
    future: _future,
    builder: (context, snap) {
      final ctx = snap.data;
      return PrepScaffold(
        maxWidth: PageWidth.panes,
        title: tr('خطة الدراسة', 'Study plan'),
        subtitle: ctx == null ? null : _examLine(ctx),
        child: snap.connectionState == ConnectionState.waiting
            ? const Center(child: CircularProgressIndicator(color: pTeal))
            : ctx == null
            ? ErrorRetry(
                message: tr('تعذّر تحميل خطة الدراسة.', 'Could not load the study plan.'),
                retryLabel: tr('إعادة المحاولة', 'Retry'),
                onRetry: () => setState(() => _future = widget.services.load(sync: true)),
              )
            : _content(ctx),
      );
    },
  );

  String _examLine(StudyContext ctx) {
    final exam = ctx.plan.exam;
    if (exam == null) return tr('مراجعة متباعدة ومتداخلة', 'Spaced, interleaved review');
    if (exam.daysLeft == 0) return tr('الامتحان اليوم', 'The exam is today');
    return tr('أيام حتى الامتحان: ${exam.daysLeft}', 'Days to the exam: ${exam.daysLeft}');
  }

  Widget _content(StudyContext ctx) {
    final p = ctx.plan;
    final blocks = [_dueBlock(ctx), _weakBlock(ctx), _newBlock(ctx)];
    // expanded: ما يُدرس اليوم في عمود، والإعدادات بجانبه.
    final wide = WindowSize.of(context) == WindowSize.expanded;
    return ListView(
      key: const ValueKey('study-plan-list'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        _summary(ctx),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          key: const ValueKey('study-start'),
          onPressed: () => _startQuiz(ctx, buildQuiz(ctx.bank, ctx.state.leitner, p.params, ctx.seed)),
          style: _primary,
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(
            tr('بدء مراجعة اليوم (${ctx.state.length} بطاقات)', "Start today's review (${ctx.state.length} cards)"),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        if (widget.services.api case final api?)
          FocusEntryButton(api: api, margin: const EdgeInsets.only(top: 10)),
        if (p.finalDays) ...[
          const SizedBox(height: 10),
          _note(
            key: 'study-final-days',
            icon: Icons.flag_outlined,
            text: tr(
              'آخر يومين قبل الامتحان: مراجعة فقط، ومحطة تجريبية واحدة.',
              'Last two days before the exam: reviews only, and one mock station.',
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (wide)
          Row(
            key: const ValueKey('study-two-columns'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, b) in blocks.indexed) ...[if (i > 0) const SizedBox(height: 12), b],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [_settings(ctx), const SizedBox(height: 16), _footer(ctx)],
                ),
              ),
            ],
          )
        else ...[
          for (final (i, b) in blocks.indexed) ...[if (i > 0) const SizedBox(height: 12), b],
          const SizedBox(height: 20),
          _settings(ctx),
          const SizedBox(height: 16),
          _footer(ctx),
        ],
      ],
    );
  }

  Widget _summary(StudyContext ctx) {
    final p = ctx.plan;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        InfoChip(highlight: p.dueTotal > 0, label: tr('بطاقات مستحقة: ${p.dueTotal}', 'Due cards: ${p.dueTotal}')),
        InfoChip(label: tr('تمت رؤية ${p.seenCount} من ${p.poolSize}', 'Seen ${p.seenCount} of ${p.poolSize}')),
        InfoChip(label: tr('مستوى ABG: ${ctx.state.abg.level}', 'ABG level: ${ctx.state.abg.level}')),
      ],
    );
  }

  Widget _block({
    required String key,
    required IconData icon,
    required String title,
    String? trailing,
    required List<Widget> children,
  }) => Container(
    key: ValueKey(key),
    padding: const EdgeInsets.all(16),
    decoration: _box(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, color: pTeal, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            if (trailing != null)
              Text(
                trailing,
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: pTeal, fontSize: 17, fontWeight: FontWeight.w800),
              ),
          ],
        ),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );

  Widget _muted(String text) => Text(text, style: const TextStyle(color: pMuted, fontSize: 13.5, height: 1.4));

  Widget _dueBlock(StudyContext ctx) {
    final p = ctx.plan;
    return _block(
      key: 'study-block-due',
      icon: Icons.replay_circle_filled_outlined,
      title: tr('مراجعات مستحقة', 'Due reviews'),
      trailing: '${p.due.length}',
      children: [
        _muted(
          p.dueTotal == 0
              ? tr('لا مراجعات مستحقة اليوم.', 'No reviews due today.')
              : tr(
                  'الأقدم استحقاقًا أولًا، بحدّ $planDueCap بطاقة في اليوم.',
                  'Most overdue first, up to $planDueCap cards a day.',
                ),
        ),
        if (p.due.isNotEmpty) ...[
          const SizedBox(height: 10),
          OutlinedButton(
            key: const ValueKey('study-due-start'),
            onPressed: () => _startQuiz(ctx, interleave(p.due, ctx.seed)),
            style: _outline,
            child: Text(tr('مراجعة المستحق فقط', 'Due cards only')),
          ),
        ],
      ],
    );
  }

  Widget _weakBlock(StudyContext ctx) {
    final p = ctx.plan;
    final w = p.weak;
    if (w == null) {
      return _block(
        key: 'study-block-weak',
        icon: Icons.trending_up,
        title: tr('مجال للتقوية', 'Area to strengthen'),
        children: [_muted(tr('لا يوجد مجال ضعيف في آخر 30 يومًا.', 'No weak area in the last 30 days.'))],
      );
    }
    final api = widget.services.api;
    return _block(
      key: 'study-block-weak',
      icon: Icons.trending_up,
      title: tr('مجال للتقوية', 'Area to strengthen'),
      trailing: w.score.toStringAsFixed(w.score2.isOdd ? 1 : 0),
      children: [
        Text(
          '${ctx.systemTitle(w.key.system)} · ${studySectionLabel(w.key.section)}',
          key: const ValueKey('study-weak-title'),
          style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        if (!p.weakHasCards)
          _muted(
            tr(
              'لا بطاقات لهذا القسم: الأفضل تدريب على المحطة مرة أخرى.',
              'No cards for this part: practising the station again works best.',
            ),
          ),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
              key: const ValueKey('study-weak-why'),
              initiallyExpanded: _whyOpen,
              onExpansionChanged: (open) => _whyOpen = open,
              tilePadding: EdgeInsets.zero,
              iconColor: pTeal,
              collapsedIconColor: pMuted,
              title: Text(
                tr('سبب الاختيار', 'Why this area?'),
                style: const TextStyle(color: pTeal, fontSize: 14, fontWeight: FontWeight.w600),
              ),
              children: [
                for (final e in w.evidence.take(12))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Icon(Icons.circle, size: 6, color: e.points2 < 0 ? learnGood : learnBad),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_evidenceKind(e.kind), style: const TextStyle(color: Colors.white, fontSize: 13.5)),
                              if (e.label != null && e.label!.trim().isNotEmpty)
                                PrepContentText(e.label!, style: const TextStyle(color: pMuted, fontSize: 13)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                if (w.evidence.length > 12) _muted('+${w.evidence.length - 12}'),
              ],
            ),
          ),
        ),
        if (p.weakCards.isNotEmpty)
          OutlinedButton(
            key: const ValueKey('study-weak-start'),
            onPressed: () => _startQuiz(ctx, interleave(p.weakCards, ctx.seed)),
            style: _outline,
            child: Text(
              tr('مراجعة هذا المجال (${p.weakCards.length} بطاقات)', 'Review this area (${p.weakCards.length} cards)'),
            ),
          ),
        if (w.lessonId != null) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            key: const ValueKey('study-weak-lesson'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ctx.lessonScreen(w.lessonId!),
              ),
            ),
            style: _outline,
            child: Text(
              ctx.isPatientFirst(w.lessonId) || ctx.isLab(w.lessonId)
                  ? tr('الدرس: ${ctx.lessonTitle(w.lessonId)}', 'Lesson: ${ctx.lessonTitle(w.lessonId)}')
                  : tr('درس OSCE Prep: ${ctx.lessonTitle(w.lessonId)}', 'OSCE Prep lesson: ${ctx.lessonTitle(w.lessonId)}'),
            ),
          ),
        ],
        if (w.fromOsce && api != null && w.caseKeys.isNotEmpty) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            key: const ValueKey('study-weak-station'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SpiralOsceCasesScreen(
                  api: api,
                  caseKeys: w.caseKeys,
                  title: tr('تدريب على المحطة مرة أخرى', 'Practise the station again'),
                  onSignedOut: widget.services.onSignedOut,
                ),
              ),
            ),
            style: _outline,
            child: Text(tr('تدريب على المحطة مرة أخرى', 'Practise the station again')),
          ),
        ],
      ],
    );
  }

  Widget _newBlock(StudyContext ctx) {
    final p = ctx.plan;
    final c = p.newTopic;
    String title() => c == null ? '' : ctx.cardOrigin(c);
    Widget destination() => switch (c?.source) {
      CardSource.ecg => const EcgExerciseListScreen(),
      CardSource.abg => const AbgHomeScreen(),
      _ => ctx.lessonScreen(c!.lessonId!),
    };
    return _block(
      key: 'study-block-new',
      icon: Icons.fiber_new_outlined,
      title: tr('موضوع جديد', 'New topic'),
      trailing: p.exam == null ? null : '${p.newAllowed}',
      children: [
        if (c == null)
          _muted(
            p.finalDays
                ? tr('لا مواضيع جديدة في آخر يومين.', 'No new topics in the last two days.')
                : tr('كل بطاقات هذا النطاق تمت رؤيتها.', 'Every card in this scope has been seen.'),
          )
        else ...[
          // درس ⇒ محتوى إنجليزي من اليسار؛ مدرّب ⇒ نص تنقّل بلغة التطبيق
          if (c.lessonId != null)
            PrepContentText(
              title(),
              textKey: const ValueKey('study-new-title'),
              style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600),
            )
          else
            Text(
              title(),
              key: const ValueKey('study-new-title'),
              style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600),
            ),
          const SizedBox(height: 2),
          _muted('${c.systems.map(ctx.systemTitle).join(' · ')} · ${studySectionLabel(c.section)}'),
          if (p.exam != null) ...[
            const SizedBox(height: 4),
            _muted(tr('بطاقات جديدة مسموح بها اليوم: ${p.newAllowed}', 'New cards allowed today: ${p.newAllowed}')),
          ],
          const SizedBox(height: 10),
          OutlinedButton(
            key: const ValueKey('study-new-open'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => destination())),
            style: _outline,
            child: Text(tr('فتح الموضوع', 'Open the topic')),
          ),
        ],
      ],
    );
  }

  Widget _chip({required String key, required String label, required bool selected, required VoidCallback onTap}) =>
      ChoiceChip(
        key: ValueKey(key),
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        showCheckmark: false,
        backgroundColor: pField,
        selectedColor: pTeal.withValues(alpha: 0.25),
        side: BorderSide(color: selected ? pTeal : pCardBorder),
        labelStyle: TextStyle(color: selected ? pTeal : Colors.white, fontSize: 13.5),
      );

  Widget _settings(StudyContext ctx) {
    final s = ctx.state;
    final years = [
      for (final y in ctx.spiral?.years ?? const <SpiralYear>[])
        if (ctx.bank.cards.any((c) => c.years.contains(y.id))) y,
    ];
    final systems = [
      for (final id in ctx.bank.systemOrder)
        if (ctx.bank.cards.any((c) => c.systems.contains(id))) id,
    ];
    Set<String> toggled(Set<String> set, String id) => set.contains(id) ? ({...set}..remove(id)) : {...set, id};
    final exam = s.examDay;
    return Container(
      key: const ValueKey('study-settings'),
      padding: const EdgeInsets.all(16),
      decoration: _box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('إعدادات الخطة', 'Plan settings'),
            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Text(tr('موعد الامتحان', 'Exam date'), style: const TextStyle(color: pMuted, fontSize: 13.5)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  exam == null ? tr('غير محدّد', 'Not set') : studyDayIso(exam),
                  key: const ValueKey('study-exam-date'),
                  textDirection: TextDirection.ltr,
                  textAlign: appTextDirection == TextDirection.rtl ? TextAlign.right : TextAlign.left,
                  style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                key: const ValueKey('study-exam-pick'),
                onPressed: () => _pickExam(ctx),
                child: Text(
                  exam == null ? tr('تحديد', 'Set') : tr('تغيير', 'Change'),
                  style: const TextStyle(color: pTeal),
                ),
              ),
              if (exam != null)
                TextButton(
                  key: const ValueKey('study-exam-clear'),
                  onPressed: () => _change(ctx, (s) => s.examDay = null),
                  child: Text(tr('إزالة', 'Clear'), style: const TextStyle(color: pMuted)),
                ),
            ],
          ),
          if (ctx.plan.exam != null)
            _muted(
              tr(
                'الفواصل لا تتجاوز ${ctx.plan.exam!.gapCap} يوم حتى الامتحان.',
                'Gaps stay within ${ctx.plan.exam!.gapCap} days until the exam.',
              ),
            ),
          const SizedBox(height: 14),
          Text(tr('طول الاختبار', 'Quiz length'), style: const TextStyle(color: pMuted, fontSize: 13.5)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final n in QuizParams.lengths)
                _chip(
                  key: 'study-length-$n',
                  label: '$n',
                  selected: s.length == n,
                  onTap: () => _change(ctx, (s) => s.length = n),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(tr('النطاق: السنة', 'Scope: year'), style: const TextStyle(color: pMuted, fontSize: 13.5)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(
                key: 'study-year-all',
                label: tr('الكل', 'All'),
                selected: s.scope.years.isEmpty,
                onTap: () => _change(ctx, (s) => s.scope = s.scope.copyWith(years: {})),
              ),
              for (final y in years)
                _chip(
                  key: 'study-year-${y.id}',
                  label: y.short,
                  selected: s.scope.years.contains(y.id),
                  onTap: () => _change(ctx, (s) => s.scope = s.scope.copyWith(years: toggled(s.scope.years, y.id))),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(tr('النطاق: الجهاز', 'Scope: system'), style: const TextStyle(color: pMuted, fontSize: 13.5)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(
                key: 'study-system-all',
                label: tr('الكل', 'All'),
                selected: s.scope.systems.isEmpty,
                onTap: () => _change(ctx, (s) => s.scope = s.scope.copyWith(systems: {})),
              ),
              for (final id in systems)
                _chip(
                  key: 'study-system-$id',
                  label: ctx.systemTitle(id),
                  selected: s.scope.systems.contains(id),
                  onTap: () => _change(ctx, (s) => s.scope = s.scope.copyWith(systems: toggled(s.scope.systems, id))),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _footer(StudyContext ctx) {
    final at = ctx.state.weakFetchedAt;
    final osce = ctx.synced
        ? tr('نتائج محطات OSCE محدّثة الآن.', 'OSCE station results are up to date.')
        : at == null
        ? tr('نتائج محطات OSCE تظهر هنا عند الاتصال.', 'OSCE station results appear here when online.')
        : tr(
            'نتائج محطات OSCE من آخر اتصال (${studyDayIso(studyDay(at.toLocal()))}).',
            'OSCE station results from the last connection (${studyDayIso(studyDay(at.toLocal()))}).',
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _muted(tr('التقدّم محفوظ على هذا الجهاز.', 'Progress is saved on this device.')),
        const SizedBox(height: 4),
        Text(
          osce,
          key: const ValueKey('study-osce-status'),
          style: const TextStyle(color: pMuted, fontSize: 13.5),
        ),
      ],
    );
  }

  Widget _note({required String key, required IconData icon, required String text}) => Container(
    key: ValueKey(key),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: pField,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: _amber.withValues(alpha: 0.6)),
    ),
    child: Row(
      children: [
        Icon(icon, color: _amber, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 14)),
        ),
      ],
    ),
  );
}

// ── شاشة الاختبار ───────────────────────────────────────────────────────────

/// إجابة بطاقة في هذه الجولة.
class _Answer {
  _Answer(this.correct, {this.choice});
  final bool correct;
  final Object? choice; // فهرس MCQ، EcgRhythm، AbgDiagnosis، VivaRating
}

class StudyQuizScreen extends StatefulWidget {
  const StudyQuizScreen({
    super.key,
    required this.context,
    required this.cards,
    required this.seed,
    this.retry = false,
  });

  final StudyContext context;
  final List<StudyCard> cards;
  final int seed;

  /// جولة «إعادة الأخطاء»: لا تغيّر الصناديق (المحاولة الأولى وحدها تُجدوَل).
  final bool retry;

  @override
  State<StudyQuizScreen> createState() => _StudyQuizScreenState();
}

class _StudyQuizScreenState extends State<StudyQuizScreen> {
  StudyContext get _ctx => widget.context;
  int _index = 0;
  final Map<int, _Answer> _answers = {};
  bool _revealed = false; // viva
  bool _finished = false;

  StudyCard get _card => widget.cards[_index];
  int _cardSeed(StudyCard c) => studyKey(widget.seed, c.id);

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_onLanguage);
  }

  @override
  void dispose() {
    appLanguage.removeListener(_onLanguage);
    super.dispose();
  }

  void _onLanguage() {
    if (mounted) setState(() {});
  }

  void _answer(bool correct, Object? choice) {
    if (_answers.containsKey(_index)) return;
    setState(() => _answers[_index] = _Answer(correct, choice: choice));
    if (!widget.retry) {
      _ctx.state.record(_card, correct: correct, now: _ctx.services.clock());
      unawaited(_ctx.save());
    }
  }

  void _next() {
    if (_index + 1 >= widget.cards.length) {
      _finish();
      return;
    }
    setState(() {
      _index++;
      _revealed = false;
    });
  }

  void _finish() {
    setState(() => _finished = true);
    if (widget.retry) return;
    // streak: حدث واحد لكل نوع موجود (نفس الأنواع والـref كما في المدرّبات؛ لا migration).
    final sent = <String>{};
    for (final c in widget.cards) {
      final (kind, ref) = switch (c.source) {
        CardSource.ecg => (ActivityKind.ecgExercise, c.ecg!.id),
        CardSource.abg => (ActivityKind.abgCase, 'L${c.abgLevel!.number}-${_cardSeed(c)}'),
        _ => (ActivityKind.oscePrepActivity, '${c.lessonId}:study'),
      };
      if (sent.add(kind)) _ctx.services.recordActivity(kind, ref);
    }
  }

  @override
  Widget build(BuildContext context) => PrepScaffold(
    // شريط ECG يحتاج عرضًا أكبر من النص حتى تُقرأ مربعاته.
    maxWidth: !_finished && _card.source == CardSource.ecg ? 960 : PageWidth.text,
    title: widget.retry ? tr('إعادة الأخطاء', 'Retry missed') : tr('مراجعة اليوم', "Today's review"),
    subtitle: _finished ? null : '${_index + 1} / ${widget.cards.length}',
    child: _finished ? _result() : _question(),
  );

  Widget _question() {
    final c = _card;
    final answered = _answers[_index];
    return ListView(
      key: ValueKey('study-quiz-$_index'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: (_index + (answered == null ? 0 : 1)) / widget.cards.length,
            minHeight: 5,
            backgroundColor: pTrack,
            valueColor: const AlwaysStoppedAnimation(pTeal),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(_sourceIcon(c.source), color: pTeal, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${_ctx.systemTitle(c.systems.first)} · ${studySectionLabel(c.section)}',
                style: const TextStyle(color: pMuted, fontSize: 13),
              ),
            ),
          ],
        ),
        if (c.lessonId != null)
          PrepContentText(_ctx.lessonTitle(c.lessonId), style: const TextStyle(color: pMuted, fontSize: 13)),
        const SizedBox(height: 10),
        Container(
          key: ValueKey('study-card-${c.id}'),
          padding: const EdgeInsets.all(16),
          decoration: _box(),
          child: switch (c.source) {
            CardSource.viva => _viva(c, answered),
            CardSource.ecg => _ecg(c, answered),
            CardSource.abg => _abg(c, answered),
            CardSource.spot => _spot(c, answered),
            CardSource.prep => _mcq(c, answered),
          },
        ),
        if (answered != null) ...[
          const SizedBox(height: 14),
          ElevatedButton(
            key: const ValueKey('study-next'),
            onPressed: _next,
            style: _primary,
            child: Text(
              _index + 1 >= widget.cards.length ? tr('عرض النتيجة', 'See the result') : tr('التالي', 'Next'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ],
    );
  }

  IconData _sourceIcon(CardSource s) => switch (s) {
    CardSource.prep => Icons.quiz_outlined,
    CardSource.viva => Icons.record_voice_over_outlined,
    CardSource.spot => Icons.find_in_page_outlined,
    CardSource.ecg => Icons.monitor_heart_outlined,
    CardSource.abg => Icons.science_outlined,
  };

  Widget _mcq(StudyCard c, _Answer? a) {
    final q = shuffledQuestion(c.question!, _cardSeed(c));
    return PrepQuestionBlock(
      keyPrefix: 'study-mcq',
      question: q,
      chosen: a?.choice as int?,
      onChoose: (o) => _answer(o == q.answer, o),
    );
  }

  Widget _viva(StudyCard c, _Answer? a) {
    final q = c.viva!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PrepContentText(
          q.question.text,
          style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700, height: 1.4),
        ),
        const SizedBox(height: 6),
        Text(
          tr('الإجابة شفهيًا أو في الذهن أولًا، ثم كشفها.', 'Answer aloud or in your head first, then reveal it.'),
          style: const TextStyle(color: pMuted, fontSize: 13),
        ),
        const SizedBox(height: 12),
        if (!_revealed && a == null)
          OutlinedButton.icon(
            key: const ValueKey('viva-reveal'),
            onPressed: () => setState(() => _revealed = true),
            style: _outline,
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: Text(tr('كشف الإجابة', 'Reveal the answer')),
          )
        else ...[
          Container(
            key: const ValueKey('viva-answer'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: pField,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: pTeal.withValues(alpha: 0.5)),
            ),
            child: PrepContentText(
              q.answer.text,
              style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.45),
            ),
          ),
          const SizedBox(height: 12),
          Text(tr('التقييم الذاتي', 'Self-rating'), style: const TextStyle(color: pMuted, fontSize: 13.5)),
          const SizedBox(height: 6),
          if (a == null)
            Row(
              children: [
                for (final (r, icon, color, label) in [
                  (VivaRating.knew, Icons.check_circle, learnGood, tr('عرفتها', 'I knew it')),
                  (VivaRating.unsure, Icons.psychology_alt_outlined, _amber, tr('ترددت', 'Not sure')),
                  (VivaRating.missed, Icons.cancel, learnBad, tr('لم أعرفها', 'Missed it')),
                ]) ...[
                  if (r != VivaRating.knew) const SizedBox(width: 8),
                  Expanded(
                    child: PrepRateButton(
                      rating: r,
                      icon: icon,
                      color: color,
                      label: label,
                      onTap: (r) => _answer(r == VivaRating.knew, r),
                    ),
                  ),
                ],
              ],
            )
          else
            _verdict(a.correct, a.correct ? tr('عرفتها', 'Knew it') : tr('للمراجعة قريبًا', 'Back for review soon')),
        ],
      ],
    );
  }

  Widget _verdict(bool right, String text) => Row(
    key: const ValueKey('study-verdict'),
    children: [
      Icon(right ? Icons.check_circle_outline : Icons.highlight_off, color: right ? learnGood : learnBad, size: 18),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          text,
          style: TextStyle(color: right ? learnGood : learnBad, fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );

  Widget _option({
    required String key,
    required String label,
    required bool answered,
    required bool isAnswer,
    required bool isChosen,
    required VoidCallback onTap,
    TextDirection? direction,
  }) {
    final border = !answered ? pCardBorder : (isAnswer ? learnGood : (isChosen ? learnBad : pCardBorder));
    final mark = !answered ? null : (isAnswer ? Icons.check_circle : (isChosen ? Icons.cancel : null));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey(key),
          borderRadius: BorderRadius.circular(12),
          onTap: answered ? null : onTap,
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
                  child: Text(
                    label,
                    textDirection: direction,
                    style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.4),
                  ),
                ),
                if (mark != null) ...[const SizedBox(width: 8), Icon(mark, color: border, size: 20)],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _ecg(StudyCard c, _Answer? a) {
    final e = c.ecg!;
    final options = [...EcgRhythm.values]
      ..sort((x, y) {
        final k = studyKey(_cardSeed(c), x.code).compareTo(studyKey(_cardSeed(c), y.code));
        return k != 0 ? k : x.index.compareTo(y.index);
      });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('ما النظم في هذا التخطيط؟', 'What is the rhythm on this strip?'),
          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            color: Colors.white,
            child: Image.asset(
              e.stripAsset,
              key: const ValueKey('study-ecg-strip'),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const SizedBox(
                height: 80,
                child: Center(child: Icon(Icons.broken_image_outlined, color: pMuted)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (final r in options)
          _option(
            key: 'study-ecg-${r.code}',
            label: r.label,
            answered: a != null,
            isAnswer: r == e.rhythm,
            isChosen: a?.choice == r,
            onTap: () => _answer(r == e.rhythm, r),
          ),
        if (a != null) ...[
          _verdict(a.correct, a.correct ? tr('إجابة صحيحة', 'Correct') : tr('إجابة غير صحيحة', 'Not correct')),
          const SizedBox(height: 6),
          Text(
            e.reason.text,
            key: const ValueKey('study-ecg-reason'),
            style: const TextStyle(color: pMuted, fontSize: 14, height: 1.45),
          ),
        ],
      ],
    );
  }

  Widget _abg(StudyCard c, _Answer? a) {
    final level = c.abgLevel!;
    final caseSeed = _cardSeed(c);
    final abgCase = const AbgGenerator().generate(level: level, seed: caseSeed, kind: c.abgKind);
    final truth = const AbgInterpreter().interpret(abgCase.values);
    final correct = truth.diagnosis.answer.forLevel(level);
    final guide = _ctx.abgGuide;
    final unit = _ctx.unit;
    String dx(AbgDiagnosis d) => guide?.diagnosis(d, level) ?? d.code;
    final v = abgCase.values;
    final rows = <(String, String)>[
      ('pH', v.ph.toStringAsFixed(2)),
      ('PaCO₂', '${formatPaco2Value(v.paco2, unit)} ${unit.code}'),
      ('HCO₃⁻', '${abgNum(v.hco3)} mmol/L'),
      ('Na⁺', '${abgNum(v.na)} mmol/L'),
      ('Cl⁻', '${abgNum(v.cl)} mmol/L'),
      if (v.albumin != null) ('Albumin', '${abgNum(v.albumin!)} g/L'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('ما التفسير النهائي؟', 'What is the final interpretation?'),
          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Container(
            key: const ValueKey('study-abg-values'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: pField, borderRadius: BorderRadius.circular(12)),
            child: Column(
              children: [
                for (final (k, val) in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(k, style: const TextStyle(color: pMuted, fontSize: 14.5)),
                        ),
                        Text(
                          val,
                          style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (final d in AbgScoring.finalOptions(correct, level, caseSeed))
          _option(
            key: 'study-abg-${d.code}',
            label: dx(d),
            answered: a != null,
            isAnswer: d == correct,
            isChosen: a?.choice == d,
            onTap: () => _answer(d == correct, d),
          ),
        if (a != null) ...[
          _verdict(a.correct, a.correct ? tr('إجابة صحيحة', 'Correct') : tr('إجابة غير صحيحة', 'Not correct')),
          if (guide != null)
            for (final r in truth.diagnosis.reasons)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  guide.reason(r, unit, level),
                  style: const TextStyle(color: pMuted, fontSize: 14, height: 1.45),
                ),
              ),
        ],
      ],
    );
  }

  // المرحلة 2 (المزوّد غير مفعّل افتراضيًا): «خطأ أم سليمة؟».
  Widget _spot(StudyCard c, _Answer? a) {
    final s = c.spot!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PrepContentText(s.text.text, style: const TextStyle(color: Colors.white, fontSize: 15.5, height: 1.45)),
        const SizedBox(height: 12),
        for (final (mistake, label) in [(true, tr('خطأ', 'A mistake')), (false, tr('سليمة', 'Fine'))])
          _option(
            key: 'study-spot-$mistake',
            label: label,
            answered: a != null,
            isAnswer: mistake == s.mistake,
            isChosen: a?.choice == mistake,
            onTap: () => _answer(mistake == s.mistake, mistake),
          ),
        if (a != null && s.explanation != null)
          PrepContentText(s.explanation!.text, style: const TextStyle(color: pMuted, fontSize: 14)),
      ],
    );
  }

  Widget _result() {
    final total = widget.cards.length;
    final right = _answers.values.where((a) => a.correct).length;
    final missed = [
      for (var i = 0; i < total; i++)
        if (_answers[i]?.correct == false) widget.cards[i],
    ];
    final bySystem = <String, (int, int)>{};
    for (var i = 0; i < total; i++) {
      final s = widget.cards[i].systems.first;
      final (r, n) = bySystem[s] ?? (0, 0);
      bySystem[s] = (r + ((_answers[i]?.correct ?? false) ? 1 : 0), n + 1);
    }
    return ListView(
      key: const ValueKey('study-result'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: _box(border: pTeal.withValues(alpha: 0.55)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('النتيجة', 'Result'), style: const TextStyle(color: pMuted, fontSize: 14)),
              const SizedBox(height: 4),
              Text(
                '$right / $total',
                key: const ValueKey('study-score'),
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              for (final e in bySystem.entries) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(_ctx.systemTitle(e.key), style: const TextStyle(color: Colors.white, fontSize: 14)),
                    ),
                    Text(
                      '${e.value.$1}/${e.value.$2}',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: pMuted, fontSize: 14),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    key: ValueKey('study-bar-${e.key}'),
                    value: e.value.$2 == 0 ? 0 : e.value.$1 / e.value.$2,
                    minHeight: 6,
                    backgroundColor: pTrack,
                    valueColor: const AlwaysStoppedAnimation(pTeal),
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
        if (!widget.retry) ...[
          const SizedBox(height: 10),
          Text(
            tr('الصناديق ومواعيد المراجعة القادمة محفوظة.', 'Boxes and next review dates are saved.'),
            style: const TextStyle(color: pMuted, fontSize: 13.5),
          ),
        ],
        if (missed.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            tr('بطاقات للمراجعة', 'Cards to review'),
            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          for (final c in missed)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 7),
                    child: Icon(Icons.circle, size: 6, color: learnBad),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: PrepContentText(_missedLine(c), style: const TextStyle(color: pMuted, fontSize: 14)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            key: const ValueKey('study-retry'),
            onPressed: () => Navigator.of(context).pushReplacement(
              MaterialPageRoute(
                builder: (_) => StudyQuizScreen(context: _ctx, cards: missed, seed: widget.seed ^ 0x2F, retry: true),
              ),
            ),
            style: _primary,
            icon: const Icon(Icons.refresh),
            label: Text(tr('إعادة الأخطاء', 'Retry missed'), style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
        const SizedBox(height: 10),
        OutlinedButton(
          key: const ValueKey('study-done'),
          onPressed: () => Navigator.of(context).maybePop(),
          style: _outline,
          child: Text(tr('العودة إلى الخطة', 'Back to the plan')),
        ),
      ],
    );
  }

  String _missedLine(StudyCard c) => switch (c.source) {
    CardSource.prep => c.question!.question.text,
    CardSource.viva => c.viva!.question.text,
    CardSource.spot => c.spot!.text.text,
    CardSource.ecg => 'ECG ${c.ecg!.id}',
    CardSource.abg => 'ABG · L${c.abgLevel!.number}',
  };
}
