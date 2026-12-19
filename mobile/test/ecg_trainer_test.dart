// ECG Trainer: ملفات المحتوى + قراءة JSON + التصحيح + شاشة التمرين (لا شبكة).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/ecg_trainer/ecg_caliper_strip.dart';
import 'package:mobile/ecg_trainer/ecg_calipers.dart';
import 'package:mobile/ecg_trainer/ecg_exercise_screen.dart';
import 'package:mobile/ecg_trainer/ecg_models.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/ecg_trainer/ecg_scoring.dart';
import 'package:mobile/ecg_trainer/ecg_screens.dart';
import 'package:mobile/l10n/app_language.dart';

/// يقرأ ملفات assets الحقيقية من القرص: الاختبار يفحص المحتوى الذي يُشحن مع التطبيق.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

EcgExercise _ex(String id, EcgRhythm r, double hr) => EcgExercise.fromJson({
      'id': id,
      'ecg_id': int.parse(id.split('-').last),
      'rhythm': r.code,
      'hr_true': hr,
      'hr_image': hr + 0.5,
      'rr_cv': r == EcgRhythm.afib ? 0.25 : 0.03,
      'reason_en': 'Reason $id',
      'reason_ar': 'السبب $id',
      'source': 'PTB-XL v1.0.3 lead II',
      'strip': 'strip.webp',
      'stages': ['grid_removed.webp', 'binary.webp', 'cleaned_diff.webp', 'overlay.webp', 'peaks.webp'],
      'stage_captions': {
        'cleaned_diff.webp': {'ar': 'حذف 3004 بكسل', 'en': 'Opening removed 3004 px'},
      },
      'r_peaks_s': [0.5, 1.45, 2.4, 3.35, 4.3],
      'strip_geometry': {
        'px_per_mm': 8.0, 'mm_per_s': 25.0, 'mm_per_mv': 10.0, 't0_px': 41.0,
        'width_px': 2080, 'height_px': 320,
      },
      'image_sizes': {
        'strip.webp': [2080, 320], 'grid_removed.webp': [2080, 320], 'binary.webp': [2080, 320],
        'cleaned_diff.webp': [2080, 320], 'overlay.webp': [1301, 391], 'peaks.webp': [1301, 372],
      },
    });

EcgGuide _guide() =>
    EcgGuide.fromJson(jsonDecode(File(EcgRepository.guideAsset).readAsStringSync()) as Map<String, dynamic>);

void main() {
  setUp(() => appLanguage.value = 'en');

  group('content files', () {
    final raw = jsonDecode(File(EcgRepository.exercisesAsset).readAsStringSync()) as List;
    final exercises = EcgExercise.listFromJson(raw);
    final guide = _guide();

    test('12 exercises, 3 of each rhythm, every image on disk', () {
      expect(exercises, hasLength(12));
      for (final r in EcgRhythm.values) {
        expect(exercises.where((e) => e.rhythm == r), hasLength(3), reason: r.code);
      }
      for (final e in exercises) {
        for (final f in [e.strip, ...e.stages]) {
          expect(File(e.asset(f)).existsSync(), isTrue, reason: e.asset(f));
        }
        expect((e.hrTrue - 60).abs() > 3 && (e.hrTrue - 100).abs() > 3, isTrue, reason: e.id);
        for (final f in e.stages) {
          final c = e.caption(f, guide);
          expect(c, isNotNull, reason: '${e.id} $f: no caption');
          expect(c!.ar.trim(), isNotEmpty);
          expect(c.en.trim(), isNotEmpty);
          expect(e.imageAspects[f], greaterThan(1), reason: '${e.id} $f: no size');
        }
        expect(e.stages, contains('cleaned_diff.webp'));
        expect(e.rPeaksS.length, greaterThanOrEqualTo(2), reason: e.id);
        final rr = [for (var i = 1; i < e.rPeaksS.length; i++) e.rPeaksS[i] - e.rPeaksS[i - 1]];
        final sys = SystemRr.near(e.rPeaksS, 0, 0)!;
        expect(rr.every((x) => x > 0), isTrue);
        expect(sys.medianBpm!, closeTo(e.hrImage, 0.11), reason: '${e.id}: peaks give hr_image');
        expect(e.paper.pxPerMm, 8);
        expect(e.paper.widthPx, 2080);
        expect(e.stageCaptions['cleaned_diff.webp']!.en, contains('px'));
        expect(e.reason.ar.trim(), isNotEmpty);
        expect(e.reason.en.trim(), isNotEmpty);
      }
    });

    test('pubspec lists every exercise folder', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      for (final e in exercises) {
        expect(pubspec, contains('- assets/ecg_trainer/${e.id}/'), reason: e.id);
      }
    });

    test('guide has a caption in both languages for every stage image', () {
      expect(guide.hrHint.ar, contains('300'));
      expect(guide.hrToleranceBpm, 10);
      for (final f in {for (final e in exercises) ...e.stages}) {
        final s = guide.stage(f);
        expect(s, isNotNull, reason: f);
        expect(s!.caption.ar.trim(), isNotEmpty);
        expect(s.caption.en.trim(), isNotEmpty);
      }
      expect(guide.sources, isNotEmpty);
      for (final t in [guide.calipers.help, guide.calipers.together, guide.calipers.compare]) {
        expect(t.ar.trim(), isNotEmpty);
        expect(t.en.trim(), isNotEmpty);
      }
      final raw = jsonDecode(File(EcgRepository.guideAsset).readAsStringSync()) as Map;
      expect((raw['calipers'] as Map)['needs_review'], isTrue);
    });

    test('raw JSON keeps the fields the exporter promises', () {
      for (final m in raw.cast<Map<String, dynamic>>()) {
        for (final k in ['id', 'ecg_id', 'rhythm', 'hr_true', 'hr_image', 'rr_cv', 'reason_en',
          'reason_ar', 'source', 'stages']) {
          expect(m.containsKey(k), isTrue, reason: '${m['id']}: $k');
        }
        expect(m['source'], 'PTB-XL v1.0.3 lead II');
      }
    });
  });

  group('model parsing', () {
    test('reads one exercise', () {
      final e = _ex('ptbxl-00003', EcgRhythm.norm, 63.8);
      expect(e.rhythm, EcgRhythm.norm);
      expect(e.hrTrue, 63.8);
      expect(e.ecgId, 3);
      expect(e.stripAsset, 'assets/ecg_trainer/ptbxl-00003/strip.webp');
      expect(e.stages, hasLength(5));
      expect(e.aspect('strip.webp'), 6.5);
      expect(e.aspect('missing.webp'), EcgExercise.fallbackAspect);
    });

    test('a per-exercise caption wins over the guide, the guide fills the rest', () {
      final e = _ex('ptbxl-00003', EcgRhythm.norm, 63.8);
      final g = _guide();
      expect(e.caption('cleaned_diff.webp', g)!.en, 'Opening removed 3004 px');
      expect(e.caption('grid_removed.webp', g)!.en, g.stage('grid_removed.webp')!.caption.en);
      expect(e.caption('nothing.webp', g), isNull);
    });

    test('integer heart rate in JSON is fine', () {
      final e = EcgExercise.fromJson({
        'id': 'ptbxl-00108', 'ecg_id': 108, 'rhythm': 'STACH', 'hr_true': 120, 'hr_image': 122,
        'rr_cv': 0, 'reason_en': 'x', 'reason_ar': 'س', 'source': 's', 'stages': <String>[],
      });
      expect(e.hrTrue, 120.0);
      expect(e.strip, 'strip.webp');
    });

    test('unknown rhythm and repeated ids are rejected', () {
      expect(() => EcgRhythm.fromCode('VT'), throwsFormatException);
      final one = {
        'id': 'ptbxl-00001', 'ecg_id': 1, 'rhythm': 'NORM', 'hr_true': 70, 'hr_image': 70,
        'rr_cv': 0.02, 'reason_en': 'x', 'reason_ar': 'س', 'source': 's', 'stages': <String>[],
      };
      expect(() => EcgExercise.listFromJson([one, one]), throwsFormatException);
    });

    test('attempt survives a JSON round trip', () {
      const a = EcgAttempt(
          exerciseId: 'ptbxl-00003', hrAnswer: 70, rhythmAnswer: EcgRhythm.sbrad,
          hrCorrect: true, rhythmCorrect: false);
      final b = EcgAttempt.fromJson(jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>);
      expect(b.rhythmAnswer, EcgRhythm.sbrad);
      expect(b.score, 1);
    });
  });

  group('scoring', () {
    const s = EcgScoring();

    test('heart rate: ±10 bpm, the boundary itself counts', () {
      expect(s.hrCorrect(73.8, 63.8), isTrue);
      expect(s.hrCorrect(53.8, 63.8), isTrue);
      expect(s.hrCorrect(73.9, 63.8), isFalse);
      expect(s.hrCorrect(53.7, 63.8), isFalse);
      expect(s.hrCorrect(130, 120), isTrue);
      expect(s.hrCorrect(110, 120), isTrue);
      expect(s.hrCorrect(131, 120), isFalse);
      expect(s.hrCorrect(64, 63.8), isTrue);
    });

    test('rhythm must match exactly', () {
      expect(s.rhythmCorrect(EcgRhythm.afib, EcgRhythm.afib), isTrue);
      expect(s.rhythmCorrect(EcgRhythm.norm, EcgRhythm.sbrad), isFalse);
    });

    test('grade gives one point each', () {
      final e = _ex('ptbxl-00002', EcgRhythm.sbrad, 45.8);
      expect(s.grade(e, 50, EcgRhythm.sbrad).score, 2);
      expect(s.grade(e, 60, EcgRhythm.sbrad).score, 1); // 14.2 off
      expect(s.grade(e, 50, EcgRhythm.norm).score, 1);
      expect(s.grade(e, 75, EcgRhythm.norm).score, 0);
    });

    test('heart-rate input: Arabic digits and comma accepted, nonsense rejected', () {
      expect(EcgScoring.parseHeartRate('75'), 75);
      expect(EcgScoring.parseHeartRate(' ٧٥ '), 75);
      expect(EcgScoring.parseHeartRate('۶۰'), 60);
      expect(EcgScoring.parseHeartRate('72,5'), 72.5);
      expect(EcgScoring.parseHeartRate('٧٢٫٥'), 72.5);
      for (final bad in ['', 'abc', '-5', '0', '500', '7 5']) {
        expect(EcgScoring.parseHeartRate(bad), isNull, reason: bad);
      }
    });

    test('summary: score, accuracy per rhythm, wrong ones', () {
      final ex = [
        _ex('ptbxl-00003', EcgRhythm.norm, 63.8),
        _ex('ptbxl-00002', EcgRhythm.sbrad, 45.8),
        _ex('ptbxl-00282', EcgRhythm.afib, 77.9),
        _ex('ptbxl-00330', EcgRhythm.afib, 65.9),
      ];
      final attempts = {
        'ptbxl-00003': s.grade(ex[0], 64, EcgRhythm.norm), // 2
        'ptbxl-00282': s.grade(ex[2], 78, EcgRhythm.norm), // 1
        'ptbxl-00330': s.grade(ex[3], 100, EcgRhythm.afib), // 1
      };
      final sum = EcgSummary.of(ex, attempts);
      expect(sum.done, 3);
      expect(sum.allDone, isFalse);
      expect(sum.score, 4);
      expect(sum.maxScore, 8);
      expect(sum.byRhythm[EcgRhythm.norm]!.rhythmAccuracy, 1.0);
      expect(sum.byRhythm[EcgRhythm.sbrad]!.rhythmAccuracy, isNull);
      final af = sum.byRhythm[EcgRhythm.afib]!;
      expect([af.total, af.attempted, af.rhythmCorrect, af.hrCorrect], [2, 2, 1, 1]);
      expect(sum.wrong.map((e) => e.id), ['ptbxl-00282', 'ptbxl-00330']);
    });
  });

  group('calipers (pure Dart)', () {
    const paper = EcgPaper(t0Px: 41);

    test('px → mm → s → bpm on standard paper', () {
      expect(paper.mm(200), 25);
      expect(paper.seconds(200), 1.0);
      expect(bpmFromRr(paper.seconds(200)), 60);
      final r = CaliperReading.between(400, 240, paper); // order does not matter
      expect([r.imagePx, r.mm, r.smallBoxes, r.bigBoxes, r.seconds], [160, 20, 20, 4, 0.8]);
      expect(r.bpm, closeTo(75, 1e-9)); // = 300 ÷ 4 large squares
      final one = CaliperReading.between(0, 40, paper);
      expect([one.bigBoxes, one.smallBoxes, one.seconds], [1, 5, 0.2]);
      expect(one.bpm, closeTo(300, 1e-9));
      expect(paper.millivolts(80), 1.0);
    });

    test('screen ↔ image pixels and time ↔ column', () {
      expect(paper.imagePx(71, 568), closeTo(260, 1e-9));
      expect(paper.shownX(260, 568), closeTo(71, 1e-9));
      expect(paper.xForTime(1.0), 241);
      expect(paper.timeForX(241), 1.0);
      expect(paper.clampX(-5), 0);
      expect(paper.clampX(3000), 2080);
    });

    test('heart rate only in the plausible range', () {
      expect(bpmFromRr(0), isNull);
      expect(bpmFromRr(-1), isNull);
      expect(bpmFromRr(0.1), isNull); // 600 bpm
      expect(bpmFromRr(4), isNull); // 15 bpm
      expect(bpmFromRr(0.8), 75);
    });

    test('system RR: nearest two peaks, and the median', () {
      final peaks = [0.5, 1.3, 2.1, 3.0];
      final s = SystemRr.near(peaks, 0.55, 1.25)!;
      expect([s.peakA, s.peakB], [0.5, 1.3]);
      expect(s.rr, closeTo(0.8, 1e-9));
      expect(s.medianRr, closeTo(0.8, 1e-9));
      final same = SystemRr.near(peaks, 1.28, 1.36)!; // both lines on one peak: take a neighbour
      expect(same.peakB - same.peakA, greaterThan(0));
      final last = SystemRr.near(peaks, 2.9, 3.2)!;
      expect([last.peakA, last.peakB], [2.1, 3.0]);
      expect(SystemRr.near([1.0], 0, 2), isNull);
    });

    test('geometry from JSON, defaults when missing', () {
      final p = EcgPaper.fromJson({'px_per_mm': 8, 't0_px': 39.0});
      expect([p.pxPerMm, p.mmPerS, p.t0Px, p.widthPx], [8, 25, 39, 2080]);
      expect(EcgPaper.fromJson(null).t0Px, 40);
      final e = _ex('ptbxl-00003', EcgRhythm.norm, 63.8);
      expect(e.rPeaksS, [0.5, 1.45, 2.4, 3.35, 4.3]);
      expect(e.paper.t0Px, 41);
    });
  });

  group('screens', () {
    Future<void> pump(WidgetTester tester, Widget home, {Size size = const Size(600, 3000)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(DefaultAssetBundle(
        bundle: _DiskBundle(),
        child: MaterialApp(key: UniqueKey(), home: home),
      ));
      await tester.pumpAndSettle();
    }

    EcgSession session(EcgProgressStore store) => EcgSession([
          _ex('ptbxl-00003', EcgRhythm.norm, 63.8),
          _ex('ptbxl-00282', EcgRhythm.afib, 77.9),
        ], _guide(), store, {});

    testWidgets('exercise: hint, validation, check, feedback, saved, stages, next', (tester) async {
      final store = MemoryEcgProgressStore();
      final s = session(store);
      await pump(tester, EcgExerciseScreen(session: s, index: 0));
      expect(find.text('Exercise 1 of 2'), findsOneWidget);
      expect(find.byKey(const ValueKey('ecg-strip-ptbxl-00003')), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ecg-hint')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ecg-hint-text')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ecg-check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ecg-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('ecg-feedback')), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('ecg-hr-input')), '72');
      await tester.tap(find.byKey(const ValueKey('ecg-rhythm-SBRAD')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ecg-check')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('ecg-feedback')), findsOneWidget);
      expect(find.text('Result: 1 of 2'), findsOneWidget);
      expect(find.textContaining('correct: 63.8 bpm'), findsOneWidget);
      expect(find.textContaining('Answered: Slow (Sinus brady)'), findsOneWidget);
      expect(find.text('Reason ptbxl-00003'), findsOneWidget);
      final saved = (await store.load())['ptbxl-00003']!;
      expect([saved.hrCorrect, saved.rhythmCorrect], [true, false]);
      expect(s.attempts.keys, ['ptbxl-00003']);

      await tester.tap(find.byKey(const ValueKey('ecg-stages')));
      await tester.pumpAndSettle();
      expect(find.text('1 / 5'), findsOneWidget);
      expect(find.text(_guide().stage('grid_removed.webp')!.caption.en), findsOneWidget);
      for (var i = 1; i < 3; i++) {
        await tester.tap(find.byKey(const ValueKey('ecg-stage-next')));
        await tester.pumpAndSettle();
      }
      expect(find.text('3 / 5'), findsOneWidget);
      expect(find.text('Opening removed 3004 px'), findsOneWidget); // the exercise's own caption
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('ecg-next')));
      await tester.pumpAndSettle();
      expect(find.text('Exercise 2 of 2'), findsOneWidget);
      expect(find.byKey(const ValueKey('ecg-feedback')), findsNothing);
      expect(find.byKey(const ValueKey('ecg-strip-ptbxl-00282')), findsOneWidget);
    });

    testWidgets('exercise in Arabic, landscape: steps side by side, RTL', (tester) async {
      appLanguage.value = 'ar';
      await pump(tester, EcgExerciseScreen(session: session(MemoryEcgProgressStore()), index: 0),
          size: const Size(1000, 1600));
      expect(find.text('الخطوة 1: معدل القلب'), findsOneWidget);
      expect(find.text('رجفان أذيني (AF)'), findsOneWidget);
      final step1 = tester.getTopLeft(find.text('الخطوة 1: معدل القلب'));
      final step2 = tester.getTopLeft(find.text('الخطوة 2: النظم'));
      expect(step1.dy, step2.dy); // جنبًا إلى جنب
      expect(step1.dx, greaterThan(step2.dx)); // RTL: الخطوة الأولى على اليمين
    });

    testWidgets('calipers: drag, drag while zoomed, move together, compare after checking',
        (tester) async {
      final s = session(MemoryEcgProgressStore());
      await pump(tester, EcgExerciseScreen(session: s, index: 0)); // 600 wide: strip 568
      EcgCaliperStripState strip() => tester.state<EcgCaliperStripState>(find.byType(EcgCaliperStrip));
      String tile(String k) => tester
          .widgetList<Text>(find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(Text)))
          .first
          .data!;
      final paper = s.exercises.first.paper;
      final shownWidth = tester.getSize(find.byType(InteractiveViewer)).width;
      expect(shownWidth, 568);

      expect(find.byKey(const ValueKey('ecg-caliper-a')), findsNothing); // optional: off at first
      await tester.tap(find.byKey(const ValueKey('ecg-calipers-toggle')));
      await tester.pumpAndSettle();
      expect(strip().positions, (241.0, 401.0)); // t0 + 1 s, then 0.8 s wide
      expect([tile('ecg-readout-big'), tile('ecg-readout-small'), tile('ecg-readout-s'), tile('ecg-readout-bpm')],
          ['4.0', '20.0', '0.80', '75']);

      // drag the second line 71 px on screen = 260 image px = 32.5 mm = 1.3 s
      await tester.drag(find.byKey(const ValueKey('ecg-caliper-b')), const Offset(71, 0));
      await tester.pumpAndSettle();
      expect(strip().positions.$2, closeTo(661, 0.01));
      expect(tile('ecg-readout-s'), '2.10');
      expect(tile('ecg-readout-bpm'), '29');

      // zoomed in 2x: the same finger movement is half as many image pixels
      final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      viewer.transformationController!.value = Matrix4.diagonal3Values(2, 2, 1);
      await tester.pumpAndSettle();
      // the strip is twice as tall now, so touch the visible top part of the handle
      final grab = Offset(tester.getCenter(find.byKey(const ValueKey('ecg-caliper-a'))).dx,
          tester.getTopLeft(find.byType(InteractiveViewer)).dy + 10);
      expect(grab.dx, closeTo(tester.getTopLeft(find.byType(InteractiveViewer)).dx + 2 * 241 * 568 / 2080, 0.01));
      await tester.dragFrom(grab, const Offset(71, 0));
      await tester.pumpAndSettle();
      expect(strip().positions.$1, closeTo(241 + 130, 0.01));
      viewer.transformationController!.value = Matrix4.identity();
      await tester.pumpAndSettle();

      // move together: the width stays, both lines move
      await tester.tap(find.byKey(const ValueKey('ecg-calipers-together')));
      await tester.pumpAndSettle();
      final before = strip().positions;
      await tester.drag(find.byKey(const ValueKey('ecg-caliper-b')), const Offset(-71, 0));
      await tester.pumpAndSettle();
      final after = strip().positions;
      expect(after.$1, closeTo(before.$1 - 260, 0.01));
      expect(after.$2 - after.$1, closeTo(before.$2 - before.$1, 0.01));

      // compare is closed before the answer is checked (it would give the rate away)
      await tester.tap(find.byKey(const ValueKey('ecg-calipers-compare')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ecg-system-peak-0')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('ecg-hr-input')), '64');
      await tester.tap(find.byKey(const ValueKey('ecg-rhythm-NORM')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ecg-check')));
      await tester.pumpAndSettle();
      expect(find.text('Result: 2 of 2'), findsOneWidget); // scoring unchanged by the calipers
      await tester.tap(find.byKey(const ValueKey('ecg-calipers-compare')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ecg-system-rr')), findsOneWidget);
      expect(find.textContaining('System median RR: 0.95 s → 63 bpm'), findsOneWidget);
      for (var i = 0; i < 5; i++) {
        final mark = tester.getCenter(find.byKey(ValueKey('ecg-system-peak-$i')));
        final left = tester.getTopLeft(find.byType(InteractiveViewer)).dx;
        final want = left + paper.shownX(paper.xForTime(s.exercises.first.rPeaksS[i]), shownWidth);
        expect(mark.dx, closeTo(want, 0.01), reason: 'peak $i drawn at its time');
      }
    });

    for (final size in const [Size(915, 412), Size(412, 915), Size(1600, 900)]) {
      testWidgets('stage viewer at $size: header on screen, image centred and full width, '
          'caption under it', (tester) async {
        final e = _ex('ptbxl-00003', EcgRhythm.norm, 63.8);
        await pump(tester, EcgStageViewerScreen(exercise: e, guide: _guide()), size: size);
        expect(find.byType(AppBar), findsOneWidget);
        expect(tester.getTopLeft(find.text('How the system read it')).dy, greaterThanOrEqualTo(0));
        for (var i = 0; i < e.stages.length; i++) {
          final img = tester.getRect(find.byKey(ValueKey('ecg-stage-image-$i')));
          final cap = tester.getRect(find.byKey(ValueKey('ecg-stage-caption-$i')));
          final page = tester.getRect(find.byKey(ValueKey('ecg-stage-page-$i')));
          expect((img.center.dx - page.center.dx).abs(), lessThan(1), reason: 'stage $i centred');
          expect(img.width / img.height, closeTo(e.aspect(e.stages[i]), 0.05), reason: 'no empty band');
          if (size.width < size.height) expect(img.width, closeTo(page.width - 32, 1)); // portrait: full width
          expect(cap.top, greaterThan(img.bottom), reason: 'caption under the image');
          expect(cap.bottom, lessThanOrEqualTo(size.height), reason: 'stage $i caption on screen');
          if (i < e.stages.length - 1) {
            await tester.tap(find.byKey(const ValueKey('ecg-stage-next')));
            await tester.pumpAndSettle();
          }
        }
      });
    }

    testWidgets('list shows progress from storage, hub opens ECG (ABG card is open too)', (tester) async {
      final ex = EcgExercise.listFromJson(
          jsonDecode(File(EcgRepository.exercisesAsset).readAsStringSync()));
      final store = MemoryEcgProgressStore({
        ex[0].id: const EcgScoring().grade(ex[0], ex[0].hrTrue, ex[0].rhythm),
      });
      await pump(tester, InterpretationHubScreen(repository: EcgRepository(bundle: _DiskBundle()), store: store));
      expect(find.byIcon(Icons.lock_outline), findsNothing); // ABG مفتوح الآن (abg_trainer_test يفتحه)
      await tester.tap(find.byKey(const ValueKey('interp-ecg')));
      await tester.pumpAndSettle();
      expect(find.text('Done: 1 of 12'), findsOneWidget);
      expect(find.text('Score 2 of 2'), findsOneWidget);
      expect(find.text('Not done yet'), findsNWidgets(11));

      await tester.tap(find.byKey(const ValueKey('ecg-summary')));
      await tester.pumpAndSettle();
      expect(find.text('Score: 2 of 24'), findsOneWidget);
      expect(find.text('No mistakes in the exercises done.'), findsOneWidget);
    });
  });
}
