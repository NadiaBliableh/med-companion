// مكوّنات «تعلّم قبل التمرين» المشتركة: بطاقات قصيرة تُقلَّب، سؤال تحقّق بتصحيح فوري،
// وقسم «للتعمق» (مصادر خارجية). تستعملها ABG وECG، ويمكن أن تستعملها OSCE Prep لاحقًا.
// المحتوى نفسه يأتي من ملفات JSON (لا نصوص طبية هنا)؛ هنا فقط عناوين الواجهة.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_language.dart';
import '../osce_prep/prep_screens.dart';
import '../profile/profile_theme.dart';

const Color learnGood = Color(0xFF34D399); // نفس ألوان المدرّبين
const Color learnBad = Color(0xFFFF8A80);

/// نوع مصدر «للتعمق». [code] هو القيمة في JSON.
enum LearnResourceType {
  video('video', Icons.play_circle_outline),
  article('article', Icons.article_outlined),
  guideline('guideline', Icons.fact_check_outlined), // إرشادات سريرية (NICE/ESC/BTS…)، غالبًا PDF
  lecture('lecture', Icons.co_present_outlined),
  book('book', Icons.menu_book_outlined);

  const LearnResourceType(this.code, this.icon);
  final String code;
  final IconData icon;

  String get label => switch (this) {
        video => tr('فيديو', 'Video'),
        article => tr('مقال', 'Article'),
        guideline => tr('إرشادات سريرية', 'Guideline'),
        lecture => tr('محاضرة', 'Lecture'),
        book => tr('كتاب', 'Book'),
      };

  static LearnResourceType fromCode(Object? c) => values.firstWhere(
        (t) => t.code == c,
        orElse: () => throw FormatException('unknown resource type "$c"'),
      );
}

/// مصدر خارجي واحد: {type, title, source, url, lang, minutes?, pages?, needs_review}.
/// الرابط https فقط. لا نخترع روابط: كل رابط يضيفه الفريق ويراجعه.
class LearnResource {
  const LearnResource({
    required this.type,
    required this.title,
    required this.source,
    required this.url,
    required this.lang,
    this.minutes,
    this.pages,
    this.needsReview = true,
  });

  final LearnResourceType type;
  final String title; // بلغة المصدر نفسه
  final String source;
  final Uri url;
  final String lang; // ar / en
  final int? minutes;
  final int? pages;
  final bool needsReview;

  factory LearnResource.fromJson(Map<String, dynamic> j) {
    final title = (j['title'] ?? '') as String;
    if (title.trim().isEmpty) throw const FormatException('resource without title');
    final url = Uri.tryParse((j['url'] ?? '') as String);
    if (url == null || url.scheme != 'https' || url.host.isEmpty) {
      throw FormatException('resource "$title": url must be https');
    }
    return LearnResource(
      type: LearnResourceType.fromCode(j['type']),
      title: title,
      source: (j['source'] ?? '') as String,
      url: url,
      lang: (j['lang'] ?? 'en') as String,
      minutes: (j['minutes'] as num?)?.toInt(),
      pages: (j['pages'] as num?)?.toInt(),
      needsReview: (j['needs_review'] ?? true) as bool,
    );
  }

  static List<LearnResource> listFromJson(Object? j) => [
        for (final r in (j as List?) ?? const []) LearnResource.fromJson((r as Map).cast<String, dynamic>()),
      ];

  String get details => [
        if (source.isNotEmpty) source,
        lang.toUpperCase(),
        if (minutes != null) tr('$minutes دقيقة', '$minutes min'),
        if (pages != null) tr('$pages صفحة', '$pages pages'),
      ].join(' · ');
}

/// معادلة داخل نص عربي تُلفّ بـ LRI…PDI (\u2066…\u2069) حتى لا ينقلب ترتيبها. إذا انكسر السطر
/// في وسطها يختلط الترتيب، فنستبدل المسافات داخلها بمسافات لا تنكسر.
String learnKeepIsolates(String s) =>
    s.replaceAllMapped(RegExp('\u2066[^\u2069]*\u2069'), (m) => m[0]!.replaceAll(' ', '\u00A0'));

/// رابط «مراجعة البطاقة ③» تحت خطوة خاطئة. الرقم داخل دائرة مرسومة (لا رمز ③، فليس في كل الخطوط).
class LearnReviewLink extends StatelessWidget {
  const LearnReviewLink({
    super.key,
    required this.buttonKey,
    required this.number,
    required this.onPressed,
    this.label,
  });
  final Key buttonKey; // على الزر نفسه (الـ Align بعرض السطر كله)
  final int number;
  final String? label; // نص الرابط؛ الافتراضي «مراجعة البطاقة» (OSCE Prep: «مراجعة القسم»)
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextButton(
            key: buttonKey,
            onPressed: onPressed,
            style: TextButton.styleFrom(foregroundColor: pTeal, padding: EdgeInsets.zero),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.school_outlined, size: 18),
                const SizedBox(width: 6),
                Flexible(child: Text(label ?? tr('مراجعة البطاقة', 'Review card'))),
                const SizedBox(width: 6),
                CircleAvatar(
                  radius: 10,
                  backgroundColor: pTeal,
                  child: Text('$number',
                      style: const TextStyle(color: Color(0xFF04121A), fontSize: 12, fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ),
        ),
      );
}

/// يفتح الرابط في المتصفح الخارجي. يُستبدَل في الاختبارات.
typedef LinkOpener = Future<bool> Function(Uri url);

Future<bool> openInExternalBrowser(Uri url) async {
  try {
    return await launchUrl(url, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// «للتعمق»: المصادر مجمّعة حسب النوع، وكل واحد يفتح في المتصفح الخارجي.
class GoDeeperSection extends StatelessWidget {
  const GoDeeperSection({super.key, required this.resources, this.opener});
  final List<LearnResource> resources;
  final LinkOpener? opener;

  Future<void> _open(BuildContext context, LearnResource r) async {
    final ok = await (opener ?? openInExternalBrowser)(r.url);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('تعذّر فتح الرابط.', 'Could not open the link.'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('go-deeper'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pField,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pCardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.local_library_outlined, color: pTeal, size: 20),
            const SizedBox(width: 6),
            Text(tr('للتعمق', 'Go deeper'),
                style: const TextStyle(color: pTeal, fontSize: 15, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 6),
          if (resources.isEmpty)
            Text(tr('لا مصادر إضافية بعد.', 'No extra resources yet.'),
                key: const ValueKey('go-deeper-empty'), style: const TextStyle(color: pMuted, fontSize: 13.5))
          else
            for (final type in LearnResourceType.values)
              if (resources.any((r) => r.type == type)) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: Text(type.label,
                      key: ValueKey('go-deeper-group-${type.code}'),
                      style: const TextStyle(color: pMuted, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ),
                for (final r in resources.where((r) => r.type == type))
                  InkWell(
                    key: ValueKey('go-deeper-link-${r.url}'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _open(context, r),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(type.icon, color: pTeal, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.title,
                                    textDirection: r.lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
                                    style: const TextStyle(color: Colors.white, fontSize: 14.5)),
                                Text(r.details, style: const TextStyle(color: pMuted, fontSize: 12.5)),
                              ],
                            ),
                          ),
                          const Icon(Icons.open_in_new, color: pMuted, size: 18),
                        ],
                      ),
                    ),
                  ),
              ],
        ],
      ),
    );
  }
}

/// سؤال تحقّق واحد: اختيار، ثم «تحقق»، ثم صحيح/غير صحيح مع الشرح.
class LearnCheck extends StatefulWidget {
  const LearnCheck({
    super.key,
    required this.id,
    required this.question,
    required this.options,
    required this.correct,
    required this.explanation,
    this.header,
  });

  final String id; // للمفاتيح: learn-check-<id>-...
  final String question;
  final List<(String code, String label)> options;
  final String correct;
  final Widget explanation; // يظهر بعد التحقق
  final Widget? header; // مثلًا قيم الحالة

  @override
  State<LearnCheck> createState() => _LearnCheckState();
}

class _LearnCheckState extends State<LearnCheck> {
  String? _selected;
  bool _checked = false;

  @override
  Widget build(BuildContext context) {
    final p = 'learn-check-${widget.id}';
    final ok = _selected == widget.correct;
    return Container(
      key: ValueKey(p),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pTeal.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pTeal.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('سؤال للتحقق', 'Check yourself'),
              style: const TextStyle(color: pTeal, fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          if (widget.header != null) ...[widget.header!, const SizedBox(height: 8)],
          Text(widget.question, style: const TextStyle(color: Colors.white, fontSize: 14.5)),
          const SizedBox(height: 8),
          for (final (code, label) in widget.options)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: ValueKey('$p-opt-$code'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: _checked ? null : () => setState(() => _selected = code),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    decoration: BoxDecoration(
                      color: _selected == code ? pTeal.withValues(alpha: 0.18) : pField,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _checked && code == widget.correct
                            ? learnGood
                            : (_selected == code ? pTeal : pCardBorder),
                      ),
                    ),
                    child: Text(label,
                        style: TextStyle(color: _selected == code ? pTeal : Colors.white, fontSize: 14)),
                  ),
                ),
              ),
            ),
          if (!_checked)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: ValueKey('$p-check'),
                onPressed: _selected == null ? null : () => setState(() => _checked = true),
                style: TextButton.styleFrom(foregroundColor: pTeal),
                icon: const Icon(Icons.fact_check_outlined, size: 18),
                label: Text(tr('تحقق', 'Check')),
              ),
            )
          else ...[
            Row(
              key: ValueKey('$p-verdict'),
              children: [
                Icon(ok ? Icons.check_circle : Icons.cancel, color: ok ? learnGood : learnBad, size: 20),
                const SizedBox(width: 6),
                Text(ok ? tr('صحيح', 'Correct') : tr('غير صحيح', 'Not correct'),
                    style: TextStyle(color: ok ? learnGood : learnBad, fontSize: 14.5, fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 6),
            widget.explanation,
          ],
        ],
      ),
    );
  }
}

/// صفحة بطاقة واحدة: عنوان، 3–5 أسطر، ثم مثال/سؤال (يبنيها المدرّب)، ثم «للتعمق».
class LearnCardPage {
  const LearnCardPage({
    required this.id,
    required this.title,
    required this.lines,
    this.body = const [],
    this.resources = const [],
  });
  final String id;
  final String title;
  final List<String> lines;
  final List<Widget> body;
  final List<LearnResource> resources;
}

/// بطاقات «تعلّم» تُقلَّب: رقم البطاقة، التالي/السابق، وزر النهاية (مثلًا «ابدأ المستوى 1»).
class LearnCardsScreen extends StatefulWidget {
  const LearnCardsScreen({
    super.key,
    required this.title,
    required this.pages,
    required this.finishLabel,
    required this.onFinish,
    this.subtitle,
    this.initialIndex = 0,
    this.opener,
  });

  final String title;
  final String? subtitle;
  final List<LearnCardPage> pages;
  final int initialIndex;
  final String finishLabel;
  final VoidCallback onFinish;
  final LinkOpener? opener;

  @override
  State<LearnCardsScreen> createState() => _LearnCardsScreenState();
}

class _LearnCardsScreenState extends State<LearnCardsScreen> {
  late final PageController _pages = PageController(initialPage: widget.initialIndex);
  late int _page = widget.initialIndex;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int to) =>
      _pages.animateToPage(to, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);

  Widget _cardPage(int i) {
    final c = widget.pages[i];
    return ListView(
      key: ValueKey('learn-page-${c.id}'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: cardDecoration(glow: true),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 15,
                    backgroundColor: pTeal,
                    child: Text('${i + 1}',
                        style: const TextStyle(color: Color(0xFF04121A), fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(c.title,
                        key: ValueKey('learn-title-${c.id}'),
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (final line in c.lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 7),
                        child: Icon(Icons.circle, size: 6, color: pTeal),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(learnKeepIsolates(line),
                              style: const TextStyle(color: Colors.white, fontSize: 14.5, height: 1.5))),
                    ],
                  ),
                ),
            ],
          ),
        ),
        for (final w in c.body) ...[const SizedBox(height: 12), w],
        const SizedBox(height: 12),
        GoDeeperSection(resources: c.resources, opener: widget.opener),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.pages.length;
    final rtl = appTextDirection == TextDirection.rtl;
    final last = _page == n - 1;
    return PrepScaffold(
      title: widget.title,
      subtitle: widget.subtitle,
      child: Column(
        children: [
          Expanded(
            child: PageView.builder(
              key: const ValueKey('learn-pages'),
              controller: _pages,
              itemCount: n,
              onPageChanged: (i) => setState(() => _page = i),
              itemBuilder: (_, i) => _cardPage(i),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('learn-prev'),
                  onPressed: _page > 0 ? () => _go(_page - 1) : null,
                  icon: Icon(rtl ? Icons.chevron_right : Icons.chevron_left),
                  color: pTeal,
                  tooltip: tr('السابق', 'Previous'),
                ),
                Text('${_page + 1} / $n',
                    key: const ValueKey('learn-counter'),
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(color: pMuted, fontSize: 14)),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: !last
                        ? TextButton.icon(
                            key: const ValueKey('learn-next'),
                            onPressed: () => _go(_page + 1),
                            style: TextButton.styleFrom(foregroundColor: pTeal),
                            icon: Icon(rtl ? Icons.chevron_left : Icons.chevron_right),
                            label: Text(tr('البطاقة التالية', 'Next card')),
                          )
                        : ElevatedButton.icon(
                            key: const ValueKey('learn-finish'),
                            onPressed: widget.onFinish,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: pTeal,
                              foregroundColor: const Color(0xFF04121A),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(widget.finishLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
