import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_language.dart';
import '../osce_prep/prep_screens.dart' show PrepScaffold;
import '../profile/profile_theme.dart';

const String bodyCreditsAsset = 'assets/body_explorer/credits.json';

/// مصادر وتراخيص نموذج الجسم، من ملف JSON واحد.
class BodyCreditsScreen extends StatefulWidget {
  const BodyCreditsScreen({super.key});

  @override
  State<BodyCreditsScreen> createState() => _BodyCreditsScreenState();
}

class _BodyCreditsScreenState extends State<BodyCreditsScreen> {
  late final Future<Map<String, dynamic>> _data = rootBundle
      .loadString(bodyCreditsAsset)
      .then((s) => jsonDecode(s) as Map<String, dynamic>);

  static String _text(Object? value) =>
      (value as Map<String, dynamic>)[isEnglish ? 'en' : 'ar'] as String;

  @override
  Widget build(BuildContext context) => PrepScaffold(
    maxWidth: 560,
    title: tr('المصادر والتراخيص', 'Credits and licences'),
    subtitle: tr('نموذج الجسم ثلاثي الأبعاد', '3D body model'),
    child: FutureBuilder<Map<String, dynamic>>(
      future: _data,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(
            child: Text(
              tr('تعذّر عرض المصادر.', 'Could not show the credits.'),
              style: const TextStyle(color: pMuted),
            ),
          );
        }
        final data = snap.data;
        if (data == null) {
          return const Center(child: CircularProgressIndicator(color: pTeal));
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            _note(
              const ValueKey('body-review-note'),
              Icons.rate_review_outlined,
              _text(data['review']),
            ),
            for (final c in (data['credits'] as List).cast<Map<String, dynamic>>())
              _card(c),
            _note(
              const ValueKey('body-changes-note'),
              Icons.edit_outlined,
              _text(data['changes']),
            ),
          ],
        );
      },
    ),
  );

  Widget _note(Key key, IconData icon, String text) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: pTeal, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: pMuted, fontSize: 14, height: 1.45),
          ),
        ),
      ],
    ),
  );

  Widget _card(Map<String, dynamic> c) {
    final licence = c['licence'] as String?;
    final licenceUrl = c['licence_url'] as String?;
    final url = c['url'] as String?;
    return Container(
      key: ValueKey('body-credit-${c['id']}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            c['title'] as String,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(_text(c['what']), style: const TextStyle(color: pMuted, fontSize: 13)),
          const SizedBox(height: 6),
          Text(
            c['attribution'] as String,
            textDirection: TextDirection.ltr,
            style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
          ),
          Wrap(
            children: [
              if (licence != null && licenceUrl != null) _link(licence, licenceUrl),
              if (licence != null && licenceUrl == null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: 14, end: 12),
                  child: Text(licence, style: const TextStyle(color: pMuted)),
                ),
              if (url != null) _link(tr('المصدر', 'Source'), url),
            ],
          ),
        ],
      ),
    );
  }

  Widget _link(String label, String url) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: pTeal,
      padding: const EdgeInsetsDirectional.only(end: 12),
    ),
    onPressed: () =>
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    child: Text(label),
  );
}
