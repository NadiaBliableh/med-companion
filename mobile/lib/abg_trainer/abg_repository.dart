import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../l10n/app_language.dart';
import '../learn/learn_cards.dart';
import '../services/account_scope.dart';
import 'abg_generator.dart';
import 'abg_interpreter.dart';
import 'abg_models.dart';
import 'abg_rules.dart';
import 'abg_scoring.dart';

/// نص بلغتين من guide.json: {"ar": "...", "en": "..."}.
class AbgText {
  const AbgText(this.ar, this.en);
  final String ar;
  final String en;

  factory AbgText.fromJson(Object? j) {
    if (j is String) return AbgText(j, j);
    final m = (j as Map?) ?? const {};
    final ar = (m['ar'] ?? '') as String;
    final en = (m['en'] ?? '') as String;
    return AbgText(ar.isEmpty ? en : ar, en.isEmpty ? ar : en);
  }

  String get text => tr(ar, en);
}

/// مرجع واحد من sources.json (يُعرض في شاشة المصادر).
class AbgReference {
  const AbgReference({required this.id, required this.title, required this.publisher, required this.url, required this.opened});
  final String id;
  final String title;
  final String publisher;
  final String url;
  final bool opened; // فُتح وتُحقّق منه فعلًا

  factory AbgReference.fromJson(Map<String, dynamic> j) => AbgReference(
        id: j['id'] as String,
        title: (j['title'] ?? '') as String,
        publisher: (j['publisher'] ?? '') as String,
        url: (j['url'] ?? '') as String,
        opened: (j['opened'] ?? false) as bool,
      );
}

/// حالة ثابتة في بطاقة «تعلّم»: نفس level/kind/seed = نفس الحالة دائمًا. [expect] هو جواب
/// خطوة البطاقة كما كتبه الفريق؛ الاختبار يتأكد أنه يطابق المفسِّر.
class AbgCaseRef {
  const AbgCaseRef({required this.level, required this.kind, required this.seed, required this.expect, this.question});
  final AbgLevel level;
  final AbgKind kind;
  final int seed;
  final String expect;
  final AbgText? question; // لسؤال التحقق فقط

  AbgCase build([AbgGenerator gen = const AbgGenerator()]) => gen.generate(level: level, seed: seed, kind: kind);

  static AbgCaseRef? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = AbgKind.fromCode(j['kind']);
    if (kind == null) throw FormatException('unknown kind "${j['kind']}"');
    return AbgCaseRef(
      level: AbgLevel.fromNumber(j['level']),
      kind: kind,
      seed: (j['seed'] as num).toInt(),
      expect: j['expect'] as String,
      question: j['question'] == null ? null : AbgText.fromJson(j['question']),
    );
  }
}

/// بطاقة «تعلّم» واحدة. [id] = الخطوة: acidity, primary, compensation, gap, final.
class AbgLearnCard {
  const AbgLearnCard({
    required this.id,
    required this.title,
    required this.lines,
    this.example,
    this.check,
    this.resources = const [],
  });
  final String id;
  final AbgText title;
  final List<AbgText> lines;
  final AbgCaseRef? example;
  final AbgCaseRef? check;
  final List<LearnResource> resources;

  factory AbgLearnCard.fromJson(Map<String, dynamic> j) => AbgLearnCard(
        id: j['id'] as String,
        title: AbgText.fromJson(j['title']),
        lines: [for (final l in (j['lines'] as List? ?? const [])) AbgText.fromJson(l)],
        example: AbgCaseRef.fromJson(j['example']),
        check: AbgCaseRef.fromJson(j['check']),
        resources: LearnResource.listFromJson(j['resources']),
      );
}

/// assets/abg_trainer/guide.json: أسماء الخيارات، التلميحات، نصوص الأسباب، بطاقات «تعلّم» (needs_review).
class AbgGuide {
  AbgGuide({
    required this.labels,
    required this.patterns,
    required this.hints,
    required this.reasons,
    required this.intro,
    this.learn = const [],
  });

  final Map<String, AbgText> labels;
  final Map<String, AbgText> patterns;
  final Map<String, AbgText> hints;
  final Map<String, AbgText> reasons;
  final AbgText intro;
  final List<AbgLearnCard> learn;

  static Map<String, AbgText> _map(Object? j) => {
        for (final e in ((j as Map?) ?? const {}).entries)
          if (e.key is String && !(e.key as String).startsWith('_')) e.key as String: AbgText.fromJson(e.value),
      };

  factory AbgGuide.fromJson(Map<String, dynamic> j) => AbgGuide(
        labels: _map(j['labels']),
        patterns: _map(j['patterns']),
        hints: _map(j['hints']),
        reasons: _map(j['reasons']),
        intro: AbgText.fromJson(j['intro']),
        learn: [
          for (final c in (((j['learn'] as Map?) ?? const {})['cards'] as List? ?? const []))
            AbgLearnCard.fromJson((c as Map).cast<String, dynamic>()),
        ],
      );

  String label(String id) => labels[id]?.text ?? id;

  String acidity(AbgAcidity a) => label('acidity.${a.code}');
  String primary(AbgPrimary p) => label('primary.${p.code}');
  String compensation(AbgCompensation c) => label('comp.${c.code}');
  String gapClass(AbgGapClass g) => label('gap.${g.code}');

  /// اسم التفسير النهائي. في المستوى 1 لا نذكر التعويض (لم يُفحص).
  String diagnosis(AbgDiagnosis d, AbgLevel level) {
    if (d.met == AbgMet.none && d.resp == AbgResp.none) return label('dx.normal');
    if (d.resp == AbgResp.none) {
      final met = label('met.${d.met.code}');
      if (!level.checksCompensation) return met;
      return _fill(patterns['dx.met_compensated']?.text ?? '{met}', {'met': met});
    }
    if (d.met == AbgMet.none) return label('resp.${d.resp.code}');
    return _fill(patterns['dx.mixed']?.text ?? '{met} + {resp}',
        {'met': label('met.${d.met.code}'), 'resp': label('resp.${d.resp.code}')});
  }

  /// نص السبب بأرقام مكتوبة بوحدة الطالب.
  String reason(AbgReason r, AbgUnit unit, AbgLevel level) {
    final t = reasons[r.id]?.text ?? r.id;
    return _fill(t, {for (final e in r.params.entries) e.key: formatParam(e.value, unit, level)});
  }

  String formatParam(AbgParam p, AbgUnit unit, AbgLevel level) => switch (p.kind) {
        AbgParamKind.ph => p.value!.toStringAsFixed(2),
        AbgParamKind.pressure => formatPressure(p.value!, unit),
        AbgParamKind.conc || AbgParamKind.number => abgNum(p.value!),
        AbgParamKind.diagnosis => diagnosis(p.diagnosis!, level),
      };

  static String _fill(String template, Map<String, String> values) =>
      template.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => values[m[1]] ?? m[0]!);

  /// الأسماء بين {} في كل نص (للاختبار: كل اسم له قيمة).
  static Set<String> placeholders(String template) =>
      {for (final m in RegExp(r'\{(\w+)\}').allMatches(template)) m[1]!};
}

/// رقم بلا أصفار زائدة: 26 · 26.5 · 13.25
String abgNum(double v) {
  final r = (v * 100).roundToDouble() / 100;
  if (r == r.roundToDouble()) return r.toStringAsFixed(0);
  var s = r.toStringAsFixed(2);
  while (s.endsWith('0')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// ضغط بوحدة الطالب. بالـkPa نضيف mmHg بين قوسين لأن معادلات التعويض مكتوبة بـmmHg.
String formatPressure(double mmHg, AbgUnit unit) => unit == AbgUnit.mmHg
    ? '${abgNum((mmHg * 10).roundToDouble() / 10)} mmHg'
    : '${AbgRules.mmHgToKpa(mmHg).toStringAsFixed(1)} kPa (${abgNum((mmHg * 10).roundToDouble() / 10)} mmHg)';

/// قيمة PaCO2 في جدول النتائج (بلا القوسين).
String formatPaco2Value(double mmHg, AbgUnit unit) =>
    unit == AbgUnit.mmHg ? abgNum(mmHg) : AbgRules.mmHgToKpa(mmHg).toStringAsFixed(1);

class AbgRepository {
  AbgRepository({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  static const String root = 'assets/abg_trainer';
  static const String guideAsset = '$root/guide.json';
  static const String sourcesAsset = '$root/sources.json';

  final AssetBundle _bundle;
  AbgGuide? _guide;
  List<AbgReference>? _refs;

  Future<AbgGuide> guide() async => _guide ??=
      AbgGuide.fromJson(jsonDecode(await _bundle.loadString(guideAsset)) as Map<String, dynamic>);

  Future<List<AbgReference>> references() async => _refs ??= [
        for (final r in ((jsonDecode(await _bundle.loadString(sourcesAsset)) as Map)['references'] as List))
          AbgReference.fromJson((r as Map).cast<String, dynamic>()),
      ];
}

/// أين يُحفظ التقدّم. يُستبدَل في الاختبارات.
abstract class AbgProgressStore {
  Future<AbgProgress> load();
  Future<void> save(AbgProgress progress);
  Future<void> clear();
}

class MemoryAbgProgressStore implements AbgProgressStore {
  MemoryAbgProgressStore([AbgProgress? initial]) : _json = initial?.toJson();
  Map<String, dynamic>? _json;

  @override
  Future<AbgProgress> load() async => _json == null ? AbgProgress() : AbgProgress.fromJson(_json!);

  @override
  Future<void> save(AbgProgress progress) async => _json = jsonDecode(jsonEncode(progress.toJson()));

  @override
  Future<void> clear() async => _json = null;
}

/// نفس التخزين الآمن الذي يستعمله مدرّب ECG (flutter_secure_storage)، بمفتاح خاص.
/// النتائج على هذا الجهاز، لكل حساب مفتاحه (AccountScope).
class SecureAbgProgressStore implements AbgProgressStore {
  SecureAbgProgressStore({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'mc_abg_trainer_progress_v1';
  static const _timeout = Duration(seconds: 2); // منصّة بلا دعم: لا نعلّق الشاشة

  final FlutterSecureStorage _storage;

  @override
  Future<AbgProgress> load() async {
    try {
      final raw = await _storage.read(key: await AccountScope.instance.keyFor(_key)).timeout(_timeout);
      if (raw != null) return AbgProgress.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
    return AbgProgress();
  }

  @override
  Future<void> save(AbgProgress progress) async {
    try {
      await _storage
          .write(key: await AccountScope.instance.keyFor(_key), value: jsonEncode(progress.toJson()))
          .timeout(_timeout);
    } catch (_) {}
  }

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: await AccountScope.instance.keyFor(_key)).timeout(_timeout);
    } catch (_) {}
  }
}
