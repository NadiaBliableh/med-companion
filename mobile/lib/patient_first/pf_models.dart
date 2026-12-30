// دروس «المريض أولًا» (patient first): قالب واحد يُقرأ من JSON في assets/patient_first/.
// ست خطوات ثابتة: لغز ← استكشاف ثلاثي الأبعاد ← بطاقات شرح ← «لماذا؟» ← مقارنة ← خاتمة.
// درس جديد = ملف JSON + سطر في catalog.json (بلا تعديل كود). لا محتوى طبي هنا.
// حقول أضيفت بعد الدرس الأول: "year" (1–6)، و"highlight" اختياري في بطاقة الشرح (معرّف أو
// قائمة معرّفات من نموذج القلب)، و"see_through" اختياري في بنية الاستكشاف (ما يغطّيها)، و"finish.puzzle_review" (أفضل خيار وجملة واحدة: لماذا).
// المحتوى إنجليزي دائمًا ولا يُترجم؛ عناوين الواجهة وحدها تتبع لغة التطبيق.
// "explore.model": "body" (اختياري): نموذج الجسم ثلاثي الأبعاد (/body/) بدل القلب. معه "explore.body"
// {"sex": "m"|"f", "systems": [...]}، ولكل بنية "accept" (كل المعرّفات الصحيحة من body-index.json) و"show"
// اختياري (ما يُظلَّل عند «إظهار المكان»). الرسوم (fallback.figure وأعمدة المقارنة) اختيارية في هذا النوع.
import 'dart:convert';

import 'package:flutter/services.dart';

import '../learn/anatomy/heart_structure_catalog.dart';
import '../osce_prep/prep_lesson_link.dart' show isPrepLessonId;
import '../osce_prep/prep_models.dart';

const String pfFormat = 'patient_first';
const int pfVersion = 1;

/// مجلد الرسوم التوضيحية (SVG) لهذه الدروس.
const String pfFigureDir = 'assets/patient_first/figures/';

/// حدود القالب (يفرضها [PfLesson.fromJson]).
const int pfMinCards = 4;
const int pfMaxCards = 7;
const int pfKeyPoints = 3;
const int pfMinQuiz = 3;
const int pfMaxHighlight = 4;

/// أجهزة نموذج الجسم (مفاتيح `sys` في body-index.json).
const Set<String> pfBodySystems = {
  'skin', 'skeleton', 'joints', 'muscles', 'vessels', 'heart', 'nervous', 'lymphatic',
  'respiratory', 'digestive', 'urinary', 'reproductive', 'endocrine',
};

/// أكبر عدد معرّفات مقبولة في مهمة واحدة (مثل «أي عظم في الجهة اليمنى»).
const int pfMaxAccept = 200;

/// من هذه السنة تصبح مكتبة المحطات الخطوة التالية الأساسية في خاتمة الدرس.
const int pfClinicalYear = 4;

final RegExp _figureName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]*\.svg$');
final RegExp _itemId = RegExp(r'^[a-z0-9]+(?:[-_][a-z0-9]+)*$');

Never _bad(String where, String why) => throw FormatException('$where: $why');

String _text(Object? v, String where) {
  if (v is! String || v.trim().isEmpty) _bad(where, 'needs text');
  return v;
}

String? _optText(Object? v, String where) => v == null ? null : _text(v, where);

Map<String, dynamic> _map(Object? v, String where) {
  if (v is! Map) _bad(where, 'needs an object');
  return v.cast<String, dynamic>();
}

List<Map<String, dynamic>> _maps(Object? v, String where) {
  if (v is! List) _bad(where, 'needs a list');
  return [for (var i = 0; i < v.length; i++) _map(v[i], '$where[$i]')];
}

String _id(Object? v, String where) {
  if (v is! String || !_itemId.hasMatch(v)) _bad(where, 'bad id "$v"');
  return v;
}

String _figure(Object? v, String where) {
  if (v is! String || !_figureName.hasMatch(v)) _bad(where, 'figure must be an .svg file name');
  return v;
}

/// حقل اختياري [field] من بنى النموذج: معرّف واحد أو قائمة، من قاموس القلب فقط.
List<String> _heartIds(Object? v, String where, String field, {required bool heart}) {
  if (v == null) return const [];
  if (!heart) _bad(where, '"$field" needs the 3D heart (explore.model "heart")');
  final ids = v is List ? v : [v];
  if (ids.isEmpty || ids.length > pfMaxHighlight) _bad(where, '"$field" needs 1 to $pfMaxHighlight ids');
  for (final id in ids) {
    if (id is! String || !HeartStructureCatalog.supports(id)) {
      _bad(where, '$field "$id" is not in the 3D heart catalog');
    }
  }
  final out = ids.cast<String>();
  _unique(out, '$where $field');
  return List.unmodifiable(out);
}

/// معرّفات من نموذج الجسم: شكلها دائمًا، ووجودها في body-index.json حين يُعطى [known] (الاختبارات).
List<String> _bodyIds(Object? v, String where, String field, Set<String>? known, {required int max}) {
  final ids = v is List ? v : [v];
  if (ids.isEmpty || ids.length > max) _bad(where, '"$field" needs 1 to $max ids');
  for (final id in ids) {
    if (id is! String || !_itemId.hasMatch(id)) _bad(where, '$field: bad id "$id"');
    if (known != null && !known.contains(id)) _bad(where, '$field "$id" is not in body-index.json');
  }
  final out = ids.cast<String>();
  _unique(out, '$where $field');
  return List.unmodifiable(out);
}

final RegExp _stageHex = RegExp(r'^#[0-9a-fA-F]{6}$');

/// أسماء مجموعات المسرح ⇒ معرّفاتها (بالترتيب، بلا تكرار).
List<String> _stageIds(Object? v, String where, Map<String, List<String>> groups) {
  if (v is! List || v.isEmpty) _bad(where, 'needs a list of group names');
  final out = <String>[];
  for (final name in v) {
    final ids = groups[name];
    if (ids == null) _bad(where, 'unknown group "$name"');
    for (final id in ids) {
      if (!out.contains(id)) out.add(id);
    }
  }
  return List.unmodifiable(out);
}

/// "show" (إلزامي) و"frame" (اختياري، ويجب أن يكون مما يُعرض): قوائم بأسماء المجموعات.
PfStageView _stageView(Map<String, dynamic> j, String where, Map<String, List<String>> groups) {
  final show = _stageIds(j['show'], '$where show', groups);
  final frame = j['frame'] == null ? const <String>[] : _stageIds(j['frame'], '$where frame', groups);
  for (final id in frame) {
    if (!show.contains(id)) _bad(where, 'frame: "$id" is not shown');
  }
  return PfStageView(show: show, frame: frame);
}

/// كل قسم طبي يحمل needs_review صريحًا (true إلى أن يوقّع عليه طبيب).
bool _review(Map<String, dynamic> j, String where) {
  final v = j['needs_review'];
  if (v is! bool) _bad(where, 'needs "needs_review": true or false');
  return v;
}

/// مراجع الأدلة (ids في قائمة evidence). مرجع غير معروف ⇒ خطأ: لا مصدر بلا اقتباس مفتوح.
void _evidence(Map<String, dynamic> j, String where, Set<String> known) {
  final v = j['evidence'];
  if (v == null) return;
  if (v is! List) _bad(where, '"evidence" must be a list of ids');
  for (final e in v) {
    if (e is! String || !known.contains(e)) _bad(where, 'unknown evidence "$e"');
  }
}

void _unique(Iterable<String> ids, String where) {
  final seen = <String>{};
  for (final id in ids) {
    if (!seen.add(id)) _bad(where, 'duplicate id "$id"');
  }
}

/// خيار في اللغز. بلا علامة «صحيح»: اللغز لا يُصحَّح، و[feedback] يظهر لاحقًا في بطاقة الشرح.
class PfOption {
  const PfOption({required this.id, required this.text, required this.feedback});
  final String id;
  final String text;
  final String feedback;
}

class PfPuzzle {
  const PfPuzzle({required this.vignette, required this.question, required this.options});
  final String vignette; // مريض بلا اسم
  final String question;
  final List<PfOption> options;
}

/// بنية يبحث عنها الطالب في النموذج. [id] من [HeartStructureCatalog] عند model = heart.
class PfStructure {
  const PfStructure({
    required this.id,
    required this.label,
    required this.hint,
    required this.fact,
    this.seeThrough = const [],
    List<String>? accept,
    this.showId,
    this.region = const [],
    this.stage,
  }) : accept = accept ?? const [];
  final String id;
  final String label;
  final String hint;
  final String fact;

  /// نموذج الجسم: كل المعرّفات التي تُقبل جوابًا. فارغة في القلب (الجواب هو [id]).
  final List<String> accept;
  final String? showId;

  bool accepts(String? modelId) => accept.isEmpty ? modelId == id : accept.contains(modelId);

  /// ما يُظلَّل في النموذج عند «إظهار المكان» أو عند الضغط على اسم البنية.
  String get show => showId ?? (accept.isEmpty ? id : accept.first);

  /// ما يغطّي البنية في النموذج من كل الجهات: يصير شفافًا أثناء البحث عنها ويمرّ اللمس منه.
  final List<String> seeThrough;

  /// درس «بناء»: كل معرّفات المنطقة التي تأخذ لونها حين تُنجَز هذه المهمة وتبقى ملوّنة. فارغة في غيره.
  final List<String> region;

  /// درس له «مسرح» ([PfBodyStage]): ما يُعرض وما يُؤطَّر في هذه المهمة. null = عرض المسرح الافتراضي.
  final PfStageView? stage;
}

/// ما يعرضه المسرح في لحظة: الأجزاء الظاهرة، وما تُقرَّب عليه الكاميرا (فارغة = كل الظاهر).
class PfStageView {
  const PfStageView({required this.show, required this.frame});
  final List<String> show;
  final List<String> frame;
}

/// «مسرح» درس على نموذج الجسم (رسالة lesson.stage في العارض): أجزاء مختارة فقط، مقرَّبة تملأ
/// اللوحة، بمظهر درس القلب (خلفية وإضاءة وخامة)، ولون واحد لكل نوع من الأجزاء. اختياري: درس
/// بلا "stage" يبقى كما كان.
class PfBodyStage {
  const PfBodyStage({required this.look, required this.colors, required this.view});
  final String look; // "heart"
  final Map<String, String> colors; // معرّف الجزء ← لونه (#RRGGBB)
  final PfStageView view; // العرض الافتراضي (البطاقات، وأي مهمة بلا عرض خاص)

  /// حمولة رسالة lesson.stage لمهمة ([task]) أو للعرض الافتراضي.
  Map<String, Object?> payload([PfStageView? task]) {
    final v = task ?? view;
    return {'look': look, 'colors': colors, 'show': v.show, if (v.frame.isNotEmpty) 'frame': v.frame};
  }
}

/// إعداد نموذج الجسم لدرس: أي جسم وأي أجهزة تُعرض.
class PfBodyModel {
  const PfBodyModel({required this.sex, required this.systems, this.stage});
  final String sex; // m أو f
  final List<String> systems;
  final PfBodyStage? stage;
}

class PfExplore {
  const PfExplore({
    required this.intro,
    required this.structures,
    required this.heart,
    required this.fallbackFigure,
    required this.fallbackAlt,
    required this.fallbackNote,
    this.body,
  });
  final String intro;
  final List<PfStructure> structures;

  /// model = "heart" (الافتراضي): نموذج القلب ثلاثي الأبعاد. "figure": الرسم فقط.
  final bool heart;

  /// model = "body": نموذج الجسم ثلاثي الأبعاد. null في غيره.
  final PfBodyModel? body;

  /// الدرس يستعمل نموذجًا ثلاثي الأبعاد (القلب أو الجسم).
  bool get model3d => heart || body != null;

  /// درس «بناء» على الجسم: يبدأ النموذج باهتًا وكل مهمة تُنجَز تلوّن منطقتها ([PfStructure.region]).
  bool get builds => structures.any((s) => s.region.isNotEmpty);

  /// الرسم البديل. اختياري مع نموذج الجسم (null ⇒ البديل نص فقط).
  final String? fallbackFigure;
  final String? fallbackAlt;
  final String fallbackNote;
}

class PfCard {
  const PfCard({
    required this.id,
    required this.title,
    required this.body,
    this.patientLink,
    this.returnsToPuzzle = false,
    this.highlight = const [],
  });
  final String id;
  final String title;
  final String body; // فكرة واحدة
  final String? patientLink;
  final bool returnsToPuzzle; // هنا يُعرض جواب الطالب الأول وتعليقه

  /// بنى تُظلَّل في نموذج القلب بجانب النص. فارغة ⇒ بطاقة نص فقط.
  final List<String> highlight;
}

class PfKeyPoint {
  const PfKeyPoint(this.id, this.text);
  final String id;
  final String text;
}

class PfWhy {
  const PfWhy({required this.prompt, required this.keyPoints});
  final String prompt;
  final List<PfKeyPoint> keyPoints;
}

class PfColumn {
  const PfColumn({required this.id, required this.title, this.figure, this.alt});
  final String id;
  final String title;

  /// رسم العمود. اختياري في دروس نموذج الجسم.
  final String? figure;
  final String? alt;
}

class PfRow {
  PfRow({
    required this.id,
    required this.label,
    required this.fill,
    required this.cells,
    this.distractors = const [],
    this.note,
  });
  final String id;
  final String label;
  final bool fill; // الطالب يملأ خلايا هذا الصف أولًا
  final Map<String, String> cells; // id العمود ⇒ النص الصحيح
  final List<String> distractors;
  final String? note; // يظهر بعد «تحقق»

  /// خيارات صف يُملأ: الإجابات والمشتتات بترتيب أبجدي ثابت (لا يكشف ترتيب الأعمدة).
  late final List<String> choices = ({...cells.values, ...distractors}.toList()..sort());

  int answerFor(String column) => choices.indexOf(cells[column]!);
}

class PfCompare {
  const PfCompare({required this.intro, required this.columns, required this.rows});
  final String intro;
  final List<PfColumn> columns; // اثنان دائمًا
  final List<PfRow> rows;

  Iterable<PfRow> get fillRows => rows.where((r) => r.fill);
}

class PfSource {
  const PfSource({required this.id, required this.title, required this.url, this.licence, this.attribution});
  final String id;
  final String title;
  final Uri url;
  final String? licence; // مثل CC BY-NC-SA 4.0: يُعرض في شاشة المصادر
  final String? attribution; // سطر النسبة الذي يطلبه المصدر
}

/// رابط محايد لمكتبة المحطات (لا حالة بعينها، فلا تلميح لتشخيص).
class PfStationLibrary {
  const PfStationLibrary({required this.title, required this.invite});
  final String title;
  final String invite;
}

/// عودة الخاتمة إلى اللغز: أفضل خيار وجملة واحدة تقول لماذا. ليست درجة، ولا تظهر قبل الخاتمة.
class PfPuzzleReview {
  const PfPuzzleReview({required this.bestOption, required this.why});
  final int bestOption; // فهرس في puzzle.options
  final String why;
}

class PfLesson {
  PfLesson({
    required this.id,
    required this.title,
    required this.summary,
    required this.year,
    required this.needsReview,
    required this.puzzle,
    required this.explore,
    required this.cards,
    required this.why,
    required this.compare,
    required this.quiz,
    required this.keyPoints,
    required this.puzzleReview,
    required this.sources,
    this.minutes,
    this.stationLibrary,
  });

  final String id;
  final String title;
  final String summary;
  final int year; // سنة الدرس في المنهج (1–6)
  final int? minutes;
  final bool needsReview;
  final PfPuzzle puzzle;
  final PfExplore explore;
  final List<PfCard> cards;
  final PfWhy why;
  final PfCompare compare;

  /// أسئلة الخاتمة بنفس شكل [PrepQuestion] حتى يقرأها مزوّد بطاقات خطة الدراسة كما هي.
  final List<PrepQuestion> quiz;
  final List<String> keyPoints;
  final PfPuzzleReview puzzleReview;
  final PfStationLibrary? stationLibrary;
  final List<PfSource> sources;

  /// كل الرسوم التي يحتاجها الدرس (للتحقق من وجودها).
  List<String> get figures => [?explore.fallbackFigure, for (final c in compare.columns) ?c.figure];

  /// سنة سريرية: لقاء مريض هو الخطوة التالية. قبلها: إنهاء الدرس، والمكتبة رابط اختياري.
  bool get clinical => year >= pfClinicalYear;

  /// الدرس كما يراه سجلّ مزوّدي البطاقات (LessonCardProvider): المعرّف والعنوان والكويز فقط.
  PrepLesson asPrepLesson() => PrepLesson(
        id: id,
        title: PrepText(title, title),
        summary: PrepText(summary, summary),
        objectives: const [],
        history: const [],
        examination: const [],
        investigations: const [],
        pitfalls: const [],
        quiz: quiz,
        keyPoints: [for (final k in keyPoints) PrepText(k, k)],
        sources: [for (final s in sources) s.title],
      );

  /// يقرأ الدرس ويتحقق من المخطّط كاملًا. أي خلل ⇒ [FormatException] يذكر مكانه.
  /// [bodyIds]: معرّفات body-index.json. حين تُعطى (الاختبارات) يُرفض أي معرّف جسم ليس فيها.
  factory PfLesson.fromJson(Map<String, dynamic> j, {Set<String>? bodyIds}) {
    if (j['format'] != pfFormat) _bad('lesson', 'format must be "$pfFormat"');
    if (j['version'] != pfVersion) _bad('lesson', 'version must be $pfVersion');
    final id = j['id'];
    if (id is! String || !isPrepLessonId(id)) _bad('lesson', 'bad id "$id"');
    final needsReview = _review(j, 'lesson');
    final year = j['year'];
    if (year is! int || year < 1 || year > 6) _bad('lesson', 'needs "year": 1 to 6');

    // المصادر والأدلة أولًا: بقية الأقسام تشير إليها.
    final sources = <PfSource>[];
    for (final s in _maps(j['sources'], 'sources')) {
      final sid = _id(s['id'], 'sources');
      final url = Uri.tryParse(_text(s['url'], 'source $sid url'));
      if (url == null || url.scheme != 'https' || url.host.isEmpty) _bad('source $sid', 'url must be https');
      sources.add(PfSource(
        id: sid,
        title: _text(s['title'], 'source $sid title'),
        url: url,
        licence: _optText(s['licence'], 'source $sid licence'),
        attribution: _optText(s['attribution'], 'source $sid attribution'),
      ));
    }
    if (sources.isEmpty) _bad('sources', 'at least one source');
    _unique(sources.map((s) => s.id), 'sources');
    final sourceIds = {for (final s in sources) s.id};
    final evidence = <String>{};
    for (final e in _maps(j['evidence'] ?? const [], 'evidence')) {
      final eid = _id(e['id'], 'evidence');
      if (!sourceIds.contains(e['source'])) _bad('evidence $eid', 'unknown source "${e['source']}"');
      _text(e['quote'], 'evidence $eid quote');
      if (!evidence.add(eid)) _bad('evidence', 'duplicate id "$eid"');
    }

    // ① اللغز
    final pz = _map(j['puzzle'], 'puzzle');
    _review(pz, 'puzzle');
    _evidence(pz, 'puzzle', evidence);
    final options = <PfOption>[];
    for (final o in _maps(pz['options'], 'puzzle.options')) {
      if (o.containsKey('answer') || o.containsKey('correct')) {
        _bad('puzzle', 'options are not graded: remove "answer"/"correct"');
      }
      final oid = _id(o['id'], 'puzzle.options');
      options.add(PfOption(
          id: oid,
          text: _text(o['text'], 'puzzle option $oid'),
          feedback: _text(o['feedback'], 'puzzle option $oid feedback')));
    }
    if (pz.containsKey('answer')) _bad('puzzle', 'the puzzle is not graded: remove "answer"');
    if (options.length < 2 || options.length > 5) _bad('puzzle', '2 to 5 options');
    _unique(options.map((o) => o.id), 'puzzle.options');
    final puzzle = PfPuzzle(
        vignette: _text(pz['vignette'], 'puzzle.vignette'),
        question: _text(pz['question'], 'puzzle.question'),
        options: List.unmodifiable(options));

    // ② الاستكشاف
    final ex = _map(j['explore'], 'explore');
    _review(ex, 'explore');
    final model = ex['model'] ?? 'heart';
    if (model != 'heart' && model != 'figure' && model != 'body') {
      _bad('explore', 'model must be "heart", "body" or "figure"');
    }
    final onBody = model == 'body';
    PfBodyModel? bodyModel;
    final stageGroups = <String, List<String>>{};
    if (onBody) {
      final b = _map(ex['body'] ?? const <String, dynamic>{}, 'explore.body');
      final sex = b['sex'] ?? 'm';
      if (sex != 'm' && sex != 'f') _bad('explore.body', 'sex must be "m" or "f"');
      final systems = b['systems'] ?? const ['skeleton'];
      if (systems is! List || systems.isEmpty || systems.any((s) => !pfBodySystems.contains(s))) {
        _bad('explore.body', 'systems must be a list of body systems');
      }
      // المسرح (اختياري): مجموعات بأسماء، لون لكل نوع، وعرض افتراضي.
      PfBodyStage? stage;
      if (b['stage'] != null) {
        final st = _map(b['stage'], 'explore.body.stage');
        if (st['look'] != 'heart') _bad('explore.body.stage', 'look must be "heart"');
        final g = _map(st['groups'], 'explore.body.stage.groups');
        if (g.isEmpty) _bad('explore.body.stage', 'at least one group');
        for (final e in g.entries) {
          if (!_itemId.hasMatch(e.key)) _bad('explore.body.stage', 'bad group name "${e.key}"');
          stageGroups[e.key] = _bodyIds(e.value, 'explore.body.stage', 'group ${e.key}', bodyIds, max: pfMaxAccept);
        }
        final colors = <String, String>{};
        final kinds = <String>{};
        for (final c in _maps(st['colors'], 'explore.body.stage.colors')) {
          final hex = c['color'];
          if (hex is! String || !_stageHex.hasMatch(hex)) _bad('explore.body.stage', 'bad colour "$hex"');
          if (!kinds.add(hex.toLowerCase())) _bad('explore.body.stage', 'colour "$hex" is used for two kinds');
          _text(c['kind'], 'explore.body.stage colour $hex kind');
          for (final id in _stageIds(c['groups'], 'explore.body.stage colour $hex', stageGroups)) {
            if (colors.containsKey(id)) _bad('explore.body.stage', '"$id" has two colours');
            colors[id] = hex;
          }
        }
        final view = _stageView(st, 'explore.body.stage', stageGroups);
        for (final id in view.show) {
          if (!colors.containsKey(id)) _bad('explore.body.stage', '"$id" is shown but has no colour');
        }
        stage = PfBodyStage(look: 'heart', colors: Map.unmodifiable(colors), view: view);
      }
      bodyModel =
          PfBodyModel(sex: sex as String, systems: List.unmodifiable(systems.cast<String>()), stage: stage);
    } else if (ex.containsKey('body')) {
      _bad('explore', '"body" needs model "body"');
    }
    final structures = <PfStructure>[];
    for (final s in _maps(ex['structures'], 'explore.structures')) {
      final sid = _id(s['id'], 'explore.structures');
      if (model == 'heart' && !HeartStructureCatalog.supports(sid)) {
        _bad('explore', 'structure "$sid" is not in the 3D heart catalog');
      }
      _evidence(s, 'explore structure $sid', evidence);
      final seeThrough = _heartIds(s['see_through'], 'explore $sid', 'see_through', heart: model == 'heart');
      if (seeThrough.contains(sid)) _bad('explore $sid', '"see_through" cannot hide the structure itself');
      List<String>? accept;
      String? show;
      if (onBody) {
        accept = _bodyIds(s['accept'], 'explore $sid', 'accept', bodyIds, max: pfMaxAccept);
        if (s['show'] != null) {
          show = _bodyIds(s['show'], 'explore $sid', 'show', bodyIds, max: 1).single;
          if (!accept.contains(show)) _bad('explore $sid', '"show" must be one of "accept"');
        }
      } else if (s.containsKey('accept') || s.containsKey('show') || s.containsKey('region')) {
        _bad('explore $sid', '"accept", "show" and "region" need model "body"');
      }
      final region = onBody && s['region'] != null
          ? _bodyIds(s['region'], 'explore $sid', 'region', bodyIds, max: pfMaxAccept)
          : const <String>[];
      PfStageView? taskStage;
      if (s['stage'] != null) {
        if (bodyModel?.stage == null) _bad('explore $sid', '"stage" needs "explore.body.stage"');
        taskStage = _stageView(_map(s['stage'], 'explore $sid stage'), 'explore $sid stage', stageGroups);
      }
      // في درس له مسرح: ما يُقبل جوابًا يجب أن يكون ظاهرًا في مهمته، وإلا لا يمكن الضغط عليه.
      final shown = taskStage?.show ?? bodyModel?.stage?.view.show;
      if (shown != null && accept != null) {
        if (!accept.any(shown.contains)) _bad('explore $sid', 'no accepted structure is shown at this stop');
        if (show != null && !shown.contains(show)) _bad('explore $sid', '"show" is hidden at this stop');
      }
      structures.add(PfStructure(
          id: sid,
          label: _text(s['label'], 'explore $sid label'),
          hint: _text(s['hint'], 'explore $sid hint'),
          fact: _text(s['fact'], 'explore $sid fact'),
          seeThrough: seeThrough,
          accept: accept,
          showId: show,
          region: region,
          stage: taskStage));
    }
    if (structures.isEmpty) _bad('explore', 'at least one structure');
    _unique(structures.map((s) => s.id), 'explore.structures');
    final fb = _map(ex['fallback'], 'explore.fallback');
    final explore = PfExplore(
        intro: _text(ex['intro'], 'explore.intro'),
        structures: List.unmodifiable(structures),
        heart: model == 'heart',
        body: bodyModel,
        fallbackFigure: onBody && fb['figure'] == null ? null : _figure(fb['figure'], 'explore.fallback'),
        fallbackAlt: onBody && fb['figure'] == null ? null : _text(fb['alt'], 'explore.fallback.alt'),
        fallbackNote: _text(fb['note'], 'explore.fallback.note'));

    // ③ الشرح
    final xp = _map(j['explain'], 'explain');
    _review(xp, 'explain');
    final cards = <PfCard>[];
    for (final c in _maps(xp['cards'], 'explain.cards')) {
      final cid = _id(c['id'], 'explain.cards');
      _evidence(c, 'card $cid', evidence);
      cards.add(PfCard(
          id: cid,
          title: _text(c['title'], 'card $cid title'),
          body: _text(c['body'], 'card $cid body'),
          patientLink: _optText(c['patient_link'], 'card $cid patient_link'),
          returnsToPuzzle: c['returns_to_puzzle'] == true,
          highlight: onBody
              ? (c['highlight'] == null
                  ? const []
                  : _bodyIds(c['highlight'], 'card $cid', 'highlight', bodyIds, max: 1))
              : _heartIds(c['highlight'], 'card $cid', 'highlight', heart: model == 'heart')));
    }
    if (cards.length < pfMinCards || cards.length > pfMaxCards) {
      _bad('explain', '$pfMinCards to $pfMaxCards cards (found ${cards.length})');
    }
    _unique(cards.map((c) => c.id), 'explain.cards');
    if (cards.where((c) => c.returnsToPuzzle).length != 1) {
      _bad('explain', 'exactly one card must have "returns_to_puzzle": true');
    }

    // ④ لماذا؟
    final wy = _map(j['why'], 'why');
    _review(wy, 'why');
    _evidence(wy, 'why', evidence);
    final points = [
      for (final k in _maps(wy['key_points'], 'why.key_points'))
        PfKeyPoint(_id(k['id'], 'why.key_points'), _text(k['text'], 'why key point')),
    ];
    if (points.length < 2) _bad('why', 'at least two key points');
    _unique(points.map((k) => k.id), 'why.key_points');
    final why = PfWhy(prompt: _text(wy['prompt'], 'why.prompt'), keyPoints: List.unmodifiable(points));

    // ⑤ المقارنة
    final cp = _map(j['compare'], 'compare');
    _review(cp, 'compare');
    final columns = [
      for (final c in _maps(cp['columns'], 'compare.columns'))
        PfColumn(
            id: _id(c['id'], 'compare.columns'),
            title: _text(c['title'], 'compare column title'),
            figure: onBody && c['figure'] == null ? null : _figure(c['figure'], 'compare column'),
            alt: onBody && c['figure'] == null ? null : _text(c['alt'], 'compare column alt')),
    ];
    if (columns.length != 2 || columns[0].id == columns[1].id) _bad('compare', 'exactly two different columns');
    final rows = <PfRow>[];
    for (final r in _maps(cp['rows'], 'compare.rows')) {
      final rid = _id(r['id'], 'compare.rows');
      _evidence(r, 'compare row $rid', evidence);
      final cells = _map(r['cells'], 'compare row $rid cells');
      if (cells.length != 2) _bad('compare row $rid', 'one cell per column');
      final texts = {for (final c in columns) c.id: _text(cells[c.id], 'compare row $rid cell ${c.id}')};
      final fill = r['fill'] == true;
      final distractors = [
        for (final d in (r['distractors'] as List?) ?? const []) _text(d, 'compare row $rid distractor'),
      ];
      if (fill && (texts.values.toSet().length != 2 || distractors.any(texts.values.contains))) {
        _bad('compare row $rid', 'fill cells and distractors must all differ');
      }
      rows.add(PfRow(
          id: rid,
          label: _text(r['label'], 'compare row $rid label'),
          fill: fill,
          cells: Map.unmodifiable(texts),
          distractors: List.unmodifiable(distractors),
          note: _optText(r['note'], 'compare row $rid note')));
    }
    _unique(rows.map((r) => r.id), 'compare.rows');
    if (!rows.any((r) => r.fill)) _bad('compare', 'at least one row with "fill": true');
    final compare = PfCompare(
        intro: _text(cp['intro'], 'compare.intro'), columns: List.unmodifiable(columns), rows: List.unmodifiable(rows));

    // ⑥ الخاتمة
    final fn = _map(j['finish'], 'finish');
    _review(fn, 'finish');
    final quiz = <PrepQuestion>[];
    for (final q in _maps(fn['quiz'], 'finish.quiz')) {
      final qid = _id(q['id'], 'finish.quiz');
      _evidence(q, 'quiz $qid', evidence);
      _text(q['question'], 'quiz $qid question');
      _text(q['explanation'], 'quiz $qid explanation');
      final opts = q['options'];
      if (opts is! List || opts.length < 2) _bad('quiz $qid', 'at least two options');
      for (final o in opts) {
        _text(o, 'quiz $qid option');
      }
      final answer = q['answer'];
      if (answer is! int || answer < 0 || answer >= opts.length) _bad('quiz $qid', 'answer index out of range');
      quiz.add(PrepQuestion.fromJson(q));
    }
    if (quiz.length < pfMinQuiz) _bad('finish', 'at least $pfMinQuiz quiz questions');
    _unique(quiz.map((q) => q.id), 'finish.quiz');
    final keyPoints = [for (final k in (fn['key_points'] as List?) ?? const []) _text(k, 'finish.key_points')];
    if (keyPoints.length != pfKeyPoints) _bad('finish', 'exactly $pfKeyPoints key points');
    final pr = _map(fn['puzzle_review'], 'finish.puzzle_review');
    _evidence(pr, 'finish.puzzle_review', evidence);
    final best = options.indexWhere((o) => o.id == pr['best_option']);
    if (best < 0) _bad('finish.puzzle_review', '"best_option" must be the id of a puzzle option');
    final puzzleReview = PfPuzzleReview(bestOption: best, why: _text(pr['why'], 'finish.puzzle_review.why'));
    PfStationLibrary? library;
    if (fn['station_library'] != null) {
      final sl = _map(fn['station_library'], 'finish.station_library');
      // رابط محايد فقط: مفتاح حالة هنا يلمّح لتشخيصها.
      if (sl.containsKey('case_key')) _bad('finish.station_library', 'link to the library, not to one case');
      library = PfStationLibrary(
          title: _text(sl['title'], 'station_library.title'), invite: _text(sl['invite'], 'station_library.invite'));
    }
    if (fn.containsKey('related_station')) _bad('finish', 'use "station_library" (a neutral link)');

    return PfLesson(
      id: id,
      title: _text(j['title'], 'title'),
      summary: _text(j['summary'], 'summary'),
      year: year,
      minutes: (j['minutes'] as num?)?.toInt(),
      needsReview: needsReview,
      puzzle: puzzle,
      explore: explore,
      cards: List.unmodifiable(cards),
      why: why,
      compare: compare,
      quiz: List.unmodifiable(quiz),
      keyPoints: List.unmodifiable(keyPoints),
      puzzleReview: puzzleReview,
      stationLibrary: library,
      sources: List.unmodifiable(sources),
    );
  }
}

/// درس في الفهرس. [id] ثابت: به تُربط بطاقات المراجعة والتقدّم والمنهج الحلزوني.
class PfLessonRef {
  const PfLessonRef({required this.id, required this.title, required this.available, this.minutes, this.asset});
  final String id;
  final String title;
  final bool available;
  final int? minutes;
  final String? asset;

  factory PfLessonRef.fromJson(Map<String, dynamic> j) => PfLessonRef(
        id: j['id'] as String,
        title: _text(j['title'], 'catalog lesson title'),
        available: j['status'] == 'available' && j['asset'] is String,
        minutes: (j['minutes'] as num?)?.toInt(),
        asset: j['asset'] as String?,
      );
}

class PfCatalog {
  const PfCatalog(this.lessons);
  final List<PfLessonRef> lessons;

  factory PfCatalog.fromJson(Map<String, dynamic> j) =>
      PfCatalog([for (final l in _maps(j['lessons'], 'catalog.lessons')) PfLessonRef.fromJson(l)]);

  PfLessonRef? byId(String id) {
    for (final l in lessons) {
      if (l.id == id) return l;
    }
    return null;
  }
}

/// يقرأ الفهرس والدروس من assets.
class PfRepository {
  PfRepository({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  static const String catalogAsset = 'assets/patient_first/catalog.json';

  final AssetBundle _bundle;
  PfCatalog? _catalog;

  AssetBundle get bundle => _bundle;

  Future<PfCatalog> catalog() async => _catalog ??=
      PfCatalog.fromJson(jsonDecode(await _bundle.loadString(catalogAsset)) as Map<String, dynamic>);

  Future<PfLesson> lesson(PfLessonRef ref) async {
    final asset = ref.asset;
    if (asset == null) throw StateError('lesson ${ref.id} has no content file');
    final lesson = PfLesson.fromJson(jsonDecode(await _bundle.loadString(asset)) as Map<String, dynamic>);
    if (lesson.id != ref.id) throw StateError('lesson file id "${lesson.id}" does not match "${ref.id}"');
    return lesson;
  }
}
