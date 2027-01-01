// صفحة «سياسة الخصوصية» و«شروط الاستخدام» (I-001): نص قصير من assets/legal/legal.json.
// النص مسودة (draft) إلى أن يراجعه المشرف/ة وصاحب/ة المشروع: الشريط أعلى الصفحة يقول ذلك.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_language.dart';
import '../osce_prep/prep_screens.dart' show PrepScaffold;
import '../profile/profile_theme.dart';

const String legalAsset = 'assets/legal/legal.json';

enum LegalDoc {
  privacy('privacy'),
  terms('terms');

  const LegalDoc(this.id);
  final String id;
}

class LegalText {
  const LegalText(this.ar, this.en);
  final String ar;
  final String en;

  String get text => tr(ar, en);

  static LegalText of(Object? j) {
    final m = j is Map ? j : const {};
    return LegalText('${m['ar'] ?? ''}', '${m['en'] ?? ''}');
  }
}

class LegalSection {
  const LegalSection(this.id, this.heading, this.points);
  final String id;
  final LegalText heading;
  final List<({String id, LegalText text})> points;
}

class LegalDocument {
  const LegalDocument({required this.id, required this.title, required this.sections, required this.draft, required this.version});
  final String id;
  final LegalText title;
  final List<LegalSection> sections;
  final bool draft;
  final String version;

  static LegalDocument parse(String raw, LegalDoc doc) {
    final root = jsonDecode(raw) as Map<String, dynamic>;
    final d = (root['documents'] as List).cast<Map<String, dynamic>>().firstWhere((x) => x['id'] == doc.id);
    return LegalDocument(
      id: doc.id,
      title: LegalText.of(d['title']),
      draft: root['draft'] != false,
      version: '${root['version'] ?? ''}',
      sections: [
        for (final s in (d['sections'] as List).cast<Map<String, dynamic>>())
          LegalSection('${s['id']}', LegalText.of(s['heading']), [
            for (final p in (s['points'] as List).cast<Map<String, dynamic>>())
              (id: '${p['id']}', text: LegalText.of(p)),
          ]),
      ],
    );
  }
}

class LegalScreen extends StatefulWidget {
  const LegalScreen({super.key, required this.doc, this.bundle});
  final LegalDoc doc;
  final AssetBundle? bundle;

  @override
  State<LegalScreen> createState() => _LegalScreenState();
}

class _LegalScreenState extends State<LegalScreen> {
  late final Future<LegalDocument> _future = (widget.bundle ?? rootBundle)
      .loadString(legalAsset)
      .then((raw) => LegalDocument.parse(raw, widget.doc));

  String get _title => widget.doc == LegalDoc.privacy
      ? tr('سياسة الخصوصية', 'Privacy Policy')
      : tr('شروط الاستخدام', 'Terms of Service');

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      title: _title,
      child: FutureBuilder<LegalDocument>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: pTeal));
          }
          final doc = snap.data;
          if (snap.hasError || doc == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(tr('تعذّر فتح النص.', 'Could not open the text.'),
                    key: const ValueKey('legal-error'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: pMuted, fontSize: 15)),
              ),
            );
          }
          return ListView(
            key: ValueKey('legal-${doc.id}'),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
            children: [
              if (doc.draft) _draftNote(doc),
              for (final s in doc.sections) _section(s),
            ],
          );
        },
      ),
    );
  }

  Widget _draftNote(LegalDocument doc) => Container(
        key: const ValueKey('legal-draft'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: pField,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: pTeal.withValues(alpha: 0.55)),
        ),
        child: Text(
          tr('مسودة (DRAFT) — لم تُراجَع بعد. تصف ما يفعله التطبيق الآن كما هو في الكود، وقد تتغيّر قبل النشر.',
              'DRAFT — not reviewed yet. It describes what the app does now, as the code stands, and may change before release.'),
          style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.45, fontWeight: FontWeight.w600),
        ),
      );

  Widget _section(LegalSection s) => Container(
        key: ValueKey('legal-section-${s.id}'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: pCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: pCardBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.heading.text,
                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final p in s.points)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsetsDirectional.only(top: 8, end: 10),
                      child: Icon(Icons.circle, size: 6, color: pTeal),
                    ),
                    Expanded(
                      child: Text(p.text.text,
                          key: ValueKey('legal-point-${p.id}'),
                          style: const TextStyle(color: Color(0xFFD7E6EF), fontSize: 14.5, height: 1.5)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
}
