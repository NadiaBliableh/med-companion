import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'cardiac_review.dart';
import 'circulation_lesson_lab.dart';
import 'heart_explorer_view_stub.dart'
    if (dart.library.js_interop) 'heart_explorer_view_web.dart';
import 'simulations/cardiac_cycle_model.dart';
import 'simulations/cardiac_timeline.dart';

const _phaseNotes = [
  'Both ventricles are relaxed. Atrial pressure exceeds ventricular pressure, opening the AV valves. Blood flows from atria to ventricles and ventricular volume rises.',
  'Atrial depolarization (P wave) precedes atrial contraction. Atrial pressure rises and pushes the last portion of blood through the AV valves, bringing ventricular volume to EDV.',
  'Ventricular depolarization (QRS) initiates contraction. Rising ventricular pressure closes the AV valves (S1). All valves are closed and ventricular volume stays at EDV.',
  'Ventricular pressure opens the outflow valves. The right ventricle ejects toward the lungs and the left toward the aorta. Ventricular volume falls and ventricular repolarization (T wave) occurs late in ejection.',
  'Falling ventricular pressure closes the semilunar valves (S2). With all valves closed, ventricular volume stays at ESV until atrial pressure opens the AV valves.',
];

const _glossary = {
  'Systole': 'The contraction period of a heart chamber.',
  'Diastole': 'The relaxation and filling period of a heart chamber.',
  'Atrial systole': 'Atrial contraction that completes ventricular filling.',
  'Ventricular systole':
      'Ventricular contraction, including pressure rise and ejection.',
  'Preload': 'Myocardial stretch at the end of filling.',
  'Afterload': 'The load a ventricle must overcome as it ejects.',
  'Contractility':
      'Intrinsic ability of the myocardium to generate force at a given load.',
  'Pressure gradient':
      'A pressure difference that drives flow and passive valve motion.',
  'End-diastolic volume (EDV)': 'Ventricular volume just before systole.',
  'End-systolic volume (ESV)': 'Ventricular volume remaining after ejection.',
  'Stroke volume (SV)':
      'Blood ejected by one ventricle per beat. SV = EDV − ESV.',
  'Cardiac output (CO)':
      'The volume one ventricle ejects per minute. CO = HR × SV.',
  'Ejection fraction (EF)':
      'Share of EDV ejected per beat. EF = SV ÷ EDV × 100.',
  'Isovolumetric contraction':
      'Ventricular pressure rises while all valves are closed.',
  'Isovolumetric relaxation':
      'Ventricular pressure falls while all valves are closed.',
  'S1 and S2':
      'Sounds associated with AV and semilunar valve closure, respectively.',
  'ECG': 'A surface recording of electrical activity over time.',
};

String _phaseName(CardiacPhase phase, BuildContext context) =>
    Directionality.of(context) == TextDirection.rtl ? phase.ar : phase.en;

class CardiacOverview extends StatelessWidget {
  const CardiacOverview({super.key, required this.onStart});
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) => flowPanel([
    flowHeading('One heartbeat, five phases'),
    const Text(
      'Follow electrical activation, pressure-driven valve movement and blood flow through a single heartbeat.',
    ),
    FilledButton.icon(
      onPressed: onStart,
      icon: const Icon(Icons.play_arrow),
      label: const Text('Start Heartbeat'),
    ),
    const Text(
      'During ventricular systole, the ventricles build pressure and eject. During ventricular diastole, they relax and fill. Atrial contraction completes filling.',
    ),
    const ExpansionTile(
      title: Text('Learning objectives'),
      children: [
        ListTile(
          title: Text(
            'Identify chamber activity, valve states and pressure gradients in each phase.',
          ),
        ),
        ListTile(
          title: Text('Connect ECG and heart sounds to mechanical events.'),
        ),
        ListTile(
          title: Text(
            'Calculate stroke volume, cardiac output and ejection fraction.',
          ),
        ),
        ListTile(
          title: Text(
            'Explore changes in filling time, preload, afterload and contractility.',
          ),
        ),
      ],
    ),
    ExpansionTile(
      title: const Text('Preview the five phases'),
      children: [
        for (final phase in CardiacPhase.values)
          ExpansionTile(
            title: Text(_phaseName(phase, context)),
            children: [ListTile(title: Text(_phaseNotes[phase.index]))],
          ),
      ],
    ),
    ExpansionTile(
      title: const Text('Glossary'),
      children: [
        for (final entry in _glossary.entries)
          ExpansionTile(
            title: Text(entry.key),
            children: [ListTile(title: Text(entry.value))],
          ),
      ],
    ),
    ExpansionTile(
      title: const Text('Educational references'),
      children: [
        for (final (label, url) in const [
          (
            'OpenStax · Cardiac cycle',
            'https://openstax.org/books/anatomy-and-physiology-2e/pages/19-3-cardiac-cycle',
          ),
          (
            'OpenStax · Cardiac physiology',
            'https://openstax.org/books/anatomy-and-physiology-2e/pages/19-4-cardiac-physiology',
          ),
          (
            'NHLBI · How the heart beats',
            'https://www.nhlbi.nih.gov/health/heart/heart-beats',
          ),
        ])
          ListTile(
            title: Text(label),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => launchUrl(Uri.parse(url)),
          ),
      ],
    ),
  ]);
}

const _practice = <HeartQuestion>[
  (
    'practice-valves',
    'The AV valves are closed and both outflow valves are open. Which phase is displayed?',
    [
      'Ventricular ejection',
      'Ventricular filling',
      'Isovolumetric contraction',
    ],
    'Forward ventricular flow requires open semilunar valves.',
  ),
  (
    'practice-atria',
    'Filling is almost complete and a P wave just occurred. Which chambers contract next?',
    ['Both atria', 'Both ventricles', 'Only the left atrium'],
    'Atrial depolarization activates both atria.',
  ),
  (
    'practice-pressure',
    'Atrial pressure just exceeded ventricular pressure. Which valves should open?',
    ['The AV valves', 'The semilunar valves', 'All four valves'],
    'A forward pressure gradient opens the AV valves.',
  ),
  (
    'practice-fixed',
    'Both sets of valves are closed and ventricular pressure is falling. Which phase is this?',
    ['Isovolumetric relaxation', 'Ventricular filling', 'Ejection'],
    'Ventricular volume is fixed at ESV while pressure falls.',
  ),
  (
    'practice-volume',
    'During passive filling, what happens to ventricular volume?',
    ['It increases', 'It decreases', 'It stays constant'],
    'The open AV valves allow blood to enter the ventricles.',
  ),
];

enum CardiacWorkspace { anatomy, explore, simulator }

class CardiacCycleLesson extends StatefulWidget {
  const CardiacCycleLesson({super.key, required this.workspace});
  final CardiacWorkspace workspace;

  @override
  State<CardiacCycleLesson> createState() => _CardiacCycleLessonState();
}

class _CardiacCycleLessonState extends State<CardiacCycleLesson>
    with SingleTickerProviderStateMixin {
  late final Ticker ticker = createTicker(_tick);
  Duration? previous;
  CardiacTimeline timeline = CardiacTimeline(restingCycle);
  double position = 0, speed = .5;
  bool loop = true, exposed = false, focused = false, practice = false;
  bool viewAnatomy = false;
  int cameraRevision = 0, geometryRevision = 0;

  bool get simulator => widget.workspace == CardiacWorkspace.simulator;
  bool get anatomy => widget.workspace == CardiacWorkspace.anatomy;

  void _tick(Duration elapsed) {
    final delta = elapsed - (previous ?? elapsed);
    if (previous != null && delta.inMilliseconds < 30) return;
    previous = elapsed;
    final next =
        position + delta.inMicroseconds / 1e6 * speed / timeline.seconds;
    setState(() => position = next >= 1 && loop ? next % 1 : next.clamp(0, 1));
    if (next >= 1 && !loop) _pause();
  }

  void _pause() {
    ticker.stop();
    previous = null;
  }

  void _seek(double value) {
    _pause();
    setState(() => position = value);
  }

  void _step(int delta) {
    final index = timeline.at(position).phase.phase.index;
    _seek(timeline.starts[(index + delta) % cardiacCycle.length]);
  }

  void _play() => setState(() {
    if (ticker.isActive) {
      _pause();
    } else {
      if (position >= 1) position = 0;
      ticker.start();
    }
  });

  @override
  void dispose() {
    ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = timeline.at(position);
    final modeSwitch = !anatomy && !simulator;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (modeSwitch)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Explore')),
                ButtonSegment(value: true, label: Text('Practice')),
              ],
              selected: {practice},
              onSelectionChanged: (value) =>
                  setState(() => practice = value.single),
            ),
          ),
        if (practice)
          const CardiacReview(questions: _practice, title: 'Practice')
        else ...[
          if (anatomy)
            flowPanel([
              flowHeading('Mechanical phases'),
              for (final phase in CardiacPhase.values)
                Card(
                  color: frame.phase.phase == phase
                      ? const Color(0xff12323d)
                      : pCard,
                  child: ListTile(
                    selected: frame.phase.phase == phase,
                    title: Text(_phaseName(phase, context)),
                    subtitle: frame.phase.phase == phase
                        ? Text(_phaseNotes[phase.index])
                        : null,
                    onTap: () => _seek(timeline.starts[phase.index]),
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => _step(-1),
                    child: const Text('Previous'),
                  ),
                  OutlinedButton(
                    onPressed: () => _step(1),
                    child: const Text('Next'),
                  ),
                  FilledButton.icon(
                    onPressed: () => setState(() {
                      viewAnatomy = !viewAnatomy;
                      focused = viewAnatomy;
                      cameraRevision++;
                    }),
                    icon: const Icon(Icons.view_in_ar),
                    label: Text(viewAnatomy ? 'Hide 3D view' : 'View in 3D'),
                  ),
                ],
              ),
            ]),
          if (!anatomy || viewAnatomy)
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = simulator && constraints.maxWidth >= 900;
                final viewer = _viewer(frame, wide);
                final monitor = _monitor(frame);
                if (!simulator) return viewer;
                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: viewer),
                      const SizedBox(width: 12),
                      Expanded(flex: 3, child: monitor),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [viewer, const SizedBox(height: 12), monitor],
                );
              },
            ),
          if (simulator) ...[
            const SizedBox(height: 12),
            _Wiggers(timeline: timeline, position: position, seek: _seek),
            const SizedBox(height: 12),
            _Experiments(
              onRun: (parameters) => setState(() {
                timeline = CardiacTimeline(parameters);
                position = 0;
                previous = null;
                if (!ticker.isActive) ticker.start();
              }),
            ),
            const SizedBox(height: 12),
            const _ClinicalChallenges(),
          ],
        ],
      ],
    );
  }

  Widget _viewer(CardiacFrame frame, bool wide) {
    final phase = frame.phase.phase;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return flowPanel([
      flowHeading(_phaseName(phase, context)),
      DropdownButton<CardiacPhase>(
        isExpanded: true,
        value: phase,
        onChanged: (value) => _seek(timeline.starts[value!.index]),
        items: [
          for (final phase in CardiacPhase.values)
            DropdownMenuItem(
              value: phase,
              child: Text(_phaseName(phase, context)),
            ),
        ],
      ),
      ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          height: modelHeight(context, wide ? 380 : 300),
          child: heartExplorerView(
            lessonId: 4,
            simulationState: {
              'cardiac': true,
              'phase': phase.index,
              'progress': reducedMotion ? .45 : frame.phaseProgress,
              'atria': frame.phase.atriaContract,
              'ventricles': frame.phase.ventriclesContract,
              'avOpen': frame.phase.avOpen,
              'outflowOpen': frame.phase.semiluarsOpen,
              'exposed': exposed,
              'focus': focused,
              'cameraRevision': cameraRevision,
              'geometryRevision': geometryRevision,
              'reducedMotion': reducedMotion,
            },
          ),
        ),
      ),
      if (simulator) ...[
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: _play,
              icon: Icon(ticker.isActive ? Icons.pause : Icons.play_arrow),
              label: Text(ticker.isActive ? 'Pause' : 'Play'),
            ),
            IconButton(
              tooltip: 'Previous phase',
              onPressed: () => _step(-1),
              icon: const Icon(Icons.skip_previous),
            ),
            IconButton(
              tooltip: 'Next phase',
              onPressed: () => _step(1),
              icon: const Icon(Icons.skip_next),
            ),
            IconButton(
              tooltip: 'Restart',
              onPressed: () => setState(() {
                position = 0;
                previous = null;
              }),
              icon: const Icon(Icons.restart_alt),
            ),
            FilterChip(
              label: const Text('Loop'),
              selected: loop,
              onSelected: (value) => setState(() => loop = value),
            ),
            DropdownButton<double>(
              value: speed,
              onChanged: (value) => setState(() => speed = value!),
              items: [
                for (final rate in [.25, .5, 1.0, 2.0])
                  DropdownMenuItem(value: rate, child: Text('$rate× speed')),
              ],
            ),
          ],
        ),
        Slider(
          label: '${frame.elapsed.toStringAsFixed(2)} seconds',
          semanticFormatterCallback: (value) =>
              '${(value * timeline.seconds).toStringAsFixed(2)} seconds',
          value: position,
          onChanged: _seek,
        ),
      ],
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          FilterChip(
            label: const Text('Interior exposure'),
            selected: exposed,
            onSelected: (value) => setState(() => exposed = value),
          ),
          FilterChip(
            label: const Text('Focus mode'),
            selected: focused,
            onSelected: (value) => setState(() {
              focused = value;
              cameraRevision++;
            }),
          ),
          OutlinedButton.icon(
            onPressed: () => setState(() {
              focused = exposed = false;
              cameraRevision++;
              geometryRevision++;
            }),
            icon: const Icon(Icons.center_focus_strong),
            label: const Text('Reset View'),
          ),
        ],
      ),
      Text(_phaseNotes[phase.index]),
      const Text(
        'Educational motion on the anatomical model. Fullscreen is available in the viewer.',
        style: TextStyle(color: pMuted, fontSize: 12),
      ),
    ]);
  }

  Widget _monitor(CardiacFrame frame) {
    final p = timeline.parameters;
    return flowPanel([
      flowHeading('Live hemodynamics'),
      Text(
        _phaseName(frame.phase.phase, context),
        style: const TextStyle(color: pTeal, fontWeight: FontWeight.bold),
      ),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final (label, value, unit) in [
            ('Heart rate', p.heartRate, 'bpm'),
            ('EDV', p.edv, 'mL'),
            ('ESV', p.esv, 'mL'),
            ('Stroke volume', p.strokeVolume!, 'mL'),
            ('Cardiac output', p.cardiacOutputLitersPerMinute!, 'L/min'),
            ('Ejection fraction', p.ejectionFractionPercent!, '%'),
            ('LV volume', frame.volume, 'mL'),
            ('Cycle duration', timeline.seconds, 's'),
          ])
            SizedBox(
              width: 118,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(color: pMuted)),
                  Text(
                    '${value.toStringAsFixed(unit == 's' || unit == 'L/min' ? 2 : 0)} $unit',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      Text(
        'AV valves · ${frame.phase.avOpen ? 'Open' : 'Closed'}    Semilunar · ${frame.phase.semiluarsOpen ? 'Open' : 'Closed'}',
      ),
      const ExpansionTile(
        title: Text('How the values are calculated'),
        children: [
          ListTile(
            title: Text('SV = EDV − ESV'),
            subtitle: Text('Volume ejected per beat, in mL.'),
          ),
          ListTile(
            title: Text('CO = HR × SV ÷ 1000'),
            subtitle: Text('Volume ejected per minute, in L/min.'),
          ),
          ListTile(
            title: Text('EF = SV ÷ EDV × 100'),
            subtitle: Text('Percent of end-diastolic volume ejected per beat.'),
          ),
        ],
      ),
    ]);
  }
}

const _traces = [
  ('Left atrial pressure', 'mmHg', Color(0xff61e9cf)),
  ('Left ventricular pressure', 'mmHg', Color(0xffff8a9c)),
  ('Aortic pressure', 'mmHg', Color(0xffffcf70)),
  ('Left ventricular volume', 'mL', Color(0xff77baff)),
  ('ECG', 'relative amplitude', Color(0xffcfa5ff)),
];

class _Wiggers extends StatefulWidget {
  const _Wiggers({
    required this.timeline,
    required this.position,
    required this.seek,
  });
  final CardiacTimeline timeline;
  final double position;
  final ValueChanged<double> seek;

  @override
  State<_Wiggers> createState() => _WiggersState();
}

class _WiggersState extends State<_Wiggers> {
  final visible = {0, 1, 2, 3, 4};

  @override
  Widget build(BuildContext context) {
    final frame = widget.timeline.at(widget.position);
    final values = [
      frame.atrialPressure,
      frame.ventricularPressure,
      frame.aorticPressure,
      frame.volume,
      frame.ecg,
    ];
    return flowPanel([
      flowHeading('Synchronized Wiggers diagram'),
      const Text(
        'Illustrative left-heart traces. Pressure and volume use independent scales. The ECG uses relative amplitude. Drag across the chart or use the timeline to inspect a beat.',
      ),
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final (i, trace) in _traces.indexed)
            FilterChip(
              label: Text(trace.$1),
              selected: visible.contains(i),
              onSelected: (value) =>
                  setState(() => value ? visible.add(i) : visible.remove(i)),
              side: BorderSide(color: trace.$3),
            ),
        ],
      ),
      if (visible.isNotEmpty)
        LayoutBuilder(
          builder: (context, constraints) {
            void seek(double x) => widget.seek(
              ((x - 35) / (constraints.maxWidth - 43)).clamp(0, 1),
            );
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (event) => seek(event.localPosition.dx),
              onHorizontalDragStart: (event) => seek(event.localPosition.dx),
              onHorizontalDragUpdate: (event) => seek(event.localPosition.dx),
              child: CustomPaint(
                size: Size(
                  constraints.maxWidth,
                  40.0 +
                      65 *
                          [
                            visible.any((i) => i < 3),
                            visible.contains(3),
                            visible.contains(4),
                          ].where((has) => has).length,
                ),
                painter: _WiggersPainter(
                  widget.timeline,
                  widget.position,
                  Set.of(visible),
                ),
              ),
            );
          },
        ),
      Slider(
        value: widget.position,
        label: '${frame.elapsed.toStringAsFixed(2)} s',
        semanticFormatterCallback: (value) =>
            '${(value * widget.timeline.seconds).toStringAsFixed(2)} seconds',
        onChanged: widget.seek,
      ),
      Text(
        '${_phaseName(frame.phase.phase, context)} · ${frame.elapsed.toStringAsFixed(2)} / ${widget.timeline.seconds.toStringAsFixed(2)} s',
      ),
      Wrap(
        spacing: 12,
        runSpacing: 4,
        children: [
          for (final i in visible.where((i) => i != 4))
            Text(
              '${_traces[i].$1} ${values[i].toStringAsFixed(1)} ${_traces[i].$2}',
              style: TextStyle(color: _traces[i].$3),
            ),
        ],
      ),
      ExpansionTile(
        title: const Text('Phase boundaries and heart sounds'),
        children: [
          for (final (i, phase) in CardiacPhase.values.indexed)
            ListTile(
              title: Text('${i + 1}. ${_phaseName(phase, context)}'),
              subtitle: Text(
                '${(widget.timeline.starts[i] * widget.timeline.seconds).toStringAsFixed(2)} s${i == 2
                    ? ' · S1 · AV closure'
                    : i == 4
                    ? ' · S2 · semilunar closure'
                    : ''}',
              ),
              onTap: () => widget.seek(widget.timeline.starts[i]),
            ),
        ],
      ),
    ]);
  }
}

class _WiggersPainter extends CustomPainter {
  _WiggersPainter(this.timeline, this.position, this.visible);
  final CardiacTimeline timeline;
  final double position;
  final Set<int> visible;

  @override
  void paint(Canvas canvas, Size size) {
    double x(double fraction) => 35 + fraction * (size.width - 43);
    void label(String text, double left, double top, [Color color = pMuted]) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontSize: 10, color: color),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, Offset(left, top));
    }

    for (var i = 0; i < 5; i++) {
      final left = x(timeline.starts[i]);
      final right = x(timeline.starts[i + 1]);
      canvas.drawRect(
        Rect.fromLTRB(left, 18, right, size.height - 14),
        Paint()
          ..color = i.isEven
              ? const Color(0xff132633)
              : const Color(0xff10202c),
      );
      label('${i + 1}', (left + right) / 2 - 3, 2);
    }
    final groups = [
      if (visible.any((i) => i < 3)) [0, 1, 2],
      if (visible.contains(3)) [3],
      if (visible.contains(4)) [4],
    ];
    for (final (row, traces) in groups.indexed) {
      final top = 20.0 + 65 * row;
      final bottom = top + 56;
      final maximum = traces.first == 0
          ? 140.0
          : traces.first == 3
          ? timeline.parameters.edv * 1.12
          : 1.2;
      final minimum = traces.first == 4 ? -.32 : 0.0;
      final unit = traces.first == 0
          ? 'mmHg'
          : traces.first == 3
          ? 'mL'
          : 'ECG';
      label(unit, 0, top + 21);
      if (traces.first != 4) {
        label(maximum.toStringAsFixed(0), 0, top);
        label('0', 0, bottom - 11);
      }
      canvas.drawLine(
        Offset(x(0), bottom),
        Offset(x(1), bottom),
        Paint()..color = const Color(0xff345060),
      );
      for (final i in traces.where(visible.contains)) {
        final path = Path();
        for (var sample = 0; sample <= 240; sample++) {
          final fraction = sample / 240;
          final frame = timeline.at(fraction);
          final value = switch (i) {
            0 => frame.atrialPressure,
            1 => frame.ventricularPressure,
            2 => frame.aorticPressure,
            3 => frame.volume,
            _ => frame.ecg,
          };
          final y = bottom - (value - minimum) / (maximum - minimum) * 56;
          if (sample == 0) {
            path.moveTo(x(fraction), y);
          } else {
            path.lineTo(x(fraction), y);
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = _traces[i].$3
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      }
    }
    for (final (i, sound) in [(2, 'S1'), (4, 'S2')]) {
      final edge = x(timeline.starts[i]);
      canvas.drawLine(
        Offset(edge, 18),
        Offset(edge, size.height - 16),
        Paint()..color = const Color(0xff827450),
      );
      label(sound, edge - 6, size.height - 14, const Color(0xffffcf70));
    }
    label('0 s', x(0), size.height - 14);
    canvas.drawLine(
      Offset(x(position), 16),
      Offset(x(position), size.height - 16),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_WiggersPainter oldDelegate) => true;
}

// needs_review: cardiac_cycle_presets (see simulations/number_review.dart)
const _presets = {
  'Rest': restingCycle,
  'Exercise': CardiacParameters(heartRate: 135, edv: 130, esv: 48),
  'Increased heart rate': CardiacParameters(heartRate: 120, edv: 120, esv: 50),
  'Reduced stroke volume': CardiacParameters(heartRate: 75, edv: 105, esv: 65),
  'Reduced ejection fraction': CardiacParameters(
    heartRate: 75,
    edv: 140,
    esv: 90,
  ),
};

class _Experiments extends StatefulWidget {
  const _Experiments({required this.onRun});
  final ValueChanged<CardiacParameters> onRun;

  @override
  State<_Experiments> createState() => _ExperimentsState();
}

class _ExperimentsState extends State<_Experiments> {
  CardiacParameters draft = restingCycle;
  CardiacParameters? result;
  String? prediction;
  String metric = 'Cardiac output';
  String? preset = 'Rest';

  double _metric(CardiacParameters p) => switch (metric) {
    'Stroke volume' => p.strokeVolume!,
    'Ejection fraction' => p.ejectionFractionPercent!,
    'Filling time' => CardiacTimeline(p).starts[1] * 60 / p.heartRate,
    _ => p.cardiacOutputLitersPerMinute!,
  };

  void _edit(CardiacParameters value, [String? name]) => setState(() {
    draft = value;
    preset = name;
    prediction = null;
    result = null;
  });

  @override
  Widget build(BuildContext context) => flowPanel([
    ExpansionTile(
      title: flowHeading('Physiology experiments'),
      children: [
        const Text(
          'Configure a teaching example, predict the direction of change from rest and run the beat. Presets are illustrative inputs.',
        ),
        DropdownButton<String>(
          value: preset,
          hint: const Text('Custom inputs'),
          isExpanded: true,
          onChanged: (value) => _edit(_presets[value]!, value),
          items: [
            for (final name in _presets.keys)
              DropdownMenuItem(value: name, child: Text(name)),
          ],
        ),
        _input(
          'Heart rate',
          'bpm',
          draft.heartRate,
          40,
          190,
          (v) => _edit(
            CardiacParameters(heartRate: v, edv: draft.edv, esv: draft.esv),
          ),
        ),
        _input(
          'EDV',
          'mL',
          draft.edv,
          50,
          200,
          (v) => _edit(
            CardiacParameters(
              heartRate: draft.heartRate,
              edv: v,
              esv: draft.esv.clamp(0, v),
            ),
          ),
        ),
        _input(
          'ESV',
          'mL',
          draft.esv,
          0,
          draft.edv,
          (v) => _edit(
            CardiacParameters(
              heartRate: draft.heartRate,
              edv: draft.edv,
              esv: v,
            ),
          ),
        ),
        DropdownButton<String>(
          value: metric,
          isExpanded: true,
          onChanged: (value) => setState(() {
            metric = value!;
            prediction = null;
            result = null;
          }),
          items: [
            for (final name in [
              'Cardiac output',
              'Stroke volume',
              'Ejection fraction',
              'Filling time',
            ])
              DropdownMenuItem(
                value: name,
                child: Text('Predict ${name.toLowerCase()}'),
              ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final option in ['Increase', 'Decrease', 'Stay the same'])
              ChoiceChip(
                label: Text(option),
                selected: prediction == option,
                onSelected: result != null
                    ? null
                    : (_) => setState(() => prediction = option),
              ),
          ],
        ),
        FilledButton(
          onPressed: prediction == null || result != null
              ? null
              : () {
                  setState(() => result = draft);
                  widget.onRun(draft);
                },
          child: const Text('Run experiment'),
        ),
        if (result case final modified?) ...[
          Builder(
            builder: (context) {
              final before = _metric(restingCycle), after = _metric(modified);
              final expected = (after - before).abs() < .00001
                  ? 'Stay the same'
                  : after > before
                  ? 'Increase'
                  : 'Decrease';
              final unit = switch (metric) {
                'Stroke volume' => 'mL',
                'Ejection fraction' => '%',
                'Filling time' => 's',
                _ => 'L/min',
              };
              return flowPanel([
                Text(
                  prediction == expected
                      ? 'Correct prediction'
                      : 'Expected direction · $expected',
                ),
                Text('Rest · ${before.toStringAsFixed(2)} $unit'),
                Text('Modified · ${after.toStringAsFixed(2)} $unit'),
                Text(switch (metric) {
                  'Stroke volume' =>
                    'The difference between EDV and ESV determines volume ejected.',
                  'Ejection fraction' =>
                    'The result depends on the ratio of stroke volume to EDV.',
                  'Filling time' =>
                    'The model allocates a smaller share of each beat to passive filling at higher rates.',
                  _ =>
                    'Output depends on both rate and stroke volume. In the body, stroke volume may change as filling time changes.',
                }),
              ]);
            },
          ),
          TextButton(
            onPressed: () {
              _edit(restingCycle, 'Rest');
              widget.onRun(restingCycle);
            },
            child: const Text('Restore rest'),
          ),
        ],
      ],
    ),
  ]);

  Widget _input(
    String name,
    String unit,
    double value,
    double min,
    double max,
    ValueChanged<double> update,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('$name · ${value.round()} $unit'),
      Slider(
        value: value,
        min: min,
        max: max,
        divisions: (max - min).round(),
        label: '${value.round()} $unit',
        onChanged: update,
      ),
    ],
  );
}

const _cases = [
  (
    'Reduced ventricular contractility',
    'At the same preload and afterload, a ventricle develops less force. What is the likely change in ESV?',
    'More blood remains',
    'Less blood remains',
    'Reduced force tends to reduce ejection, leaving a higher ESV and lower stroke volume.',
  ),
  (
    'Aortic stenosis and afterload',
    'The LV must eject through a narrowed aortic valve. How does the load on the ventricle change?',
    'It increases',
    'It decreases',
    'A narrower valve can require a higher LV pressure for a given forward flow.',
  ),
  (
    'Impaired ventricular relaxation',
    'The ventricle relaxes slowly in early diastole. What happens to early filling at the same atrial pressure?',
    'Filling tends to slow',
    'Filling tends to accelerate',
    'Slow relaxation delays the fall in ventricular pressure and reduces the early filling gradient.',
  ),
  (
    'Tachycardia and filling time',
    'The heart rate rises sharply. What happens to the interval available for ventricular filling?',
    'It shortens',
    'It lengthens',
    'The total beat is shorter, with much of the lost time coming from diastole.',
  ),
];

class _ClinicalChallenges extends StatefulWidget {
  const _ClinicalChallenges();
  @override
  State<_ClinicalChallenges> createState() => _ClinicalChallengesState();
}

class _ClinicalChallengesState extends State<_ClinicalChallenges> {
  int index = 0;
  bool? prediction;
  bool checked = false, normal = false;

  @override
  Widget build(BuildContext context) {
    final item = _cases[index];
    return flowPanel([
      ExpansionTile(
        title: flowHeading('Clinical learning challenges'),
        children: [
          DropdownButton<int>(
            isExpanded: true,
            value: index,
            onChanged: (value) => setState(() {
              index = value!;
              prediction = null;
              checked = normal = false;
            }),
            items: [
              for (final (i, item) in _cases.indexed)
                DropdownMenuItem(value: i, child: Text(item.$1)),
            ],
          ),
          Text(item.$2),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final option in index.isEven ? [true, false] : [false, true])
                ChoiceChip(
                  label: Text(option ? item.$3 : item.$4),
                  selected: prediction == option,
                  onSelected: checked
                      ? null
                      : (_) => setState(() => prediction = option),
                ),
            ],
          ),
          if (!checked)
            FilledButton(
              onPressed: prediction == null
                  ? null
                  : () => setState(() => checked = true),
              child: const Text('Submit prediction'),
            )
          else ...[
            Text(
              prediction!
                  ? 'Correct prediction'
                  : 'Expected outcome · ${item.$3}',
            ),
            SwitchListTile(
              title: const Text('Compare with normal circulation'),
              value: normal,
              onChanged: (value) => setState(() => normal = value),
            ),
            ListTile(
              leading: Icon(
                normal ? Icons.favorite_border : Icons.monitor_heart_outlined,
                color: pTeal,
              ),
              title: Text(normal ? 'Normal circulation' : item.$1),
              subtitle: Text(
                normal
                    ? [
                        'Contraction ejects part of the EDV, leaving the end-systolic volume.',
                        'The open aortic valve allows forward outflow when LV pressure exceeds aortic pressure.',
                        'Rapid relaxation allows an early pressure gradient from atrium to ventricle.',
                        'At rest, diastole allows time for passive filling and atrial systole.',
                      ][index]
                    : item.$5,
              ),
            ),
            const Text('Qualitative teaching comparison.'),
            TextButton(
              onPressed: () => setState(() {
                checked = normal = false;
                prediction = null;
              }),
              child: const Text('Try again'),
            ),
          ],
        ],
      ),
    ]);
  }
}
