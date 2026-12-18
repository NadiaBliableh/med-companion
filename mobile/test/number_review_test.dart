import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/learn/simulations/number_review.dart';

void main() {
  test('every number group without a source is marked needs_review', () {
    final ids = <String>{};
    for (final r in cardioNumberReviews) {
      expect(ids.add(r.id), isTrue, reason: 'duplicate id ${r.id}');
      expect(r.where, isNotEmpty);
      expect(r.values, isNotEmpty);
      if (!r.needsReview) {
        expect(r.source, isNot(contains('no source')), reason: r.id);
      }
    }
  });

  test('needs_review comments in the lesson code point to known entries', () {
    final known = cardioNumberReviews.map((r) => r.id).toSet();
    final used = <String>{};
    final pattern = RegExp(r'// needs_review: ([a-z_, ]+) \(see simulations/number_review\.dart\)');
    for (final file in Directory('lib/learn').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      for (final m in pattern.allMatches(file.readAsStringSync())) {
        for (final id in m.group(1)!.split(',')) {
          final key = id.trim();
          expect(known, contains(key), reason: '${file.path}: $key');
          used.add(key);
        }
      }
    }
    // كل مدخل في السجل مذكور بتعليق بجانب أرقامه في الكود.
    expect(used, containsAll(known));
  });
}
