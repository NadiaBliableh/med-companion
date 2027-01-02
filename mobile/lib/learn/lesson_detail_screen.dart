import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../ai_tutor/ai_tutor.dart';

import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'heart_explorer_view.dart';
import 'interactive_cardiovascular_lesson.dart';
import 'circulation_lesson_lab.dart';
import 'circulation_lesson_review.dart';
import 'cardiac_cycle_lesson.dart';
import 'cardiac_review.dart';
import 'valve_lesson_lab.dart';
import 'chamber_cutaway.dart';
import 'heart_url.dart';
import 'heart_webview.dart';
import 'learn_service.dart';
import 'learn_widgets.dart';
import 'lesson_ending.dart';
import 'lesson_models.dart';
import 'cardiovascular_learning_panels.dart';
import 'simulations/simulation_lab_view.dart';

/// GET /learning/lessons/{id} : شاشة تفاصيل الدرس (Phase 1).
/// 5 تابات؛ Overview و Core Anatomy فقط لهما محتوى، والباقي "Coming soon".
class LessonDetailScreen extends StatefulWidget {
  const LessonDetailScreen({
    super.key,
    required this.api,
    required this.lessonId,
    required this.lessonTitle,
    required this.onSignedOut,
    this.lessonKey,
    this.interactiveLessonNumber,
  });

  final ProfileApi api;
  final int lessonId;
  final String lessonTitle; // يظهر أثناء التحميل
  final VoidCallback onSignedOut;

  /// مفتاح الدرس الثابت (lesson_key) من الخادم؛ يُرسَل للمدرّس الذكي.
  final String? lessonKey;
  final int? interactiveLessonNumber;

  @override
  State<LessonDetailScreen> createState() => _LessonDetailScreenState();
}

/// دروس القلب التفاعلية 02–05 (شغل Nadia) حسب مفتاح الدرس الثابت (lesson_key،
/// migration 015)، لا حسب العنوان الإنجليزي ولا رقم الـid في القاعدة.
const Map<String, int> interactiveLessonNumbers = {
  'cv_valves_great_vessels': 2,
  'cv_blood_flow': 3,
  'cv_cardiac_cycle': 4,
  'cv_conduction_system': 5,
};

// (key, labelEn, labelAr) — الترتيب الثابت للمراحل الخمس.
const List<List<String>> _kTabs = [
  ['overview', 'Overview', 'نظرة عامة'],
  ['core_anatomy', 'Core Anatomy', 'التشريح الأساسي'],
  ['visual_lab', 'Visual Lab', 'المختبر البصري'],
  ['three_d_lab', '3D Lab', 'مختبر ثلاثي الأبعاد'],
  ['review', 'Review', 'مراجعة'],
];

/// Visual Lab — مقطع القلب الأمامي بلا تسميات، خلفية شفافة (SVG كما هو).
/// "Diagram of the human heart (no labels)" by Stenemo — CC BY-SA 4.0,
/// via Wikimedia Commons. يُعرض دون أي تعديل على الملف؛ النقاط طبقة UI منفصلة.
/// نسبة العرض/الارتفاع من viewBox الأصلي 532.8988×640.78052 (طولية).
const double _kHeartAspect = 532.8988 / 640.78052;
const String _kHeartAsset = 'assets/heart_coronal_nolabels.svg';

/// نقاط الحجرات الأربع بإحداثيات normalized (dx, dy) على الصورة الجديدة،
/// مربوطة بالـstructure_key المستخدم في بطاقات الدرس. [key, dx, dy]
const List<List<Object>> _kChamberPins = [
  ['right_atrium', 0.25, 0.50],
  ['right_ventricle', 0.31, 0.70],
  ['left_atrium', 0.62, 0.43],
  ['left_ventricle', 0.66, 0.68],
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
    _updateTutorContext('overview');
    appLanguage.addListener(_onLanguageChanged);
    _load();
  }

  @override
  void dispose() {
    appLanguage.removeListener(_onLanguageChanged);
    if (aiTutorContext.value['lesson_id'] == widget.lessonId) {
      aiTutorContext.value = <String, dynamic>{};
    }
    super.dispose();
  }

  void _updateTutorContext(String tab) {
    aiTutorContext.value = <String, dynamic>{
      // lesson_id محلي فقط (لمعرفة الشاشة عند الإغلاق)؛ الخادم يعتمد lesson_key.
      'lesson_id': widget.lessonId,
      if (widget.lessonKey != null) 'lesson_key': widget.lessonKey,
      'tab': tab,
      'activity': tab == 'review' ? 'lesson review' : 'lesson study',
    };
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
      // Learn page: this lesson was opened (and finished, if the server says so).
      recordServerLesson(detail.lessonKey ?? widget.lessonKey, finished: detail.status == 'completed');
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
          lessonKey: detail.lessonKey,
          description: detail.description,
          canOpen: detail.canOpen,
          isAvailable: detail.isAvailable,
          status: status,
          sections: detail.sections,
          terms: detail.terms,
          sources: detail.sources,
        );
      });
      recordServerLesson(detail.lessonKey ?? widget.lessonKey, finished: status == 'completed');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('تم تعليم الدرس مكتملًا.', 'Lesson marked as completed.'),
          ),
        ),
      );
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (mounted) widget.onSignedOut();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _marking = false);
    }
  }

  Future<void> _openInteractiveLesson() async {
    final lessonNumber = widget.interactiveLessonNumber;
    final detail = _detail;
    if (lessonNumber == null || detail == null) return;
    aiTutorContext.value = <String, dynamic>{
      'lesson_id': widget.lessonId,
      if (widget.lessonKey != null) 'lesson_key': widget.lessonKey,
      'tab': 'three_d_lab',
      'activity': 'interactive simulation',
    };
    if (detail.status == 'not_started') {
      if (!await _markInProgress(detail)) return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => InteractiveCardiovascularLesson(
          lessonId: lessonNumber,
          title: detail.title,
        ),
      ),
    );
    if (mounted) _updateTutorContext(_selectedKey);
  }

  void _selectSection(String key) {
    setState(() => _selectedKey = key);
    _updateTutorContext(key);
    final detail = _detail;
    if (key == 'three_d_lab' &&
        widget.interactiveLessonNumber != null &&
        detail?.status == 'not_started') {
      _markInProgress(detail!);
    }
  }

  Future<bool> _markInProgress(LessonDetail detail) async {
    try {
      final status = await _service.markInProgress(detail.id);
      if (!mounted) return false;
      setState(() {
        _detail = LessonDetail(
          id: detail.id,
          title: detail.title,
          lessonKey: detail.lessonKey,
          description: detail.description,
          canOpen: detail.canOpen,
          isAvailable: detail.isAvailable,
          status: status,
          sections: detail.sections,
          terms: detail.terms,
          sources: detail.sources,
        );
      });
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (mounted) widget.onSignedOut();
      return false;
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    return mounted;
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
                term.plural == null
                    ? _glossaryLabel(term.id)
                    : '${_glossaryLabel(term.id)} · ${_glossaryLabel(term.plural!)}',
                style: const TextStyle(
                  color: pTeal,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                term.definition,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  height: 1.4,
                ),
              ),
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
        floatingActionButton: AiTutorLauncher(api: widget.api),
        body: GradientBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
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
      label: Text(
        tr('رجوع', 'Back'),
        style: const TextStyle(color: pTeal, fontSize: 16),
      ),
    ),
  );

  Widget _body() {
    final detail = _detail;
    if (detail == null) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: _backRow(),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: pTeal))
                : ErrorRetry(
                    message:
                        _error ??
                        tr('تعذّر تحميل الدرس.', 'Could not load the lesson.'),
                    retryLabel: tr('إعادة المحاولة', 'Retry'),
                    onRetry: _load,
                  ),
          ),
        ],
      );
    }

    final termMap = {for (final t in detail.terms) t.id: t};
    final section = detail.sectionByKey(_selectedKey);

    // Visual Lab (فرونت فقط): يُبنى فوق حجرات core_anatomy + رسم مرخّص مُجمّع.
    // يُفعّل فقط إن توفّرت الحجرات الأربع المطلوبة لوضع النقاط.
    final coreSection = detail.sectionByKey('core_anatomy');
    final chambers = coreSection == null
        ? const <LessonBlock>[]
        : coreSection.blocks.where((b) => b.contentType == 'chamber').toList();
    final chamberByKey = {
      for (final b in chambers)
        if ((b.structureKey ?? '').isNotEmpty) b.structureKey!.toLowerCase(): b,
    };
    final visualLabReady =
        widget.interactiveLessonNumber != null ||
        _kChamberPins.every((p) => chamberByKey.containsKey(p[0] as String));

    // 3D Lab: المستكشف داخل iframe على الويب، وداخل WebView (/heart/) على أندرويد/iOS.
    final threeDReady = threeDLabReady(
      heart3DAvailable: heart3DAvailable,
      interactiveLessonNumber: widget.interactiveLessonNumber,
    );

    final valveLesson = widget.interactiveLessonNumber == 2;
    final flowLesson = widget.interactiveLessonNumber == 3;
    final cardiacLesson = widget.interactiveLessonNumber == 4;
    final key = detail.lessonKey ?? widget.lessonKey;
    final chamberReview = widget.interactiveLessonNumber == null &&
        (key == 'cv_heart_chambers' ||
            (key == null && widget.lessonTitle == 'Heart Chambers'));
    final enabledKeys = {
      for (final s in detail.sections) s.key,
      if (valveLesson || flowLesson || cardiacLesson) 'core_anatomy',
      if (visualLabReady) 'visual_lab',
      if (threeDReady) 'three_d_lab',
      if (widget.interactiveLessonNumber != null || chamberReview) 'review',
    };
    final onVisualLab = _selectedKey == 'visual_lab' && visualLabReady;
    final onThreeDLab = _selectedKey == 'three_d_lab' && threeDReady;
    final onReview =
        _selectedKey == 'review' && widget.interactiveLessonNumber != null;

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
              child: Text(
                detail.title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _statusChip(detail.status),
          ],
        ),
        if ((detail.description ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            detail.description!,
            style: const TextStyle(color: pMuted, fontSize: 15),
          ),
        ],
        const SizedBox(height: 16),
        // شريط التابات
        if (widget.interactiveLessonNumber != null) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey('open-interactive-cardiovascular-lesson'),
              onPressed: _openInteractiveLesson,
              icon: const Icon(Icons.favorite_outline),
              label: Text(tr('افتح الدرس التفاعلي', 'Open interactive lesson')),
            ),
          ),
        ],
        _TabBarRow(
          selectedKey: _selectedKey,
          enabledKeys: enabledKeys,
          onSelect: _selectSection,
        ),
        const SizedBox(height: 16),
        // محتوى التاب
        if (chamberReview && _selectedKey == 'review') ...[
          if (section != null)
            ReadingWidth(child: _SectionBlocks(section: section, terms: termMap, onTapTerm: _onTapTerm)),
          const CardiacReview(questions: chamberQuestions),
        ]
        else if (cardiacLesson && _selectedKey == 'overview')
          CardiacOverview(onStart: () => _selectSection('three_d_lab'))
        else if (cardiacLesson && _selectedKey == 'core_anatomy')
          const CardiacCycleLesson(key: ValueKey('cycle-anatomy'), workspace: CardiacWorkspace.anatomy)
        else if (cardiacLesson && onVisualLab)
          const CardiacCycleLesson(key: ValueKey('cycle-visual'), workspace: CardiacWorkspace.explore)
        else if (cardiacLesson && onThreeDLab)
          const CardiacCycleLesson(key: ValueKey('cycle-simulator'), workspace: CardiacWorkspace.simulator)
        else if (cardiacLesson && onReview)
          const CardiacReview(questions: cycleQuestions)
        else if (flowLesson && _selectedKey == 'core_anatomy')
          const FlowAnatomy()
        else if (flowLesson && onThreeDLab) ...[
          const FlowLab(
            key: ValueKey('circulation-simulator'),
            simulator: true,
          ),
          const SizedBox(height: 12),
          const FlowClinicalCases(),
        ] else if (flowLesson && onVisualLab)
          const FlowLab(key: ValueKey('circulation-visual-lab'))
        else if (flowLesson && onReview)
          const FlowReview()
        else if (valveLesson && _selectedKey == 'core_anatomy')
          ValveAnatomy(detail: detail)
        else if (valveLesson && onThreeDLab)
          const ValveLab(pressureLab: true)
        else if (valveLesson && onVisualLab)
          const ValveLab()
        else if (valveLesson && onReview)
          const ValveReview()
        else if (onThreeDLab)
          _ThreeDLabTab(lessonId: widget.interactiveLessonNumber)
        else if (onReview)
          CardiovascularReviewPanel(lessonId: widget.interactiveLessonNumber!)
        else if (onVisualLab)
          widget.interactiveLessonNumber != null
              ? CardiovascularVisualLab(
                  lessonId: widget.interactiveLessonNumber!,
                )
              : _VisualLabTab(chamberByKey: chamberByKey)
        else if (section == null)
          const _ComingSoonTab()
        else if (section.key == 'overview')
          _OverviewTab(section: section, terms: termMap, onTapTerm: _onTapTerm)
        else if (section.key == 'core_anatomy')
          ReadingWidth(
            child: _CoreAnatomyTab(
              section: section,
              terms: termMap,
              onTapTerm: _onTapTerm,
            ),
          )
        else
          ReadingWidth(
            child: _SectionBlocks(
              section: section,
              terms: termMap,
              onTapTerm: _onTapTerm,
            ),
          ),
        if (valveLesson && _selectedKey == 'overview') ...[
          const SizedBox(height: 12),
          const ValveOverview(),
        ],
        if (flowLesson && _selectedKey == 'overview') ...[
          const SizedBox(height: 12),
          FlowOverview(onStart: () => _selectSection('three_d_lab')),
        ],
        const SizedBox(height: 20),
        // المسرد الكامل (مرجع)
        if (detail.terms.isNotEmpty) ReadingWidth(child: _GlossarySection(terms: detail.terms)),
        // المصادر
        if (detail.sources.isNotEmpty) ...[
          const SizedBox(height: 16),
          ReadingWidth(child: _SourcesSection(sources: detail.sources)),
        ],
        const SizedBox(height: 20),
        ReadingWidth(maxWidth: PageWidth.form, child: _markButton(detail.status)),
        // The shared lesson ending (same widget as the other lesson kinds), after the lesson is completed.
        if (detail.status == 'completed' && key != null) ...[
          const SizedBox(height: 20),
          ReadingWidth(
            child: LessonEnding(
              lessonId: key,
              title: detail.title,
              keyPoints: [
                for (final s in detail.sections)
                  for (final b in s.blocks)
                    if ((b.keyPoint ?? '').trim().isNotEmpty) b.keyPoint!.trim(),
              ],
            ),
          ),
          // Room for the floating AI Tutor button, so it does not cover the next-step button.
          const SizedBox(height: 80),
        ],
      ],
    );
  }

  Widget _statusChip(String status) {
    switch (status) {
      case 'completed':
        return InfoChip(highlight: true, label: tr('مكتمل', 'Completed'));
      case 'in_progress':
        return InfoChip(
          highlight: true,
          label: tr('قيد التعلّم', 'In progress'),
        );
      default:
        return InfoChip(label: tr('لم يبدأ', 'Not started'));
    }
  }

  Widget _markButton(String status) {
    final done = status == 'completed';
    final btn = SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: (done || _marking) ? null : _markCompleted,
        style: ElevatedButton.styleFrom(
          backgroundColor: pTeal,
          disabledBackgroundColor: pTrack,
          foregroundColor: const Color(0xFF04121A),
          disabledForegroundColor: pMuted,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: _marking
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0xFF04121A),
                ),
              )
            : Text(
                done
                    ? tr('مكتمل ✓', 'Completed ✓')
                    : tr('علّمت مكتمل', 'Mark as completed'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
      ),
    );
    // توهّج تركوازي خلف الزر عندما يكون قابلًا للنقر فقط.
    return (done || _marking)
        ? btn
        : TealGlow(radius: 14, opacity: 0.34, blur: 24, child: btn);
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
                    SnackBar(
                      content: Text(
                        tr(
                          'هذه المرحلة قيد التطوير.',
                          'This stage is coming soon.',
                        ),
                      ),
                    ),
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
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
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
                  child: Text(
                    tr('قريبًا', 'Soon'),
                    style: const TextStyle(color: pMuted, fontSize: 10),
                  ),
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
      child: Text(
        tr('هذه المرحلة قيد التطوير.', 'This stage is coming soon.'),
        style: const TextStyle(color: pMuted, fontSize: 15),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// تاب Overview
// ---------------------------------------------------------------------------

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({
    required this.section,
    required this.terms,
    required this.onTapTerm,
  });
  final LessonSection section;
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: AdaptiveGrid(
        maxColumns: 2,
        minItemWidth: 330,
        spacing: 14,
        children: [
          for (final b in section.blocks) _TextBlock(block: b, terms: terms, onTapTerm: onTapTerm),
        ],
      ),
    );
  }
}

class _TextBlock extends StatelessWidget {
  const _TextBlock({
    required this.block,
    required this.terms,
    required this.onTapTerm,
  });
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
            Text(
              block.title!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (isList)
            ...text
                .split('\n')
                .where((l) => l.trim().isNotEmpty)
                .map(
                  (line) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '•  ',
                          style: TextStyle(color: pTeal, fontSize: 15),
                        ),
                        Expanded(
                          child: Text(
                            line.trim(),
                            style: const TextStyle(
                              color: pMuted,
                              fontSize: 15,
                              height: 1.4,
                            ),
                          ),
                        ),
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
  const _CoreAnatomyTab({
    required this.section,
    required this.terms,
    required this.onTapTerm,
  });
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
    var recIdx = c.columns.indexWhere(
      (x) => x.toLowerCase().contains('receiv'),
    );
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
          _IntroBlock(
            block: b,
            terms: widget.terms,
            onTapTerm: widget.onTapTerm,
          ),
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
            onPrev: _chamberIndex > 0
                ? () => setState(() => _chamberIndex--)
                : null,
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
        if (think?.thinkReveal != null)
          _ThinkRevealCard(data: think!.thinkReveal!),
      ],
    );
  }
}

class _IntroBlock extends StatelessWidget {
  const _IntroBlock({
    required this.block,
    required this.terms,
    required this.onTapTerm,
  });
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
            Text(
              block.title!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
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
          // العنوان + زر "View in 3D" (يلتفّ تحت العنوان على الشاشة الضيّقة)
          LayoutBuilder(
            builder: (context, c) {
              final show3D =
                  heart3DAvailable &&
                  _kChamberPins.any((pin) => pin.first == block.structureKey);
              final titleRow = Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (index + 1).toString().padLeft(2, '0'),
                    style: const TextStyle(
                      color: pTeal,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      block.title ?? '',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              );
              if (!show3D) return titleRow;
              final btn = _View3DButton(block: block);
              // ضيّق؟ ضع الزر تحت العنوان، وإلا بجانبه.
              if (c.maxWidth < 340) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [titleRow, const SizedBox(height: 8), btn],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: titleRow),
                  const SizedBox(width: 8),
                  btn,
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if ((block.abbreviation ?? '').isNotEmpty)
                InfoChip(highlight: true, label: block.abbreviation!),
              if ((block.keyPoint ?? '').isNotEmpty)
                InfoChip(label: block.keyPoint!),
            ],
          ),
          if (rs != null && (rs[0].isNotEmpty || rs[1].isNotEmpty)) ...[
            const SizedBox(height: 14),
            if (rs[0].isNotEmpty)
              _ioRow(tr('يستقبل من', 'Receives from'), rs[0]),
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
        child: Text(
          label,
          style: const TextStyle(
            color: pMuted,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      Expanded(
        child: Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14.5,
            height: 1.35,
          ),
        ),
      ),
    ],
  );
}

/// زر "View in 3D" على بطاقة الحجرة — يفتح نافذة العارض المركّز على تلك الحجرة.
class _View3DButton extends StatelessWidget {
  const _View3DButton({required this.block});
  final LessonBlock block;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: () => _openChamber3D(context, block),
      icon: const Icon(Icons.view_in_ar, size: 18),
      label: Text(tr('عرض ثلاثي الأبعاد', 'View in 3D')),
      style: TextButton.styleFrom(
        foregroundColor: pTeal,
        backgroundColor: pTrack,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: pCardBorder),
        ),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// نافذة 3D فوق الدرس: نفس عارض Heart Explorer في وضع العرض المركّز على الحجرة.
/// الإغلاق يرجع لنفس البطاقة وموضع القراءة (النافذة طبقة فوقية، بلا تنقّل).
void _openChamber3D(BuildContext context, LessonBlock block) {
  final abbr = (block.abbreviation ?? '').trim();
  final title = abbr.isEmpty ? (block.title ?? '') : '${block.title} ($abbr)';
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.82),
    builder: (ctx) {
      final h = MediaQuery.of(ctx).size.height;
      return Directionality(
        textDirection: appTextDirection,
        child: Dialog(
          backgroundColor: pCard,
          insetPadding: const EdgeInsets.all(12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: pCardBorder),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 760, maxHeight: h * 0.92),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 6, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.view_in_ar, color: pTeal, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: tr('إغلاق', 'Close'),
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close, color: pMuted),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(18),
                    ),
                    child: Container(
                      color: pBackground,
                      child: heartExplorerView(view: block.structureKey),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _ChamberNav extends StatelessWidget {
  const _ChamberNav({
    required this.index,
    required this.total,
    this.onPrev,
    this.onNext,
  });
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
            foregroundColor: pTeal,
            disabledForegroundColor: pMuted,
          ),
        ),
        Text(
          tr('${index + 1} من $total', '${index + 1} of $total'),
          style: const TextStyle(color: pMuted, fontSize: 13),
        ),
        TextButton(
          onPressed: onNext,
          style: TextButton.styleFrom(
            foregroundColor: pTeal,
            disabledForegroundColor: pMuted,
          ),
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
            Text(
              block.title!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 22,
              headingRowHeight: 40,
              dataRowMinHeight: 38,
              dataRowMaxHeight: 60,
              headingTextStyle: const TextStyle(
                color: pTeal,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
              dataTextStyle: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
              ),
              dividerThickness: 0.5,
              columns: [
                for (final col in c.columns) DataColumn(label: Text(col)),
              ],
              rows: [
                for (final row in c.rows)
                  DataRow(
                    cells: [
                      for (var i = 0; i < c.columns.length; i++)
                        DataCell(Text(i < row.length ? row[i] : '')),
                    ],
                  ),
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
              Text(
                tr('فكّر', 'Think'),
                style: const TextStyle(
                  color: pTeal,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            widget.data.prompt,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          if (_revealed)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: pTrack,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                widget.data.explanation,
                style: const TextStyle(
                  color: pMuted,
                  fontSize: 14.5,
                  height: 1.45,
                ),
              ),
            )
          else
            OutlinedButton(
              onPressed: () => setState(() => _revealed = true),
              style: OutlinedButton.styleFrom(
                foregroundColor: pTeal,
                side: const BorderSide(color: pTeal),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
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
  const _SectionBlocks({
    required this.section,
    required this.terms,
    required this.onTapTerm,
  });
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
// تاب Visual Lab — تحديد الحجرات الأربع على رسم داخلي (Explore / Practice)
// ---------------------------------------------------------------------------

// أسئلة Practice: [targetKey, promptEn, promptAr, hintEn, hintAr].
// نوعان: تحديد بالاسم، وتحديد بالوظيفة.
const List<List<String>> _kPracticeQuestions = [
  [
    'right_atrium',
    'Tap the Right atrium.',
    'اضغط على الأذين الأيمن (Right atrium).',
    "It is the upper chamber on the heart's right side — your left on the image — above the tricuspid valve.",
    'إنه الحجرة العلوية على يمين القلب (يسار الصورة)، فوق الصمام ثلاثي الشرف.',
  ],
  [
    'right_ventricle',
    'Tap the chamber that pumps blood to the lungs.',
    'اضغط على الحجرة التي تضخّ الدم إلى الرئتين.',
    'Follow the pulmonary trunk — it leaves the right ventricle (lower left).',
    'تتبّع الجذع الرئوي — يخرج من البطين الأيمن (أسفل اليسار).',
  ],
  [
    'left_atrium',
    'Tap the Left atrium.',
    'اضغط على الأذين الأيسر (Left atrium).',
    'It receives the pulmonary veins — the upper chamber on the left (upper right of the image).',
    'يستقبل الأوردة الرئوية — الحجرة العلوية على اليسار (أعلى يمين الصورة).',
  ],
  [
    'left_ventricle',
    'Tap the chamber that supplies the systemic circulation.',
    'اضغط على الحجرة التي تغذّي الدوران الجهازي.',
    'It is the thick-walled chamber that pumps into the aorta (lower right).',
    'إنها الحجرة سميكة الجدار التي تضخّ في الأبهر (أسفل اليمين).',
  ],
];

class _VisualLabTab extends StatefulWidget {
  const _VisualLabTab({required this.chamberByKey});
  final Map<String, LessonBlock> chamberByKey; // structure_key -> بطاقة الحجرة

  @override
  State<_VisualLabTab> createState() => _VisualLabTabState();
}

class _VisualLabTabState extends State<_VisualLabTab> {
  bool _practice = false;

  // Explore
  String? _selectedKey;

  // Practice
  int _qIndex = 0;
  String? _tappedKey;
  bool _correct = false;
  bool _wrong = false;
  bool _missed = false; // ضغط خارج أي حجرة
  bool _finished = false;

  String _title(String key) => widget.chamberByKey[key]?.title ?? key;
  String _abbr(String key) => widget.chamberByKey[key]?.abbreviation ?? '';
  String _func(String key) {
    final b = widget.chamberByKey[key];
    final kp = (b?.keyPoint ?? '').trim();
    if (kp.isNotEmpty) return kp;
    final t = (b?.text ?? '').trim();
    final dot = t.indexOf('. ');
    return dot > 0 ? t.substring(0, dot + 1) : t;
  }

  void _onExploreTap(String? key) {
    setState(() => _selectedKey = key);
  }

  void _onPracticeTap(String? key) {
    if (_correct || _finished) return; // لا بدّ من "التالي"
    setState(() {
      if (key == null) {
        _missed = true;
        _wrong = false;
        _tappedKey = null;
        return;
      }
      _missed = false;
      _tappedKey = key;
      final target = _kPracticeQuestions[_qIndex][0];
      if (key == target) {
        _correct = true;
        _wrong = false;
      } else {
        _wrong = true;
      }
    });
  }

  void _next() {
    setState(() {
      if (_qIndex >= _kPracticeQuestions.length - 1) {
        _finished = true;
      } else {
        _qIndex++;
      }
      _tappedKey = null;
      _correct = false;
      _wrong = false;
      _missed = false;
    });
  }

  void _restart() {
    setState(() {
      _qIndex = 0;
      _tappedKey = null;
      _correct = false;
      _wrong = false;
      _missed = false;
      _finished = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // حالة الرسم بحسب الوضع.
    String? highlight;
    String? mark;
    Color markColor = pTeal;
    if (!_practice) {
      highlight = _selectedKey;
    } else if (_finished) {
      // لا تمييز خاص
    } else if (_correct) {
      mark = _kPracticeQuestions[_qIndex][0];
      markColor = const Color(0xFF34D399); // أخضر
    } else if (_wrong) {
      mark = _tappedKey;
      markColor = const Color(0xFFF87171); // أحمر
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _modeToggle(),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: cardDecoration(glow: true),
          child: chamberCutaway(
            chamber: highlight ?? mark,
            tone: _correct && _practice
                ? 'correct'
                : _wrong && _practice
                ? 'incorrect'
                : 'explore',
            onSelect: _practice ? _onPracticeTap : _onExploreTap,
            fallback: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _HeartDiagram(
                  highlightKey: highlight,
                  markKey: mark,
                  markColor: markColor,
                  onTapChamber: _practice ? _onPracticeTap : _onExploreTap,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Diagram of the human heart (no labels) by Stenemo — CC BY-SA 4.0, via Wikimedia Commons',
                  style: TextStyle(color: pMuted, fontSize: 11.5, height: 1.3),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (!_practice) _explorePanel() else _practicePanel(),
      ],
    );
  }

  Widget _modeToggle() {
    Widget chip(
      String labelAr,
      String labelEn,
      IconData icon,
      bool active,
      VoidCallback onTap,
    ) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(
              color: active ? pTeal : pTrack,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: active ? const Color(0xFF04121A) : pMuted,
                ),
                const SizedBox(width: 6),
                Text(
                  tr(labelAr, labelEn),
                  style: TextStyle(
                    color: active ? const Color(0xFF04121A) : pMuted,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        chip(
          'استكشاف',
          'Explore',
          Icons.touch_app_outlined,
          !_practice,
          () => setState(() => _practice = false),
        ),
        const SizedBox(width: 10),
        chip(
          'تدرّب',
          'Practice',
          Icons.quiz_outlined,
          _practice,
          () => setState(() => _practice = true),
        ),
      ],
    );
  }

  Widget _explorePanel() {
    final key = _selectedKey;
    if (key == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: cardDecoration(),
        child: Text(
          tr(
            'اختر إحدى الحجرات الأربع لعرض اسمها ووظيفتها.',
            'Select one of the four chambers to see its name and role.',
          ),
          style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4),
        ),
      );
    }
    final abbr = _abbr(key);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _title(key),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (abbr.isNotEmpty) InfoChip(highlight: true, label: abbr),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _func(key),
            style: const TextStyle(color: pMuted, fontSize: 15, height: 1.45),
          ),
        ],
      ),
    );
  }

  Widget _practicePanel() {
    if (_finished) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: cardDecoration(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.verified_outlined,
                  color: Color(0xFF34D399),
                  size: 22,
                ),
                const SizedBox(width: 8),
                Text(
                  tr('أحسنت!', 'Well done!'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'حدّدت الحجرات الأربع جميعها.',
                'You identified all four chambers.',
              ),
              style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _restart,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(tr('إعادة التدرّب', 'Practice again')),
              style: OutlinedButton.styleFrom(
                foregroundColor: pTeal,
                side: const BorderSide(color: pTeal),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final q = _kPracticeQuestions[_qIndex];
    final last = _qIndex >= _kPracticeQuestions.length - 1;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'سؤال ${_qIndex + 1} من ${_kPracticeQuestions.length}',
              'Question ${_qIndex + 1} of ${_kPracticeQuestions.length}',
            ),
            style: const TextStyle(
              color: pTeal,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            tr(q[2], q[1]),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              height: 1.4,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          if (_correct)
            _feedback(
              const Color(0xFF34D399),
              Icons.check_circle_outline,
              tr('إجابة صحيحة', 'Correct'),
              _func(q[0]),
            )
          else if (_wrong)
            _feedback(
              const Color(0xFFF87171),
              Icons.highlight_off,
              tr('ليست الصحيحة — أعد المحاولة', 'Not quite — try again'),
              '${tr('اخترت: ', 'You tapped: ')}${_title(_tappedKey ?? '')}\n${tr(q[4], q[3])}',
            )
          else if (_missed)
            _feedback(
              pMuted,
              Icons.touch_app_outlined,
              tr('اضغط مباشرةً على حجرة', 'Tap directly on a chamber'),
              tr(
                'اختر الحجرة التي تجيب عن السؤال.',
                'Select the chamber that answers the question.',
              ),
            )
          else
            Text(
              tr(
                'اضغط على الحجرة الصحيحة بالأعلى.',
                'Tap the correct chamber above.',
              ),
              style: const TextStyle(
                color: pMuted,
                fontSize: 14.5,
                height: 1.4,
              ),
            ),
          if (_correct) ...[
            const SizedBox(height: 14),
            TealGlow(
              radius: 12,
              opacity: 0.32,
              blur: 22,
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _next,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: pTeal,
                    foregroundColor: const Color(0xFF04121A),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    last ? tr('إنهاء', 'Finish') : tr('التالي', 'Next'),
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _feedback(Color color, IconData icon, String title, String body) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pTrack,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (body.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              body,
              style: const TextStyle(color: pMuted, fontSize: 14, height: 1.45),
            ),
          ],
        ],
      ),
    );
  }
}

/// الرسم التفاعلي: صورة ثابتة الاتجاه + 4 نقاط normalized + كشف اللمس بأقرب حجرة.
class _HeartDiagram extends StatelessWidget {
  const _HeartDiagram({
    required this.onTapChamber,
    this.highlightKey,
    this.markKey,
    this.markColor = pTeal,
  });

  final void Function(String? key) onTapChamber;
  final String? highlightKey; // نقطة مميّزة (Explore المحدّدة)
  final String? markKey; // نقطة بعلامة خاصة (Practice: صح/خطأ)
  final Color markColor;

  // أقرب حجرة لنقطة اللمس (normalized)، أو null إن كانت بعيدة عن الجميع.
  String? _hit(double nx, double ny) {
    String? best;
    double bestD = double.infinity;
    for (final p in _kChamberPins) {
      final ddx = (p[1] as double) - nx;
      final ddy =
          ((p[2] as double) - ny) / _kHeartAspect; // مسافة دائرية بالبكسل
      final d = ddx * ddx + ddy * ddy;
      if (d < bestD) {
        bestD = d;
        best = p[0] as String;
      }
    }
    const r = 0.16; // نصف قطر الإصابة (نسبة من العرض) — مريح للّمس
    return bestD <= r * r ? best : null;
  }

  Widget _pin(String key) {
    final isMark = markKey == key;
    final isHi = highlightKey == key;
    final filled = isMark || isHi;
    final col = isMark ? markColor : pTeal;
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? col : col.withValues(alpha: 0.22),
        border: Border.all(color: Colors.white, width: 2.5),
        boxShadow: [
          const BoxShadow(color: Color(0x73000000), blurRadius: 4),
          // هالة ضوئية حول النقطة المحدّدة فقط
          if (filled)
            BoxShadow(
              color: col.withValues(alpha: 0.6),
              blurRadius: 16,
              spreadRadius: 3,
            ),
        ],
      ),
      child: Center(
        child: isMark
            ? Icon(
                markColor == const Color(0xFF34D399)
                    ? Icons.check
                    : Icons.close,
                size: 17,
                color: const Color(0xFF04121A),
              )
            : Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: filled
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.9),
                ),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (ctx, cons) {
        final w = cons.maxWidth;
        final h = w / _kHeartAspect;
        // الرسم التشريحي يبقى LTR دائمًا (لا ينعكس عند تبديل العربية).
        return Directionality(
          textDirection: TextDirection.ltr,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              width: w,
              height: h,
              child: Stack(
                children: [
                  // الصورة شفافة الخلفية؛ تُعرض فوق خلفية التطبيق الداكنة مباشرة.
                  // تملأ الإطار تمامًا (نسبة الإطار = نسبة الـSVG) فتنطبق إحداثيات النقاط.
                  Positioned.fill(
                    child: SvgPicture.asset(_kHeartAsset, fit: BoxFit.fill),
                  ),
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) => onTapChamber(
                        _hit(d.localPosition.dx / w, d.localPosition.dy / h),
                      ),
                    ),
                  ),
                  for (final p in _kChamberPins)
                    Positioned(
                      left: (p[1] as double) * w - 15,
                      top: (p[2] as double) * h - 15,
                      child: IgnorePointer(child: _pin(p[0] as String)),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// تاب 3D Lab — مستكشف القلب التفاعلي (صفحة ويب داخل iframe، ويب فقط حاليًا)
// ---------------------------------------------------------------------------

class _ThreeDLabTab extends StatelessWidget {
  const _ThreeDLabTab({this.lessonId});

  final int? lessonId;

  @override
  Widget build(BuildContext context) {
    if (lessonId != null) {
      return SimulationLabView(
        key: ValueKey('integrated-cardiovascular-lab-$lessonId'),
        lessonId: lessonId!,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // هيدر بنمط نادية
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.threed_rotation, color: pTeal, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    tr('المستكشف ثلاثي الأبعاد', 'Heart Explorer (3D)'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                tr(
                  'دوّر القلب، قرّب/بعّد، أعد ضبط الكاميرا، واضغط حجرة لتمييزها.',
                  'Rotate the heart, zoom, reset the camera, and tap a chamber to highlight it.',
                ),
                style: const TextStyle(
                  color: pMuted,
                  fontSize: 14.5,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // العارض داخل إطار بثيم مطابق + توهّج ناعم
        Container(
          padding: const EdgeInsets.all(6),
          decoration: cardDecoration(glow: true),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: modelHeight(context, 620, share: 0.65, max: 900),
              width: double.infinity,
              child: heartExplorerView(),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// المسرد والمصادر
// ---------------------------------------------------------------------------

String _glossaryLabel(String identifier) {
  final label = identifier.replaceAll('_', ' ').trim();
  return label.isEmpty
      ? label
      : '${label[0].toUpperCase()}${label.substring(1)}';
}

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
          Text(
            tr('المسرد', 'Glossary'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          for (final t in terms) ...[
            RichText(
              text: TextSpan(
                children: [
                  TextSpan(
                    text: t.plural == null
                        ? '${_glossaryLabel(t.id)}: '
                        : '${_glossaryLabel(t.id)} (${_glossaryLabel(t.plural!)}): ',
                    style: const TextStyle(
                      color: pTeal,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  TextSpan(
                    text: t.definition,
                    style: const TextStyle(
                      color: pMuted,
                      fontSize: 14.5,
                      height: 1.4,
                    ),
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
        Text(
          tr('المصادر', 'Sources'),
          style: const TextStyle(
            color: pMuted,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        for (final s in sources)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '• ${s.title}',
              style: const TextStyle(color: pMuted, fontSize: 13, height: 1.35),
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// نصّ غنيّ: يعرض segments مع كلمات المسرد قابلة للنقر؛ وإلا نصًّا عاديًا.
// ---------------------------------------------------------------------------

class _BlockText extends StatelessWidget {
  const _BlockText({
    required this.block,
    required this.terms,
    required this.onTapTerm,
  });
  final LessonBlock block;
  final Map<String, GlossaryTerm> terms;
  final void Function(GlossaryTerm) onTapTerm;

  @override
  Widget build(BuildContext context) {
    final segs = block.segments;
    if (segs == null || segs.isEmpty) {
      return Text(
        block.text ?? '',
        style: const TextStyle(color: pMuted, fontSize: 15, height: 1.5),
      );
    }
    return _RichLessonText(segments: segs, terms: terms, onTapTerm: onTapTerm);
  }
}

class _RichLessonText extends StatefulWidget {
  const _RichLessonText({
    required this.segments,
    required this.terms,
    required this.onTapTerm,
  });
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
        final rec = TapGestureRecognizer()
          ..onTap = () => widget.onTapTerm(term);
        _recognizers.add(rec);
        spans.add(
          TextSpan(
            text: seg.text,
            style: base.copyWith(
              color: pTeal,
              decoration: TextDecoration.underline,
            ),
            recognizer: rec,
          ),
        );
      } else {
        spans.add(TextSpan(text: seg.text, style: base));
      }
    }
    return Text.rich(TextSpan(children: spans));
  }
}
