import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_cards.dart';
import '../learn/learn_widgets.dart';
import '../osce_prep/prep_screens.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'abg_generator.dart';
import 'abg_interpreter.dart';
import 'abg_learn.dart';
import 'abg_models.dart';
import 'abg_repository.dart';
import 'abg_rules.dart';
import 'abg_scoring.dart';
import '../services/activity_reporter.dart';

const Color abgGood = Color(0xFF34D399); // نفس ألوان مدرّب ECG
const Color abgBad = Color(0xFFFF8A80);

String abgLevelTitle(AbgLevel l) => switch (l) {
      AbgLevel.simple => tr('المستوى 1: اضطراب واحد', 'Level 1: single disorder'),
      AbgLevel.compensation => tr('المستوى 2: فحص التعويض', 'Level 2: compensation check'),
      AbgLevel.mixed => tr('المستوى 3: اضطرابات مختلطة', 'Level 3: mixed disorders'),
    };

String abgLevelSubtitle(AbgLevel l) => switch (l) {
      AbgLevel.simple => tr('pH، الاضطراب الأولي، الفجوة الأنيونية', 'pH, primary disorder, anion gap'),
      AbgLevel.compensation => tr("Winter's، حاد أو مزمن", "Winter's, acute or chronic"),
      AbgLevel.mixed => tr('اضطرابان معًا، وبينها حالات بسيطة', 'Two disorders at once, with some single ones'),
    };

/// كل ما تحتاجه شاشات ABG معًا.
class AbgSession {
  AbgSession({
    required this.guide,
    required this.store,
    required this.progress,
    this.references = const [],
    int Function()? seedSource,
  }) : _seedSource = seedSource ?? _randomSeed;

  final AbgGuide guide;
  final AbgProgressStore store;
  final AbgProgress progress;
  final List<AbgReference> references;
  final int Function() _seedSource;

  static final math.Random _random = math.Random();
  static int _randomSeed() => _random.nextInt(0x7FFFFFFF);

  int nextSeed() => _seedSource();

  Future<void> save() => store.save(progress);
}

/// «تمارين ABG»: المستويات، الوحدة، الدقة حسب الخطوة، والمصادر.
class AbgHomeScreen extends StatefulWidget {
  const AbgHomeScreen({super.key, this.repository, this.store, this.seedSource});
  final AbgRepository? repository; // null = ملفات التطبيق
  final AbgProgressStore? store; // null = التخزين الآمن على الجهاز
  final int Function()? seedSource; // للاختبارات

  @override
  State<AbgHomeScreen> createState() => _AbgHomeScreenState();
}

class _AbgHomeScreenState extends State<AbgHomeScreen> {
  late final AbgRepository _repo = widget.repository ?? AbgRepository();
  late final AbgProgressStore _store = widget.store ?? SecureAbgProgressStore();
  late Future<AbgSession> _future = _load();

  Future<AbgSession> _load() async {
    final guide = await _repo.guide();
    final refs = await _repo.references();
    return AbgSession(
      guide: guide,
      store: _store,
      progress: await _store.load(),
      references: refs,
      seedSource: widget.seedSource,
    );
  }

  Future<void> _open(AbgSession s, AbgLevel level) async {
    s.progress.level = level;
    await s.save();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => AbgCaseScreen(session: s)));
    if (mounted) setState(() {});
  }

  /// «تعلّم أولًا»، وزر النهاية يفتح المستوى 1.
  Future<void> _learn(AbgSession s) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AbgLearnScreen(
        session: s,
        finishLabel: tr('ابدأ المستوى 1', 'Start Level 1'),
        onFinish: (ctx) {
          Navigator.of(ctx).pop();
          if (mounted) _open(s, AbgLevel.simple);
        },
      ),
    ));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      maxWidth: PageWidth.grid,
      title: tr('تمارين ABG', 'ABG exercises'),
      subtitle: tr('تفسير غازات الدم الشرياني خطوة بخطوة.', 'Arterial blood gas interpretation, step by step.'),
      child: FutureBuilder<AbgSession>(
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
          final p = s.progress;
          final fresh = p.totalCases == 0;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            children: [
              Text(s.guide.intro.text, style: const TextStyle(color: pMuted, fontSize: 13.5, height: 1.45)),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(tr('وحدة PaCO2', 'PaCO2 unit'),
                        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                  AbgUnitToggle(
                    unit: p.unit,
                    onChanged: (u) async {
                      setState(() => p.unit = u);
                      await s.save();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // تعلّم أولًا (مقترح في البداية)، والمستوى 1 يُفتح مباشرةً أيضًا
              PrepCard(
                key: const ValueKey('abg-learn'),
                icon: Icons.school_outlined,
                title: tr('تعلّم أولًا: ${s.guide.learn.length} بطاقات', 'Learn first: ${s.guide.learn.length} cards'),
                subtitle: tr('بطاقة لكل خطوة: مثال محلول، ثم سؤال للتحقق.',
                    'One card per step: a worked example, then a check question.'),
                highlight: fresh,
                onTap: s.guide.learn.isEmpty ? null : () => _learn(s),
              ),
              if (fresh)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    key: const ValueKey('abg-skip-learn'),
                    onPressed: () => _open(s, AbgLevel.simple),
                    style: TextButton.styleFrom(foregroundColor: pTeal),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(tr('أعرف هذا: ابدأ المستوى 1', 'I already know this: start Level 1')),
                  ),
                ),
              const SizedBox(height: 12),
              AdaptiveGrid(children: [
                for (final l in AbgLevel.values)
                  PrepCard(
                    key: ValueKey('abg-level-${l.number}'),
                    icon: Icons.science_outlined,
                    title: abgLevelTitle(l),
                    subtitle: '${abgLevelSubtitle(l)}\n${_levelStatus(p.levels[l]!)}',
                    highlight: !fresh && p.level == l,
                    onTap: () => _open(s, l),
                  ),
              ]),
              const SizedBox(height: 16),
              Text(tr('الدقة حسب الخطوة', 'Accuracy by step'),
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: cardDecoration(),
                child: Column(children: [for (final st in AbgStepId.values) _stepRow(st, p.steps[st]!)]),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('abg-sources'),
                  onPressed: () => _showSources(s),
                  style: TextButton.styleFrom(foregroundColor: pTeal),
                  icon: const Icon(Icons.menu_book_outlined, size: 18),
                  label: Text(tr('المصادر', 'Sources')),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  String _levelStatus(AbgLevelStats st) => st.cases == 0
      ? tr('لم تُحلّ حالات بعد', 'No cases yet')
      : tr('الحالات: ${st.cases} · النتيجة ${st.percent}% · بلا أخطاء: ${st.perfect}',
          'Cases: ${st.cases} · score ${st.percent}% · perfect: ${st.perfect}');

  Widget _stepRow(AbgStepId id, AbgTally t) {
    final acc = t.accuracy;
    return Padding(
      key: ValueKey('abg-step-row-${id.code}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(abgStepName(id),
                style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
          ),
          Text(
            t.attempted == 0 ? tr('لم يُحلّ', 'Not done') : '${t.correct}/${t.attempted}',
            textDirection: TextDirection.ltr,
            style: TextStyle(
                color: acc == null ? pMuted : (acc == 1 ? abgGood : (acc == 0 ? abgBad : pTeal)), fontSize: 13.5),
          ),
        ],
      ),
    );
  }

  void _showSources(AbgSession s) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: pCard,
      isScrollControlled: true,
      builder: (_) => Directionality(
        textDirection: appTextDirection,
        child: SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              Text(tr('المصادر', 'Sources'),
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                  tr('كل رقم في القواعد له مصدر في sources.json. المحتوى قيد المراجعة الطبية.',
                      'Every number in the rules has a source in sources.json. The content is under medical review.'),
                  style: const TextStyle(color: pMuted, fontSize: 13)),
              const SizedBox(height: 10),
              for (final r in s.references.where((r) => r.opened))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text('${r.title}. ${r.publisher}.',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.4)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String abgStepName(AbgStepId id) => switch (id) {
      AbgStepId.acidity => tr('حموضة الدم (pH)', 'pH'),
      AbgStepId.primary => tr('الاضطراب الأولي', 'Primary disorder'),
      AbgStepId.compensation => tr('التعويض', 'Compensation'),
      AbgStepId.agValue => tr('قيمة الفجوة الأنيونية', 'Anion gap value'),
      AbgStepId.agClass => tr('تصنيف الفجوة الأنيونية', 'Anion gap class'),
      AbgStepId.finalDx => tr('التفسير النهائي', 'Final interpretation'),
    };

class AbgUnitToggle extends StatelessWidget {
  const AbgUnitToggle({super.key, required this.unit, required this.onChanged});
  final AbgUnit unit;
  final ValueChanged<AbgUnit> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 6, children: [
      for (final u in AbgUnit.values)
        ChoiceChip(
          key: ValueKey('abg-unit-${u.code}'),
          label: Text(u.code),
          selected: unit == u,
          onSelected: (_) => onChanged(u),
          showCheckmark: false,
          backgroundColor: pField,
          selectedColor: pTeal.withValues(alpha: 0.25),
          side: BorderSide(color: unit == u ? pTeal : pCardBorder),
          labelStyle: TextStyle(color: unit == u ? pTeal : Colors.white, fontSize: 13.5),
        ),
    ]);
  }
}

/// بطاقات الخطوات كما تظهر. gap = الخطوة 4 (قيمة + تصنيف، نقطتان).
enum _Card { acidity, primary, compensation, gap, finalDx }

/// حالة واحدة: القيم، ثم الخطوات واحدة بعد الأخرى مع تصحيح فوري وسبب، ثم «حالة جديدة».
class AbgCaseScreen extends StatefulWidget {
  const AbgCaseScreen({super.key, required this.session, this.generator = const AbgGenerator()});
  final AbgSession session;
  final AbgGenerator generator;

  @override
  State<AbgCaseScreen> createState() => _AbgCaseScreenState();
}

class _AbgCaseScreenState extends State<AbgCaseScreen> {
  static const _interpreter = AbgInterpreter();
  static const _scoring = AbgScoring();

  final _scroll = ScrollController();
  final _ag = TextEditingController();

  late AbgCase _case;
  late AbgInterpretation _truth;
  late List<_Card> _cards;
  int _current = 0; // البطاقة المفتوحة الآن
  final Map<AbgStepId, bool> _results = {};
  final Map<_Card, Object> _answers = {};
  AbgGapClass? _gapAnswer;
  double? _agAnswer;
  Object? _selected; // اختيار البطاقة الحالية قبل التحقق
  final Set<_Card> _hints = {};
  String? _error;
  bool _saved = false;
  int _casesThisVisit = 0;

  AbgSession get _s => widget.session;
  AbgLevel get _level => _s.progress.level;
  AbgUnit get _unit => _s.progress.unit;

  @override
  void initState() {
    super.initState();
    _newCase();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _ag.dispose();
    super.dispose();
  }

  void _newCase() {
    _case = widget.generator.generate(level: _level, seed: _s.nextSeed());
    _truth = _interpreter.interpret(_case.values);
    final steps = AbgScoring.stepsFor(_level, _truth);
    _cards = [
      _Card.acidity,
      _Card.primary,
      // المستوى 2+: بطاقة التعويض تظهر دائمًا؛ في «المختلط بنفس الاتجاه» للشرح فقط بلا نقطة
      if (_level.checksCompensation && _truth.compensation != null) _Card.compensation,
      _Card.gap,
      _Card.finalDx,
    ];
    assert(steps.contains(AbgStepId.compensation) == _scored(_Card.compensation));
    _current = 0;
    _results.clear();
    _answers.clear();
    _gapAnswer = null;
    _agAnswer = null;
    _selected = null;
    _hints.clear();
    _error = null;
    _saved = false;
    _ag.clear();
  }

  bool _scored(_Card c) => c != _Card.compensation ||
      (_cards.contains(_Card.compensation) && _truth.compensation!.answer != AbgCompensation.bothPrimary);

  bool get _done => _current >= _cards.length;

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _check() async {
    final card = _cards[_current];
    if (card == _Card.gap) {
      final v = AbgScoring.parseNumber(_ag.text);
      if (v == null) {
        setState(() => _error = tr('قيمة AG المطلوبة: رقم.', 'Anion gap: enter a number.'));
        return;
      }
      if (_gapAnswer == null) {
        setState(() => _error = tr('تصنيف الفجوة مطلوب.', 'Choose the gap class.'));
        return;
      }
      _agAnswer = v;
      _results[AbgStepId.agValue] = _scoring.agValue(v, _truth);
      _results[AbgStepId.agClass] = _scoring.agClass(_gapAnswer!, _truth);
    } else if (card == _Card.compensation && !_scored(card)) {
      // شرح فقط: لا سؤال
    } else {
      final sel = _selected;
      if (sel == null) {
        setState(() => _error = tr('اختيار إجابة مطلوب.', 'Choose an answer.'));
        return;
      }
      _answers[card] = sel;
      switch (card) {
        case _Card.acidity:
          _results[AbgStepId.acidity] = _scoring.acidity(sel as AbgAcidity, _truth);
        case _Card.primary:
          _results[AbgStepId.primary] = _scoring.primary(sel as AbgPrimary, _truth);
        case _Card.compensation:
          _results[AbgStepId.compensation] = _scoring.compensation(sel as AbgCompensation, _truth);
        case _Card.finalDx:
          _results[AbgStepId.finalDx] = _scoring.finalDx(sel as AbgDiagnosis, _truth, _level);
        case _Card.gap:
          break;
      }
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _selected = null;
      _current += 1;
    });
    _scrollToEnd();
    if (_done && !_saved) {
      _saved = true;
      _casesThisVisit += 1;
      _s.progress.record(AbgCaseAttempt(caseId: _case.id, kind: _case.kind, level: _level, results: Map.of(_results)));
      ActivityReporter.record(ActivityKind.abgCase, _case.id); // للـstreak، لا يُنتظر
      await _s.save();
      if (mounted) setState(() {});
    }
  }

  // بطاقة التعويض «للشرح فقط» تنفتح وحدها حين تصل إليها
  void _autoAdvanceInfoCard() {
    if (!_done && _cards[_current] == _Card.compensation && !_scored(_Card.compensation)) {
      _current += 1;
    }
  }

  Future<void> _setLevel(AbgLevel l) async {
    if (l == _level) return;
    _s.progress.level = l;
    await _s.save();
    setState(_newCase);
  }

  Future<void> _setUnit(AbgUnit u) async {
    setState(() => _s.progress.unit = u);
    await _s.save();
  }

  @override
  Widget build(BuildContext context) {
    _autoAdvanceInfoCard();
    final st = _s.progress.levels[_level]!;
    return PrepScaffold(
      title: tr('حالة ABG', 'ABG case'),
      subtitle: tr('${abgLevelTitle(_level)} · ${_case.id}', '${abgLevelTitle(_level)} · ${_case.id}'),
      child: ListView(
        key: const ValueKey('abg-case-list'),
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final l in AbgLevel.values)
              ChoiceChip(
                key: ValueKey('abg-switch-level-${l.number}'),
                label: Text(tr('المستوى ${l.number}', 'Level ${l.number}')),
                selected: _level == l,
                onSelected: (_) => _setLevel(l),
                showCheckmark: false,
                backgroundColor: pField,
                selectedColor: pTeal.withValues(alpha: 0.25),
                side: BorderSide(color: _level == l ? pTeal : pCardBorder),
                labelStyle: TextStyle(color: _level == l ? pTeal : Colors.white, fontSize: 13.5),
              ),
          ]),
          const SizedBox(height: 8),
          InfoChip(
            key: const ValueKey('abg-level-progress'),
            label: st.cases == 0
                ? tr('أول حالة في هذا المستوى', 'First case at this level')
                : tr('الحالات: ${st.cases} · النتيجة ${st.percent}%', 'Cases: ${st.cases} · score ${st.percent}%'),
          ),
          const SizedBox(height: 12),
          _valuesCard(),
          const SizedBox(height: 12),
          for (var i = 0; i < _cards.length && i <= _current; i++) ...[
            _stepCard(i),
            const SizedBox(height: 12),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_error!, key: const ValueKey('abg-error'), style: const TextStyle(color: abgBad, fontSize: 14)),
            ),
          if (!_done) _primaryButton(const ValueKey('abg-check'), tr('التحقق', 'Check'), Icons.fact_check_outlined, _check)
          else _resultCard(),
        ],
      ),
    );
  }

  // ---- جدول القيم ----
  Widget _valuesCard() {
    final v = _case.values;
    final paco2Range = _unit == AbgUnit.mmHg
        ? '${abgNum(AbgRules.paco2Low)}–${abgNum(AbgRules.paco2High)}'
        : '${AbgRules.mmHgToKpa(AbgRules.paco2Low).toStringAsFixed(1)}–${AbgRules.mmHgToKpa(AbgRules.paco2High).toStringAsFixed(1)}';
    return Container(
      key: const ValueKey('abg-values'),
      padding: const EdgeInsets.all(14),
      decoration: cardDecoration(glow: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(tr('النتائج', 'Results'),
                    style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700)),
              ),
              AbgUnitToggle(unit: _unit, onChanged: _setUnit),
            ],
          ),
          const SizedBox(height: 6),
          // الجدول نفسه LTR دائمًا: أسماء وأرقام إنجليزية، والمدى «7.35–7.45» لا ينقلب
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(children: [
              _valueRow('ph', 'pH', v.ph.toStringAsFixed(2), '', '${AbgRules.phLow}–${AbgRules.phHigh}'),
              _valueRow('paco2', 'PaCO2', formatPaco2Value(v.paco2, _unit), _unit.code, paco2Range),
              _valueRow('hco3', 'HCO3', abgNum(v.hco3), 'mmol/L',
                  '${abgNum(AbgRules.hco3Low)}–${abgNum(AbgRules.hco3High)}'),
              _valueRow('na', 'Na', abgNum(v.na), 'mmol/L', ''),
              _valueRow('cl', 'Cl', abgNum(v.cl), 'mmol/L', ''),
              if (v.albumin != null) _valueRow('alb', 'Albumin', abgNum(v.albumin!), 'g/L', ''),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _valueRow(String id, String name, String value, String unit, String range) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
                width: 76,
                child: Text(name, style: const TextStyle(color: pMuted, fontSize: 15, fontWeight: FontWeight.w600))),
            SizedBox(
              width: 70,
              child: Text(value,
                  key: ValueKey('abg-value-$id'),
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            Expanded(child: Text(unit, style: const TextStyle(color: pMuted, fontSize: 13))),
            if (range.isNotEmpty) Text(range, style: const TextStyle(color: pMuted, fontSize: 12.5)),
          ],
        ),
      );

  // ---- بطاقات الخطوات ----
  String _cardTitle(int i) {
    final n = i + 1;
    return switch (_cards[i]) {
      _Card.acidity => tr('الخطوة $n: حموضة الدم', 'Step $n: pH'),
      _Card.primary => tr('الخطوة $n: الاضطراب الأولي', 'Step $n: primary disorder'),
      _Card.compensation => tr('الخطوة $n: التعويض', 'Step $n: compensation'),
      _Card.gap => tr('الخطوة $n: الفجوة الأنيونية (AG)', 'Step $n: anion gap'),
      _Card.finalDx => tr('الخطوة $n: التفسير النهائي', 'Step $n: final interpretation'),
    };
  }

  String _question(_Card c) => switch (c) {
        _Card.acidity => tr('ماذا يُظهر pH؟', 'What does the pH show?'),
        _Card.primary => tr('ما الاضطراب الأولي؟', 'What is the primary disorder?'),
        _Card.compensation => tr('هل التعويض كما هو متوقّع؟', 'Is the compensation as expected?'),
        _Card.gap => tr('قيمة AG (المصحّحة إذا ظهر الألبومين) وتصنيفها:',
            'The anion gap (corrected if albumin is shown) and its class:'),
        _Card.finalDx => tr('ما التفسير النهائي؟', 'What is the final interpretation?'),
      };

  String _hintKey(_Card c) => switch (c) {
        _Card.acidity => 'acidity',
        _Card.primary => 'primary',
        _Card.compensation => 'compensation',
        _Card.gap => 'ag',
        _Card.finalDx => 'final',
      };

  Widget _stepCard(int i) {
    final card = _cards[i];
    final open = i == _current;
    final infoOnly = card == _Card.compensation && !_scored(card);
    return Container(
      key: ValueKey('abg-card-${_hintKey(card)}'),
      padding: const EdgeInsets.all(14),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_cardTitle(i),
              style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          if (!infoOnly) Text(_question(card), style: const TextStyle(color: pMuted, fontSize: 14)),
          const SizedBox(height: 10),
          if (infoOnly)
            _why(_truth.compensation!.reasons)
          else if (open) ...[
            _input(card),
            _hint(card),
          ] else
            _feedback(card),
        ],
      ),
    );
  }

  Widget _input(_Card card) {
    switch (card) {
      case _Card.acidity:
        return _options('acidity', [for (final a in AbgAcidity.values) (a, a.code, _s.guide.acidity(a))]);
      case _Card.primary:
        return _options(
            'primary', [for (final p in AbgPrimary.optionsFor(_level)) (p, p.code, _s.guide.primary(p))]);
      case _Card.compensation:
        return _options('compensation', [
          for (final c in AbgCompensation.optionsFor(_truth.primary.answer)) (c, c.code, _s.guide.compensation(c))
        ]);
      case _Card.finalDx:
        final correct = _truth.diagnosis.answer.forLevel(_level);
        return _options('final', [
          for (final d in AbgScoring.finalOptions(correct, _level, _case.seed))
            (d, d.code, _s.guide.diagnosis(d, _level))
        ]);
      case _Card.gap:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('abg-ag-input'),
              controller: _ag,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              style: const TextStyle(color: Colors.white, fontSize: 18),
              decoration: InputDecoration(
                filled: true,
                fillColor: pField,
                hintText: tr('مثلًا 12', 'e.g. 12'),
                hintStyle: const TextStyle(color: pMuted),
                suffixText: 'mmol/L',
                suffixStyle: const TextStyle(color: pMuted),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: pCardBorder)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: pTeal)),
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, children: [
              for (final g in AbgGapClass.values)
                ChoiceChip(
                  key: ValueKey('abg-opt-ag-${g.code}'),
                  label: Text(_s.guide.gapClass(g)),
                  selected: _gapAnswer == g,
                  onSelected: (_) => setState(() {
                    _gapAnswer = g;
                    _error = null;
                  }),
                  showCheckmark: false,
                  backgroundColor: pField,
                  selectedColor: pTeal.withValues(alpha: 0.25),
                  side: BorderSide(color: _gapAnswer == g ? pTeal : pCardBorder),
                  labelStyle: TextStyle(color: _gapAnswer == g ? pTeal : Colors.white, fontSize: 14),
                ),
            ]),
          ],
        );
    }
  }

  /// خيارات عمودية: النصوص الطويلة (عربي + مصطلح إنجليزي) تلتف بلا قصّ.
  Widget _options(String step, List<(Object, String, String)> items) => Column(
        children: [
          for (final (value, code, label) in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _OptionTile(
                key: ValueKey('abg-opt-$step-$code'),
                label: label,
                selected: _selected == value,
                onTap: () => setState(() {
                  _selected = value;
                  _error = null;
                }),
              ),
            ),
        ],
      );

  Widget _hint(_Card card) {
    final text = _s.guide.hints[_hintKey(card)]?.text;
    if (text == null) return const SizedBox.shrink();
    final shown = _hints.contains(card);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          key: ValueKey('abg-hint-${_hintKey(card)}'),
          onPressed: () => setState(() => shown ? _hints.remove(card) : _hints.add(card)),
          style: TextButton.styleFrom(foregroundColor: pTeal),
          icon: Icon(shown ? Icons.lightbulb : Icons.lightbulb_outline, size: 18),
          label: Text(tr('تلميح', 'Hint')),
        ),
        if (shown)
          Container(
            key: const ValueKey('abg-hint-text'),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: pTeal.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: pTeal.withValues(alpha: 0.45)),
            ),
            child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.5)),
          ),
      ],
    );
  }

  Widget _feedback(_Card card) {
    final g = _s.guide;
    switch (card) {
      case _Card.acidity:
        return Column(children: [
          _verdict('acidity', _results[AbgStepId.acidity]!, g.acidity(_answers[card] as AbgAcidity),
              g.acidity(_truth.acidity.answer)),
          _review(AbgStepId.acidity),
          _why(_truth.acidity.reasons),
        ]);
      case _Card.primary:
        return Column(children: [
          _verdict('primary', _results[AbgStepId.primary]!, g.primary(_answers[card] as AbgPrimary),
              g.primary(_truth.primary.answer)),
          _review(AbgStepId.primary),
          _why(_truth.primary.reasons),
        ]);
      case _Card.compensation:
        return Column(children: [
          _verdict('compensation', _results[AbgStepId.compensation]!,
              g.compensation(_answers[card] as AbgCompensation), g.compensation(_truth.compensation!.answer)),
          _review(AbgStepId.compensation),
          _why(_truth.compensation!.reasons),
        ]);
      case _Card.gap:
        return Column(children: [
          _verdict(
            'ag_value',
            _results[AbgStepId.agValue]!,
            abgNum(_agAnswer!),
            abgNum(_truth.gap.used),
            extra: tr('المقبول ± ${abgNum(AbgScoring.agTolerance)}', 'accepted ± ${abgNum(AbgScoring.agTolerance)}'),
          ),
          _verdict('ag_class', _results[AbgStepId.agClass]!, g.gapClass(_gapAnswer!), g.gapClass(_truth.gap.gapClass)),
          _review(AbgStepId.agValue, also: AbgStepId.agClass), // رابط واحد للبطاقة ④
          _why(_truth.gap.reasons),
        ]);
      case _Card.finalDx:
        return Column(children: [
          _verdict('final', _results[AbgStepId.finalDx]!, g.diagnosis(_answers[card] as AbgDiagnosis, _level),
              g.diagnosis(_truth.diagnosis.answer.forLevel(_level), _level)),
          _review(AbgStepId.finalDx),
          _why(_truth.diagnosis.reasons),
        ]);
    }
  }

  /// خطوة خاطئة: رابط إلى بطاقة «تعلّم» التي تشرحها («مراجعة البطاقة ③»).
  Widget _review(AbgStepId step, {AbgStepId? also}) {
    final wrong = _results[step] == false || (also != null && _results[also] == false);
    if (!wrong || _s.guide.learn.isEmpty) return const SizedBox.shrink();
    final n = abgLearnCardNumber(step);
    return LearnReviewLink(
      buttonKey: ValueKey('abg-review-card-$n'),
      number: n,
      onPressed: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AbgLearnScreen(
          session: _s,
          initialIndex: n - 1,
          finishLabel: tr('العودة للحالة', 'Back to the case'),
          onFinish: (ctx) => Navigator.of(ctx).pop(),
        ),
      )),
    );
  }

  Widget _verdict(String step, bool ok, String answered, String correct, {String? extra}) => Padding(
        key: ValueKey('abg-verdict-$step'),
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(ok ? Icons.check_circle : Icons.cancel, color: ok ? abgGood : abgBad, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(ok ? tr('صحيح', 'Correct') : tr('غير صحيح', 'Not correct'),
                      style: TextStyle(color: ok ? abgGood : abgBad, fontSize: 15, fontWeight: FontWeight.w700)),
                  Text(
                    ok
                        ? answered + (extra == null ? '' : ' ($extra)')
                        : tr('الإجابة: $answered · الصحيح: $correct', 'Answered: $answered · correct: $correct') +
                            (extra == null ? '' : ' ($extra)'),
                    style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _why(List<AbgReason> reasons) => Container(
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
            Text(tr('لماذا؟', 'Why?'), style: const TextStyle(color: pTeal, fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            for (final r in reasons)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(_s.guide.reason(r, _unit, _level),
                    key: ValueKey('abg-reason-${r.id}'),
                    style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.5)),
              ),
          ],
        ),
      );

  Widget _resultCard() {
    final score = _results.values.where((v) => v).length;
    final max = _results.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('abg-result'),
          padding: const EdgeInsets.all(16),
          decoration: cardDecoration(glow: true),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('النتيجة: $score من $max', 'Result: $score of $max'),
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                  tr('نقطة لكل خطوة، ونقطتان للفجوة الأنيونية (القيمة والتصنيف). محفوظة على هذا الجهاز.',
                      'One point per step, two for the anion gap (value and class). Saved on this device.'),
                  style: const TextStyle(color: pMuted, fontSize: 13.5)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _primaryButton(const ValueKey('abg-next'), tr('حالة جديدة', 'Next case'), Icons.skip_next_rounded, () {
          setState(_newCase);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_scroll.hasClients) _scroll.jumpTo(0);
          });
        }),
        const SizedBox(height: 4),
        TextButton.icon(
          key: const ValueKey('abg-back'),
          onPressed: () => Navigator.of(context).maybePop(),
          style: TextButton.styleFrom(foregroundColor: pMuted),
          icon: const Icon(Icons.list_alt, size: 18),
          label: Text(_casesThisVisit == 1
              ? tr('العودة للمستويات', 'Back to the levels')
              : tr('العودة للمستويات ($_casesThisVisit حالات)', 'Back to the levels ($_casesThisVisit cases)')),
        ),
      ],
    );
  }

  Widget _primaryButton(Key key, String label, IconData icon, VoidCallback onPressed) => TealGlow(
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
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: selected ? pTeal.withValues(alpha: 0.18) : pField,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: selected ? pTeal : pCardBorder),
            ),
            child: Row(
              children: [
                Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    color: selected ? pTeal : pMuted, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(label,
                      style: TextStyle(color: selected ? pTeal : Colors.white, fontSize: 14.5, height: 1.35)),
                ),
              ],
            ),
          ),
        ),
      );
}
