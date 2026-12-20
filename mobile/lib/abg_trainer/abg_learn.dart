// «تعلّم ABG» قبل التمارين: 5 بطاقات بترتيب الخطوات. في كل بطاقة 3–5 أسطر (guide.json)،
// ومثال محلول كامل يولّده محرّكنا بـ seed ثابت، وسؤال تحقّق بتصحيح فوري، و«للتعمق».
// الأجوبة لا تُكتب يدويًا: تأتي من AbgInterpreter (والاختبار يقارنها بـ expect في guide.json).
import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_cards.dart';
import '../profile/profile_theme.dart';
import 'abg_interpreter.dart';
import 'abg_models.dart';
import 'abg_repository.dart';
import 'abg_scoring.dart';
import 'abg_screens.dart';

/// ترتيب البطاقات = ترتيب الخطوات.
const List<String> abgLearnCardIds = ['acidity', 'primary', 'compensation', 'gap', 'final'];

/// رقم البطاقة (من 1) التي تشرح خطوة التمرين، للرابط «مراجعة البطاقة ③».
int abgLearnCardNumber(AbgStepId step) => switch (step) {
      AbgStepId.acidity => 1,
      AbgStepId.primary => 2,
      AbgStepId.compensation => 3,
      AbgStepId.agValue || AbgStepId.agClass => 4,
      AbgStepId.finalDx => 5,
    };

class AbgLearn {
  const AbgLearn._();
  static const interpreter = AbgInterpreter();

  /// جواب خطوة البطاقة، بنفس code الخيار في سؤال التحقق.
  static String answerCode(String cardId, AbgInterpretation t, AbgLevel level) => switch (cardId) {
        'acidity' => t.acidity.answer.code,
        'primary' => t.primary.answer.code,
        'compensation' => (t.compensation ?? (throw StateError('no compensation step'))).answer.code,
        'gap' => t.gap.gapClass.code,
        'final' => t.diagnosis.answer.forLevel(level).code,
        _ => throw ArgumentError.value(cardId, 'cardId'),
      };

  /// خيارات سؤال التحقق، كما في شاشة الحالة (نفس الأسماء من guide.json).
  static List<(String, String)> options(String cardId, AbgGuide g, AbgCase c, AbgInterpretation t) =>
      switch (cardId) {
        'acidity' => [for (final a in AbgAcidity.values) (a.code, g.acidity(a))],
        'primary' => [for (final p in AbgPrimary.optionsFor(c.level)) (p.code, g.primary(p))],
        'compensation' => [
            for (final x in AbgCompensation.optionsFor(t.primary.answer)) (x.code, g.compensation(x))
          ],
        'gap' => [for (final x in AbgGapClass.values) (x.code, g.gapClass(x))],
        'final' => [
            for (final d in AbgScoring.finalOptions(t.diagnosis.answer.forLevel(c.level), c.level, c.seed))
              (d.code, g.diagnosis(d, c.level))
          ],
        _ => throw ArgumentError.value(cardId, 'cardId'),
      };

  /// أسباب الخطوة (للشرح بعد التحقق).
  static List<AbgReason> reasons(String cardId, AbgInterpretation t) => switch (cardId) {
        'acidity' => t.acidity.reasons,
        'primary' => t.primary.reasons,
        'compensation' => t.compensation?.reasons ?? const [],
        'gap' => t.gap.reasons,
        'final' => t.diagnosis.reasons,
        _ => const [],
      };
}

/// «تعلّم ABG»: [initialIndex] يفتح بطاقة معيّنة (من رابط المراجعة في التمرين).
class AbgLearnScreen extends StatelessWidget {
  const AbgLearnScreen({
    super.key,
    required this.session,
    required this.finishLabel,
    required this.onFinish,
    this.initialIndex = 0,
    this.opener,
  });

  final AbgSession session;
  final String finishLabel;
  final void Function(BuildContext context) onFinish;
  final int initialIndex;
  final LinkOpener? opener;

  @override
  Widget build(BuildContext context) {
    final g = session.guide;
    final unit = session.progress.unit;
    return LearnCardsScreen(
      title: tr('تعلّم ABG', 'Learn ABG'),
      subtitle: tr('${g.learn.length} بطاقات: مثال محلول، ثم سؤال للتحقق.',
          '${g.learn.length} cards: a worked example, then a check question.'),
      initialIndex: initialIndex.clamp(0, g.learn.isEmpty ? 0 : g.learn.length - 1),
      finishLabel: finishLabel,
      onFinish: () => onFinish(context),
      opener: opener,
      pages: [
        for (final c in g.learn)
          LearnCardPage(
            id: 'abg-${c.id}',
            title: c.title.text,
            lines: [for (final l in c.lines) l.text],
            resources: c.resources,
            body: [
              if (c.example != null) AbgWorkedExample(card: c, guide: g, unit: unit),
              if (c.check != null) _check(c, g, unit),
            ],
          ),
      ],
    );
  }

  Widget _check(AbgLearnCard card, AbgGuide g, AbgUnit unit) {
    final ref = card.check!;
    final c = ref.build();
    final t = AbgLearn.interpreter.interpret(c.values);
    return LearnCheck(
      id: 'abg-${card.id}',
      header: AbgValuesTable(values: c.values, unit: unit),
      question: ref.question?.text ?? '',
      options: AbgLearn.options(card.id, g, c, t),
      correct: AbgLearn.answerCode(card.id, t, c.level),
      explanation: AbgReasonList(reasons: AbgLearn.reasons(card.id, t), guide: g, unit: unit, level: c.level),
    );
  }
}

/// المثال المحلول: القيم، ثم كل الخطوات بأجوبتها؛ خطوة البطاقة مميّزة ومعها الشرح.
class AbgWorkedExample extends StatelessWidget {
  const AbgWorkedExample({super.key, required this.card, required this.guide, required this.unit});
  final AbgLearnCard card;
  final AbgGuide guide;
  final AbgUnit unit;

  @override
  Widget build(BuildContext context) {
    final c = card.example!.build();
    final t = AbgLearn.interpreter.interpret(c.values);
    final l = c.level;
    final g = guide;
    final steps = <(String, String, String)>[
      ('acidity', abgStepName(AbgStepId.acidity), g.acidity(t.acidity.answer)),
      ('primary', abgStepName(AbgStepId.primary), g.primary(t.primary.answer)),
      if (l.checksCompensation && t.compensation != null)
        ('compensation', abgStepName(AbgStepId.compensation), g.compensation(t.compensation!.answer)),
      ('gap', tr('الفجوة الأنيونية', 'Anion gap'), '${abgNum(t.gap.used)} · ${g.gapClass(t.gap.gapClass)}'),
      ('final', abgStepName(AbgStepId.finalDx), g.diagnosis(t.diagnosis.answer.forLevel(l), l)),
    ];
    return Container(
      key: ValueKey('abg-learn-example-${card.id}'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.task_alt, color: pTeal, size: 20),
            const SizedBox(width: 6),
            Expanded(
              child: Text(tr('مثال محلول', 'Worked example'),
                  style: const TextStyle(color: pTeal, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            Text(c.id, textDirection: TextDirection.ltr, style: const TextStyle(color: pMuted, fontSize: 12)),
          ]),
          const SizedBox(height: 8),
          AbgValuesTable(values: c.values, unit: unit),
          const SizedBox(height: 8),
          for (var i = 0; i < steps.length; i++)
            _step(i + 1, steps[i], steps[i].$1 == card.id ? AbgLearn.reasons(card.id, t) : null, l),
        ],
      ),
    );
  }

  Widget _step(int n, (String, String, String) s, List<AbgReason>? reasons, AbgLevel level) {
    final focus = reasons != null;
    return Container(
      key: ValueKey('abg-learn-example-${card.id}-step-${s.$1}'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: focus ? pTeal.withValues(alpha: 0.10) : pField,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: focus ? pTeal : pCardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$n. ${s.$2}', style: TextStyle(color: focus ? pTeal : pMuted, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(s.$3, style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w600)),
          if (focus) ...[
            const SizedBox(height: 6),
            AbgReasonList(reasons: reasons, guide: guide, unit: unit, level: level, framed: false),
          ],
        ],
      ),
    );
  }
}

/// جدول قيم مختصر (LTR دائمًا: أسماء وأرقام إنجليزية).
class AbgValuesTable extends StatelessWidget {
  const AbgValuesTable({super.key, required this.values, required this.unit});
  final AbgValues values;
  final AbgUnit unit;

  @override
  Widget build(BuildContext context) {
    final v = values;
    final cells = <(String, String)>[
      ('pH', v.ph.toStringAsFixed(2)),
      ('PaCO2', '${formatPaco2Value(v.paco2, unit)} ${unit.code}'),
      ('HCO3', abgNum(v.hco3)),
      ('Na', abgNum(v.na)),
      ('Cl', abgNum(v.cl)),
      if (v.albumin != null) ('Albumin', '${abgNum(v.albumin!)} g/L'),
    ];
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Wrap(
        spacing: 14,
        runSpacing: 4,
        children: [
          for (final (name, value) in cells)
            Text.rich(TextSpan(children: [
              TextSpan(text: '$name ', style: const TextStyle(color: pMuted, fontSize: 13.5)),
              TextSpan(
                  text: value,
                  style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
            ])),
        ],
      ),
    );
  }
}

/// نصوص الأسباب من guide.json بأرقام الحالة.
class AbgReasonList extends StatelessWidget {
  const AbgReasonList({
    super.key,
    required this.reasons,
    required this.guide,
    required this.unit,
    required this.level,
    this.framed = true,
  });
  final List<AbgReason> reasons;
  final AbgGuide guide;
  final AbgUnit unit;
  final AbgLevel level;
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final r in reasons)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(learnKeepIsolates(guide.reason(r, unit, level)),
                style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.5)),
          ),
      ],
    );
    if (!framed) return list;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: pField,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pCardBorder),
      ),
      child: list,
    );
  }
}

