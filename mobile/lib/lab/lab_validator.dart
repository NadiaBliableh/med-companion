// فاحص ملفات دروس المختبر (web/break_it_lab/*.json و web/heart_sounds_lab/*.json). يُرجع كل
// المشاكل بمكانها؛ قائمة فارغة = الملف سليم. الحقول موثّقة في README.md في مجلد كل صفحة.
// الحقل "engine" يحدّد الصفحة: غائب = مختبر التوصيل، "heart_sounds" = مختبر أصوات القلب.
import '../osce_prep/prep_lesson_link.dart' show isPrepLessonId;

const int labMaxSteps = 10;
const Set<String> labTargets = {'sa', 'av', 'bundle', 'atria', 'ventricles'};
const Set<String> labMarks = {'p', 'pr', 'qrs', 'st', 't', 'rr'};

/// مختبر أصوات القلب (engine: heart_sounds).
const String labSoundsEngine = 'heart_sounds';
const int labSoundsMaxSteps = 12;
const Set<String> labSoundTargets = {'mitral', 'aortic', 'la', 'lv', 'ao'};
const Set<String> labSoundSites = {'aortic', 'pulmonary', 'erb', 'tricuspid', 'mitral'};
const Set<String> labSoundCases = {'normal', 'as', 'mr', 'ar', 'ms'};

const Set<String> _lessonKeys = {
  'id', 'year', 'system', 'version', 'needs_review', 'title', 'subtitle', 'steps', 'cards', 'sources', 'scope_note', //
  'engine',
};

/// لكل نوع خطوة: (المطلوب، الاختياري) غير id و type و title.
const Map<String, (Set<String>, Set<String>)> _stepKeys = {
  'watch': ({'do', 'beats', 'wait', 'why'}, {'set', 'slow', 'mark'}),
  'find': ({'do', 'target', 'hint', 'why'}, {'mark'}),
  'predict': ({'q', 'options', 'answer', 'action', 'beats', 'wait', 'why'}, {'set', 'timer', 'slow', 'mark'}),
  'challenge': ({'do', 'options', 'rounds'}, {}),
  'free': ({'do'}, {'tools', 'mark'}),
  'summary': ({'points'}, {}),
};

/// خطوات مختبر الأصوات: "start" حالة البداية، "lock" يثبّت مكان السمّاعة ورأسها.
const Map<String, (Set<String>, Set<String>)> _soundStepKeys = {
  'watch': ({'do', 'beats', 'wait', 'why'}, {'set', 'slow', 'start', 'lock'}),
  'find': ({'do', 'target', 'hint', 'why'}, {'slow', 'start', 'lock'}),
  'predict': ({'q', 'options', 'answer', 'action', 'beats', 'wait', 'why'}, {'set', 'slow', 'start', 'lock'}),
  'site': ({'do', 'target', 'hint', 'why'}, {'slow', 'start'}),
  'compare': ({'do', 'try', 'why'}, {'slow', 'start'}),
  'challenge': ({'do', 'options', 'rounds'}, {}),
  'free': ({'do'}, {'start', 'valves', 'marks'}),
  'summary': ({'points'}, {}),
};

final RegExp _stepId = RegExp(r'^[a-z][a-z0-9-]{0,39}$');
final RegExp _arabic = RegExp('[\u0600-\u06FF]');

List<String> validateLabJson(Object? json) {
  final out = <String>[];
  if (json is! Map) return ['the file is not a JSON object'];

  void unknown(Map<Object?, Object?> m, Set<String> known, String where) {
    for (final k in m.keys) {
      if (!known.contains(k)) out.add('$where: unknown field "$k"');
    }
  }

  void text(Object? v, String where) {
    if (v is! String || v.trim().isEmpty) {
      out.add('$where: needs text');
    } else if (_arabic.hasMatch(v)) {
      out.add('$where: lesson content is English only');
    }
  }

  void texts(Object? v, String where) {
    if (v is! List || v.isEmpty) {
      out.add('$where: needs a list of texts');
      return;
    }
    for (var i = 0; i < v.length; i++) {
      text(v[i], '$where[$i]');
    }
  }

  void number(Object? v, num min, num max, String where) {
    if (v is! num || v < min || v > max) out.add('$where: needs a number from $min to $max');
  }

  void flag(Map<Object?, Object?> m, String key, String where) {
    if (m.containsKey(key) && m[key] is! bool) out.add('$where: "$key" must be true or false');
  }

  void answer(Object? v, Object? options, String where) {
    if (v is! int || options is! List || v < 0 || v >= options.length) {
      out.add('$where: "answer" is not one of the options');
    }
  }

  void options(Object? v, String where) {
    texts(v, '$where options');
    if (v is! List) return;
    if (v.length < 2 || v.length > 4) out.add('$where: needs 2 to 4 options');
    if (v.toSet().length != v.length) out.add('$where: two options are the same');
  }

  final engine = json['engine'];
  final sounds = engine == labSoundsEngine;
  if (json.containsKey('engine') && !sounds) out.add('lesson: unknown engine "$engine"');

  /// حالة مختبر الأصوات: المرض، مكان السمّاعة ورأسها، انقسام S2، S3 و S4.
  void soundState(Object? v, String where, String key) {
    if (v is! Map) {
      out.add('$where: "$key" must be an object');
      return;
    }
    unknown(v, const {'case', 'site', 'split', 's3', 's4', 'head'}, '$where $key');
    void oneOf(String k, Set<String> known) {
      if (v.containsKey(k) && !known.contains(v[k])) out.add('$where $key.$k: unknown value "${v[k]}"');
    }

    oneOf('case', labSoundCases);
    oneOf('site', labSoundSites);
    oneOf('split', const {'none', 'breath', 'in'});
    oneOf('head', const {'dia', 'bell'});
    flag(v, 's3', '$where $key');
    flag(v, 's4', '$where $key');
  }

  void change(Object? v, String where) {
    if (sounds) return soundState(v, where, 'set');
    if (v is! Map) {
      out.add('$where: "set" must be an object');
      return;
    }
    unknown(v, const {'sa', 'link', 'atria', 'pr'}, '$where set');
    if (v.containsKey('sa') && v['sa'] != 0) number(v['sa'], 20, 200, '$where set.sa');
    flag(v, 'link', '$where set');
    if (v.containsKey('atria') && v['atria'] != 'af') out.add('$where set.atria: only "af" is known');
    if (v.containsKey('pr')) number(v['pr'], .08, .5, '$where set.pr');
  }

  unknown(json, sounds ? {..._lessonKeys, 'station_link'} : _lessonKeys, 'lesson');
  flag(json, 'station_link', 'lesson');
  final id = json['id'];
  if (id is! String || !isPrepLessonId(id)) out.add('lesson: bad id "$id"');
  if (json['year'] is! int) {
    out.add('lesson: needs "year"');
  } else {
    number(json['year'], 1, 6, 'lesson year');
  }
  if (json['version'] is! int) out.add('lesson: needs "version"');
  if (json['needs_review'] != true) out.add('lesson: "needs_review" must be true');
  for (final k in ['system', 'title', 'subtitle', 'scope_note']) {
    // مختبر الأصوات يعرض العنوان وحده؛ العنوان الفرعي فيه اختياري.
    if (k == 'subtitle' && sounds && !json.containsKey(k)) continue;
    text(json[k], 'lesson $k');
  }

  final steps = json['steps'];
  if (steps is! List || steps.isEmpty) {
    out.add('lesson: needs steps');
  } else {
    final maxSteps = sounds ? labSoundsMaxSteps : labMaxSteps;
    if (steps.length > maxSteps) out.add('lesson: more than $maxSteps steps');
    final ids = <Object?>{};
    final types = <Object?>[];
    for (var i = 0; i < steps.length; i++) {
      final s = steps[i];
      if (s is! Map) {
        out.add('step ${i + 1}: not an object');
        continue;
      }
      final where = 'step ${i + 1} (${s['id']})';
      if (s['id'] is! String || !_stepId.hasMatch(s['id'] as String)) out.add('$where: bad id');
      if (!ids.add(s['id'])) out.add('$where: duplicate id');
      text(s['title'], '$where title');
      types.add(s['type']);
      final keys = (sounds ? _soundStepKeys : _stepKeys)[s['type']];
      if (keys == null) {
        out.add('$where: unknown type "${s['type']}"');
        continue;
      }
      final (required, optional) = keys;
      unknown(s, {'id', 'type', 'title', ...required, ...optional}, where);
      for (final k in required) {
        if (!s.containsKey(k)) out.add('$where: needs "$k"');
      }
      if (s.containsKey('do')) texts(s['do'], '$where do');
      for (final k in ['wait', 'why', 'q', 'action', 'hint']) {
        if (s.containsKey(k)) text(s[k], '$where $k');
      }
      if (s.containsKey('beats')) number(s['beats'], 1, 20, '$where beats');
      flag(s, 'slow', where);
      flag(s, 'timer', where);
      for (final k in const ['lock', 'valves', 'marks']) {
        flag(s, k, where);
      }
      if (s.containsKey('mark') && !labMarks.contains(s['mark'])) out.add('$where: unknown mark "${s['mark']}"');
      if (s['type'] == 'site') {
        // أماكن الاستماع الصحيحة: قائمة من الأماكن الخمسة.
        final t = s['target'];
        if (t is! List || t.isEmpty || t.any((e) => !labSoundSites.contains(e))) {
          out.add('$where: "target" must list listening places');
        }
      } else if (s.containsKey('target') && !(sounds ? labSoundTargets : labTargets).contains(s['target'])) {
        out.add('$where: unknown target "${s['target']}"');
      }
      if (s.containsKey('start')) soundState(s['start'], where, 'start');
      if (s.containsKey('try')) {
        final t = s['try'];
        // ما يجب تجربته قبل ظهور الشرح: رأس السمّاعة، أو مكان بعينه ("site:aortic").
        bool known(Object? e) =>
            e == 'head' || (e is String && e.startsWith('site:') && labSoundSites.contains(e.substring(5)));
        if (t is! List || t.isEmpty || !t.every(known)) {
          out.add('$where: "try" must list "head" or "site:<place>"');
        }
      }
      if (s.containsKey('set')) change(s['set'], where);
      if (s.containsKey('options')) options(s['options'], where);
      if (s['type'] == 'predict') answer(s['answer'], s['options'], where);
      if (s.containsKey('points')) texts(s['points'], '$where points');
      if (s['type'] == 'challenge') {
        final rounds = s['rounds'];
        if (rounds is! List || rounds.isEmpty) {
          out.add('$where: needs rounds');
        } else {
          for (var r = 0; r < rounds.length; r++) {
            final round = rounds[r], at = '$where round ${r + 1}';
            if (round is! Map) {
              out.add('$at: not an object');
              continue;
            }
            unknown(round, sounds ? const {'set', 'where', 'answer', 'why'} : const {'set', 'skip', 'answer', 'why'}, at);
            change(round['set'], at);
            if (sounds) {
              if (round.containsKey('where')) text(round['where'], '$at where');
            } else {
              number(round['skip'], 1, 60, '$at skip');
            }
            answer(round['answer'], s['options'], at);
            text(round['why'], '$at why');
          }
        }
      }
      if (s.containsKey('tools')) {
        final tools = s['tools'];
        if (tools is! List || tools.isEmpty) {
          out.add('$where: "tools" must be a list');
        } else {
          for (var t = 0; t < tools.length; t++) {
            final tool = tools[t], at = '$where tool ${t + 1}';
            if (tool is! Map) {
              out.add('$at: not an object');
              continue;
            }
            unknown(tool, const {'label', 'set'}, at);
            text(tool['label'], '$at label');
            change(tool['set'], at);
          }
        }
      }
    }
    if (types.isEmpty || types.last != 'summary') out.add('lesson: the last step must be the summary');
    if (!types.contains('predict')) out.add('lesson: needs at least one prediction');
    if (!types.contains('challenge')) out.add('lesson: needs a challenge');
  }

  final cards = json['cards'];
  if (cards is! List || cards.isEmpty) {
    out.add('lesson: needs cards');
  } else {
    final ids = <Object?>{};
    for (var i = 0; i < cards.length; i++) {
      final c = cards[i], where = 'card ${i + 1}';
      if (c is! Map) {
        out.add('$where: not an object');
        continue;
      }
      unknown(c, const {'id', 'front', 'back'}, where);
      if (c['id'] is! String || !_stepId.hasMatch(c['id'] as String)) out.add('$where: bad id');
      if (!ids.add(c['id'])) out.add('$where: duplicate id');
      text(c['front'], '$where front');
      text(c['back'], '$where back');
    }
  }

  final sources = json['sources'];
  if (sources is! List || sources.isEmpty) {
    out.add('lesson: needs sources');
  } else {
    for (var i = 0; i < sources.length; i++) {
      final s = sources[i], where = 'source ${i + 1}';
      if (s is! Map) {
        out.add('$where: not an object');
        continue;
      }
      unknown(s, const {'title', 'url'}, where);
      text(s['title'], '$where title');
      final url = Uri.tryParse('${s['url']}');
      if (url == null || url.scheme != 'https' || url.host.isEmpty) out.add('$where: needs an https address');
    }
  }
  return out;
}
