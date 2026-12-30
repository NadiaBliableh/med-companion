// شاشات خطة الدراسة: RTL بالعربية، الكتل الثلاث، المجال الضعيف من الخادم (بلا مفتاح الحالة)،
// جولة اختبار كاملة تحفظ الصناديق وترسل النشاط، وعدم الاتصال.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/study/leitner.dart';
import 'package:mobile/study/local_weak_areas.dart';
import 'package:mobile/study/study_screens.dart';
import 'package:mobile/study/study_store.dart';

/// ملفات assets الحقيقية من القرص، بقراءة وفكّ ترميز متزامنين (ساعة الاختبار الوهمية).
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());

  @override
  Future<String> loadString(String key, {bool cache = true}) async => File(key).readAsStringSync();
}

final DateTime _now = DateTime(2026, 12, 28, 10);

const _rows = [
  {
    'source': 'osce_rubric',
    'session_id': 11,
    'case_key': 'abu_ahmad_stemi',
    'prep_lesson_id': 'im.cvs.chest-pain',
    'specialty': 'Cardiology',
    'section': 'history',
    'key': 'h_onset',
    'label': 'Asks about the onset of the pain',
    'critical': false,
    'flagged': false,
    'occurred_at': '2026-12-27T09:00:00Z',
  },
  {
    'source': 'osce_rubric',
    'session_id': 11,
    'case_key': 'abu_ahmad_stemi',
    'prep_lesson_id': 'im.cvs.chest-pain',
    'specialty': 'Cardiology',
    'section': 'history',
    'key': 'h_radiation',
    'label': 'Asks about radiation',
    'critical': true,
    'flagged': false,
    'occurred_at': '2026-12-27T09:00:00Z',
  },
];

class _Harness {
  _Harness({bool offline = false, StudyState? initial}) {
    store = MemoryStudyStore(initial);
    services = StudyServices(
      bundle: _DiskBundle(),
      store: store,
      prepStore: MemoryPrepProgressStore(),
      ecgStore: MemoryEcgProgressStore(),
      abgStore: MemoryAbgProgressStore(),
      clock: () => _now,
      fetchWeak: (days) async {
        fetches++;
        if (offline) throw const SocketException('offline');
        return _rows;
      },
      recordActivity: (kind, ref) => activities.add('$kind|$ref'),
    );
  }

  late final MemoryStudyStore store;
  late final StudyServices services;
  final activities = <String>[];
  var fetches = 0;
}

Finder _prefix(String p) =>
    find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith(p));

Future<void> _pumpPlan(WidgetTester tester, _Harness h) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: StudyPlanScreen(services: h.services)));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => appLanguage.value = 'en');
  tearDown(() => appLanguage.value = 'en');

  testWidgets('RTL smoke: Arabic plan screen lays out right-to-left without errors', (tester) async {
    appLanguage.value = 'ar';
    final h = _Harness();
    await _pumpPlan(tester, h);
    expect(tester.takeException(), isNull);
    final dir = tester.widget<Directionality>(
        find.ancestor(of: find.byKey(const ValueKey('study-plan-list')), matching: find.byType(Directionality)).first);
    expect(dir.textDirection, TextDirection.rtl);
    expect(find.text('خطة الدراسة'), findsOneWidget);
    expect(find.text('مراجعات مستحقة'), findsOneWidget);
    expect(find.text('مجال للتقوية'), findsOneWidget);
    expect(find.text('موضوع جديد'), findsOneWidget);
    // content from the case file / lessons stays English and left-to-right inside the Arabic screen
    await tester.tap(find.byKey(const ValueKey('study-weak-why')));
    await tester.pumpAndSettle();
    final label = tester.widget<Text>(find.text('Asks about the onset of the pain'));
    expect(label.textDirection, TextDirection.ltr);
    // the new topic is the first unseen card in curriculum order: since the Year 1 anatomy lessons
    // were linked, that is the first of them (before, it was the Year 2 "patient first" lesson, and
    // before that the ECG trainer). A lesson title is content, so it stays English and left-to-right,
    // like the label above.
    final newTitle = tester.widget<Text>(find.byKey(const ValueKey('study-new-title')));
    expect(newTitle.data, 'Where is it?');
    expect(newTitle.textDirection, TextDirection.ltr);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('study-settings')), 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('Arabic UI text uses nouns, not gendered imperatives', () {
    // the forms a male-only or female-only imperative would take in these screens
    const imperatives = [
      'ابدأ', 'ابدئي', 'راجع ', 'راجعي', 'اختر', 'اختاري', 'اضغط', 'اضغطي', 'تدرّب ', 'تدربي', 'تدرّبي',
      'أجب', 'أجيبي', 'افتح', 'افتحي', 'حدّد ', 'حددي', 'أعد ', 'أعيدي',
    ];
    for (final f in Directory('lib/study').listSync().whereType<File>()) {
      final src = f.readAsStringSync();
      for (final m in RegExp(r"tr\('([^']*)'").allMatches(src)) {
        for (final w in imperatives) {
          expect(m[1]!.contains(w), isFalse, reason: '${f.path}: "${m[1]}" has "$w"');
        }
      }
    }
  });

  testWidgets('weak area from the server: label, evidence, links; no case key shown', (tester) async {
    final h = _Harness();
    await _pumpPlan(tester, h);
    expect(h.fetches, 1);
    expect(find.byKey(const ValueKey('study-weak-title')), findsOneWidget);
    expect(find.text('Cardiovascular · History'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('study-weak-why')));
    await tester.pumpAndSettle();
    expect(find.text('Asks about the onset of the pain'), findsOneWidget);
    expect(find.text('Missed critical item in an OSCE station'), findsOneWidget);
    expect(find.byKey(const ValueKey('study-weak-start')), findsOneWidget);
    expect(find.byKey(const ValueKey('study-weak-lesson')), findsOneWidget);
    expect(find.textContaining('abu_ahmad_stemi'), findsNothing);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('study-osce-status')), 300);
    expect(find.text('OSCE station results are up to date.'), findsOneWidget);
    final saved = await h.store.load();
    expect(saved.weakRows, hasLength(2)); // cached for offline
    expect(saved.imported, isTrue);
  });

  testWidgets('offline: the cached weak areas are used', (tester) async {
    final cached = StudyState(salt: 5)
      ..weakRows = [for (final r in _rows) WeakServerRow.fromJson(r)!]
      ..weakFetchedAt = DateTime.utc(2026, 12, 26, 8);
    final h = _Harness(offline: true, initial: cached);
    await _pumpPlan(tester, h);
    expect(find.text('Cardiovascular · History'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('study-osce-status')), 300);
    expect(find.textContaining('from the last connection (2026-12-26)'), findsOneWidget);
  });

  testWidgets('a full quiz round saves boxes, reports streak activity and offers "Retry missed"', (tester) async {
    final h = _Harness();
    await _pumpPlan(tester, h);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('study-length-5')), 300);
    await tester.ensureVisible(find.byKey(const ValueKey('study-length-5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('study-length-5')));
    await tester.pumpAndSettle();
    expect((await h.store.load()).length, 5);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('study-start')), -300);
    await tester.ensureVisible(find.byKey(const ValueKey('study-start')));
    await tester.pumpAndSettle();
    expect(find.text("Start today's review (5 cards)"), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('study-start')));
    await tester.pumpAndSettle();

    var wrongGiven = false;
    for (var i = 0; i < 5; i++) {
      expect(find.text('${i + 1} / 5'), findsOneWidget);
      if (find.byKey(const ValueKey('viva-reveal')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const ValueKey('viva-reveal')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const ValueKey('viva-rate-missed')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('viva-rate-missed')));
        wrongGiven = true;
      } else {
        // first option: right or wrong, either is fine for the flow
        // an answer option only: the ECG strip, its reason and the ABG table share the prefixes but answer nothing
        const notOptions = {'study-ecg-strip', 'study-ecg-reason', 'study-abg-values'};
        final option = find.byWidgetPredicate((w) {
          final k = w.key;
          if (k is! ValueKey<String> || notOptions.contains(k.value)) return false;
          return ['study-mcq-', 'study-ecg-', 'study-abg-', 'study-spot-'].any(k.value.startsWith);
        });
        expect(option, findsWidgets);
        await tester.ensureVisible(option.first);
        await tester.pumpAndSettle();
        await tester.tap(option.first);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // the quiz is a lazy ListView: under a long card the button is not built yet, so scroll to it
      final next = find.byKey(const ValueKey('study-next'));
      await tester.scrollUntilVisible(next, 200, scrollable: find.descendant(of: find.byKey(ValueKey('study-quiz-$i')), matching: find.byType(Scrollable)).first);
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const ValueKey('study-result')), findsOneWidget);
    expect(find.byKey(const ValueKey('study-score')), findsOneWidget);

    final saved = await h.store.load();
    expect(saved.log, hasLength(5));
    expect(saved.leitner.entries.length, greaterThanOrEqualTo(5));
    expect(h.activities, isNotEmpty);
    for (final a in h.activities) {
      expect(a, matches(RegExp(r'^(osce_prep_activity|ecg_exercise|abg_case)\|[A-Za-z0-9._:\-]{1,120}$')));
    }
    expect(h.activities.map((a) => a.split('|').first).toSet().length, h.activities.length); // one per kind

    final missed = saved.log.where((r) => !r.correct).length;
    if (wrongGiven || missed > 0) {
      await tester.scrollUntilVisible(find.byKey(const ValueKey('study-retry')), 300);
      await tester.ensureVisible(find.byKey(const ValueKey('study-retry')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('study-retry')));
      await tester.pumpAndSettle();
      expect(find.text('Retry missed'), findsWidgets);
      expect(find.text('1 / $missed'), findsOneWidget);
    }
  });

  testWidgets('exam date in the last two days shows the reviews-only note', (tester) async {
    final h = _Harness(initial: StudyState(salt: 1, examDay: studyDay(DateTime(2026, 12, 29))));
    await _pumpPlan(tester, h);
    expect(find.byKey(const ValueKey('study-final-days')), findsOneWidget);
    expect(find.text('Days to the exam: 1'), findsOneWidget);
    expect(find.text('No new topics in the last two days.'), findsOneWidget);
  });

  testWidgets('Learn entry card shows the due count from the device', (tester) async {
    final h = _Harness();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StudyPlanEntryCard(services: h.services))));
    await tester.pumpAndSettle();
    expect(find.text("Today's review"), findsOneWidget);
    expect(find.text('Due cards: 0'), findsOneWidget);
    expect(h.fetches, 0); // no network from the Learn home
  });

  for (final lang in ['en', 'ar']) {
    testWidgets('every card type renders and answers ($lang)', (tester) async {
      appLanguage.value = lang;
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      final h = _Harness();
      final ctx = await h.services.load();
      final ids = ['abg:MIX_HAG_RA:L3', 'ecg:ptbxl-00003', 'viva:im.cvs.chest-pain:e1', 'prep:im.cvs.chest-pain:q1'];
      final cards = [for (final id in ids) ctx.bank.byId(id)!];
      await tester.pumpWidget(MaterialApp(home: StudyQuizScreen(context: ctx, cards: cards, seed: 3)));
      await tester.pumpAndSettle();

      Future<void> tapKey(Finder f) async {
        // the list builds lazily: long Arabic options can push a button out of the built area
        await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      // ABG: values table + 4 final options, reasons after the answer
      expect(find.byKey(const ValueKey('study-abg-values')), findsOneWidget);
      expect(_prefix('study-abg-'), findsNWidgets(5)); // table + 4 options
      expect(find.text('pH'), findsOneWidget);
      await tapKey(_prefix('study-abg-').at(1));
      expect(find.byKey(const ValueKey('study-verdict')), findsOneWidget);
      await tapKey(find.byKey(const ValueKey('study-next')));

      // ECG: strip + 4 rhythms, reason after the answer
      expect(find.byKey(const ValueKey('study-ecg-strip')), findsOneWidget);
      expect(_prefix('study-ecg-'), findsNWidgets(5)); // strip + 4 options
      await tapKey(find.byKey(const ValueKey('study-ecg-NORM')));
      expect(find.byKey(const ValueKey('study-ecg-reason')), findsOneWidget);
      await tapKey(find.byKey(const ValueKey('study-next')));

      // viva: reveal then self-rate
      await tapKey(find.byKey(const ValueKey('viva-reveal')));
      expect(find.byKey(const ValueKey('viva-answer')), findsOneWidget);
      await tapKey(find.byKey(const ValueKey('viva-rate-knew')));
      await tapKey(find.byKey(const ValueKey('study-next')));

      // MCQ (prep widget): explanation after the answer
      await tapKey(find.byKey(const ValueKey('study-mcq-0')));
      expect(find.byKey(const ValueKey('study-mcq-explanation')), findsOneWidget);
      await tapKey(find.byKey(const ValueKey('study-next')));

      expect(find.byKey(const ValueKey('study-result')), findsOneWidget);
      expect(tester.takeException(), isNull);
      final saved = await h.store.load();
      expect([for (final r in saved.log) r.cardId], ids);
      expect(saved.log[2].correct, isTrue); // "I knew it"
      expect(h.activities.map((a) => a.split('|').first).toSet(),
          {'abg_case', 'ecg_exercise', 'osce_prep_activity'});
      expect(h.activities, contains('osce_prep_activity|im.cvs.chest-pain:study'));
      expect(h.activities, contains('ecg_exercise|ptbxl-00003'));
    });
  }
}
