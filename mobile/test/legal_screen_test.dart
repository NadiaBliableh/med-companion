// I-001: «Terms of Service» و«Privacy Policy» في شاشة التسجيل تفتحان صفحة نص قصيرة،
// مكتوبة مما يفعله الكود الآن، ومعلَّمة DRAFT.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/legal/legal_screen.dart';
import 'package:mobile/main.dart';
import 'package:mobile/services/auth_service.dart';

/// يقرأ الملف من القرص في كل اختبار (rootBundle يحتفظ بنتيجة اختبار سابق فلا تكتمل في التالي).
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(Uint8List.fromList(File(key).readAsBytesSync()));

  @override
  Future<String> loadString(String key, {bool cache = true}) async => File(key).readAsStringSync();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  final raw = File('assets/legal/legal.json').readAsStringSync();
  final root = jsonDecode(raw) as Map<String, dynamic>;

  setUp(() {
    appLanguage.value = 'en';
    AuthService.accessToken = null;
  });
  tearDown(() => appLanguage.value = 'en');

  test('the text is a marked draft, in Arabic and English, with stable ids', () {
    expect(root['draft'], isTrue);
    expect(root['needs_review'], isTrue);
    final ids = <String>{};
    for (final doc in LegalDoc.values) {
      final d = LegalDocument.parse(raw, doc);
      expect(d.draft, isTrue);
      expect(d.sections, isNotEmpty);
      for (final s in d.sections) {
        expect(ids.add(s.id), isTrue, reason: s.id);
        expect(s.id, startsWith('${doc.id}.'));
        expect(s.heading.ar.trim(), isNotEmpty);
        expect(s.heading.en.trim(), isNotEmpty);
        expect(s.points, isNotEmpty);
        for (final p in s.points) {
          expect(ids.add(p.id), isTrue, reason: p.id);
          expect(p.id, startsWith('${s.id}.'));
          expect(p.text.ar.trim(), isNotEmpty, reason: p.id);
          expect(p.text.en.trim(), isNotEmpty, reason: p.id);
          expect(RegExp(r'[\u0600-\u06FF]').hasMatch(p.text.ar), isTrue, reason: p.id);
        }
      }
    }
  });

  test('the privacy text names what the code really uses, and nothing it does not', () {
    final privacy = jsonEncode((root['documents'] as List).firstWhere((d) => d['id'] == 'privacy'));
    for (final used in ['Groq', 'OpenAI', 'Cloudflare', 'Google', 'Argon2', 'Have I Been Pwned']) {
      expect(privacy, contains(used));
    }
    // الكود لا يستعملهما (موجودان في الوثائق فقط)
    expect(privacy.toLowerCase(), isNot(contains('elevenlabs')));
    expect(privacy.toLowerCase(), isNot(contains('maxmind')));
    // ما يقوله النص يطابق الكود
    final stt = File('../backend/app/osce/service.py').readAsStringSync();
    expect(stt, contains('https://api.groq.com/openai/v1/audio/transcriptions'));
    expect(stt, contains('https://api.groq.com/openai/v1/audio/speech'));
    expect(File('../backend/app/auth/pwned.py').readAsStringSync(), contains('digest[:5]'));
    final backend = Directory('../backend/app').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.py'));
    final deleted = <String>{};
    for (final f in backend) {
      for (final m in RegExp(r'DELETE FROM\s+(?:public\.)?(\w+)').allMatches(f.readAsStringSync())) {
        deleted.add(m.group(1)!);
      }
    }
    // «لا حذف للحساب بعد»: لا شيء في الخادم يحذف المستخدمين أو محادثاتهم
    expect(deleted.intersection({'users', 'session_messages', 'osce_sessions', 'ai_tutor_messages'}), isEmpty);
  });

  testWidgets('sign-up: both words open the text and Back returns to the form', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: CreateAccountScreen()));
    await tester.pumpAndSettle();

    final terms = find.byKey(const ValueKey('signup-terms'));
    final privacy = find.byKey(const ValueKey('signup-privacy'));
    expect(tester.getSize(terms).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(privacy).height, greaterThanOrEqualTo(44));

    await _tapVisible(tester, terms);
    expect(find.byKey(const ValueKey('legal-terms')), findsOneWidget);
    expect(find.text('Terms of Service'), findsOneWidget);
    expect(find.byKey(const ValueKey('legal-draft')), findsOneWidget);
    expect(find.textContaining('DRAFT'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(CreateAccountScreen), findsOneWidget);
    expect(find.byType(LegalScreen), findsNothing);

    await _tapVisible(tester, privacy);
    expect(find.byKey(const ValueKey('legal-privacy')), findsOneWidget);
    expect(find.byKey(const ValueKey('legal-draft')), findsOneWidget);
    expect(find.text('What is kept about the account'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final lang in ['ar', 'en']) {
    for (final doc in LegalDoc.values) {
      testWidgets('${doc.id} page fits a small phone in $lang', (tester) async {
        appLanguage.value = lang;
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          home: Directionality(
            textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
            child: LegalScreen(doc: doc, bundle: _DiskBundle()),
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('legal-${doc.id}')), findsOneWidget);
        expect(find.textContaining('DRAFT'), findsOneWidget);
        expect(find.text(lang == 'ar'
            ? (doc == LegalDoc.privacy ? 'سياسة الخصوصية' : 'شروط الاستخدام')
            : (doc == LegalDoc.privacy ? 'Privacy Policy' : 'Terms of Service')), findsOneWidget);
        await tester.drag(find.byType(ListView), const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
