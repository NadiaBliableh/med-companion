// واجهة الأنشطة الثلاثة في OSCE Prep: «أسئلة الممتحن»، «اكتشاف الخطأ»، «ترتيب الخطوات».
// الحالة كلها في prep_activities.dart (Dart خالص)؛ هنا عرضها فقط. الجلسة تملكها شاشة
// الدرس، فتبقى كما هي إذا غادر المتعلّم الشاشة وعاد.
import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_cards.dart' show learnBad, learnGood;
import '../profile/profile_theme.dart';
import 'prep_activities.dart';
import 'prep_content_text.dart';
import 'prep_models.dart';

const Color _amber = Color(0xFFFBBF24);
const Color _ink = Color(0xFF04121A);

const TextStyle _body = TextStyle(color: Colors.white, fontSize: 15, height: 1.45);
const TextStyle _muted = TextStyle(color: pMuted, fontSize: 13.5, height: 1.45);

final ButtonStyle _primary = ElevatedButton.styleFrom(
  backgroundColor: pTeal,
  foregroundColor: _ink,
  disabledBackgroundColor: pTrack,
  disabledForegroundColor: pMuted,
  minimumSize: const Size.fromHeight(46),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

final ButtonStyle _outline = OutlinedButton.styleFrom(
  foregroundColor: pTeal,
  side: const BorderSide(color: pTeal),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

BoxDecoration _box(Color border, {Color? fill}) => BoxDecoration(
      color: fill ?? pTrack.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: border),
    );

// ── أسئلة الممتحن ────────────────────────────────────────────────────────────

/// «أسئلة الممتحن»: أسئلة سريعة بعدّاد تنازلي. الإجابة مخفية حتى «كشف الإجابة»،
/// ثم تقييم ذاتي (عرفتها / ترددت / لم أعرفها). [onFinished] عند انتهاء كل جولة.
class PrepVivaView extends StatefulWidget {
  const PrepVivaView({
    super.key,
    required this.session,
    required this.questions,
    required this.onFinished,
  });
  final VivaSession session;
  final List<PrepExaminerQuestion> questions;
  final VoidCallback onFinished;

  @override
  State<PrepVivaView> createState() => _PrepVivaViewState();
}

class _PrepVivaViewState extends State<PrepVivaView> {
  Timer? _timer;

  VivaSession get _s => widget.session;

  @override
  void initState() {
    super.initState();
    if (_s.phase == VivaPhase.running) _run(); // عودة إلى جولة لم تنتهِ
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // العدّاد يعمل فقط بعد «بدء»، ويتوقف عند مغادرة الشاشة.
  void _run() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(_s.tick);
      if (_s.phase == VivaPhase.finished) _finish();
    });
  }

  void _finish() {
    _timer?.cancel();
    _timer = null;
    widget.onFinished();
  }

  void _start() {
    setState(_s.start);
    if (_s.phase == VivaPhase.running) {
      _run();
    } else {
      _finish();
    }
  }

  void _rate(VivaRating r) {
    setState(() => _s.rate(r));
    if (_s.phase == VivaPhase.finished) _finish();
  }

  PrepExaminerQuestion? _question(String? id) {
    for (final q in widget.questions) {
      if (q.id == id) return q;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => switch (_s.phase) {
        VivaPhase.ready => _ready(),
        VivaPhase.running => _running(),
        VivaPhase.finished => _finished(),
      };

  Widget _clock({bool big = true}) {
    final low = _s.phase == VivaPhase.running && _s.remainingSeconds <= 30;
    return Text(_s.clock,
        key: const ValueKey('viva-clock'),
        textDirection: TextDirection.ltr,
        style: TextStyle(
            color: low ? learnBad : pTeal,
            fontSize: big ? 40 : 26,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()]));
  }

  Widget _ready() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('أسئلة سريعة كما في جزء النقاش داخل الغرفة. الإجابة تُقال بصوت مسموع أولاً، ثم «كشف الإجابة» والتقييم الذاتي.',
                'Rapid questions, as in the discussion part of the room. The answer is said out loud first, then revealed and self-rated.'),
            style: _muted,
          ),
          const SizedBox(height: 16),
          Center(child: _clock()),
          Center(
            child: Text(
                tr('${widget.questions.length} أسئلة', '${widget.questions.length} questions'),
                style: _muted),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            key: const ValueKey('viva-start'),
            onPressed: _start,
            style: _primary,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(tr('بدء الأسئلة', 'Start the questions'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ],
      );

  Widget _running() {
    final q = _question(_s.currentId);
    final n = _s.questionIds.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _clock(big: false),
            const Spacer(),
            Text('${_s.index + 1}/$n',
                key: const ValueKey('viva-position'),
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: pMuted, fontSize: 14, fontWeight: FontWeight.w700)),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: _s.totalSeconds == 0 ? 0 : _s.remainingSeconds / _s.totalSeconds,
            minHeight: 5,
            backgroundColor: pTrack,
            valueColor: AlwaysStoppedAnimation(_s.remainingSeconds <= 30 ? learnBad : pTeal),
          ),
        ),
        const SizedBox(height: 16),
        PrepContentText(q?.question.text ?? '',
            textKey: ValueKey('viva-question-${q?.id}'),
            style: const TextStyle(
                color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700, height: 1.4)),
        const SizedBox(height: 14),
        if (!_s.revealed)
          OutlinedButton.icon(
            key: const ValueKey('viva-reveal'),
            onPressed: () => setState(_s.reveal),
            style: _outline.copyWith(minimumSize: const WidgetStatePropertyAll(Size.fromHeight(46))),
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: Text(tr('كشف الإجابة', 'Reveal the answer')),
          )
        else ...[
          Container(
            key: const ValueKey('viva-answer'),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: _box(pTeal.withValues(alpha: 0.5), fill: pField),
            child: PrepContentText(q?.answer.text ?? '', style: _body),
          ),
          const SizedBox(height: 12),
          Text(tr('التقييم الذاتي', 'Self-rating'), style: _muted),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                  child: PrepRateButton(
                      rating: VivaRating.knew,
                      icon: Icons.check_circle,
                      color: learnGood,
                      label: tr('عرفتها', 'I knew it'),
                      onTap: _rate)),
              const SizedBox(width: 8),
              Expanded(
                  child: PrepRateButton(
                      rating: VivaRating.unsure,
                      icon: Icons.psychology_alt_outlined,
                      color: _amber,
                      label: tr('ترددت', 'Not sure'),
                      onTap: _rate)),
              const SizedBox(width: 8),
              Expanded(
                  child: PrepRateButton(
                      rating: VivaRating.missed,
                      icon: Icons.cancel,
                      color: learnBad,
                      label: tr('لم أعرفها', 'Missed it'),
                      onTap: _rate)),
            ],
          ),
        ],
      ],
    );
  }

  Widget _finished() {
    final missed = _s.missedIds;
    final unreached = _s.unreachedIds.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          key: const ValueKey('viva-done'),
          children: [
            Icon(_s.timeUp ? Icons.timer_off_outlined : Icons.flag_outlined, color: pTeal, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(_s.timeUp ? tr('انتهى الوقت', 'Time is up') : tr('انتهت الأسئلة', 'All questions done'),
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
                child: _Count(
                    code: 'knew', value: _s.count(VivaRating.knew), color: learnGood, label: tr('عرفتها', 'Knew'))),
            const SizedBox(width: 8),
            Expanded(
                child: _Count(
                    code: 'unsure', value: _s.count(VivaRating.unsure), color: _amber, label: tr('ترددت', 'Not sure'))),
            const SizedBox(width: 8),
            Expanded(
                child: _Count(
                    code: 'missed', value: _s.count(VivaRating.missed), color: learnBad, label: tr('لم أعرفها', 'Missed'))),
          ],
        ),
        if (unreached > 0) ...[
          const SizedBox(height: 10),
          Text(tr('أسئلة لم يكفِ لها الوقت: $unreached', 'Questions not reached in time: $unreached'),
              key: const ValueKey('viva-unreached'), style: _muted),
        ],
        if (missed.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(children: [
            const Icon(Icons.bookmark_added_outlined, color: pTeal, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Text(tr('حُفظت في قائمة «للمراجعة لاحقاً»:', 'Saved to the "review later" list:'),
                  style: const TextStyle(color: pTeal, fontSize: 14, fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 6),
          for (final id in missed)
            Padding(
              key: ValueKey('viva-missed-$id'),
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                      padding: EdgeInsets.only(top: 8), child: Icon(Icons.circle, size: 6, color: learnBad)),
                  const SizedBox(width: 8),
                  Expanded(child: PrepContentText(_question(id)?.question.text ?? id, style: _muted)),
                ],
              ),
            ),
        ],
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('viva-again'),
          onPressed: _start,
          style: _outline,
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(tr('جولة جديدة', 'Another round')),
        ),
      ],
    );
  }
}

/// زر التقييم الذاتي بعد كشف الإجابة. عام لتستعمله خطة الدراسة أيضًا (study_screens.dart).
class PrepRateButton extends StatelessWidget {
  const PrepRateButton({
    super.key,
    required this.rating,
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });
  final VivaRating rating;
  final IconData icon;
  final Color color;
  final String label;
  final ValueChanged<VivaRating> onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('viva-rate-${rating.code}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => onTap(rating),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            decoration: _box(color.withValues(alpha: 0.7), fill: color.withValues(alpha: 0.10)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color, size: 24),
                const SizedBox(height: 4),
                Text(label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      );
}

class _Count extends StatelessWidget {
  const _Count({required this.code, required this.value, required this.color, required this.label});
  final String code;
  final int value;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        decoration: _box(color.withValues(alpha: 0.6), fill: color.withValues(alpha: 0.08)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$value',
                key: ValueKey('viva-count-$code'),
                style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w800)),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(color: pMuted, fontSize: 12.5)),
          ],
        ),
      );
}

// ── اكتشاف الخطأ ─────────────────────────────────────────────────────────────

/// «اكتشاف الخطأ»: أداء مكتوب لطالب، والمتعلّم يختار الجمل الخاطئة ثم «تحقق».
/// بعد التحقق: شرح لكل خطأ والنتيجة.
class PrepSpotView extends StatefulWidget {
  const PrepSpotView({super.key, required this.session, required this.spot, this.onChanged});
  final SpotSession session;
  final PrepSpot spot;
  final VoidCallback? onChanged; // بعد «تحقق» أو «إعادة المحاولة»

  @override
  State<PrepSpotView> createState() => _PrepSpotViewState();
}

class _PrepSpotViewState extends State<PrepSpotView> {
  SpotSession get _s => widget.session;

  @override
  Widget build(BuildContext context) {
    final total = _s.mistakeCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.spot.intro.isEmpty) PrepContentText(widget.spot.intro.text, style: _muted),
        const SizedBox(height: 6),
        Text(tr('عدد الأخطاء في النص: $total', 'Mistakes in the text: $total'),
            key: const ValueKey('spot-total'),
            style: const TextStyle(color: pTeal, fontSize: 13.5, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        for (final seg in widget.spot.segments) _segment(seg),
        const SizedBox(height: 4),
        if (!_s.checked)
          ElevatedButton.icon(
            key: const ValueKey('spot-check'),
            onPressed: _s.selected.isEmpty
                ? null
                : () {
                    setState(_s.check);
                    widget.onChanged?.call();
                  },
            style: _primary,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: Text(tr('تحقق', 'Check'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          )
        else ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: _box((_s.perfect ? learnGood : pTeal).withValues(alpha: 0.6), fill: pField),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('النتيجة: ${_s.score} من $total', 'Score: ${_s.score} of $total'),
                    key: const ValueKey('spot-score'),
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(
                  tr('أخطاء مكتشفة: ${_s.found} · لم تُكتشف: ${_s.missed} · جمل سليمة اختيرت: ${_s.falseAlarms}',
                      'Found: ${_s.found} · missed: ${_s.missed} · correct sentences picked: ${_s.falseAlarms}'),
                  key: const ValueKey('spot-detail'),
                  style: _muted,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('spot-reset'),
            onPressed: () {
              setState(_s.reset);
              widget.onChanged?.call();
            },
            style: _outline,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(tr('إعادة المحاولة', 'Try again')),
          ),
        ],
      ],
    );
  }

  Widget _segment(PrepSpotSegment seg) {
    final picked = _s.selected.contains(seg.id);
    final verdict = _s.checked ? _s.verdict(seg.id) : null;
    final (Color border, IconData? icon, String? note) = switch (verdict) {
      null => (picked ? pTeal : pCardBorder, picked ? Icons.flag : Icons.outlined_flag, null),
      SpotVerdict.found => (learnGood, Icons.check_circle, tr('خطأ مكتشف', 'Mistake found')),
      SpotVerdict.missed => (learnBad, Icons.error_outline, tr('خطأ لم يُكتشف', 'Mistake missed')),
      SpotVerdict.falseAlarm => (_amber, Icons.info_outline, tr('هذه الجملة سليمة', 'This sentence is fine')),
      SpotVerdict.fine => (pCardBorder, null, null),
    };
    final explain = verdict == SpotVerdict.found || verdict == SpotVerdict.missed ? seg.explanation : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: Semantics(
          selected: picked,
          child: InkWell(
            key: ValueKey('spot-seg-${seg.id}'),
            borderRadius: BorderRadius.circular(12),
            onTap: _s.checked ? null : () => setState(() => _s.toggle(seg.id)),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: _box(border,
                  fill: verdict == null && !picked ? null : border.withValues(alpha: 0.08)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PrepContentText(seg.text.text, style: _body),
                        if (note != null) ...[
                          const SizedBox(height: 6),
                          Text(note,
                              key: ValueKey('spot-verdict-${seg.id}'),
                              style: TextStyle(color: border, fontSize: 13, fontWeight: FontWeight.w700)),
                        ],
                        if (explain != null) ...[
                          const SizedBox(height: 2),
                          PrepContentText(explain.text, textKey: ValueKey('spot-why-${seg.id}'), style: _muted),
                        ],
                      ],
                    ),
                  ),
                  if (icon != null) ...[
                    const SizedBox(width: 8),
                    Icon(icon, color: verdict == null && !picked ? pMuted : border, size: 20),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── ترتيب الخطوات ────────────────────────────────────────────────────────────

/// «ترتيب الخطوات»: خطوات الفحص مخلوطة، تُسحب (أو تُحرَّك بالأسهم) إلى ترتيبها الصحيح.
/// التصحيح فوري: الخطوة التي في مكانها تتلوّن بعد كل حركة.
class PrepOrderView extends StatefulWidget {
  const PrepOrderView({
    super.key,
    required this.session,
    required this.titleOf,
    this.onChanged,
    this.onReset,
  });
  final OrderSession session;
  final String Function(String id) titleOf;
  final VoidCallback? onChanged;
  final VoidCallback? onReset; // خلط جديد (شاشة الدرس تنشئ جلسة جديدة)

  @override
  State<PrepOrderView> createState() => _PrepOrderViewState();
}

class _PrepOrderViewState extends State<PrepOrderView> {
  OrderSession get _s => widget.session;

  void _move(VoidCallback change) {
    setState(change);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final n = _s.current.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('خطوات الفحص مخلوطة. المطلوب: سحبها من المقبض، أو تحريكها بالأسهم، إلى ترتيبها الصحيح.',
              'The examination steps are shuffled. The task: drag them by the handle, or move them with the arrows, into the right order.'),
          style: _muted,
        ),
        const SizedBox(height: 8),
        Text(tr('في مكانها الصحيح: ${_s.inPlaceCount} من $n', 'In the right place: ${_s.inPlaceCount} of $n'),
            key: const ValueKey('order-count'),
            style: TextStyle(
                color: _s.solved ? learnGood : pTeal, fontSize: 13.5, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: n,
          onReorderItem: (from, to) => _move(() => _s.move(from, to)),
          proxyDecorator: (child, _, _) => Material(color: Colors.transparent, child: child),
          itemBuilder: (context, i) => _row(i),
        ),
        if (_s.solved) ...[
          const SizedBox(height: 4),
          Container(
            key: const ValueKey('order-solved'),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: _box(learnGood.withValues(alpha: 0.6), fill: learnGood.withValues(alpha: 0.08)),
            child: Row(
              children: [
                const Icon(Icons.check_circle, color: learnGood, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                      tr('الترتيب صحيح · عدد الحركات: ${_s.moves}', 'Correct order · moves: ${_s.moves}'),
                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
          if (widget.onReset != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('order-reset'),
              onPressed: widget.onReset,
              style: _outline,
              icon: const Icon(Icons.shuffle, size: 18),
              label: Text(tr('خلط جديد', 'Shuffle again')),
            ),
          ],
        ],
      ],
    );
  }

  Widget _row(int i) {
    final id = _s.current[i];
    final ok = _s.inPlace(i);
    final solved = _s.solved;
    return Padding(
      key: ValueKey('order-item-$id'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 4, 6),
        decoration: _box(ok ? learnGood.withValues(alpha: 0.7) : pCardBorder,
            fill: ok ? learnGood.withValues(alpha: 0.08) : null),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: (ok ? learnGood : pTeal).withValues(alpha: 0.12),
                shape: BoxShape.circle,
                border: Border.all(color: (ok ? learnGood : pTeal).withValues(alpha: 0.5)),
              ),
              child: ok
                  ? Icon(Icons.check, key: ValueKey('order-ok-$id'), color: learnGood, size: 16)
                  : Text('${i + 1}',
                      style: const TextStyle(color: pTeal, fontSize: 13, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(widget.titleOf(id),
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
              ),
            ),
            if (!solved) ...[
              _arrow('order-up-$id', Icons.keyboard_arrow_up, tr('للأعلى', 'Move up'),
                  i == 0 ? null : () => _move(() => _s.nudge(i, -1))),
              _arrow('order-down-$id', Icons.keyboard_arrow_down, tr('للأسفل', 'Move down'),
                  i == _s.current.length - 1 ? null : () => _move(() => _s.nudge(i, 1))),
              ReorderableDragStartListener(
                index: i,
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.drag_indicator, color: pMuted, size: 22),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _arrow(String key, IconData icon, String tip, VoidCallback? onTap) => IconButton(
        key: ValueKey(key),
        onPressed: onTap,
        icon: Icon(icon),
        iconSize: 22,
        color: pTeal,
        disabledColor: pTrack,
        tooltip: tip,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 36),
      );
}
