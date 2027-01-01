import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import 'circulation_lesson_content.dart';
import 'heart_explorer_view.dart';
import 'simulations/circulation_model.dart';
import 'valve_lesson_content.dart' show valveGlossary;

Widget flowPanel(List<Widget> children) => Builder(
  builder: (context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: pTeal,
          onPrimary: pBackground,
          secondary: pTeal,
        ),
        chipTheme: theme.chipTheme.copyWith(
          selectedColor: pTeal.withValues(alpha: .25),
          checkmarkColor: pTeal,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: cardDecoration(),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: pMuted),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 9,
            children: children,
          ),
        ),
      ),
    );
  },
);

Widget flowHeading(String title) => Text(
  title,
  style: const TextStyle(
    color: pTeal,
    fontSize: 19,
    fontWeight: FontWeight.bold,
  ),
);

class FlowOverview extends StatelessWidget {
  const FlowOverview({super.key, this.onStart});
  final VoidCallback? onStart;
  @override
  Widget build(BuildContext context) => flowPanel([
    flowHeading(tr('تتبّع خلية دم', 'Follow a Blood Cell')),
    Text(
      tr(
        'تتبّع خلية واحدة من القلب إلى الرئتين والأنسجة ثم إلى نقطة البداية.',
        'Trace one cell from the heart through the lungs and tissues and back to its starting point.',
      ),
    ),
    FilledButton.icon(
      onPressed: onStart,
      icon: const Icon(Icons.play_arrow),
      label: Text(tr('ابدأ الرحلة', 'Start Journey')),
    ),
    ExpansionTile(
      title: Text(tr('أهداف التعلم', 'Learning objectives')),
      children: [
        for (final goal in const <FlowText>[
          (
            'Trace one complete circuit back to systemic tissues.',
            'تتبع دورة كاملة حتى العودة إلى أنسجة الجسم.',
          ),
          (
            'Distinguish pulmonary circulation from systemic circulation.',
            'ميّز الدوران الرئوي من الدوران الجهازي.',
          ),
          (
            'Identify each chamber and valve in sequence.',
            'حدد الحجرات والصمامات بالترتيب.',
          ),
          (
            'Explain where blood gains and delivers oxygen.',
            'اشرح أين يكتسب الدم الأكسجين وأين يسلمه.',
          ),
          (
            'Predict how a narrowed or leaking valve changes flow.',
            'توقع تأثير تضيق صمام أو تسربه على الجريان.',
          ),
        ])
          Text('• ${flowText(goal)}'),
      ],
    ),
    for (final mode in [
      CirculationCircuit.pulmonary,
      CirculationCircuit.systemic,
    ])
      Text(
        '${circuitName(mode)} · ${mode == CirculationCircuit.pulmonary ? tr('البطين الأيمن ← الرئتان ← الأذين الأيسر', 'Right ventricle → lungs → left atrium') : tr('البطين الأيسر ← الأنسجة ← الأذين الأيمن', 'Left ventricle → tissues → right atrium')}',
      ),
    Text(
      tr(
        'الشرايين تحمل الدم بعيداً عن القلب والأوردة تعيده. تحمل الشرايين الرئوية دماً فقيراً بالأكسجين نحو الرئتين، وتعيد الأوردة الرئوية دماً غنياً بالأكسجين. يحدث التبادل في الشعيرات.',
        'Arteries carry blood away from the heart and veins bring it back. Pulmonary arteries carry oxygen-poor blood to the lungs. Pulmonary veins return oxygen-rich blood. Capillaries are the exchange sites.',
      ),
    ),
    Text(
      tr(
        'الأحمر والأزرق رمزان تعليميان. الصمامات تحد من الجريان العكسي والحجرات تستقبل الدم أو تضخه.',
        'Red and blue are teaching colors. Chambers receive or pump blood, and valves limit backward flow.',
      ),
    ),
    ExpansionTile(
      title: Text(tr('الدورة كاملة', 'Complete route')),
      children: [
        Text(
          CirculationModel.route(
            CirculationCircuit.full,
          ).map(flowName).join(' $flowArrow '),
        ),
      ],
    ),
    ExpansionTile(
      title: Text(tr('مسرد تفاعلي', 'Interactive glossary')),
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final node in circulationPath)
              ActionChip(
                label: Text(flowName(node)),
                onPressed: () => _definition(
                  context,
                  flowName(node),
                  flowText(flowFacts[node.id]!),
                ),
              ),
            for (final term in valveGlossary.entries.take(8))
              ActionChip(
                label: Text(flowText(term.key)),
                onPressed: () => _definition(
                  context,
                  flowText(term.key),
                  flowText(term.value),
                ),
              ),
          ],
        ),
      ],
    ),
    Wrap(
      spacing: 8,
      children: [
        for (final source in flowReferences.entries)
          TextButton(
            onPressed: () => launchUrl(Uri.parse(source.value)),
            child: Text(source.key),
          ),
      ],
    ),
  ]);
}

void _definition(BuildContext context, String title, String definition) =>
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(definition),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('إغلاق', 'Close')),
          ),
        ],
      ),
    );

class FlowAnatomy extends StatefulWidget {
  const FlowAnatomy({super.key});
  @override
  State<FlowAnatomy> createState() => _FlowAnatomyState();
}

class _FlowAnatomyState extends State<FlowAnatomy> {
  int stage = 0;
  @override
  Widget build(BuildContext context) {
    final node = circulationPath[stage];
    return flowPanel([
      AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        child: Column(
          key: ValueKey(node.id),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: _monitor(circulationPath, stage, 1),
        ),
      ),
      if (_external(node)) _exchangeGraphic(node, .5, true),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          OutlinedButton(
            onPressed: () =>
                setState(() => stage = CirculationModel.previousIndex(stage)),
            child: Text(tr('السابق', 'Previous')),
          ),
          OutlinedButton(
            onPressed: () =>
                setState(() => stage = CirculationModel.nextIndex(stage)),
            child: Text(tr('التالي', 'Next')),
          ),
          if (!_external(node))
            FilledButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (ctx) => Dialog(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 740),
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(12),
                      children: [
                        Row(
                          children: [
                            Expanded(child: flowHeading(flowName(node))),
                            IconButton(
                              tooltip: tr('إغلاق', 'Close'),
                              onPressed: () => Navigator.pop(ctx),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                        SizedBox(
                          height: (MediaQuery.sizeOf(ctx).height * .52).clamp(
                            175.0,
                            420.0,
                          ),
                          child: heartExplorerView(
                            lessonId: 3,
                            simulationState: {
                              'journey': true,
                              'structureId': node.id,
                              'cameraRevision': 1,
                              'focus': true,
                              'exposed': true,
                              'reducedMotion': MediaQuery.disableAnimationsOf(
                                ctx,
                              ),
                            },
                          ),
                        ),
                        Text(flowText(flowFacts[node.id]!)),
                      ],
                    ),
                  ),
                ),
              ),
              child: Text(tr('عرض ثلاثي الأبعاد', 'View in 3D')),
            ),
        ],
      ),
    ]);
  }
}

bool _external(CirculationNode node) => node.id == 'body' || node.id == 'lungs';
const _poor = Color(0xff57aaff);
const _rich = Color(0xffff5b71);
Color _oxygen(OxygenationState value) =>
    value == OxygenationState.oxygenRich ? _rich : _poor;
String _oxygenText(OxygenationState value) =>
    value == OxygenationState.oxygenRich
    ? tr('غني بالأكسجين', 'Oxygen-rich')
    : tr('فقير بالأكسجين', 'Oxygen-poor');

List<Widget> _monitor(List<CirculationNode> route, int stage, double fraction) {
  final node = route[stage];
  final canonical = CirculationModel.nodeIds.indexOf(node.id);
  final previous = stage == 0
      ? CirculationModel.nodeAt(CirculationModel.previousIndex(canonical))
      : route[stage - 1];
  final next = stage + 1 < route.length
      ? route[stage + 1]
      : CirculationModel.nodeAt(canonical + 1);
  final oxygen = node.id == 'body' && stage == 0 || fraction >= 1
      ? node.oxygenation
      : CirculationModel.arrivingAt(node);
  return [
    flowHeading('${stage + 1} / ${route.length} · ${flowName(node)}'),
    Text(
      _external(node)
          ? '${_oxygenText(CirculationModel.arrivingAt(node))} $flowArrow ${_oxygenText(node.oxygenation)}'
          : _oxygenText(oxygen),
      style: TextStyle(color: _oxygen(oxygen)),
    ),
    Text('${flowName(previous)} $flowArrow ${flowName(node)} $flowArrow ${flowName(next)}'),
    Text(switch (node.id) {
      'tricuspid' => tr('عبور القلب الأيمن', 'Right-heart transfer'),
      'mitral' => tr('عبور القلب الأيسر', 'Left-heart transfer'),
      _ => circuitName(
        CirculationModel.route(CirculationCircuit.pulmonary).contains(node)
            ? CirculationCircuit.pulmonary
            : CirculationCircuit.systemic,
      ),
    }),
    Text(flowText(flowFacts[node.id]!)),
    if (node.id == 'tricuspid' ||
        node.id == 'mitral' ||
        node.id.endsWith('_valve'))
      Text(
        tr(
          'الصمام مفتوح لمرور الخلية في هذه المرحلة التعليمية.',
          'The valve opens for this teaching passage.',
        ),
      ),
  ];
}

class FlowLab extends StatefulWidget {
  const FlowLab({super.key, this.simulator = false});
  final bool simulator;
  @override
  State<FlowLab> createState() => _FlowLabState();
}

class _FlowLabState extends State<FlowLab> with SingleTickerProviderStateMixin {
  late final clock = AnimationController(vsync: this)
    ..addStatusListener(_onStatus);
  CirculationCircuit circuit = CirculationCircuit.full;
  bool playing = false, loop = true, exposed = true, practice = false;
  static bool _guideDismissed = false;
  bool focusMode = false, followCamera = false;
  late bool guide = !_guideDismissed;
  double speed = 1;
  int cameraRevision = 0, question = 0, score = 0;
  String? answer;
  List<CirculationNode> get route => CirculationModel.route(circuit);

  void _onStatus(AnimationStatus status) {
    if (!playing || status != AnimationStatus.completed) return;
    if (loop) {
      clock.value = 0;
      _play();
    } else if (mounted) {
      setState(() => playing = false);
    }
  }

  void _play() => clock.animateTo(
    1,
    duration: Duration(
      milliseconds: ((1 - clock.value) * route.length * 1650 / speed)
          .round()
          .clamp(1, 60000),
    ),
  );

  void _seek(int stage) {
    clock.stop();
    clock.value = stage.clamp(0, route.length - 1) / route.length;
    if (playing) _play();
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: clock,
    builder: (context, _) {
      final offset = clock.value * route.length;
      final stage = offset.floor().clamp(0, route.length - 1);
      final fraction = offset - stage;
      final node = route[stage];
      final next = stage + 1 < route.length ? route[stage + 1] : null;
      final external = _external(node) || next != null && _external(next);
      final progress = (fraction * 48).floor() / 48;
      final reducedMotion = MediaQuery.disableAnimationsOf(context);
      final picks = [
        'tricuspid',
        'pulmonary_valve',
        'right_ventricle',
        'pulmonary_veins',
        'aortic_valve',
      ];
      final target = picks[question % picks.length];
      void pick(String id) {
        if (practice) {
          if (answer != null || question >= picks.length) return;
          if (!CirculationModel.nodeIds.contains(id) ||
              id == 'body' ||
              id == 'lungs') {
            return;
          }
          setState(() {
            answer = id;
            if (id == target) score++;
          });
        } else {
          final index = route.indexWhere((node) => node.id == id);
          if (index >= 0) _seek(index);
        }
      }

      final width = MediaQuery.sizeOf(context).width;
      final viewer = SizedBox(
        height: width < 520
            ? 325
            : width < 850
            ? 420
            : 500,
        child: heartExplorerView(
          lessonId: 3,
          onStructureSelected: pick,
          simulationState: {
            'journey': true,
            'structureId': practice
                ? (answer == null ? null : target)
                : node.id,
            'exposed': exposed,
            'practice': practice,
            'cameraRevision': followCamera && !reducedMotion && !practice
                ? '$cameraRevision:$stage'
                : cameraRevision,
            'focus': followCamera && !reducedMotion && !practice,
            'reducedMotion': reducedMotion,
            'trail': !reducedMotion,
            'flowProgress': progress,
            'oxygenation': node.oxygenation.name,
            if (widget.simulator && !external && next != null)
              'path': [node.id, next.id],
            if (widget.simulator && !_external(node))
              'valveAxis': _valveAxis(node),
          },
        ),
      );
      final monitor = flowPanel(
        practice
            ? [
                if (question == picks.length) ...[
                  flowHeading(
                    '${tr('النتيجة', 'Score')} $score / ${picks.length}',
                  ),
                  OutlinedButton(
                    onPressed: () => setState(() {
                      question = score = 0;
                      answer = null;
                    }),
                    child: Text(tr('إعادة المحاولة', 'Retry')),
                  ),
                ] else ...[
                  flowHeading(
                    '${question + 1} / ${picks.length} · ${tr('حدد', 'Locate')} ${flowName(circulationPath.firstWhere((node) => node.id == target))}',
                  ),
                  if (answer != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        answer == target
                            ? tr('صحيح', 'Correct')
                            : tr('غير صحيح', 'Incorrect'),
                        style: TextStyle(
                          color: answer == target
                              ? const Color(0xff59e29e)
                              : const Color(0xffff8585),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (answer != target)
                      Text(
                        '${tr('الإجابة الصحيحة', 'Correct structure')} · ${flowName(circulationPath.firstWhere((node) => node.id == target))}',
                      ),
                    Text(flowText(flowFacts[target]!)),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        question++;
                        answer = null;
                      }),
                      child: Text(tr('السؤال التالي', 'Next Question')),
                    ),
                  ],
                ],
              ]
            : _monitor(route, stage, fraction),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          flowPanel([
            flowHeading(tr('تتبّع خلية دم', 'Follow a Blood Cell')),
            if (widget.simulator && guide)
              Row(
                children: [
                  const Icon(Icons.info_outline, color: pTeal),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      tr(
                        'شغّل المسار أو اسحب المؤشر. اسحب القلب لتدويره. يمكنك تشغيل متابعة الكاميرا أو إعادة ضبط العرض.',
                        'Play or scrub the journey. Drag the heart to rotate. Camera follow is optional, and Reset View restores the full heart.',
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('إغلاق الدليل', 'Dismiss guide'),
                    onPressed: () => setState(() {
                      guide = false;
                      _guideDismissed = true;
                    }),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            if (!widget.simulator)
              Wrap(
                spacing: 8,
                children: [
                  for (final option in [false, true])
                    ChoiceChip(
                      label: Text(
                        option
                            ? tr('تدريب', 'Practice')
                            : tr('استكشاف', 'Explore'),
                      ),
                      selected: practice == option,
                      onSelected: (_) => setState(() {
                        practice = option;
                        answer = null;
                        question = score = 0;
                      }),
                    ),
                ],
              ),
            if (!practice)
              CircuitChips(
                value: circuit,
                onChanged: (value) => setState(() {
                  playing = false;
                  clock.stop();
                  clock.value = 0;
                  circuit = value;
                }),
              ),
            if (widget.simulator) ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton(
                    onPressed: () => setState(() {
                      playing = !playing;
                      if (playing) {
                        if (clock.value == 1) clock.value = 0;
                        _play();
                      } else {
                        clock.stop();
                      }
                    }),
                    child: Text(
                      playing ? tr('إيقاف مؤقت', 'Pause') : tr('تشغيل', 'Play'),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: stage > 0 ? () => _seek(stage - 1) : null,
                    child: Text(tr('السابق', 'Previous')),
                  ),
                  OutlinedButton(
                    onPressed: stage < route.length - 1
                        ? () => _seek(stage + 1)
                        : null,
                    child: Text(tr('التالي', 'Next')),
                  ),
                  OutlinedButton(
                    key: const ValueKey('flow-playback-restart'),
                    onPressed: () => _seek(0),
                    child: Text(tr('إعادة التشغيل', 'Restart')),
                  ),
                  FilterChip(
                    label: Text(tr('تكرار', 'Loop')),
                    selected: loop,
                    onSelected: (value) => setState(() => loop = value),
                  ),
                  for (final value in [.5, 1.0, 2.0])
                    ChoiceChip(
                      label: Text('$value×'),
                      selected: speed == value,
                      onSelected: (_) => setState(() {
                        speed = value;
                        if (playing) _play();
                      }),
                    ),
                ],
              ),
              Slider(
                key: const ValueKey('flow-journey-timeline'),
                value: clock.value,
                semanticFormatterCallback: (value) => flowName(
                  route[(value * route.length).floor().clamp(
                    0,
                    route.length - 1,
                  )],
                ),
                onChanged: (value) {
                  clock.stop();
                  clock.value = value;
                  if (playing && value < 1) {
                    _play();
                  } else if (playing) {
                    setState(() => playing = false);
                  }
                },
              ),
            ],
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  label: Text(tr('إظهار البنى الداخلية', 'Expose interior')),
                  selected: exposed,
                  onSelected: (value) => setState(() => exposed = value),
                ),
                OutlinedButton(
                  onPressed: () => setState(() {
                    followCamera = false;
                    cameraRevision++;
                  }),
                  child: Text(tr('ضبط العرض', 'Reset View')),
                ),
                if (widget.simulator) ...[
                  FilterChip(
                    label: Text(tr('وضع التركيز', 'Focus Mode')),
                    selected: focusMode,
                    onSelected: (value) => setState(() => focusMode = value),
                  ),
                  FilterChip(
                    label: Text(tr('متابعة بالكاميرا', 'Follow with camera')),
                    selected: followCamera,
                    onSelected: reducedMotion
                        ? null
                        : (value) => setState(() {
                            followCamera = value;
                            cameraRevision++;
                          }),
                  ),
                ],
              ],
            ),
          ]),
          LayoutBuilder(
            builder: (context, size) => size.maxWidth >= 850
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      Expanded(child: viewer),
                      SizedBox(width: 310, child: monitor),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: practice ? [monitor, viewer] : [viewer, monitor],
                  ),
          ),
          if (!practice && !focusMode)
            _routePanel(
              route,
              practice ? null : node.id,
              next,
              practice ? 0 : fraction,
              pick,
            ),
          if (widget.simulator && !focusMode) ...[
            Text(
              tr(
                'المسار ونشاط الصمامات للتعليم، ولا يمثلان توقيت نبضة أو ديناميكا الموائع. الأزرق والأحمر لونان تعليميان.',
                'The route and valve motion illustrate a cell’s journey. They do not simulate heartbeat timing or fluid dynamics. Blue and red are teaching colors.',
              ),
            ),
            const FlowPathBuilder(),
          ],
        ],
      );
    },
  );
}

List<String>? _valveAxis(CirculationNode node) {
  if (node.id != 'tricuspid' &&
      node.id != 'mitral' &&
      !node.id.endsWith('_valve')) {
    return null;
  }
  final i = CirculationModel.nodeIds.indexOf(node.id);
  return [circulationPath[i - 1].id, node.id, circulationPath[i + 1].id];
}

Widget _exchangeGraphic(CirculationNode node, double progress, bool active) {
  final incoming = _oxygen(CirculationModel.arrivingAt(node));
  final outgoing = _oxygen(node.oxygenation);
  final explanation = node.id == 'lungs'
      ? tr(
          'يدخل الأكسجين ويخرج ثاني أكسيد الكربون',
          'O₂ enters blood · CO₂ leaves blood',
        )
      : tr(
          'يصل الأكسجين إلى الأنسجة ويدخل ثاني أكسيد الكربون إلى الدم',
          'O₂ reaches tissues · CO₂ enters blood',
        );
  return Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: pBackground,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: active ? pTeal : pCardBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 7,
      children: [
        Row(
          spacing: 8,
          children: [
            Icon(
              node.id == 'lungs' ? Icons.air : Icons.hub_outlined,
              color: pTeal,
            ),
            Expanded(
              child: Text(
                flowName(node),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        Text(explanation),
        LayoutBuilder(
          builder: (context, size) => SizedBox(
            height: 20,
            child: Stack(
              children: [
                Center(
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      gradient: LinearGradient(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        colors: [incoming, outgoing],
                      ),
                    ),
                  ),
                ),
                if (active)
                  PositionedDirectional(
                    start:
                        (size.maxWidth - 14).clamp(0.0, double.infinity) *
                        progress.clamp(0.0, 1.0),
                    top: 3,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color.lerp(incoming, outgoing, progress),
                        border: Border.all(color: Colors.white),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                _oxygenText(CirculationModel.arrivingAt(node)),
                style: TextStyle(color: incoming),
              ),
            ),
            Flexible(
              child: Text(
                _oxygenText(node.oxygenation),
                style: TextStyle(color: outgoing),
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

Widget _routePanel(
  List<CirculationNode> route,
  String? active,
  CirculationNode? next,
  double fraction,
  ValueChanged<String> pick,
) => flowPanel([
  flowHeading(tr('خريطة الدورة الدموية', 'Circulation map')),
  Text(
    tr(
      'اختر محطة لتفحصها. الأحمر والأزرق رمزان تعليميان للأكسجة.',
      'Select a stop to inspect it. Red and blue are teaching colors for oxygenation.',
    ),
  ),
  for (final node in route.where(_external).toSet())
    _exchangeGraphic(
      node,
      active == node.id ? fraction : 0,
      active == node.id || next?.id == node.id,
    ),
  SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final (i, node) in route.indexed) ...[
          if (i > 0)
            Icon(
              Icons.arrow_forward,
              size: 17,
              color: _oxygen(CirculationModel.arrivingAt(node)),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: OutlinedButton(
              onPressed: () => pick(node.id),
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                  color: active == node.id ? pTeal : pCardBorder,
                ),
                backgroundColor: active == node.id
                    ? pTeal.withValues(alpha: .13)
                    : pBackground,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
              ),
              child: Column(
                spacing: 4,
                children: [
                  Text(
                    '${i + 1}',
                    style: TextStyle(color: _oxygen(node.oxygenation)),
                  ),
                  Text(flowName(node)),
                ],
              ),
            ),
          ),
        ],
      ],
    ),
  ),
]);

class CircuitChips extends StatelessWidget {
  const CircuitChips({super.key, required this.value, required this.onChanged});
  final CirculationCircuit value;
  final ValueChanged<CirculationCircuit> onChanged;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final mode in CirculationCircuit.values)
        ChoiceChip(
          label: Text(circuitName(mode)),
          selected: value == mode,
          onSelected: (_) => onChanged(mode),
        ),
    ],
  );
}

class FlowPathBuilder extends StatefulWidget {
  const FlowPathBuilder({super.key});
  @override
  State<FlowPathBuilder> createState() => _FlowPathBuilderState();
}

class _FlowPathBuilderState extends State<FlowPathBuilder> {
  CirculationCircuit mode = CirculationCircuit.full;
  final chosen = <CirculationNode>[];
  final search = TextEditingController();
  bool expanded = false, checked = false;
  List<CirculationNode> get expected => CirculationModel.route(mode);
  List<CirculationNode> get sequence => [expected.first, ...chosen];

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void restart() {
    chosen.clear();
    search.clear();
    expanded = checked = false;
  }

  @override
  Widget build(BuildContext context) {
    final available = expected.skip(1).toList();
    for (final node in chosen) {
      available.remove(node);
    }
    available.sort((a, b) => flowName(a).compareTo(flowName(b)));
    final visible = available
        .where(
          (node) => flowName(
            node,
          ).toLowerCase().contains(search.text.trim().toLowerCase()),
        )
        .toList();
    final complete = available.isEmpty;
    final mistake = checked
        ? CirculationModel.firstMistake(
            mode,
            sequence.map((node) => node.id).toList(),
          )
        : null;
    return flowPanel([
      flowHeading(tr('بناء المسار', 'Path Builder')),
      CircuitChips(
        value: mode,
        onChanged: (value) => setState(() {
          mode = value;
          restart();
        }),
      ),
      Text(
        '${tr('خطوات المسار', 'Route steps')} · ${sequence.length}/${expected.length}',
      ),
      LinearProgressIndicator(
        value: sequence.length / expected.length,
        color: pTeal,
      ),
      for (final (i, node) in sequence.indexed) ...[
        if (i > 0)
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: Icon(Icons.south, size: 16, color: pMuted),
          ),
        Row(
          spacing: 10,
          children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: pTrack,
              foregroundColor: pTeal,
              child: Text('${i + 1}'),
            ),
            Expanded(child: Text(flowName(node))),
            if (checked)
              Icon(
                sequence[i].id == expected[i].id
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                semanticLabel: sequence[i].id == expected[i].id
                    ? tr('صحيح', 'Correct position')
                    : tr('غير صحيح', 'Incorrect position'),
                color: sequence[i].id == expected[i].id
                    ? const Color(0xff59e29e)
                    : const Color(0xffff8585),
              ),
          ],
        ),
        if (checked && node.id != expected[i].id)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 38),
            child: Text(
              '${flowName(expected[i])} · ${flowText(flowFacts[expected[i].id]!)}',
            ),
          ),
      ],
      if (!complete)
        OutlinedButton.icon(
          key: const ValueKey('flow-next-selector'),
          onPressed: () => setState(() {
            expanded = !expanded;
            search.clear();
          }),
          icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
          label: Text(tr('اختر البنية التالية', 'Select the next structure')),
        ),
      if (expanded && !complete)
        Material(
          color: pBackground,
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: pCardBorder),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: search,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    labelText: tr('ابحث عن بنية', 'Search structures'),
                  ),
                ),
                if (visible.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(tr('لا نتائج', 'No matching structures')),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 210),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final node in visible)
                          ListTile(
                            key: ValueKey('flow-pick-${node.id}'),
                            dense: true,
                            title: Text(flowName(node)),
                            onTap: () => setState(() {
                              chosen.add(node);
                              expanded = checked = false;
                              search.clear();
                            }),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          FilledButton(
            onPressed: complete && !checked
                ? () => setState(() => checked = true)
                : null,
            child: Text(tr('تحقق من التسلسل', 'Check Sequence')),
          ),
          OutlinedButton(
            onPressed: chosen.isEmpty
                ? null
                : () => setState(() {
                    chosen.removeLast();
                    checked = false;
                  }),
            child: Text(tr('تراجع', 'Undo')),
          ),
          OutlinedButton(
            onPressed: () => setState(restart),
            child: Text(tr('إعادة التشغيل', 'Restart')),
          ),
          if (mistake != null)
            OutlinedButton(
              onPressed: () => setState(() {
                chosen.removeRange(mistake - 1, chosen.length);
                checked = false;
              }),
              child: Text(tr('أعد من الخطأ', 'Retry from mismatch')),
            ),
        ],
      ),
      if (checked)
        Semantics(
          liveRegion: true,
          child: Text(
            mistake == null
                ? tr('التسلسل صحيح', 'Sequence correct')
                : '${tr('راجع الخطوة', 'Check step')} ${mistake + 1} · ${flowName(expected[mistake])}',
          ),
        ),
    ]);
  }
}
