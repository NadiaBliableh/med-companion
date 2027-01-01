// I-302, I-312, I-736 (وI-733): الأسهم في العربية.
// أيقونات الأسهم في Material تنعكس وحدها في RTL (matchTextDirection)، فاختيار الأيقونة حسب اللغة
// يعكسها مرتين ويجعلها تشير إلى الداخل. والسهم المكتوب داخل نص عربي يجب أن يكون ←.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/l10n/app_language.dart';

void main() {
  tearDown(() => appLanguage.value = 'en');

  test('text arrow follows the reading direction', () {
    appLanguage.value = 'en';
    expect(flowArrow, '→');
    appLanguage.value = 'ar';
    expect(flowArrow, '←');
  });

  test('route lines of the valve and blood-flow lessons use the direction-aware arrow', () {
    final valve = File('lib/learn/valve_lesson_lab.dart').readAsStringSync();
    final flow = File('lib/learn/circulation_lesson_lab.dart').readAsStringSync();
    expect(valve, contains(r"'${valveName(valve.upstream)} $flowArrow ${valveName(id)} $flowArrow ${valveName(valve.downstream)}'"));
    expect(valve, contains(r"'${valveName(valve.upstream)} $flowArrow ${valveName(valve.downstream)}'"));
    expect(valve, contains(r".join(' $flowArrow ')"));
    expect(flow, contains(r".map(flowName).join(' $flowArrow ')"));
    expect(flow, contains(r"'${flowName(previous)} $flowArrow ${flowName(node)} $flowArrow ${flowName(next)}'"));
    expect(flow, contains(r"$flowArrow ${_oxygenText(node.oxygenation)}'"));
    // لا سهم ثابت يربط أسماء مترجمة
    for (final source in [valve, flow]) {
      expect(RegExp(r"\} → \$\{|join\(' → '\)").hasMatch(source), isFalse);
    }
  });

  testWidgets('Material arrow icons mirror themselves once in right-to-left', (tester) async {
    Future<bool> mirrored(TextDirection d, IconData icon) async {
      await tester.pumpWidget(Directionality(textDirection: d, child: Center(child: Icon(icon))));
      return find.descendant(of: find.byType(Icon), matching: find.byType(Transform)).evaluate().isNotEmpty;
    }

    for (final icon in [Icons.arrow_back, Icons.arrow_forward, Icons.chevron_left, Icons.chevron_right]) {
      expect(icon.matchTextDirection, isTrue);
      expect(await mirrored(TextDirection.ltr, icon), isFalse);
      expect(await mirrored(TextDirection.rtl, icon), isTrue);
    }
  });

  test('no screen picks an arrow icon by language (it would be mirrored twice)', () {
    final twice = RegExp(r'\?\s*Icons\.(arrow_|chevron_|navigate_|keyboard_arrow_)\w*\s*:\s*Icons\.(arrow_|chevron_|navigate_|keyboard_arrow_)\w*');
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final m = twice.firstMatch(lines[i]);
        // أعلى/أسفل لا اتجاه قراءة لهما
        if (m != null && !RegExp(r'_(up|down|upward|downward)\b').hasMatch(m.group(0)!)) {
          found.add('${f.path}:${i + 1}');
        }
      }
    }
    expect(found, isEmpty);
  });
}
