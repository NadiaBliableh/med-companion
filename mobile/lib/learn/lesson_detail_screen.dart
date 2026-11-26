import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import 'learn_service.dart';
import 'learn_widgets.dart';
import 'lesson_models.dart';

/// GET /learning/lessons/{id} : شاشة تفاصيل الدرس (Phase 1).
/// 5 تابات؛ Overview و Core Anatomy فقط لهما محتوى، والباقي "Coming soon".
class LessonDetailScreen extends StatefulWidget {
  const LessonDetailScreen({
    super.key,
    required this.api,
    required this.lessonId,
    required this.lessonTitle,
    required this.onSignedOut,
  });

  final ProfileApi api;
  final int lessonId;
  final String lessonTitle; // يظهر أثناء التحميل
  final VoidCallback onSignedOut;

  @override
  State<LessonDetailScreen> createState() => _LessonDetailScreenState();
}

// (key, labelEn, labelAr) — الترتيب الثابت للمراحل الخمس.
const List<List<String>> _kTabs = [
  ['overview', 'Overview', 'نظرة عامة'],
  ['core_anatomy', 'Core Anatomy', 'التشريح الأساسي'],
  ['visual_lab', 'Visual Lab', 'المختبر البصري'],
  ['three_d_lab', '3D Lab', 'مختبر ثلاثي الأبعاد'],
  ['review', 'Review', 'مراجعة'],
];

class _LessonDetailScreenState extends State<LessonDetailScreen> {
  late final LearnService _service = LearnService(widget.api);
  LessonDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _marking = false;
  String _selectedKey = 'overview';

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_onLanguageChanged);
    _load();
  }

  @override
  void dispose() {
    appLanguage.removeListener(_onLanguageChanged);
    super.dispose();
  }

  void _onLanguageChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await _service.getLesson(widget.lessonId);
      if (!mounted) return;
      // اختَر أول تاب له محتوى (overview عادةً).
      final firstKey = detail.sections.isNotEmpty
          ? detail.sections.first.key
          : 'overview';
      setState(() {
        _detail = detail;
        _selectedKey = detail.sectionByKey('overview') != null
            ? 'overview'
            : firstKey;
      });
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (mounted) widget.onSignedOut();
      return;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markCompleted() async {
    final detail = _detail;
    if (detail == null || _marking) return;
    setState(() => _marking = true);
    try {
      final status = await _service.markCompleted(detail.id);
      if (!mounted) return;
      setState(() {
        _detail = LessonDetail(
          id: detail.id,
          title: detail.title,
          description: detail.description,
          canOpen: detail.canOpen,
          isAvailable: detail.isAvailable,
          status: status,
          sections: detail.sections,
          terms: detail.terms,
          sources: detail.sources,
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('تم تعليم الدرس مكتملًا.', 'Lesson marked as completed.'))),
      );
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (mounted) widget.onSignedOut();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _marking = false);
    }
  }

  void _onTapTerm(GlossaryTerm term) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: pCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Directionality(
        textDirection: appTextDirection,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                term.plural == null ? term.id : '${term.id} · ${term.plural}',
                style: const TextStyle(color: pTeal, fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              Text(term.definition,
                  style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.4)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: _body(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _backRow() => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back, color: pTeal, size: 20),
          label: Text(tr('رجوع', 'Back'),
              style: const TextStyle(color: pTeal, fontSize: 16)),
        ),
      );

  Widget _body() {
    final detail = _detail;
    if (detail == null) {
      return Column(
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(8, 8, 8, 0), child: _backRow()),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: pTeal))
                : ErrorRetry(
                    message: _error ?? tr('تعذّر تحميل الدرس.', 'Could not load the lesson.'),
                    retryLabel: tr('إعادة المحاولة', 'Retry'),
                    onRetry: _load,
                  ),
          ),
        ],
      );
    }

    final termMap = {for (final t in detail.terms) t.id: t};
    final section = detail.sectionByKey(_selectedKey);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        _backRow(),
        const SizedBox(height: 4),
        // الهيدر
        Row(
          children: [
            Expanded(
              child: Text(detail.title,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 8),
            _statusChip(detail.status),
          ],
        ),
        if ((detail.description ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(detail.description!, style: const TextStyle(color: pMuted, fontSize: 15)),
        ],
        const SizedBox(height: 16),
        // شريط التابات
        _TabBarRow(
          selectedKey: _selectedKey,
          enabledKeys: {for (final s in detail.sections) s.key},
          onSelect: (k) => setState(() => _selectedKey = k),
        ),
        const SizedBox(height: 16),
        // محتوى التاب
        if (section == null)
          const _ComingSoonTab()
        else if (section.key == 'overview')
          _OverviewTab(section: section, terms: termMap, onTapTerm: _onTapTerm)
        else if (section.key == 'core_anatomy')
          _CoreAnatomyTab(section: section, terms: termMap, onTapTerm: _onTapTerm)
        else
          _SectionBlocks(section: section, terms: termMap, onTapTerm: _onTapTerm),
        const SizedBox(height: 20),
        // المسرد الكامل (مرجع)
        if (detail.terms.isNotEmpty) _GlossarySection(terms: detail.terms),
        // المصادر
        if (detail.sources.isNotEmpty) ...[
          const SizedBox(height: 16),
          _SourcesSection(sources: detail.sources),
        ],
        const SizedBox(height: 20),
        _markButton(detail.status),
      ],
    );
  }

  Widget _statusChip(String status) {
    switch (status) {
      case 'completed':
        return InfoChip(highlight: true, label: tr('مكتمل', 'Completed'));
      case 'in_progress':
        return InfoChip(highlight: true, label: tr('قيد التعلّم', 'In progress'));
      default:
        return InfoChip(label: tr('لم يبدأ', 'Not started'));
    }
  }

  Widget _markButton(String status) {
    final done = status == 'completed';
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: (done || _marking) ? null : _markCompleted,
        style: ElevatedButton.styleFrom(
          backgroundColor: pTeal,
          disabledBackgroundColor: pTrack,
          foregroundColor: const Color(0xFF04121A),
          disabledForegroundColor: pMuted,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: _marking
            ? const SizedBox(
                width: 20, height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF04121A)))
            : Text(
                done ? tr('مكتمل ✓', 'Completed ✓') : tr('علّمت مكتمل', 'Mark as completed'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// شريط التابات
// ---------------------------------------------------------------------------

class _TabBarRow extends StatelessWidget {
  const _TabBarRow({
    required this.selectedKey,
    required this.enabledKeys,
    required this.onSelect,
  });
  final String selectedKey;
  final Set<String> enabledKeys;
  final void Function(String key) onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final t in _kTabs) ...[
            _TabChip(
              label: tr(t[2], t[1]),
              selected: t[0] == selectedKey,
              enabled: enabledKeys.contains(t[0]),
              onTap: () {
                if (enabledKeys.contains(t[0])) {
                  onSelect(t[0]);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('هذه المرحلة قيد التطوير.', 'This stage is coming soon.'))),
                  );
                }
              },
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? pTeal : (enabled ? Colors.white : pMuted);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label,
                  style: TextStyle(
                      color: color,
                      fontSize: 15,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
              const SizedBox(height: 6),
              Container(
                height: 2.5,
                width: 28,
                decoration: BoxDecoration(
                  color: selected ? pTeal : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              if (!enabled)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(tr('قريبًا', 'Soon'),
                      style: const TextStyle(color: pMuted, fontSize: 10)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComingSoonTab extends StatelessWidget {
  const _ComingSoonTab();
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: cardDecoration(),
      child: Text(tr('هذه المرحلة قيد التطوير.', 'This stage is coming soon.'),
          style: const TextStyle(color: pMuted, fontSize: 15)),
    );
  }
}

// ---------------------------------------------------------------------------
// تاب Overview
// ---------------------------------------------------------------------------

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({required this.section, required this.terms, required this.onTapTerm});
  final LessonSection section;
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final b in section.blocks) ...[
          _TextBlock(block: b, terms: terms, onTapTerm: onTapTerm),
          const SizedBox(height: 14),
        ],
      ],
    );
  }
}

class _TextBlock extends StatelessWidget {
  const _TextBlock({required this.block, required this.terms, required this.onTapTerm});
  final LessonBlock block;
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  Widget build(BuildContext context) {
    final text = block.text ?? '';
    // أسطر متعددة (مثل أهداف التعلّم) => قائمة نقطية.
    final isList = text.contains('\n');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if ((block.title ?? '').isNotEmpty) ...[
            Text(block.title!,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
          ],
          if (isList)
            ...text.split('\n').where((l) => l.trim().isNotEmpty).map(
                  (line) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('•  ', style: TextStyle(color: pTeal, fontSize: 15)),
                        Expanded(
                            child: Text(line.trim(),
                                style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4))),
                      ],
                    ),
                  ),
                )
          else
            _BlockText(block: block, terms: terms, onTapTerm: onTapTerm),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// تاب Core Anatomy
// ---------------------------------------------------------------------------

class _CoreAnatomyTab extends StatefulWidget {
  const _CoreAnatomyTab({required this.section, required this.terms, required this.onTapTerm});
  final LessonSection section;
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  State<_CoreAnatomyTab> createState() => _CoreAnatomyTabState();
}

class _CoreAnatomyTabState extends State<_CoreAnatomyTab> {
  int _chamberIndex = 0;

  /// receives/sends لكل حجرة، بمطابقة الهوية (structure_key) لا الترتيب.
  /// المفتاح: structure_key مشتقّ من اسم الصف في جدول المقارنة.
  Map<String, List<String>> _receivesSends() {
    LessonBlock? comp;
    for (final b in widget.section.blocks) {
      if (b.contentType == 'comparison' && b.comparison != null) {
        comp = b;
        break;
      }
    }
    final out = <String, List<String>>{};
    final c = comp?.comparison;
    if (c == null) return out;
    var recIdx = c.columns.indexWhere((x) => x.toLowerCase().contains('receiv'));
    var sendIdx = c.columns.indexWhere((x) => x.toLowerCase().contains('send'));
    if (recIdx < 0) recIdx = c.columns.length > 1 ? 1 : -1;
    if (sendIdx < 0) sendIdx = c.columns.length > 2 ? 2 : -1;
    for (final row in c.rows) {
      if (row.isEmpty) continue;
      final key = row[0].toLowerCase().trim().replaceAll(RegExp(r'\s+'), '_');
      final rec = (recIdx >= 0 && recIdx < row.length) ? row[recIdx] : '';
      final snd = (sendIdx >= 0 && sendIdx < row.length) ? row[sendIdx] : '';
      out[key] = [rec, snd];
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final blocks = widget.section.blocks;
    final intro = blocks.where((b) => b.contentType == 'intro').toList();
    final chambers = blocks.where((b) => b.contentType == 'chamber').toList();
    LessonBlock? comparison;
    LessonBlock? think;
    for (final b in blocks) {
      if (b.contentType == 'comparison') comparison = b;
      if (b.contentType == 'think_reveal') think = b;
    }
    final rs = _receivesSends();
    if (_chamberIndex >= chambers.length) _chamberIndex = 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final b in intro) ...[
          _IntroBlock(block: b, terms: widget.terms, onTapTerm: widget.onTapTerm),
          const SizedBox(height: 14),
        ],
        if (chambers.isNotEmpty) ...[
          _ChamberCard(
            block: chambers[_chamberIndex],
            index: _chamberIndex,
            total: chambers.length,
            receivesSends: chambers[_chamberIndex].structureKey == null
                ? null
                : rs[chambers[_chamberIndex].structureKey!.toLowerCase()],
            terms: widget.terms,
            onTapTerm: widget.onTapTerm,
          ),
          const SizedBox(height: 10),
          _ChamberNav(
            index: _chamberIndex,
            total: chambers.length,
            onPrev: _chamberIndex > 0 ? () => setState(() => _chamberIndex--) : null,
            onNext: _chamberIndex < chambers.length - 1
                ? () => setState(() => _chamberIndex++)
                : null,
          ),
          const SizedBox(height: 16),
        ],
        if (comparison?.comparison != null) ...[
          _ComparisonTable(block: comparison!),
          const SizedBox(height: 16),
        ],
        if (think?.thinkReveal != null) _ThinkRevealCard(data: think!.thinkReveal!),
      ],
    );
  }
}

class _IntroBlock extends StatelessWidget {
  const _IntroBlock({required this.block, required this.terms, required this.onTapTerm});
  final LessonBlock block;
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if ((block.title ?? '').isNotEmpty) ...[
            Text(block.title!,
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
          ],
          _BlockText(block: block, terms: terms, onTapTerm: onTapTerm),
        ],
      ),
    );
  }
}

class _ChamberCard extends StatelessWidget {
  const _ChamberCard({
    required this.block,
    required this.index,
    required this.total,
    required this.receivesSends,
    required this.terms,
    required this.onTapTerm,
  });
  final LessonBlock block;
  final int index;
  final int total;
  final List<String>? receivesSends; // [receives, sends] أو null (بلا تخمين)
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  Widget build(BuildContext context) {
    final rs = receivesSends;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text((index + 1).toString().padLeft(2, '0'),
                  style: const TextStyle(color: pTeal, fontSize: 26, fontWeight: FontWeight.w800)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(block.title ?? '',
                    style: const TextStyle(
                        color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if ((block.abbreviation ?? '').isNotEmpty) InfoChip(highlight: true, label: block.abbreviation!),
              if ((block.keyPoint ?? '').isNotEmpty) InfoChip(label: block.keyPoint!),
            ],
          ),
          if (rs != null && (rs[0].isNotEmpty || rs[1].isNotEmpty)) ...[
            const SizedBox(height: 14),
            if (rs[0].isNotEmpty) _ioRow(tr('يستقبل من', 'Receives from'), rs[0]),
            if (rs[1].isNotEmpty) ...[
              const SizedBox(height: 6),
              _ioRow(tr('يرسل إلى', 'Sends to'), rs[1]),
            ],
          ],
          const SizedBox(height: 14),
          const Divider(height: 1, color: pCardBorder),
          const SizedBox(height: 12),
          _BlockText(block: block, terms: terms, onTapTerm: onTapTerm),
        ],
      ),
    );
  }

  Widget _ioRow(String label, String value) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label,
                style: const TextStyle(color: pMuted, fontSize: 13.5, fontWeight: FontWeight.w600)),
          ),
          Expanded(
              child: Text(value,
                  style: const TextStyle(color: Colors.white, fontSize: 14.5, height: 1.35))),
        ],
      );
}

class _ChamberNav extends StatelessWidget {
  const _ChamberNav({required this.index, required this.total, this.onPrev, this.onNext});
  final int index;
  final int total;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        TextButton.icon(
          onPressed: onPrev,
          icon: const Icon(Icons.chevron_left, size: 20),
          label: Text(tr('السابق', 'Previous')),
          style: TextButton.styleFrom(
              foregroundColor: pTeal, disabledForegroundColor: pMuted),
        ),
        Text(tr('${index + 1} من $total', '${index + 1} of $total'),
            style: const TextStyle(color: pMuted, fontSize: 13)),
        TextButton(
          onPressed: onNext,
          style: TextButton.styleFrom(
              foregroundColor: pTeal, disabledForegroundColor: pMuted),
          child: Row(
            children: [
              Text(tr('التالي', 'Next')),
              const Icon(Icons.chevron_right, size: 20),
            ],
          ),
        ),
      ],
    );
  }
}

class _ComparisonTable extends StatelessWidget {
  const _ComparisonTable({required this.block});
  final LessonBlock block;

  @override
  Widget build(BuildContext context) {
    final c = block.comparison!;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if ((block.title ?? '').isNotEmpty) ...[
            Text(block.title!,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 22,
              headingRowHeight: 40,
              dataRowMinHeight: 38,
              dataRowMaxHeight: 60,
              headingTextStyle:
                  const TextStyle(color: pTeal, fontSize: 13.5, fontWeight: FontWeight.w700),
              dataTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
              dividerThickness: 0.5,
              columns: [for (final col in c.columns) DataColumn(label: Text(col))],
              rows: [
                for (final row in c.rows)
                  DataRow(cells: [
                    for (var i = 0; i < c.columns.length; i++)
                      DataCell(Text(i < row.length ? row[i] : '')),
                  ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThinkRevealCard extends StatefulWidget {
  const _ThinkRevealCard({required this.data});
  final ThinkReveal data;

  @override
  State<_ThinkRevealCard> createState() => _ThinkRevealCardState();
}

class _ThinkRevealCardState extends State<_ThinkRevealCard> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.psychology_alt_outlined, color: pTeal, size: 20),
              const SizedBox(width: 8),
              Text(tr('فكّر', 'Think'),
                  style: const TextStyle(color: pTeal, fontSize: 14, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 10),
          Text(widget.data.prompt,
              style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.4)),
          const SizedBox(height: 12),
          if (_revealed)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: pTrack,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(widget.data.explanation,
                  style: const TextStyle(color: pMuted, fontSize: 14.5, height: 1.45)),
            )
          else
            OutlinedButton(
              onPressed: () => setState(() => _revealed = true),
              style: OutlinedButton.styleFrom(
                foregroundColor: pTeal,
                side: const BorderSide(color: pTeal),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(tr('أظهر الإجابة', 'Reveal answer')),
            ),
        ],
      ),
    );
  }
}

/// تاب عام (غير overview/core) — احتياط إن أضاف الباك قسمًا بمحتوى لاحقًا.
class _SectionBlocks extends StatelessWidget {
  const _SectionBlocks({required this.section, required this.terms, required this.onTapTerm});
  final LessonSection section;
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final b in section.blocks) ...[
          _TextBlock(block: b, terms: terms, onTapTerm: onTapTerm),
          const SizedBox(height: 14),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// المسرد والمصادر
// ---------------------------------------------------------------------------

class _GlossarySection extends StatelessWidget {
  const _GlossarySection({required this.terms});
  final List<GlossaryTerm> terms;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('المسرد', 'Glossary'),
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          for (final t in terms) ...[
            RichText(
              text: TextSpan(
                children: [
                  TextSpan(
                    text: t.plural == null ? '${t.id}: ' : '${t.id} (${t.plural}): ',
                    style: const TextStyle(color: pTeal, fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                  TextSpan(
                    text: t.definition,
                    style: const TextStyle(color: pMuted, fontSize: 14.5, height: 1.4),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

class _SourcesSection extends StatelessWidget {
  const _SourcesSection({required this.sources});
  final List<LessonSource> sources;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('المصادر', 'Sources'),
            style: const TextStyle(color: pMuted, fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        for (final s in sources)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('• ${s.title}',
                style: const TextStyle(color: pMuted, fontSize: 13, height: 1.35)),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// نصّ غنيّ: يعرض segments مع كلمات المسرد قابلة للنقر؛ وإلا نصًّا عاديًا.
// ---------------------------------------------------------------------------

class _BlockText extends StatelessWidget {
  const _BlockText({required this.block, required this.terms, required this.onTapTerm});
  final LessonBlock block;
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  Widget build(BuildContext context) {
    final segs = block.segments;
    if (segs == null || segs.isEmpty) {
      return Text(block.text ?? '',
          style: const TextStyle(color: pMuted, fontSize: 15, height: 1.5));
    }
    return _RichLessonText(segments: segs, terms: terms, onTapTerm: onTapTerm);
  }
}

class _RichLessonText extends StatefulWidget {
  const _RichLessonText({required this.segments, required this.terms, required this.onTapTerm});
  final List<Segment> segments;
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  State<_RichLessonText> createState() => _RichLessonTextState();
}

class _RichLessonTextState extends State<_RichLessonText> {
  final List<TapGestureRecognizer> _recognizers = [];

  void _clear() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    const base = TextStyle(color: pMuted, fontSize: 15, height: 1.5);
    final spans = <InlineSpan>[];
    for (final seg in widget.segments) {
      final term = seg.termId == null ? null : widget.terms[seg.termId];
      if (term != null) {
        final rec = TapGestureRecognizer()..onTap = () => widget.onTapTerm(term);
        _recognizers.add(rec);
        spans.add(TextSpan(
          text: seg.text,
          style: base.copyWith(color: pTeal, decoration: TextDecoration.underline),
          recognizer: rec,
        ));
      } else {
        spans.add(TextSpan(text: seg.text, style: base));
      }
    }
    return Text.rich(TextSpan(children: spans));
  }
}
