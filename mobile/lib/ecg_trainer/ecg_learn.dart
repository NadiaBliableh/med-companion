// «تعلّم ECG» قبل التمارين: 4 بطاقات (الورق والمعايرة، المعدل، الانتظام، النظم الأربعة)
// بصور من تماريننا نفسها. النصوص في guide.json («learn»)، والأرقام في الأمثلة تُحسب هنا
// من قمم R في exercises.json ومن هندسة الورق، لا تُكتب يدويًا.
import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_cards.dart';
import '../learn/learn_widgets.dart';
import '../osce_prep/prep_screens.dart';
import '../profile/profile_theme.dart';
import 'ecg_calipers.dart';
import 'ecg_exercise_screen.dart';
import 'ecg_models.dart';
import 'ecg_repository.dart';
import 'ecg_screens.dart';

/// ترتيب البطاقات. أرقامها (من 1) تُستعمل في روابط «مراجعة البطاقة ②».
const List<String> ecgLearnCardIds = ['paper', 'rate', 'regularity', 'rhythms'];
const int ecgLearnRateCard = 2;
const int ecgLearnRhythmCard = 4;

/// مثال من تمرين: [method] يحدّد الأرقام التي تُحسب، و[text] قالب بـ {placeholders}.
class EcgLearnExample {
  const EcgLearnExample({required this.exercise, required this.method, required this.text, this.expect});
  final String exercise;
  final String method; // paper | large_squares | six_seconds | rr_range | rhythm
  final EcgText text;
  final String? expect; // regular/irregular أو رمز النظم (للاختبارات)

  static const methods = {'paper', 'large_squares', 'six_seconds', 'rr_range', 'rhythm'};

  factory EcgLearnExample.fromJson(Map<String, dynamic> j) {
    final method = j['method'] as String;
    if (!methods.contains(method)) throw FormatException('unknown example method "$method"');
    return EcgLearnExample(
      exercise: j['exercise'] as String,
      method: method,
      text: EcgText.fromJson(j['text']),
      expect: j['expect'] as String?,
    );
  }
}

class EcgLearnCard {
  const EcgLearnCard({
    required this.id,
    required this.title,
    required this.lines,
    this.examples = const [],
    this.resources = const [],
  });
  final String id;
  final EcgText title;
  final List<EcgText> lines;
  final List<EcgLearnExample> examples;
  final List<LearnResource> resources;

  factory EcgLearnCard.fromJson(Map<String, dynamic> j) => EcgLearnCard(
        id: j['id'] as String,
        title: EcgText.fromJson(j['title']),
        lines: [for (final l in (j['lines'] as List? ?? const [])) EcgText.fromJson(l)],
        examples: [
          for (final e in (j['examples'] as List? ?? const []))
            EcgLearnExample.fromJson((e as Map).cast<String, dynamic>())
        ],
        resources: LearnResource.listFromJson(j['resources']),
      );
}

/// قسم «learn» من assets/ecg_trainer/guide.json.
class EcgLearnGuide {
  const EcgLearnGuide({required this.cards, required this.cvThreshold});
  final List<EcgLearnCard> cards;
  final double cvThreshold; // CV(RR) أعلى منه = غير منتظم (docs/ECG_TRAINER.md)

  factory EcgLearnGuide.fromGuideJson(Map<String, dynamic> guide) {
    final j = ((guide['learn'] as Map?) ?? const {}).cast<String, dynamic>();
    return EcgLearnGuide(
      cvThreshold: ((j['regularity_cv_threshold'] ?? 0.15) as num).toDouble(),
      cards: [
        for (final c in (j['cards'] as List? ?? const [])) EcgLearnCard.fromJson((c as Map).cast<String, dynamic>())
      ],
    );
  }

  static Future<EcgLearnGuide> load(AssetBundle bundle) async => EcgLearnGuide.fromGuideJson(
      jsonDecode(await bundle.loadString(EcgRepository.guideAsset)) as Map<String, dynamic>);
}

/// الحساب اليدوي الذي يعلّمه كل مثال، من قمم R كما وجدها النظام.
class EcgLearnMath {
  const EcgLearnMath._();

  static const double stripSeconds = 10; // كل تسجيل في PTB-XL مدته 10 ثوانٍ
  static const double sixSeconds = 6;

  static List<double> rr(List<double> peaks) => [for (var i = 1; i < peaks.length; i++) peaks[i] - peaks[i - 1]];

  /// الوسيط، حتى لا تحرّكه ضربة واحدة شاذّة (نفس ما يفعله النظام).
  static double medianRr(List<double> peaks) {
    final r = rr(peaks)..sort();
    if (r.isEmpty) return double.nan;
    final m = r.length ~/ 2;
    return r.length.isOdd ? r[m] : (r[m - 1] + r[m]) / 2;
  }

  static double bigBoxS(EcgPaper p) => EcgPaper.bigBoxMm / p.mmPerS;
  static double smallBoxS(EcgPaper p) => EcgPaper.smallBoxMm / p.mmPerS;

  /// المربعات الكبيرة بين قمتين (لأقرب 0.1، كما يعدّها الطالب).
  static double squares(EcgExercise e) => _round(medianRr(e.rPeaksS) / bigBoxS(e.paper), 1);

  /// 300 ÷ المربعات الكبيرة.
  static int rateByLargeSquares(EcgExercise e) => (300 / squares(e)).round();

  /// قمم R في أول 6 ثوانٍ.
  static int beatsInSixSeconds(EcgExercise e) => e.rPeaksS.where((t) => t >= 0 && t < sixSeconds).length;

  static int rateBySixSeconds(EcgExercise e) => beatsInSixSeconds(e) * 10;

  static bool regular(EcgExercise e, double cvThreshold) => e.rrCv <= cvThreshold;

  static Map<String, String> placeholders(EcgLearnExample x, EcgExercise e) {
    final p = e.paper;
    final rrs = rr(e.rPeaksS);
    final rrMin = rrs.isEmpty ? double.nan : rrs.reduce((a, b) => a < b ? a : b);
    final rrMax = rrs.isEmpty ? double.nan : rrs.reduce((a, b) => a > b ? a : b);
    return switch (x.method) {
      'paper' => {
          'mm_per_s': _num(p.mmPerS),
          'mm_per_mv': _num(p.mmPerMv),
          'big_s': _num(bigBoxS(p)),
          'small_s': _num(smallBoxS(p)),
          'strip_s': _num(stripSeconds),
          'big_count': _num(stripSeconds / bigBoxS(p)),
        },
      'large_squares' => {
          'rr': _num(_round(medianRr(e.rPeaksS), 2)),
          'squares': _num(squares(e)),
          'hr': '${rateByLargeSquares(e)}',
          'true': ecgBpm(e.hrTrue),
        },
      'six_seconds' => {
          'beats': '${beatsInSixSeconds(e)}',
          'hr': '${rateBySixSeconds(e)}',
          'true': ecgBpm(e.hrTrue),
        },
      _ => {
          'rr_min': _num(_round(rrMin, 2)),
          'rr_max': _num(_round(rrMax, 2)),
          'cv': _num(_round(e.rrCv, 2)),
          'rhythm': e.rhythm.label,
          'true': ecgBpm(e.hrTrue),
        },
    };
  }

  static String fill(String template, Map<String, String> values) {
    var s = template;
    values.forEach((k, v) => s = s.replaceAll('{$k}', v));
    return s;
  }

  static double _round(double v, int dp) {
    final f = dp == 1 ? 10 : 100;
    return (v * f).round() / f;
  }

  /// بلا أصفار زائدة: 0.2 لا 0.20، و25 لا 25.0.
  static String _num(double v) {
    if (v == v.roundToDouble()) return v.toStringAsFixed(0);
    var s = v.toStringAsFixed(3);
    while (s.endsWith('0')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }
}

/// «تعلّم ECG». [initialIndex] يفتح بطاقة معيّنة (من رابط المراجعة في التمرين).
class EcgLearnScreen extends StatefulWidget {
  const EcgLearnScreen({
    super.key,
    required this.session,
    required this.finishLabel,
    required this.onFinish,
    this.initialIndex = 0,
    this.opener,
  });

  final EcgSession session;
  final String finishLabel;
  final void Function(BuildContext context) onFinish;
  final int initialIndex;
  final LinkOpener? opener;

  @override
  State<EcgLearnScreen> createState() => _EcgLearnScreenState();
}

class _EcgLearnScreenState extends State<EcgLearnScreen> {
  Future<EcgLearnGuide>? _future;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= EcgLearnGuide.load(DefaultAssetBundle.of(context));
  }

  String get _title => tr('تعلّم ECG', 'Learn ECG');

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<EcgLearnGuide>(
      future: _future,
      builder: (context, snap) {
        final g = snap.data;
        if (snap.connectionState == ConnectionState.waiting) {
          return PrepScaffold(title: _title, child: const Center(child: CircularProgressIndicator(color: pTeal)));
        }
        if (snap.hasError || g == null || g.cards.isEmpty) {
          return PrepScaffold(
            title: _title,
            child: ErrorRetry(
              message: tr('تعذّر تحميل البطاقات.', 'Could not load the cards.'),
              retryLabel: tr('إعادة المحاولة', 'Retry'),
              onRetry: () => setState(() => _future = EcgLearnGuide.load(DefaultAssetBundle.of(context))),
            ),
          );
        }
        final byId = {for (final e in widget.session.exercises) e.id: e};
        return LearnCardsScreen(
          title: _title,
          subtitle: tr('${g.cards.length} بطاقات بصور من التمارين.', '${g.cards.length} cards with strips from the exercises.'),
          initialIndex: widget.initialIndex.clamp(0, g.cards.length - 1),
          finishLabel: widget.finishLabel,
          onFinish: () => widget.onFinish(context),
          opener: widget.opener,
          pages: [
            for (final c in g.cards)
              LearnCardPage(
                id: 'ecg-${c.id}',
                title: c.title.text,
                lines: [for (final l in c.lines) l.text],
                resources: c.resources,
                body: [
                  for (var i = 0; i < c.examples.length; i++)
                    if (byId[c.examples[i].exercise] case final e?) _example(c, i, e),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _example(EcgLearnCard card, int i, EcgExercise e) {
    final x = card.examples[i];
    return Container(
      key: ValueKey('ecg-learn-example-${card.id}-$i'),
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
              child: Text(tr('مثال من التمارين', 'Example from the exercises'),
                  style: const TextStyle(color: pTeal, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            Text(e.id, textDirection: TextDirection.ltr, style: const TextStyle(color: pMuted, fontSize: 12)),
          ]),
          const SizedBox(height: 8),
          EcgZoomImage(asset: e.stripAsset, aspectRatio: e.aspect(e.strip)),
          const SizedBox(height: 8),
          Text(learnKeepIsolates(EcgLearnMath.fill(x.text.text, EcgLearnMath.placeholders(x, e))),
              key: ValueKey('ecg-learn-example-${card.id}-$i-text'),
              style: const TextStyle(color: Colors.white, fontSize: 14.5, height: 1.5)),
        ],
      ),
    );
  }
}
