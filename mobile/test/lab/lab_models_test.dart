// ملفات دروس المختبر: الفاحص على الملفات الحقيقية وعلى ملفات تالفة، الفهرس، الرسائل، العنوان،
// والبطاقات (بعد الإنهاء فقط، ومرة واحدة).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/lab/lab_bridge.dart';
import 'package:mobile/lab/lab_models.dart';
import 'package:mobile/lab/lab_url.dart';
import 'package:mobile/lab/lab_validator.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/study/card_bank.dart';
import 'package:mobile/study/study_screens.dart';
import 'package:mobile/study/study_store.dart';

const _folder = 'web/break_it_lab';
const _soundsFolder = 'web/heart_sounds_lab';
const _conduction = 'bs.cvs.conduction-lab', _ecg = 'bs.cvs.ecg-basics-lab';
const _sounds = 'bs.cvs.heart-sounds-lab', _valve = 'bs.cvs.broken-valve-lab';

class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

Map<String, dynamic> _file(String name, [String folder = _folder]) =>
    jsonDecode(File('$folder/$name.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('validator', () {
    test('every lesson file in the folder is valid, listed in the catalog and bundled', () async {
      final catalog = await LabRepository(bundle: _DiskBundle()).catalog();
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('- assets/labs/'));
      // ear-training.json: تدريب الاستماع، ليس درسًا (لا فهرس ولا بطاقات)؛ يفحصه lab_sounds_page_test.mjs.
      for (final (folder, expected, engine) in [
        (_folder, ['conduction.json', 'ecg-basics.json'], LabEngine.conduction),
        (_soundsFolder, ['broken-valve.json', 'heart-sounds.json'], LabEngine.heartSounds),
      ]) {
        final files = [
          for (final f in Directory(folder).listSync())
            if (f.path.endsWith('.json') && !f.path.endsWith('ear-training.json')) f.uri.pathSegments.last,
        ]..sort();
        expect(files, expected);
        for (final f in files) {
          final json = jsonDecode(File('$folder/$f').readAsStringSync());
          expect(validateLabJson(json), isEmpty, reason: f);
          final ref = catalog.lessons.singleWhere((l) => l.asset == '$folder/$f');
          expect((json as Map)['id'], ref.id);
          expect(json['title'], ref.title);
          expect('${ref.page}.json', f);
          expect(pubspec, contains('- ${ref.asset}'));
          expect(LabLesson.fromJson(json.cast<String, dynamic>()).engine, engine, reason: f);
        }
      }
      expect(catalog.lessons, hasLength(4));
    });

    test('heart sounds lessons: Year 2 and Year 3, for review, 5 cards, only the second links to the station', () {
      final lub = _file('heart-sounds', _soundsFolder), valve = _file('broken-valve', _soundsFolder);
      expect((lub['id'], lub['year'], lub['system'], lub['needs_review']), (_sounds, 2, 'cvs', true));
      expect((valve['id'], valve['year'], valve['system'], valve['needs_review']), (_valve, 3, 'cvs', true));
      for (final j in [lub, valve]) {
        expect(j['engine'], labSoundsEngine);
        expect((j['steps'] as List).length, lessThanOrEqualTo(labSoundsMaxSteps));
        expect(j['cards'], hasLength(5));
      }
      expect(LabLesson.fromJson(lub).stationLink, isFalse);
      expect(LabLesson.fromJson(valve).stationLink, isTrue);
      expect(LabLesson.fromJson(_file('ecg-basics')).stationLink, isFalse);
    });

    // (الملف، ما يُفسَد، جزء من الرسالة المتوقعة)
    final brokenSounds = <String, (String, void Function(Map<String, dynamic>), String)>{
      'unknown engine': ('heart-sounds', (j) => j['engine'] = 'lungs', 'unknown engine "lungs"'),
      'no review flag': ('heart-sounds', (j) => j['needs_review'] = false, '"needs_review" must be true'),
      'no version': ('heart-sounds', (j) => j.remove('version'), 'needs "version"'),
      'too many steps': (
        'heart-sounds',
        (j) => (j['steps'] as List).insertAll(0, [
              for (final x in ['x1', 'x2']) {...(j['steps'] as List).first as Map, 'id': x}
            ]),
        'more than 12 steps'
      ),
      'unknown listening place': (
        'heart-sounds',
        (j) => ((j['steps'] as List)[4] as Map)['target'] = ['neck'],
        '"target" must list listening places'
      ),
      'unknown place at the start': (
        'heart-sounds',
        (j) => ((j['steps'] as List)[4] as Map)['start'] = {'site': 'neck'},
        'start.site: unknown value "neck"'
      ),
      'unknown disease': (
        'broken-valve',
        (j) => (((j['steps'] as List)[1] as Map)['set'] as Map)['case'] = 'vsd',
        'set.case: unknown value "vsd"'
      ),
      'unknown stethoscope head': (
        'broken-valve',
        (j) => (((j['steps'] as List)[5] as Map)['set'] as Map)['head'] = 'ear',
        'set.head: unknown value "ear"'
      ),
      'a conduction change': (
        'broken-valve',
        (j) => ((j['steps'] as List)[1] as Map)['set'] = {'sa': 60},
        'unknown field "sa"'
      ),
      'unknown part to find': (
        'broken-valve',
        (j) => ((j['steps'] as List)[7] as Map)['target'] = 'sa',
        'unknown target "sa"'
      ),
      'compare with nothing to try': (
        'broken-valve',
        (j) => ((j['steps'] as List)[6] as Map)['try'] = ['volume'],
        '"try" must list'
      ),
      'round without an answer': (
        'broken-valve',
        (j) => ((((j['steps'] as List)[8] as Map)['rounds'] as List).first as Map).remove('answer'),
        'round 1'
      ),
      'station link that is not a flag': ('broken-valve', (j) => j['station_link'] = 'yes', '"station_link" must be true or false'),
      'Arabic content': ('broken-valve', (j) => ((j['steps'] as List)[1] as Map)['why'] = 'شرح', 'English only'),
    };
    for (final e in brokenSounds.entries) {
      test('heart sounds lab rejects: ${e.key}', () {
        final j = _file(e.value.$1, _soundsFolder);
        e.value.$2(j);
        expect(validateLabJson(j).join('\n'), contains(e.value.$3));
        expect(() => LabLesson.fromJson(j), throwsFormatException);
      });
    }

    test('fields of one lab are not accepted in the other', () {
      final ecg = _file('ecg-basics')..['station_link'] = true;
      expect(validateLabJson(ecg).join('\n'), contains('unknown field "station_link"'));
      final first = (_file('ecg-basics')['steps'] as List).first as Map;
      final j = _file('ecg-basics');
      (j['steps'] as List)[0] = {...first, 'start': {'site': 'mitral'}};
      expect(validateLabJson(j).join('\n'), contains('unknown field "start"'));
      final sounds = _file('heart-sounds', _soundsFolder);
      ((sounds['steps'] as List).first as Map)['mark'] = 'p';
      expect(validateLabJson(sounds).join('\n'), contains('unknown field "mark"'));
    });

    test('Year 2 heart lessons, for review, at most 10 steps and 5 cards each', () {
      for (final name in ['conduction', 'ecg-basics']) {
        final j = _file(name);
        expect((j['year'], j['system'], j['needs_review']), (2, 'cvs', true));
        expect((j['steps'] as List).length, lessThanOrEqualTo(labMaxSteps));
        expect(j['cards'], hasLength(5));
      }
    });

    Map<String, dynamic> step(Map<String, dynamic> j, String id) =>
        ((j['steps'] as List).singleWhere((s) => (s as Map)['id'] == id) as Map).cast<String, dynamic>();

    // (ما يُفسَد، جزء من الرسالة المتوقعة)
    final broken = <String, (void Function(Map<String, dynamic>), String)>{
      'no review flag': ((j) => j['needs_review'] = false, '"needs_review" must be true'),
      'bad id': ((j) => j['id'] = 'Bad Id', 'bad id'),
      'year': ((j) => j['year'] = 9, 'lesson year'),
      'no sources': ((j) => j['sources'] = [], 'needs sources'),
      'http source': ((j) => (j['sources'] as List).first['url'] = 'http://x.org', 'needs an https address'),
      'unknown lesson field': ((j) => j['sorces'] = [], 'unknown field "sorces"'),
      'too many steps': ((j) => (j['steps'] as List).insert(0, {...step(j, 'watch'), 'id': 'extra'}), 'more than 10 steps'),
      'duplicate step': ((j) => step(j, 'pr')['id'] = 'watch', 'duplicate id'),
      'summary not last': ((j) => (j['steps'] as List).removeLast(), 'last step must be the summary'),
      'no challenge': ((j) => (j['steps'] as List).removeWhere((s) => (s as Map)['type'] == 'challenge'), 'needs a challenge'),
      'unknown type': ((j) => step(j, 'watch')['type'] = 'video', 'unknown type "video"'),
      'answer outside the options': ((j) => step(j, 'pr')['answer'] = 3, '"answer" is not one of the options'),
      'two equal options': ((j) => step(j, 'pr')['options'] = ['a', 'a'], 'two options are the same'),
      'unknown target': ((j) => step(j, 'p-wave')['target'] = 'aorta', 'unknown target "aorta"'),
      'unknown mark': ((j) => step(j, 'pr')['mark'] = 'qt', 'unknown mark "qt"'),
      'misspelt field': ((j) => step(j, 'pr')['anwser'] = 1, 'unknown field "anwser"'),
      'missing text': ((j) => step(j, 'pr').remove('why'), 'needs "why"'),
      'empty text': ((j) => step(j, 'pr')['why'] = ' ', 'needs text'),
      'Arabic content': ((j) => step(j, 'pr')['why'] = 'شرح', 'English only'),
      'PR out of range': ((j) => step(j, 'pr')['set'] = {'pr': 32}, 'set.pr'),
      'rate out of range': ((j) => step(j, 'rate')['set'] = {'sa': 5}, 'set.sa'),
      'unknown change': ((j) => step(j, 'rate')['set'] = {'rate': 50}, 'unknown field "rate"'),
      'no beats': ((j) => step(j, 'watch')['beats'] = 0, 'beats'),
      'round answer': ((j) => (step(j, 'challenge')['rounds'] as List).first['answer'] = 7, 'round 1'),
      'tool without label': ((j) => (step(j, 'free')['tools'] as List).first.remove('label'), 'tool 1 label'),
      'duplicate card': ((j) => (j['cards'] as List)[1]['id'] = 'c1', 'card 2: duplicate id'),
      'empty card': ((j) => (j['cards'] as List)[0]['back'] = '', 'card 1 back'),
    };
    for (final e in broken.entries) {
      test('rejects: ${e.key}', () {
        final j = _file('ecg-basics');
        e.value.$1(j);
        expect(validateLabJson(j).join('\n'), contains(e.value.$2));
        expect(() => LabLesson.fromJson(j), throwsFormatException);
      });
    }

    test('nonsense does not throw', () {
      for (final x in [null, [], 'x', <String, dynamic>{}, {'steps': [1], 'cards': [2], 'sources': [3]}]) {
        expect(validateLabJson(x), isNotEmpty);
      }
    });
  });

  test('messages: only from the lab page; whole numbers even as doubles', () {
    final m = parseLabMessage('{"source":"break-it-lab","type":"lab.step","payload":{"id":"pr","index":2,"total":10}}')!;
    expect((m.type, m.id, m.number('index')), ('lab.step', 'pr', 2));
    expect(parseLabMessage({'source': 'break-it-lab', 'type': 'x', 'payload': {'index': 2.0}})!.number('index'), 2);
    expect(parseLabMessage({'source': 'break-it-lab', 'type': 'x'})!.id, isNull);
    for (final bad in [null, 'not json', '{"source":"city-journey","type":"lab.ready"}', '{"source":"break-it-lab"}', 7,
        '{"source":"break-it-lab","type":"x","payload":"${'a' * 13000}"}']) {
      expect(parseLabMessage(bad), isNull);
    }
  });

  test('address: /lab/ on the same server as the station', () {
    expect(labBaseUri(configured: 'https://example.org/station/').toString(), 'https://example.org/lab/');
    expect(labBaseUri(configured: 'https://example.org/station/', engine: LabEngine.heartSounds).toString(),
        'https://example.org/lab-sounds/');
    expect((LabEngine.of(null), LabEngine.of('heart_sounds')), (LabEngine.conduction, LabEngine.heartSounds));
    expect((LabEngine.conduction.webFolder, LabEngine.heartSounds.webFolder), ('break_it_lab', 'heart_sounds_lab'));
  });

  group('review cards', () {
    test('twenty cards, from the existing reveal-the-answer provider', () async {
      final bank = await CardBankLoader(bundle: _DiskBundle()).load();
      final cards = [for (final c in bank.cards) if (c.section == StudySection.lab) c];
      expect({for (final c in cards) c.id}, {
        for (final l in [_conduction, _ecg]) for (var i = 1; i <= 5; i++) 'viva:$l:c$i',
        for (var i = 1; i <= 5; i++) ...['viva:$_sounds:hs-$i', 'viva:$_valve:bv-$i'],
      });
      for (final c in cards) {
        expect(c.source, CardSource.viva);
        expect(c.systems, ['cardiovascular']);
        expect(c.years, {c.lessonId == _valve ? 'y3' : 'y2'}, reason: c.id);
      }
      expect(bank.byId('viva:$_ecg:c1')!.viva!.question.text, 'What does the P wave show?');
    });

    test('they appear only after the lesson is finished, once, and keep their history', () async {
      final prepStore = MemoryPrepProgressStore();
      final services = StudyServices(bundle: _DiskBundle(), store: MemoryStudyStore(), prepStore: prepStore);
      Future<List<String>> labCards() async =>
          [for (final c in (await services.load()).bank.cards) if (c.section == StudySection.lab) c.id];

      expect(await labCards(), isEmpty);
      final p = await prepStore.load();
      p.of(_ecg)
        ..furthest = 9
        ..total = 10
        ..lastStep = 'summary';
      await prepStore.save(p);
      expect(await labCards(), isEmpty, reason: 'started is not finished');

      p.of(_ecg).completed = true;
      await prepStore.save(p);
      final ids = [for (var i = 1; i <= 5; i++) 'viva:$_ecg:c$i'];
      expect(await labCards(), ids);

      final ctx = await services.load();
      ctx.state.record(ctx.bank.byId(ids.first)!, correct: true, now: services.clock());
      await ctx.save();
      await prepStore.save(p); // finished a second time
      final again = await services.load();
      expect(await labCards(), ids, reason: 'no copies');
      expect(again.state.leitner.seen(ids.first), isTrue);
      expect(again.lessonTitle(_ecg), 'Read the line');
      expect(again.isLab(_ecg), isTrue);
      expect(again.plan.newTopic?.lessonId, isNot(_ecg));
    });
  });
}
