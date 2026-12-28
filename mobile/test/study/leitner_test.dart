// جدول انتقالات Leitner، الأيام حول منتصف الليل، ووضع موعد الامتحان.
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/study/leitner.dart';

void main() {
  const l = Leitner();
  const today = 20000;

  group('transition table', () {
    final table = <(int?, bool, int, int)>[
      // (prev box, correct, new box, gap days)
      (null, true, 2, 2),
      (null, false, 1, 1),
      (1, true, 2, 2),
      (2, true, 3, 4),
      (3, true, 4, 8),
      (4, true, 5, 16),
      (5, true, 5, 16),
      (1, false, 1, 1),
      (3, false, 1, 1),
      (5, false, 1, 1),
    ];
    for (final (prev, correct, box, gap) in table) {
      test('box $prev ${correct ? 'right' : 'wrong'} -> box $box due +$gap', () {
        final e = l.review(prev == null ? null : LeitnerEntry(prev, today - 3), correct: correct, today: today);
        expect(e, LeitnerEntry(box, today + gap));
      });
    }

    test('gap cap (exam mode) never below one day', () {
      expect(l.review(const LeitnerEntry(4, today), correct: true, today: today, maxGap: 3),
          const LeitnerEntry(5, today + 3));
      expect(l.review(const LeitnerEntry(4, today), correct: true, today: today, maxGap: 0),
          const LeitnerEntry(5, today + 1));
      expect(l.review(null, correct: false, today: today, maxGap: 10), const LeitnerEntry(1, today + 1));
    });
  });

  group('calendar days around midnight', () {
    test('same local day from 00:00:00 to 23:59:59.999', () {
      expect(studyDay(DateTime(2026, 12, 28, 0, 0, 0)), studyDay(DateTime(2026, 12, 28, 23, 59, 59, 999)));
    });

    test('23:59:59 and 00:00:00 are consecutive days', () {
      expect(studyDay(DateTime(2026, 12, 29)) - studyDay(DateTime(2026, 12, 28, 23, 59, 59)), 1);
      expect(studyDay(DateTime(2027, 1, 1)) - studyDay(DateTime(2026, 12, 31, 23, 59)), 1);
      expect(studyDay(DateTime(2028, 3, 1)) - studyDay(DateTime(2028, 2, 28)), 2); // leap year
    });

    test('daylight-saving change days still count as one day', () {
      // Asia/Hebron moves the clock in late March and late October; days come from the calendar only.
      expect(studyDay(DateTime(2026, 3, 28)) - studyDay(DateTime(2026, 3, 27)), 1);
      expect(studyDay(DateTime(2026, 10, 31)) - studyDay(DateTime(2026, 10, 30)), 1);
      expect(studyDay(DateTime(2026, 3, 28, 0, 30)), studyDay(DateTime(2026, 3, 28, 23, 30)));
    });

    test('a card missed at 23:59 is due right after midnight, not before', () {
      final evening = studyDay(DateTime(2026, 12, 28, 23, 59));
      final e = l.review(null, correct: false, today: evening);
      expect(e.isDue(studyDay(DateTime(2026, 12, 28, 23, 59, 59))), isFalse);
      expect(e.isDue(studyDay(DateTime(2026, 12, 29, 0, 1))), isTrue);
    });

    test('ISO day round trip and bad dates', () {
      final d = studyDay(DateTime(2026, 12, 28, 13));
      expect(studyDayIso(d), '2026-12-28');
      expect(parseStudyDay('2026-12-28'), d);
      expect(parseStudyDay('2026-02-30'), isNull);
      expect(parseStudyDay('28/12/2026'), isNull);
      expect(parseStudyDay(null), isNull);
    });
  });

  group('state json', () {
    test('round trip, broken entries skipped', () {
      final s = LeitnerState({'a': const LeitnerEntry(3, today), 'b': const LeitnerEntry(1, today + 1)});
      final back = LeitnerState.fromJson(s.toJson());
      expect(back.entries, s.entries);
      final broken = LeitnerState.fromJson({
        'ok': [2, '2026-12-28'],
        'box0': [0, '2026-12-28'],
        'box6': [6, '2026-12-28'],
        'baddate': [2, 'x'],
        'short': [2],
      });
      expect(broken.entries.keys, ['ok']);
    });
  });

  group('exam mode', () {
    test('off when no date or the date has passed', () {
      expect(ExamMode.of(null, today), isNull);
      expect(ExamMode.of(today - 1, today), isNull);
      expect(ExamMode.of(today, today)!.daysLeft, 0);
    });

    test('gap cap = max(1, days_left / 2)', () {
      expect(const ExamMode(10).gapCap, 5);
      expect(const ExamMode(3).gapCap, 1);
      expect(const ExamMode(1).gapCap, 1);
    });

    test('new per day = ceil(unseen / max(1, days_left - 2)); none in the last 2 days', () {
      expect(const ExamMode(10).newPerDay(80), 10);
      expect(const ExamMode(10).newPerDay(81), 11);
      expect(const ExamMode(3).newPerDay(5), 5);
      expect(const ExamMode(2).newPerDay(50), 0);
      expect(const ExamMode(0).newPerDay(50), 0);
      expect(const ExamMode(2).finalDays, isTrue);
      expect(const ExamMode(3).finalDays, isFalse);
    });
  });
}
