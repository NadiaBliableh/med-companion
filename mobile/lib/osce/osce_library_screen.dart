import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'osce_models.dart';
import 'osce_service.dart';
import 'osce_specialty.dart';
import 'osce_specialty_screen.dart';

/// جذر تاب OSCE: مكتبة مقسّمة حسب التخصّص (مجلّدات)، كل مجلّد → قائمة حالاته.
class OsceLibraryScreen extends StatefulWidget {
  const OsceLibraryScreen({super.key, required this.api, this.onSignedOut});
  final ProfileApi api;

  /// انتهاء الجلسة أثناء ربط نظارة (من نافذة الوضع). null = رجوع لأول شاشة.
  final VoidCallback? onSignedOut;

  @override
  State<OsceLibraryScreen> createState() => _OsceLibraryScreenState();
}

class _OsceLibraryScreenState extends State<OsceLibraryScreen> {
  late final OsceService _svc = OsceService(widget.api);
  late Future<List<OsceCase>> _future = _svc.getCases();

  void _reload() => setState(() => _future = _svc.getCases());

  @override
  Widget build(BuildContext context) {
    // I-695: مفتوحة فوق درس أو خطة الدراسة (لا كتاب في الشريط السفلي) ⇒ سهم رجوع، مثل شاشة التخصص.
    final pushed = ModalRoute.of(context)?.canPop ?? false;
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: PageWidth.grid),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: pushed
                          ? const EdgeInsetsDirectional.fromSTEB(8, 12, 20, 4)
                          : const EdgeInsets.fromLTRB(20, 20, 20, 12),
                      child: Row(
                        children: [
                          if (pushed) ...[
                            IconButton(
                              key: const ValueKey('osce-library-back'),
                              onPressed: () => Navigator.of(context).maybePop(),
                              icon: Icon(Icons.arrow_back, color: Colors.white),
                              tooltip: tr('رجوع', 'Back'),
                            ),
                            const SizedBox(width: 2),
                          ],
                          Expanded(
                            child: Text(
                              tr('مكتبة OSCE', 'OSCE Library'),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: _body()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body() {
    return FutureBuilder<List<OsceCase>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator(color: pTeal));
        }
        if (snap.hasError) {
          return _message(
            tr('تعذّر جلب الحالات. يرجى التأكد من تسجيل الدخول واتصال الخادم.',
                'Could not load cases. Check your login and server connection.'),
            retry: true,
          );
        }
        final cases = snap.data ?? const <OsceCase>[];
        if (cases.isEmpty) {
          return _message(tr(
              'ما في حالات متاحة بعد. يجب زرع حالة على الخادم لتظهر هنا.',
              'No cases yet. Seed a case on the server to see it here.'));
        }

        // تجميع حسب التخصّص + ترتيب ثابت.
        final groups = <String, List<OsceCase>>{};
        for (final c in cases) {
          (groups[c.specialtyKey] ??= <OsceCase>[]).add(c);
        }
        final keys = groups.keys.toList()
          ..sort((a, b) => specialtyMeta(a).order.compareTo(specialtyMeta(b).order));

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: [
            AdaptiveGrid(children: [
              for (final key in keys)
                _FolderCard(
                  meta: specialtyMeta(key),
                  count: groups[key]!.length,
                  highlight: key == keys.first,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => OsceSpecialtyScreen(
                      specialtyKey: key,
                      cases: groups[key]!,
                      api: widget.api,
                      onSignedOut: widget.onSignedOut,
                    ),
                  )),
                ),
            ]),
          ],
        );
      },
    );
  }

  Widget _message(String text, {bool retry = false}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: pMuted, fontSize: 15, height: 1.5)),
              if (retry) ...[
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: _reload,
                  style: OutlinedButton.styleFrom(
                      foregroundColor: pTeal, side: const BorderSide(color: pTeal)),
                  child: Text(tr('إعادة المحاولة', 'Retry')),
                ),
              ],
            ],
          ),
        ),
      );
}

/// بطاقة مجلّد تخصّص: أيقونة + اسم + عدد الحالات + سهم.
class _FolderCard extends StatelessWidget {
  const _FolderCard({
    required this.meta,
    required this.count,
    required this.onTap,
    this.highlight = false,
  });
  final SpecialtyMeta meta;
  final int count;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: highlight
                ? LinearGradient(
                    colors: [pTeal.withValues(alpha: 0.22), pCard],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight)
                : LinearGradient(colors: [pCard, pCard]),
            border: Border.all(
                color: highlight ? pTeal.withValues(alpha: 0.55) : pCardBorder),
            boxShadow: highlight
                ? [BoxShadow(color: pTeal.withValues(alpha: 0.18), blurRadius: 22, spreadRadius: -4)]
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: pField,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: pCardBorder),
                ),
                child: Icon(meta.icon, color: pTeal, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(meta.label,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(
                      count == 1
                          ? tr('حالة واحدة', '1 case')
                          : tr('$count حالات', '$count cases'),
                      style: const TextStyle(color: pMuted, fontSize: 13.5),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: pMuted),
            ],
          ),
        ),
      ),
    );
  }
}
