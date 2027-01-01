import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'anatomy/valve_lesson_model.dart';
import 'anatomy/valve_review_session.dart';
import 'heart_explorer_view.dart';
import 'lesson_models.dart';
import 'simulations/valve_pressure_model.dart';
import 'valve_lesson_content.dart';
import 'valve_pressure_visualization.dart';

Widget _panel(List<Widget> children) => Builder(
  builder: (context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: pTeal,
          secondary: pTeal,
          onPrimary: pBackground,
        ),
        sliderTheme: theme.sliderTheme.copyWith(
          activeTrackColor: pTeal,
          thumbColor: pTeal,
          inactiveTrackColor: pCardBorder,
        ),
        chipTheme: theme.chipTheme.copyWith(
          selectedColor: pTeal.withValues(alpha: .23),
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
            spacing: 10,
            children: children,
          ),
        ),
      ),
    );
  },
);

Widget _heading(String text) => Text(
  text,
  style: const TextStyle(
    color: pTeal,
    fontWeight: FontWeight.bold,
    fontSize: 18,
  ),
);

class ValveOverview extends StatelessWidget {
  const ValveOverview({super.key});
  @override
  Widget build(BuildContext context) => _panel([
    _heading(tr('أهداف التعلم', 'Learning objectives')),
    for (final objective in const <ValveText>[
      (
        'Identify and locate all four valves on the anatomical heart.',
        'تعرّف الصمامات الأربعة وحدد مواقعها على القلب.',
      ),
      (
        'Distinguish atrioventricular and semilunar valves.',
        'ميّز الصمامات الأذينية البطينية من الهلالية.',
      ),
      (
        'Predict opening and closing from pressure differences.',
        'توقع الفتح والإغلاق من فروق الضغط.',
      ),
      (
        'Identify the great vessels and trace pulmonary and systemic flow.',
        'حدد الأوعية الكبرى وتتبع الدوران الرئوي والجهازي.',
      ),
      (
        'Compare forward-flow restriction and backward leakage.',
        'قارن تقييد الجريان الأمامي بالتسرب الخلفي.',
      ),
    ])
      Text('• ${valveText(objective)}'),
    _heading(tr('مسرد المصطلحات', 'Interactive glossary')),
    Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final term in valveGlossary.entries)
          ActionChip(
            label: Text(valveText(term.key)),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(valveText(term.key)),
                content: Text(valveText(term.value)),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(tr('إغلاق', 'Close')),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
    for (final source in const {
      'NHLBI · Heart anatomy': 'https://www.nhlbi.nih.gov/health/heart/anatomy',
      'NHLBI · Blood flow': 'https://www.nhlbi.nih.gov/health/heart/blood-flow',
      'OpenStax · Heart anatomy':
          'https://openstax.org/books/anatomy-and-physiology-2e/pages/19-1-heart-anatomy',
      'OpenStax · Cardiac cycle':
          'https://openstax.org/books/anatomy-and-physiology-2e/pages/19-3-cardiac-cycle',
    }.entries)
      TextButton(
        onPressed: () => launchUrl(Uri.parse(source.value)),
        child: Text(source.key),
      ),
  ]);
}

class ValveAnatomy extends StatefulWidget {
  const ValveAnatomy({super.key, required this.detail});
  final LessonDetail detail;
  @override
  State<ValveAnatomy> createState() => _ValveAnatomyState();
}

class _ValveAnatomyState extends State<ValveAnatomy> {
  int index = 0;
  @override
  Widget build(BuildContext context) {
    final ids = valveFacts.keys.toList();
    final id = ids[index];
    final valve = index < LessonValve.values.length
        ? LessonValve.values[index]
        : null;
    final backend = widget.detail.sections
        .expand((section) => section.blocks)
        .where(
          (block) =>
              block.title?.toLowerCase() == valveNames[id]!.$1.toLowerCase(),
        );
    return _panel([
      _heading('${index + 1} / ${ids.length} · ${valveName(id)}'),
      if (isEnglish && backend.isNotEmpty && backend.first.text != null)
        Text(backend.first.text!),
      Text(valveText(valveFacts[id]!)),
      if (valve != null) ...[
        Text(
          '${valveName(valve.upstream)} $flowArrow ${valveName(id)} $flowArrow ${valveName(valve.downstream)}',
        ),
        Text(
          valve.oxygenRich
              ? tr('دم غني بالأكسجين', 'Oxygen-rich blood')
              : tr('دم فقير بالأكسجين', 'Oxygen-poor blood'),
        ),
        Text(
          tr(
            'يفتح عندما يتجاوز ضغط المنبع ضغط المصب ويغلق عندما ينعكس الفرق.',
            'Opens when upstream pressure exceeds downstream pressure and closes when the gradient reverses.',
          ),
        ),
      ],
      if (valveGeometry[id] case final limitation?) Text(valveText(limitation)),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          OutlinedButton(
            onPressed: index == 0 ? null : () => setState(() => index--),
            child: Text(tr('السابق', 'Previous')),
          ),
          OutlinedButton(
            onPressed: index == ids.length - 1
                ? null
                : () => setState(() => index++),
            child: Text(tr('التالي', 'Next')),
          ),
          if (id != 'inferior_vena_cava')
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
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: IconButton(
                            tooltip: tr('إغلاق', 'Close'),
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(Icons.close),
                          ),
                        ),
                        ValveLab(initialId: id, focused: true),
                      ],
                    ),
                  ),
                ),
              ),
              child: Text(tr('عرض ثلاثي الأبعاد', 'View in 3D')),
            ),
        ],
      ),
      ExpansionTile(
        title: Text(
          tr('مقارنة الصمامات والأوعية', 'Compare valves and vessels'),
        ),
        children: [
          for (final valve in LessonValve.values)
            ListTile(
              dense: true,
              title: Text(valveName(valve.id)),
              subtitle: Text(
                '${valveName(valve.upstream)} $flowArrow ${valveName(valve.downstream)}',
              ),
            ),
          ListTile(
            title: Text(
              tr('أذيني بطيني مقابل هلالي', 'Atrioventricular vs semilunar'),
            ),
            subtitle: Text(
              tr(
                'الحبال الوترية تدعم الصمامات الأذينية البطينية. لا توجد حبال في الصمامات الهلالية.',
                'Chordae support the AV valves. Semilunar cusps have no chordae.',
              ),
            ),
          ),
          for (final vessel in ids.skip(4))
            ListTile(
              dense: true,
              title: Text(valveName(vessel)),
              subtitle: Text(valveText(valveFacts[vessel]!)),
            ),
        ],
      ),
    ]);
  }
}

class ValveLab extends StatefulWidget {
  const ValveLab({
    super.key,
    this.pressureLab = false,
    this.initialId,
    this.focused = false,
  });
  final bool pressureLab, focused;
  final String? initialId;
  @override
  State<ValveLab> createState() => _ValveLabState();
}

class _ValveLabState extends State<ValveLab> {
  late String? selection = widget.initialId;
  String? get activeId => widget.pressureLab ? valve.id : selection;
  LessonValve valve = LessonValve.tricuspid;
  ValvePhase phase = ValvePhase.filling;
  ValveCondition condition = ValveCondition.normal;
  double upstream = 6, downstream = 3, speed = 1;
  bool playing = true, isolate = false, practice = false;
  bool internalView = true;
  late bool focus = widget.focused || widget.pressureLab;
  late int cameraRevision = focus ? 1 : 0;
  int question = 0, score = 0;
  String? answer;
  final targets = [
    'tricuspid',
    'mitral',
    'pulmonary_valve',
    'pulmonary_veins',
    'aorta',
  ]..shuffle();

  void select(String id) {
    if (practice && (answer != null || question == targets.length)) return;
    if (widget.pressureLab) return;
    if (!valveFacts.containsKey(id)) return;
    setState(() {
      selection = id;
      if (practice) {
        answer = id;
        if (id == targets[question]) score++;
      }
    });
  }

  void selectValve(LessonValve selected) {
    setState(() {
      if (selected != valve) {
        valve = selected;
        applyPreset();
      }
      focus = true;
      cameraRevision++;
    });
  }

  void applyPreset() {
    final (inlet, outlet) = valve.pressures(phase);
    upstream = inlet;
    downstream = outlet;
  }

  void resetPractice() {
    targets.shuffle();
    selection = answer = null;
    question = score = 0;
    isolate = false;
    internalView = true;
  }

  @override
  Widget build(BuildContext context) {
    final pressure = ValvePressureModel(
      upstream: upstream,
      downstream: downstream,
    );
    final flow = lessonValveFlow(pressure, condition);
    final routeValve = widget.pressureLab
        ? valve
        : switch (selection) {
            'tricuspid' || 'venae_cavae' => LessonValve.tricuspid,
            'pulmonary_valve' || 'pulmonary_arteries' => LessonValve.pulmonary,
            'mitral' || 'pulmonary_veins' => LessonValve.mitral,
            'aortic_valve' || 'aorta' => LessonValve.aortic,
            _ => null,
          };
    final state = <String, Object?>{
      'structureId': activeId,
      'playing': playing,
      'speed': speed,
      'isolate': isolate,
      'focus': focus,
      'cameraRevision': cameraRevision,
      'practice': practice,
      'internalView': practice && internalView,
      if (widget.pressureLab) ...{
        'pressureLab': true,
        'opening': lessonValveOpening(flow, condition),
        'forwardAxis': valve.route(),
      },
      if (!practice &&
          routeValve != null &&
          (!widget.pressureLab || flow != ValveFlow.none)) ...{
        'path': switch (selection) {
          'venae_cavae' => ['venae_cavae', 'right_atrium', 'tricuspid'],
          'pulmonary_veins' => ['pulmonary_veins', 'left_atrium', 'mitral'],
          _ => routeValve.route(
            backward: widget.pressureLab && flow == ValveFlow.backward,
          ),
        },
        'oxygenation': routeValve.oxygenRich ? 'oxygenRich' : 'oxygenPoor',
        'restricted': widget.pressureLab && flow == ValveFlow.restricted,
      },
    };
    final viewer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        SizedBox(
          height: widget.focused ? 320 : modelHeight(context, 390),
          child: heartExplorerView(
            lessonId: 2,
            simulationState: state,
            onStructureSelected: widget.pressureLab ? null : select,
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            OutlinedButton(
              onPressed: () => setState(() {
                focus = false;
                isolate = false;
                cameraRevision++;
              }),
              child: Text(tr('إعادة ضبط العرض', 'Reset view')),
            ),
            if (!practice)
              OutlinedButton(
                onPressed: activeId == null
                    ? null
                    : () => setState(() {
                        focus = true;
                        cameraRevision++;
                      }),
                child: Text(tr('تركيز على البنية', 'Focus structure')),
              ),
            if (!practice)
              FilterChip(
                selected: isolate,
                onSelected: activeId == null
                    ? null
                    : (value) => setState(() => isolate = value),
                label: Text(tr('عزل البنية', 'Isolate')),
              ),
            if (practice)
              FilterChip(
                selected: internalView,
                onSelected: (value) => setState(() => internalView = value),
                label: Text(
                  tr('إظهار الصمامات الداخلية', 'Expose internal valves'),
                ),
              ),
            if (!practice)
              OutlinedButton(
                onPressed: () => setState(() => playing = !playing),
                child: Text(
                  playing ? tr('إيقاف مؤقت', 'Pause') : tr('استئناف', 'Resume'),
                ),
              ),
          ],
        ),
        if (activeId case final id?) ...[
          _heading(valveName(id)),
          Text(valveText(valveFacts[id]!)),
          if (valveGeometry[id] case final limitation?)
            Text(valveText(limitation)),
          if (routeValve != null)
            Text(
              routeValve
                  .route(
                    backward: widget.pressureLab && flow == ValveFlow.backward,
                  )
                  .map(valveName)
                  .join(' $flowArrow '),
            ),
        ],
        if (widget.pressureLab)
          Text(
            tr(
              'حركة ثلاثية الأبعاد تعليمية حول مواضع ارتباط مقدرة. بعض الشرفات غير ممثلة.',
              'Educational 3D motion around estimated attachment regions. The tricuspid and mitral meshes are partial.',
            ),
          ),
        Text(
          tr(
            'المسارات توضيحية. الأزرق للدم الفقير بالأكسجين والأحمر للغني بالأكسجين.',
            'The particles trace illustrative paths. Blue denotes oxygen-poor blood and red denotes oxygen-rich blood.',
          ),
        ),
      ],
    );
    if (widget.pressureLab) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final controls = _pressureControls(pressure, flow);
          return constraints.maxWidth >= 850
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Expanded(child: _panel([viewer])),
                    SizedBox(width: 360, child: controls),
                  ],
                )
              : Column(
                  spacing: 12,
                  children: [
                    _panel([viewer]),
                    controls,
                  ],
                );
        },
      );
    }
    return _panel([
      if (!widget.focused)
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: Text(tr('استكشاف', 'Explore')),
              selected: !practice,
              onSelected: (_) => setState(() {
                practice = false;
                resetPractice();
              }),
            ),
            ChoiceChip(
              label: Text(tr('تدريب', 'Practice')),
              selected: practice,
              onSelected: (_) => setState(() {
                practice = true;
                resetPractice();
              }),
            ),
          ],
        ),
      if (practice) _practicePrompt(),
      viewer,
      if (!widget.focused && !practice)
        Wrap(
          spacing: 7,
          runSpacing: 4,
          children: [
            for (final id in valveFacts.keys)
              OutlinedButton(
                onPressed: () => select(id),
                child: Text(valveName(id)),
              ),
          ],
        ),
      if (!widget.focused)
        ExpansionTile(
          title: Text(tr('مخطط تعليمي بديل', 'Schematic fallback')),
          children: [
            _ValveRouteDiagram(
              onSelect: practice ? null : select,
              selected: selection,
            ),
          ],
        ),
    ]);
  }

  Widget _practicePrompt() {
    if (question == targets.length) {
      return Column(
        children: [
          Text('${tr('النتيجة', 'Score')} $score / ${targets.length}'),
          TextButton(
            onPressed: () => setState(resetPractice),
            child: Text(tr('أعد المحاولة', 'Retry')),
          ),
        ],
      );
    }
    final target = targets[question];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(
          '${question + 1} / ${targets.length} · ${tr('حدد', 'Locate')} ${valveName(target)}',
        ),
        if (answer == null)
          Text(
            tr(
              'اختر البنية على النموذج. المخطط للمراجعة ولا يسجل إجابات.',
              'Pick the structure on the model. The schematic is an unscored reference. Tricuspid and mitral meshes show partial leaflet geometry.',
            ),
          ),
        if (answer != null) ...[
          Text(
            answer == target
                ? tr('صحيح', 'Correct')
                : tr('راجع الإجابة', 'Try reviewing the answer'),
          ),
          Text(valveText(valveFacts[target]!)),
          TextButton(
            onPressed: () => setState(() {
              question++;
              answer = selection = null;
            }),
            child: Text(tr('التالي', 'Next')),
          ),
        ],
      ],
    );
  }

  Widget _pressureControls(
    ValvePressureModel pressure,
    ValveFlow flow,
  ) => _panel([
    _heading(tr('مختبر فرق الضغط', 'Pressure-driven valve lab')),
    Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        for (final item in LessonValve.values)
          ChoiceChip(
            key: ValueKey('pressure-valve-${item.id}'),
            selected: item == valve,
            label: Text(valveName(item.id)),
            onSelected: (_) => selectValve(item),
          ),
      ],
    ),
    for (final item in [
      (valveName(valve.upstream), upstream, valve.upstreamMax),
      (valveName(valve.downstream), downstream, valve.downstreamMax),
    ].indexed) ...[
      Text('${item.$2.$1} · ${item.$2.$2.round()} mmHg'),
      Slider(
        value: item.$2.$2,
        max: item.$2.$3,
        divisions: item.$2.$3.toInt(),
        onChanged: (value) => setState(() {
          if (item.$1 == 0) {
            upstream = value;
          } else {
            downstream = value;
          }
        }),
      ),
    ],
    Text(
      'ΔP = ${pressure.gradient.round()} mmHg · ${pressure.isOpen ? tr('مفتوح', 'Open') : tr('مغلق في النموذج المثالي', 'Closed in the ideal model')}',
    ),
    ValvePressureVisualization(valve: valve, flow: flow, condition: condition),
    Text(switch (flow) {
      ValveFlow.none => tr(
        'لا جريان أمامي. فرق الضغط صفر أو سالب.',
        'No forward flow. Upstream pressure is equal to or below downstream pressure.',
      ),
      ValveFlow.forward => tr(
        'جريان أمامي بسبب فرق ضغط موجب.',
        'Positive pressure gradient drives forward flow.',
      ),
      ValveFlow.restricted => tr(
        'جريان أمامي مقيد بسبب التضيق.',
        'The narrowed opening adds resistance to forward flow.',
      ),
      ValveFlow.backward => tr(
        'تسرب عكسي بسبب القلس.',
        'A reverse gradient drives leakage through an incompletely closed valve.',
      ),
    }),
    _heading(tr('قيم تعليمية تقريبية', 'Illustrative phase presets')),
    Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final item in ValvePhase.values)
          ChoiceChip(
            selected: item == phase,
            label: Text(valveText(_phaseLabels[item.index])),
            onSelected: (_) => setState(() {
              phase = item;
              applyPreset();
            }),
          ),
      ],
    ),
    _heading(tr('مقارنة الحالات', 'Compare valve conditions')),
    Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final item in ValveCondition.values)
          ChoiceChip(
            selected: item == condition,
            label: Text(valveText(_conditionLabels[item.index])),
            onSelected: (_) => setState(() => condition = item),
          ),
      ],
    ),
    Text('${tr('سرعة العرض', 'Animation speed')} ×${speed.toStringAsFixed(1)}'),
    Slider(
      min: .5,
      max: 2,
      divisions: 3,
      value: speed,
      onChanged: (value) => setState(() => speed = value),
    ),
    OutlinedButton(
      onPressed: () => setState(() {
        phase = ValvePhase.filling;
        applyPreset();
        condition = ValveCondition.normal;
        speed = 1;
        playing = true;
      }),
      child: Text(tr('إعادة ضبط المحاكاة', 'Reset simulation')),
    ),
    Text(
      tr(
        'نموذج ضغط تعليمي مبسط. لا تمثل الجسيمات قياساً سريرياً للجريان.',
        'Simplified pressure model. Particle counts and speeds convey direction and restriction qualitatively.',
      ),
    ),
  ]);
}

class _ValveRouteDiagram extends StatelessWidget {
  const _ValveRouteDiagram({this.selected, this.onSelect});
  final String? selected;
  final ValueChanged<String>? onSelect;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxHeight: 285),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Text(tr('خريطة تعليمية لاتجاه الجريان', 'Schematic flow map')),
          _route(
            ['venae_cavae', 'inferior_vena_cava'],
            [
              'right_atrium',
              'tricuspid',
              'right_ventricle',
              'pulmonary_valve',
              'pulmonary_arteries',
            ],
            const Color(0xff63adff),
          ),
          Text(
            tr(
              'يحدث تبادل الغازات في الرئتين بين الشرايين والأوردة الرئوية.',
              'Gas exchange in the lungs connects the pulmonary arteries to the pulmonary veins.',
            ),
          ),
          _route(
            ['pulmonary_veins'],
            [
              'left_atrium',
              'mitral',
              'left_ventricle',
              'aortic_valve',
              'aorta',
            ],
            const Color(0xfffc596f),
          ),
        ],
      ),
    ),
  );

  Widget _route(List<String> sources, List<String> destination, Color color) =>
      Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (index, source) in sources.indexed) ...[
            if (index > 0) const Text('+'),
            _node(source, color),
          ],
          for (final id in destination) ...[
            Icon(
              Icons.arrow_forward,
              color: color,
              size: 16,
            ),
            _node(id, color),
          ],
        ],
      );

  Widget _node(String id, Color color) {
    final label = Text(valveName(id));
    return onSelect != null && valveFacts.containsKey(id)
        ? ActionChip(
            label: label,
            side: BorderSide(color: color),
            backgroundColor: selected == id
                ? pTeal.withValues(alpha: .22)
                : null,
            onPressed: () => onSelect!(id),
          )
        : Chip(
            label: label,
            side: BorderSide(color: color),
          );
  }
}

const _phaseLabels = <ValveText>[
  ('Filling', 'الامتلاء'),
  ('Ejection', 'القذف'),
  ('Isovolumetric contraction', 'انقباض ثابت الحجم'),
  ('Isovolumetric relaxation', 'ارتخاء ثابت الحجم'),
];
const _conditionLabels = <ValveText>[
  ('Normal', 'طبيعي'),
  ('Stenosis', 'تضيق'),
  ('Regurgitation', 'قلس'),
];

class ValveReview extends StatefulWidget {
  const ValveReview({super.key});
  @override
  State<ValveReview> createState() => _ValveReviewState();
}

typedef _Question = (
  ValveText prompt,
  ValveText correct,
  ValveText alternative,
  ValveText explanation,
);
const _questions = <_Question>[
  (
    (
      'Which valve is between the right atrium and right ventricle?',
      'ما الصمام بين الأذين الأيمن والبطين الأيمن؟',
    ),
    ('Tricuspid', 'ثلاثي الشرفات'),
    ('Mitral', 'التاجي'),
    (
      'The tricuspid valve is the right AV valve.',
      'الصمام ثلاثي الشرفات هو الصمام الأذيني البطيني الأيمن.',
    ),
  ),
  (
    ('Which pair is semilunar?', 'أي زوج من الصمامات هلالي؟'),
    ('Pulmonary and aortic', 'الرئوي والأبهري'),
    ('Tricuspid and mitral', 'ثلاثي الشرفات والتاجي'),
    (
      'The semilunar valves sit at the ventricular outlets.',
      'تقع الصمامات الهلالية عند مخارج البطينين.',
    ),
  ),
  (
    (
      'Which valve leads into the pulmonary trunk?',
      'أي صمام يؤدي إلى الجذع الرئوي؟',
    ),
    ('Pulmonary', 'الرئوي'),
    ('Aortic', 'الأبهري'),
    (
      'The pulmonary valve separates the right ventricle from the trunk.',
      'يفصل الصمام الرئوي البطين الأيمن عن الجذع.',
    ),
  ),
  (
    (
      'What happens when LV pressure exceeds aortic pressure?',
      'ماذا يحدث عندما يتجاوز ضغط البطين الأيسر ضغط الأبهر؟',
    ),
    ('The aortic valve opens', 'يفتح الصمام الأبهري'),
    ('The aortic valve closes', 'يغلق الصمام الأبهري'),
    (
      'A positive upstream gradient permits forward ejection.',
      'يسمح فرق الضغط الموجب بالقذف الأمامي.',
    ),
  ),
  (
    (
      'What happens at zero gradient in this lab?',
      'ماذا يحدث عند فرق ضغط صفري في المختبر؟',
    ),
    ('No forward flow', 'لا جريان أمامي'),
    ('Forward flow continues', 'يستمر الجريان الأمامي'),
    (
      'The ideal model requires a positive gradient to permit forward flow.',
      'يشترط النموذج المثالي فرق ضغط موجباً للجريان الأمامي.',
    ),
  ),
  (
    (
      'What does the pulmonary trunk normally carry?',
      'ماذا يحمل الجذع الرئوي عادة؟',
    ),
    ('Oxygen-poor blood', 'دم فقير بالأكسجين'),
    ('Oxygen-rich blood', 'دم غني بالأكسجين'),
    (
      'The trunk carries blood toward the lungs for gas exchange.',
      'ينقل الجذع الدم نحو الرئتين لتبادل الغازات.',
    ),
  ),
  (
    (
      'What returns oxygen-rich blood to the left atrium?',
      'ما الذي يعيد الدم الغني بالأكسجين للأذين الأيسر؟',
    ),
    ('Pulmonary veins', 'الأوردة الرئوية'),
    ('Pulmonary arteries', 'الشرايين الرئوية'),
    (
      'Pulmonary veins return blood to the heart after gas exchange.',
      'تعيد الأوردة الرئوية الدم للقلب بعد تبادل الغازات.',
    ),
  ),
  (
    (
      'Where does the superior vena cava drain?',
      'أين يصب الوريد الأجوف العلوي؟',
    ),
    ('Right atrium', 'الأذين الأيمن'),
    ('Left atrium', 'الأذين الأيسر'),
    (
      'Both venae cavae return systemic venous blood to the right atrium.',
      'يعيد الوريدان الأجوفان الدم الوريدي إلى الأذين الأيمن.',
    ),
  ),
  (
    (
      'Why can stenosis increase ventricular workload?',
      'لماذا يزيد التضيق حمل البطين؟',
    ),
    ('The narrowed opening adds resistance', 'الفتحة الضيقة تزيد المقاومة'),
    ('The valve offers less resistance', 'يقلل الصمام المقاومة'),
    (
      'A greater pressure difference can be required to sustain forward flow through a narrowed opening.',
      'قد يلزم فرق ضغط أكبر للمحافظة على الجريان عبر فتحة ضيقة.',
    ),
  ),
  (
    (
      'What can occur if the mitral valve fails to seal during ventricular contraction?',
      'ماذا يحدث إذا لم يغلق الصمام التاجي أثناء انقباض البطين؟',
    ),
    ('Leakage into the left atrium', 'تسرب إلى الأذين الأيسر'),
    ('Leakage into the pulmonary trunk', 'تسرب إلى الجذع الرئوي'),
    (
      'Higher ventricular pressure can drive blood backward into the left atrium.',
      'قد يدفع ضغط البطين الأعلى الدم إلى الخلف نحو الأذين الأيسر.',
    ),
  ),
  (
    (
      'Which way does normal systemic outflow pass?',
      'ما اتجاه الجريان الطبيعي للدورة الجهازية؟',
    ),
    (
      'Left ventricle → aortic valve → aorta',
      'البطين الأيسر ← الصمام الأبهري ← الأبهر',
    ),
    (
      'Aorta → mitral valve → left ventricle',
      'الأبهر ← الصمام التاجي ← البطين الأيسر',
    ),
    (
      'The aortic valve is the outlet from the left ventricle.',
      'الصمام الأبهري هو مخرج البطين الأيسر.',
    ),
  ),
];

const _questionIds = [
  'right-av',
  'semilunar',
  'pulmonary-outlet',
  'aortic-gradient',
  'equal-pressure',
  'pulmonary-oxygenation',
  'pulmonary-return',
  'caval-drainage',
  'stenosis-workload',
  'mitral-leak',
  'systemic-outflow',
];

const _additionalChoices = <(ValveText, ValveText)>[
  (('Pulmonary', 'الرئوي'), ('Aortic', 'الأبهري')),
  (
    ('Mitral and aortic', 'التاجي والأبهري'),
    ('Tricuspid and pulmonary', 'ثلاثي الشرفات والرئوي'),
  ),
  (('Tricuspid', 'ثلاثي الشرفات'), ('Mitral', 'التاجي')),
  (
    ('The mitral valve opens', 'يفتح الصمام التاجي'),
    ('Both left-sided valves open', 'يفتح صماما الجانب الأيسر'),
  ),
  (
    ('Reverse flow begins', 'يبدأ الجريان العكسي'),
    ('Forward flow accelerates', 'يتسارع الجريان الأمامي'),
  ),
  (
    ('Only coronary venous return', 'العود الوريدي التاجي فقط'),
    ('Only left ventricular output', 'نتاج البطين الأيسر فقط'),
  ),
  (
    ('Superior vena cava', 'الوريد الأجوف العلوي'),
    ('Coronary sinus', 'الجيب التاجي'),
  ),
  (('Right ventricle', 'البطين الأيمن'), ('Left ventricle', 'البطين الأيسر')),
  (
    (
      'The ventricle ejects through a wider opening',
      'يقذف البطين عبر فتحة أوسع',
    ),
    (
      'The upstream pressure needed for flow falls',
      'ينخفض ضغط المنبع اللازم للجريان',
    ),
  ),
  (
    (
      'Blood leaks from the aorta into the left ventricle',
      'يتسرب الدم من الأبهر إلى البطين الأيسر',
    ),
    ('Blood leaks into the right atrium', 'يتسرب الدم إلى الأذين الأيمن'),
  ),
  (
    (
      'Right ventricle → pulmonary valve → pulmonary trunk',
      'البطين الأيمن إلى الصمام الرئوي ثم الجذع الرئوي',
    ),
    (
      'Left atrium → mitral valve → left ventricle',
      'الأذين الأيسر إلى الصمام التاجي ثم البطين الأيسر',
    ),
  ),
];

class _ValveReviewState extends State<ValveReview> {
  final session = ValveReviewSession({
    for (final id in _questionIds) id: '$id:correct',
  });
  late final options = <String, List<(String, ValveText)>>{
    for (final (index, id) in _questionIds.indexed)
      id: [
        ('$id:correct', _questions[index].$2),
        ('$id:alternative', _questions[index].$3),
        ('$id:extra-a', _additionalChoices[index].$1),
        ('$id:extra-b', _additionalChoices[index].$2),
      ]..shuffle(),
  };
  String? selected;

  Widget _reviewCard(List<Widget> children) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: _panel(children),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (session.finished) {
      return _reviewCard([
        _heading(
          '${tr('النتيجة', 'Score')} ${session.score} / ${session.length}',
        ),
        for (final id in session.missed)
          Text(valveText(_questions[_questionIds.indexOf(id)].$4)),
        if (session.missed.isNotEmpty)
          FilledButton(
            onPressed: () => setState(() {
              session.retryMissed();
              selected = null;
            }),
            child: Text(tr('أعد الأسئلة الخاطئة', 'Retry Missed Questions')),
          ),
      ]);
    }
    final id = session.currentId!;
    final item = _questions[_questionIds.indexOf(id)];
    final submitted = session.submittedAnswer != null;
    final feedback = session.currentCorrect
        ? const Color(0xff59e29e)
        : const Color(0xffff8585);
    return _reviewCard([
      _heading('${session.position + 1} / ${session.length}'),
      LinearProgressIndicator(
        value: (session.position + (submitted ? 1 : 0)) / session.length,
        color: pTeal,
      ),
      Text(
        valveText(item.$1),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 21,
          fontWeight: FontWeight.w700,
        ),
      ),
      for (final (answerId, answer) in options[id]!)
        _answerCard(id, answerId, answer, submitted),
      if (!submitted)
        FilledButton(
          onPressed: selected == null
              ? null
              : () => setState(() => session.submit(id, selected!)),
          child: Text(tr('تحقق من الإجابة', 'Check Answer')),
        ),
      if (submitted) ...[
        Semantics(
          liveRegion: true,
          child: Text(
            session.currentCorrect
                ? tr('صحيح', 'Correct')
                : tr('غير صحيح', 'Incorrect'),
            style: TextStyle(
              color: feedback,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        Text(valveText(item.$4)),
        FilledButton(
          onPressed: () => setState(() {
            session.next(id);
            selected = null;
          }),
          child: Text(tr('السؤال التالي', 'Next Question')),
        ),
      ],
    ]);
  }

  Widget _answerCard(
    String questionId,
    String id,
    ValveText answer,
    bool submitted,
  ) {
    final isCorrect = submitted && id == '$questionId:correct';
    final isWrong = submitted && id == session.submittedAnswer && !isCorrect;
    final chosen = selected == id;
    final color = isCorrect
        ? const Color(0xff59e29e)
        : isWrong
        ? const Color(0xffff8585)
        : chosen
        ? pTeal
        : pCardBorder;
    return Semantics(
      selected: chosen,
      child: OutlinedButton(
        key: ValueKey(id),
        onPressed: submitted ? null : () => setState(() => selected = id),
        style: OutlinedButton.styleFrom(
          alignment: AlignmentDirectional.centerStart,
          side: BorderSide(color: color),
          disabledForegroundColor: isCorrect || isWrong ? color : pMuted,
          backgroundColor: chosen || isCorrect
              ? color.withValues(alpha: .10)
              : pTrack,
          padding: const EdgeInsets.all(14),
        ),
        child: Text(valveText(answer)),
      ),
    );
  }
}
