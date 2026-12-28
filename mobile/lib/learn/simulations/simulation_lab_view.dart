import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../ai_tutor/ai_tutor.dart';

import '../../l10n/app_language.dart';
import '../anatomy/interactive_heart_view.dart';
import '../heart_explorer_view.dart';
import '../../ui/adaptive.dart';
import 'cardiac_cycle_model.dart';
import 'circulation_model.dart';
import 'conduction_model.dart';
import 'valve_pressure_model.dart';

/// Four deterministic, local simulation labs. No learner score or progress is
/// persisted. Animation controllers are owned and disposed by this widget.
class SimulationLabView extends StatefulWidget {
  const SimulationLabView({super.key, required this.lessonId});
  final int lessonId;

  @override
  State<SimulationLabView> createState() => _SimulationLabViewState();
}

class _SimulationLabViewState extends State<SimulationLabView>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 8),
  );
  late final AnimationController _valveTransition = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    value: 1,
  );
  final _cycle = CardiacCycleController();
  final _conduction = ConductionController();
  int _flowIndex = 0;
  int _valveAttempt = 0;
  String? _valveFeedback;
  bool? _valveCorrect;
  int _valveResponses = 0;
  int _valveCorrectResponses = 0;
  String? _selectedValve;
  int _challengeRevision = 0;
  List<String> _ordered = [];
  String? _orderFeedback;
  String? _orderChoice;
  int _ecgAttempt = 0;
  String? _ecgFeedback;
  bool? _ecgCorrect;
  int _ecgResponses = 0;
  int _ecgCorrectResponses = 0;
  // needs_review: slider_ranges (see simulations/number_review.dart)
  double _upstream = 90;
  double _downstream = 80;
  // needs_review: resting_cycle_defaults (see simulations/number_review.dart)
  double _heartRate = 72;
  double _edv = 120;
  double _esv = 50;
  double _conductionRate = 72;
  double _avDelay = 110;
  double _speed = 1;
  double _conductionStartMs = 0;
  bool _showValveChallenge = true;
  String? _prediction;
  double? _predictionBaseline;
  String? _predictionFeedback;
  String? _viewerSelected;

  bool get _en => isEnglish;
  String t(String ar, String en) => tr(ar, en);
  bool get _playing => _clock.isAnimating;
  int get _flowPosition =>
      (_flowIndex + (_clock.value * circulationPath.length).floor()) %
      circulationPath.length;
  int get _cyclePosition {
    if (!_clock.isAnimating) return _cycle.index;
    var remaining = _clock.value % 1;
    for (var offset = 0; offset < cardiacCycle.length; offset++) {
      final index = (_cycle.index + offset) % cardiacCycle.length;
      if (remaining < cardiacCycle[index].durationFraction) return index;
      remaining -= cardiacCycle[index].durationFraction;
    }
    return _cycle.index;
  }

  int get _conductionPosition {
    if (!_clock.isAnimating) return _conduction.index;
    var index = 0;
    for (var i = 0; i < conductionEvents.length; i++) {
      final eventMs = _eventTimeMs(conductionEvents[i]);
      if (eventMs <= _conductionElapsedMs) index = i;
    }
    return index;
  }

  double get _conductionBeatMs => 60000 / _conductionRate;
  double get _conductionElapsedMs =>
      (_conductionStartMs + _clock.value * _conductionBeatMs) %
      _conductionBeatMs;

  double get _conductionEcgCursor {
    final elapsed = _conductionElapsedMs;
    final qrsStart = _eventTimeMs(conductionEvents[3]);
    final qrsEnd = _eventTimeMs(conductionEvents.last) + 10;
    final recovery = _conductionBeatMs - qrsEnd;
    final markers = [
      (0.0, .12),
      (_avDelay, .25),
      (qrsStart, .28),
      (qrsEnd, .38),
      (qrsEnd + recovery * .25, .52),
      (qrsEnd + recovery * .65, .68),
      (_conductionBeatMs, 1.0),
    ];
    for (var i = 1; i < markers.length; i++) {
      final (end, right) = markers[i];
      if (elapsed >= end) continue;
      final (start, left) = markers[i - 1];
      return left + (right - left) * (elapsed - start) / (end - start);
    }
    return 1;
  }

  String get _valveId => const [
    'tricuspid',
    'pulmonary_valve',
    'mitral',
    'aortic_valve',
  ][_valveAttempt % 4];
  String get _ecgRegion => const ['P', 'PR', 'QRS', 'ST', 'T'][_ecgAttempt % 5];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.lessonId == 4 || widget.lessonId == 5) {
      _clock.duration = Duration(
        milliseconds: (60000 / _conductionRate).round(),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _valveTransition.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _clock.isAnimating) {
      if (widget.lessonId == 4) _cycle.select(_cyclePosition);
      if (widget.lessonId == 5) {
        _conduction.select(_conductionPosition);
        _conductionStartMs = _eventTimeMs(_conduction.current);
      }
      _clock.stop();
      if (widget.lessonId != 3) _clock.value = 0;
      if (mounted) setState(() {});
    }
  }

  void _play() {
    if (_playing) {
      if (widget.lessonId == 4) _cycle.select(_cyclePosition);
      if (widget.lessonId == 5) {
        _conduction.select(_conductionPosition);
        _conductionStartMs = _eventTimeMs(_conduction.current);
      }
      _clock.stop();
      if (widget.lessonId != 3) _clock.value = 0;
    } else {
      if (widget.lessonId == 4) _cycle.select(_cyclePosition);
      if (widget.lessonId == 5) {
        _conductionStartMs = _eventTimeMs(_conduction.current);
      }
      if (widget.lessonId != 3) _clock.value = 0;
      _clock.repeat();
    }
    setState(() {});
  }

  void _setPressure({double? upstream, double? downstream}) {
    final nextUpstream = upstream ?? _upstream;
    final nextDownstream = downstream ?? _downstream;
    final wasOpen = ValvePressureModel(
      upstream: _upstream,
      downstream: _downstream,
    ).isOpen;
    final willOpen = ValvePressureModel(
      upstream: nextUpstream,
      downstream: nextDownstream,
    ).isOpen;
    setState(() {
      _upstream = nextUpstream;
      _downstream = nextDownstream;
    });
    if (willOpen != wasOpen) {
      if (willOpen) {
        _valveTransition.forward();
      } else {
        _valveTransition.reverse();
      }
    }
  }

  void _restart() {
    _clock.stop();
    _clock.value = 0;
    _valveTransition.stop();
    _valveTransition.value = 1;
    setState(() {
      _flowIndex = 0;
      _cycle.reset();
      _conduction.reset();
      _ordered = [];
      _orderChoice = null;
      _orderFeedback = null;
      _valveAttempt = 0;
      _challengeRevision++;
      _valveFeedback = null;
      _valveCorrect = null;
      _valveResponses = 0;
      _valveCorrectResponses = 0;
      _selectedValve = null;
      _upstream = 90;
      _downstream = 80;
      _ecgFeedback = null;
      _ecgAttempt = 0;
      _ecgCorrect = null;
      _ecgResponses = 0;
      _ecgCorrectResponses = 0;
      _predictionFeedback = null;
      _prediction = null;
      _predictionBaseline = null;
      _heartRate = 72;
      _edv = 120;
      _esv = 50;
      _conductionRate = 72;
      _avDelay = 110;
      _speed = 1;
      _clock.duration = widget.lessonId == 4 || widget.lessonId == 5
          ? const Duration(milliseconds: 833)
          : const Duration(seconds: 8);
    });
  }

  void _seekStep(int step) {
    _clock.stop();
    _clock.value = 0;
    setState(() {
      if (widget.lessonId == 3) _flowIndex = step;
      if (widget.lessonId == 4) _cycle.select(step);
      if (widget.lessonId == 5) {
        _conduction.select(step);
        _conductionStartMs = _eventTimeMs(_conduction.current);
      }
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([_clock, _valveTransition]),
    builder: (context, _) {
      final studyContext = <String, dynamic>{
        ...aiTutorContext.value,
        'activity': 'interactive simulation',
      };
      if (widget.lessonId == 4) {
        studyContext['simulation_phase'] = cardiacCycle[_cyclePosition].phase.en;
      } else if (widget.lessonId == 5) {
        final event = conductionEvents[_conductionPosition];
        studyContext['simulation_phase'] = event.en;
        studyContext['selected_structure'] = event.en;
      }
      if (studyContext.toString() != aiTutorContext.value.toString()) {
        aiTutorContext.value = studyContext;
      }
      return Theme(
      data: Theme.of(context).copyWith(
        colorScheme: Theme.of(context).colorScheme.copyWith(
          primary: const Color(0xff43d9cf),
          secondary: const Color(0xff43d9cf),
          surface: const Color(0xff162f39),
        ),
        sliderTheme: Theme.of(context).sliderTheme.copyWith(
          activeTrackColor: const Color(0xff43d9cf),
          inactiveTrackColor: const Color(0xff29434d),
          thumbColor: const Color(0xffeaf5f7),
          overlayColor: const Color(0x3343d9cf),
          valueIndicatorColor: const Color(0xff162f39),
        ),
        chipTheme: Theme.of(context).chipTheme.copyWith(
          backgroundColor: const Color(0xff162f39),
          selectedColor: const Color(0xff1e4b53),
          side: const BorderSide(color: Color(0xff294b55)),
          labelStyle: const TextStyle(color: Color(0xffeaf5f7)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xff43d9cf),
            foregroundColor: const Color(0xff071319),
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 1180;
          final lab = _labBody();
          return Container(
            key: ValueKey('simulation-lab-${widget.lessonId}'),
            padding: EdgeInsets.all(wide ? 18 : 14),
            decoration: BoxDecoration(
              color: const Color(0xff10232c),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xff294b55)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _workspaceHeader(),
                const SizedBox(height: 14),
                if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 205, child: _objectiveRail()),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _linkedHeart(),
                            const SizedBox(height: 14),
                            lab,
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      SizedBox(width: 235, child: _liveMonitor()),
                    ],
                  )
                else ...[
                  _linkedHeart(),
                  const SizedBox(height: 14),
                  lab,
                ],
              ],
            ),
          );
        },
      ),
    );
    },
  );

  Widget _labBody() => switch (widget.lessonId) {
    2 => _valveLab(),
    3 => _flowLab(),
    4 => _cardiacLab(),
    _ => _conductionLab(),
  };

  Map<String, Object?> get _viewerState {
    switch (widget.lessonId) {
      case 2:
        final valve = _selectedValve ?? _valveId;
        final model = ValvePressureModel(
          upstream: _upstream,
          downstream: _downstream,
        );
        return {
          'structureId': _viewerSelected ?? valve,
          'upstreamPressure': _upstream,
          'downstreamPressure': _downstream,
          'pressureGradient': model.gradient,
          'valveOpen': model.isOpen,
          'playing': _playing,
        };
      case 3:
        final current = CirculationModel.nodeAt(_flowPosition);
        final next = CirculationModel.nodeAt(_flowPosition + 1);
        return {
          'structureId': current.id,
          'path': [current.id, next.id],
          'flowProgress':
              ((_clock.value * circulationPath.length % 1) * 30).floor() / 30,
          'oxygenation': current.oxygenation.name,
          'playing': _playing,
          'speed': _speed,
        };
      case 4:
        final phase = cardiacCycle[_cyclePosition];
        final chamber = phase.atriaContract ? 'left_atrium' : 'left_ventricle';
        return {
          'structureId': _viewerSelected ?? chamber,
          'phase': phase.phase.name,
          'atriaActive': phase.atriaContract,
          'ventriclesActive': phase.ventriclesContract,
          'avValvesOpen': phase.avOpen,
          'semilunarValvesOpen': phase.semiluarsOpen,
          'volumeFraction': phase.volumeFraction,
          'heartRate': _heartRate,
          'edv': _edv,
          'esv': _esv,
          'strokeVolume': _edv - _esv,
          'cardiacOutput': _heartRate * (_edv - _esv) / 1000,
          'ejectionFraction': _edv <= 0 ? 0 : (_edv - _esv) / _edv * 100,
          'playing': _playing,
        };
      default:
        final event = conductionEvents[_conductionPosition];
        final chamber = event.id == 'atria'
            ? 'left_atrium'
            : (event.id == 'ventricles' ? 'left_ventricle' : null);
        return {
          'structureId': ?(_viewerSelected ?? chamber),
          'overlayId': event.id,
          'ecgRegion': event.ecgRegion,
          'phase': event.en,
          'heartRate': _conductionRate,
          'playing': _playing,
          'speed': _speed,
        };
    }
  }

  void _onViewerSelection(String id) {
    if (!mounted) return;
    aiTutorContext.value = <String, dynamic>{
      ...aiTutorContext.value,
      'selected_structure': id,
    };
    setState(() {
      _viewerSelected = id;
      if (widget.lessonId == 2 &&
          const {
            'tricuspid',
            'pulmonary_valve',
            'mitral',
            'aortic_valve',
          }.contains(id)) {
        _selectedValve = id;
      }
      if (widget.lessonId == 3) {
        final index = circulationPath.indexWhere((node) => node.id == id);
        if (index >= 0) {
          _clock.stop();
          _clock.value = 0;
          _flowIndex = index;
        }
      }
    });
  }

  Widget _linkedHeart() => Container(
    key: ValueKey('linked-heart-${widget.lessonId}'),
    height: modelHeight(context, 380),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: const Color(0xff050608),
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: const Color(0xff294b55)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: heartExplorerView(
            lessonId: widget.lessonId,
            simulationState: _viewerState,
            onStructureSelected: _onViewerSelection,
          ),
        ),
        Container(
          color: const Color(0xff0c1b22),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            t(
              'توضّح الجسيمات مساراً تعليمياً تخطيطياً؛ ولا تمثل محاكاة موائع معتمدة تشريحياً. أنسجة التوصيل إضافات تخطيطية وليست أجزاءً من النموذج.',
              'Particles show an illustrative teaching path, not validated fluid dynamics. Conduction structures are schematic overlays, not GLB anatomy.',
            ),
            style: const TextStyle(
              color: Color(0xff91adb7),
              fontSize: 11.5,
              height: 1.35,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _workspaceHeader() => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: const Color(0xff17343d),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(_labIcon, color: const Color(0xff43d9cf), size: 20),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _labTitle,
              style: const TextStyle(
                color: Color(0xffeaf5f7),
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: .1,
              ),
            ),
            Text(
              t('مختبر تعليمي تفاعلي', 'INTERACTIVE TEACHING LAB'),
              style: const TextStyle(
                color: Color(0xff91adb7),
                fontSize: 10,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: _playing ? const Color(0x222cc9a7) : const Color(0xff162f39),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: _playing ? const Color(0xff328f7c) : const Color(0xff294b55),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _playing ? Icons.circle : Icons.pause_circle_outline,
              size: 12,
              color: _playing
                  ? const Color(0xff5be2ba)
                  : const Color(0xff91adb7),
            ),
            const SizedBox(width: 6),
            Text(
              _playing
                  ? t('قيد التشغيل', 'RUNNING')
                  : t('متوقف مؤقتاً', 'PAUSED'),
              style: const TextStyle(
                color: Color(0xffc9dadd),
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: .6,
              ),
            ),
          ],
        ),
      ),
    ],
  );

  IconData get _labIcon => switch (widget.lessonId) {
    2 => Icons.water_drop_outlined,
    3 => Icons.route_outlined,
    4 => Icons.monitor_heart_outlined,
    _ => Icons.show_chart,
  };

  Widget _objectiveRail() => _workspacePanel(
    title: t('أهداف المختبر', 'LAB OBJECTIVES'),
    icon: Icons.flag_outlined,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final objective in _objectives) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsetsDirectional.only(top: 5, end: 8),
                child: Icon(Icons.check, size: 13, color: Color(0xff43d9cf)),
              ),
              Expanded(
                child: Text(
                  objective,
                  style: const TextStyle(
                    color: Color(0xffc0d2d7),
                    height: 1.4,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
        ],
        const Divider(color: Color(0xff294b55)),
        Text(
          t('النموذج تعليمي مبسط.', 'Educational model; simplified.'),
          style: const TextStyle(
            color: Color(0xff91adb7),
            fontSize: 11,
            height: 1.35,
          ),
        ),
      ],
    ),
  );

  List<String> get _objectives => switch (widget.lessonId) {
    2 => [
      t(
        'اربط اتجاه الضغط بفتح الصمام.',
        'Relate pressure direction to valve opening.',
      ),
      t(
        'حدّد الصمام وموقعه التشريحي.',
        'Identify each valve and its location.',
      ),
      t('تتبّع التدفق الأمامي.', 'Trace permitted forward flow.'),
    ],
    3 => [
      t(
        'اتبع الدورة الرئوية والجهازية.',
        'Trace pulmonary and systemic circuits.',
      ),
      t('لاحظ تغير الأكسجة.', 'Observe oxygenation transitions.'),
      t('رتّب مسار الدم.', 'Order the blood-flow pathway.'),
    ],
    4 => [
      t('ميّز مراحل الدورة القلبية.', 'Recognize cardiac-cycle phases.'),
      t('تابع تغير حجم البطين.', 'Follow ventricular-volume changes.'),
      t('احسب SV وCO وEF.', 'Calculate SV, CO, and EF.'),
    ],
    _ => [
      t('اتبع مسار التوصيل الطبيعي.', 'Trace the normal conduction pathway.'),
      t('اربط التنشيط بموجة ECG.', 'Relate activation to ECG regions.'),
      t('حدّد أجزاء الموجة.', 'Identify waveform regions.'),
    ],
  };

  Widget _liveMonitor() {
    final List<(String, String, Color)> values = switch (widget.lessonId) {
      2 => [
        (
          t('فرق الضغط', 'Gradient'),
          '${(_upstream - _downstream).toStringAsFixed(0)} mmHg',
          const Color(0xff43d9cf),
        ),
        (
          t('حالة الصمام', 'Valve state'),
          ValvePressureModel(
                upstream: _upstream,
                downstream: _downstream,
              ).isOpen
              ? t('مفتوح', 'OPEN')
              : t('مغلق', 'CLOSED'),
          ValvePressureModel(
                upstream: _upstream,
                downstream: _downstream,
              ).isOpen
              ? const Color(0xff5be2ba)
              : const Color(0xff91adb7),
        ),
        (
          t('المحاولة', 'Attempts'),
          '$_valveResponses / $_valveCorrectResponses',
          const Color(0xffeaf5f7),
        ),
      ],
      3 => [
        (
          t('المرحلة', 'Stage'),
          '${_flowPosition + 1} / ${circulationPath.length}',
          const Color(0xff43d9cf),
        ),
        (
          t('التشبع التعليمي', 'Oxygenation'),
          circulationPath[_flowPosition].oxygenation ==
                  OxygenationState.oxygenRich
              ? t('غني', 'RICH')
              : t('فقير', 'POOR'),
          circulationPath[_flowPosition].oxygenation ==
                  OxygenationState.oxygenRich
              ? const Color(0xffef626c)
              : const Color(0xff459ee5),
        ),
        (
          t('الترتيب', 'Path order'),
          '${_ordered.length} / ${circulationPath.length}',
          const Color(0xffeaf5f7),
        ),
      ],
      4 => [
        (
          t('المرحلة', 'Phase'),
          _en
              ? cardiacCycle[_cyclePosition].phase.en
              : cardiacCycle[_cyclePosition].phase.ar,
          const Color(0xff43d9cf),
        ),
        (
          t('حجم الضربة', 'Stroke volume'),
          '${(CardiacParameters(heartRate: _heartRate, edv: _edv, esv: _esv).strokeVolume ?? 0).round()} mL',
          const Color(0xffeaf5f7),
        ),
        (
          t('النتاج القلبي', 'Cardiac output'),
          '${(CardiacParameters(heartRate: _heartRate, edv: _edv, esv: _esv).cardiacOutputLitersPerMinute ?? 0).toStringAsFixed(2)} L/min',
          const Color(0xff43d9cf),
        ),
        (
          t('الكسر القذفي', 'Ejection fraction'),
          '${(CardiacParameters(heartRate: _heartRate, edv: _edv, esv: _esv).ejectionFractionPercent ?? 0).toStringAsFixed(1)}%',
          const Color(0xffeaf5f7),
        ),
      ],
      _ => [
        (
          t('الحدث', 'Activation'),
          _en
              ? conductionEvents[_conductionPosition].en
              : conductionEvents[_conductionPosition].ar,
          const Color(0xff43d9cf),
        ),
        (
          t('الزمن التوضيحي', 'Illustrative time'),
          '${_eventTimeMs(conductionEvents[_conductionPosition]).round()} ms',
          const Color(0xffeaf5f7),
        ),
        (
          t('معدل القلب', 'Heart rate'),
          '${_conductionRate.round()} bpm',
          const Color(0xffeaf5f7),
        ),
        (
          t('إجابات صحيحة', 'Correct responses'),
          '$_ecgCorrectResponses / $_ecgResponses',
          const Color(0xff43d9cf),
        ),
      ],
    };
    return _workspacePanel(
      title: t('مراقبة فسيولوجية', 'LIVE PHYSIOLOGY'),
      icon: Icons.monitor_heart_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final value in values)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xff10232c),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value.$1,
                    style: const TextStyle(
                      color: Color(0xff91adb7),
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    value.$2,
                    style: TextStyle(
                      color: value.$3,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _workspacePanel({
    required String title,
    required IconData icon,
    required Widget child,
  }) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: const Color(0xff162f39),
      borderRadius: BorderRadius.circular(13),
      border: Border.all(color: const Color(0xff294b55)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, size: 15, color: const Color(0xff43d9cf)),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: Color(0xffb3cbd0),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .65,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 13),
        child,
      ],
    ),
  );

  String get _labTitle => switch (widget.lessonId) {
    2 => t('مختبر صمامات القلب', 'Heart Valve Lab'),
    3 => t('محاكي تدفق الدم', 'Blood Flow Simulator'),
    4 => t('مختبر فسيولوجيا القلب', 'Cardiac Physiology Lab'),
    _ => t('مختبر التوصيل الكهربائي وتخطيط القلب', 'Conduction and ECG Lab'),
  };

  Widget _controls({
    required VoidCallback previous,
    required VoidCallback next,
  }) => Wrap(
    alignment: WrapAlignment.center,
    spacing: 8,
    runSpacing: 8,
    children: [
      OutlinedButton.icon(
        key: ValueKey('simulation-previous-${widget.lessonId}'),
        onPressed: previous,
        icon: const Icon(Icons.skip_previous),
        label: Text(t('السابق', 'Previous')),
      ),
      FilledButton.icon(
        key: ValueKey('simulation-play-${widget.lessonId}'),
        onPressed: _play,
        icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
        label: Text(_playing ? t('إيقاف مؤقت', 'Pause') : t('تشغيل', 'Play')),
      ),
      OutlinedButton.icon(
        key: ValueKey('simulation-next-${widget.lessonId}'),
        onPressed: next,
        icon: const Icon(Icons.skip_next),
        label: Text(t('التالي', 'Next')),
      ),
      IconButton(
        tooltip: t('إعادة التشغيل', 'Restart'),
        onPressed: _restart,
        icon: const Icon(Icons.restart_alt),
      ),
      SizedBox(
        width: 165,
        child: Row(
          children: [
            Text(t('السرعة', 'Speed')),
            Expanded(
              child: Slider(
                value: _speed,
                min: .5,
                max: 2,
                divisions: 3,
                onChanged: (value) {
                  setState(() {
                    _speed = value;
                    _clock.duration = Duration(
                      milliseconds: widget.lessonId == 4
                          ? (60000 / _heartRate / _speed).round()
                          : widget.lessonId == 5
                          ? (60000 / _conductionRate / _speed).round()
                          : (8000 / _speed).round(),
                    );
                  });
                },
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _valveLab() {
    final pressure = ValvePressureModel(
      upstream: _upstream,
      downstream: _downstream,
    );
    final openId = pressure.isOpen ? _selectedValve ?? 'tricuspid' : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _controls(
          previous: () => _seekStep(0),
          next: () => setState(() {
            const ids = [
              'tricuspid',
              'pulmonary_valve',
              'mitral',
              'aortic_valve',
            ];
            _selectedValve =
                ids[(ids.indexOf(_selectedValve ?? ids.first) + 1) %
                    ids.length];
          }),
        ),
        SegmentedButton<bool>(
          key: const ValueKey('valve-view-mode'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: false,
              icon: const Icon(Icons.open_in_full, size: 16),
              label: Text(t('استكشاف', 'Explore')),
            ),
            ButtonSegment(
              value: true,
              icon: const Icon(Icons.quiz_outlined, size: 16),
              label: Text(t('تحديد', 'Identify')),
            ),
          ],
          selected: {_showValveChallenge},
          onSelectionChanged: (selection) =>
              setState(() => _showValveChallenge = selection.first),
        ),
        if (!_showValveChallenge)
          InteractiveHeartView(
            canvasId: 'valve-explorer',
            initialSelection: _selectedValve ?? 'tricuspid',
            openValveId: openId,
            valveTransitionId: _selectedValve ?? 'tricuspid',
            valveOpening: _valveTransition.value,
            particleProgress: _clock.value,
            onSelected: (region) => setState(() => _selectedValve = region.id),
          ),
        Text(
          '${t('فرق الضغط', 'Pressure gradient')}: ${pressure.gradient.toStringAsFixed(0)} mmHg · ${pressure.isOpen ? t('الصمام المحدد مفتوح، والتدفق للأمام', 'Selected valve open; forward flow allowed') : t('الصمام مغلق لتقليل رجوع الدم', 'Valve closed to limit backflow')}',
          key: const ValueKey('valve-pressure-result'),
          style: const TextStyle(color: Colors.white),
        ),
        Text('${t('ضغط المنبع', 'Upstream')}: ${_upstream.round()} mmHg'),
        Slider(
          key: const ValueKey('valve-upstream-slider'),
          value: _upstream,
          min: 0,
          max: 140,
          divisions: 28,
          onChanged: (v) => _setPressure(upstream: v),
        ),
        Text('${t('ضغط المصب', 'Downstream')}: ${_downstream.round()} mmHg'),
        Slider(
          key: const ValueKey('valve-downstream-slider'),
          value: _downstream,
          min: 0,
          max: 140,
          divisions: 28,
          onChanged: (v) => _setPressure(downstream: v),
        ),
        const SizedBox(height: 12),
        if (_showValveChallenge) ...[
          Text(
            t(
              'تحدي تحديد الصمام · اختر مباشرة على الرسم',
              'Valve identification · select directly on the anatomy',
            ),
            style: const TextStyle(
              color: Color(0xff58e1d5),
              fontWeight: FontWeight.bold,
            ),
          ),
          Text('${t('حدد', 'Locate')}: ${_regionName(_valveId)}'),
          InteractiveHeartView(
            key: ValueKey('valve-challenge-$_valveAttempt-$_challengeRevision'),
            canvasId: 'valve-challenge',
            showLabels: false,
            initialSelection: _valveCorrect == false ? _valveId : null,
            onSelected: (region) {
              final correct = region.id == _valveId;
              setState(() {
                _valveResponses++;
                if (correct) _valveCorrectResponses++;
                _valveCorrect = correct;
                _valveFeedback = correct
                    ? t('إجابة صحيحة', 'Correct')
                    : t(
                        'ليس هذا الصمام؛ أُبرز الهدف الصحيح',
                        'Not that valve; the correct target is highlighted',
                      );
                if (!correct) _challengeRevision++;
              });
            },
          ),
        ],
        if (_valveFeedback != null)
          Text(
            _valveFeedback!,
            key: const ValueKey('valve-challenge-feedback'),
            style: TextStyle(
              color: _valveCorrect == true
                  ? Colors.greenAccent
                  : Colors.orangeAccent,
            ),
          ),
        Text(
          '${t('محاولاتك', 'Your attempts')}: $_valveResponses · ${t('الصحيحة', 'correct')}: $_valveCorrectResponses',
          style: const TextStyle(color: Colors.white70),
        ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: () => setState(() {
                _valveAttempt++;
                _valveFeedback = null;
                _valveCorrect = null;
              }),
              child: Text(t('سؤال آخر', 'Next target')),
            ),
            OutlinedButton(
              onPressed: () {
                final next =
                    (_upstream < _downstream
                            ? _downstream + 10
                            : _downstream - 10)
                        .clamp(0, 140)
                        .toDouble();
                _setPressure(upstream: next);
              },
              child: Text(t('عكس فرق الضغط', 'Reverse gradient')),
            ),
          ],
        ),
        Text(
          t(
            'النموذج أحادي الاتجاه تعليمي ومبسّط ولا يحاكي ديناميكا الدم الكاملة.',
            'Ideal one-way valve behavior is a teaching simplification, not a complete hemodynamic model.',
          ),
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }

  Widget _flowLab() {
    final node = circulationPath[_flowPosition];
    final orderChoice = _orderChoice;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _controls(
          previous: () =>
              _seekStep(CirculationModel.previousIndex(_flowPosition)),
          next: () => _seekStep(CirculationModel.nextIndex(_flowPosition)),
        ),
        InteractiveHeartView(
          key: const ValueKey('blood-flow-anatomy'),
          canvasId: 'blood-flow',
          initialSelection: _flowAnatomy(node.id),
          simulateFlow: true,
          particleProgress: _clock.value,
          onSelected: (region) {
            final index = _flowIndexForAnatomy(region.id);
            if (index != null) _seekStep(index);
          },
        ),
        SizedBox(
          height: 118,
          child: CustomPaint(
            painter: _FlowTrackPainter(
              position: _flowPosition,
              progress: (_clock.value * circulationPath.length) % 1,
              english: _en,
            ),
          ),
        ),
        Slider(
          key: const ValueKey('flow-stage-timeline'),
          value: _flowPosition.toDouble(),
          max: (circulationPath.length - 1).toDouble(),
          divisions: circulationPath.length - 1,
          label: _en ? node.en : node.ar,
          semanticFormatterCallback: (value) {
            final stage = circulationPath[value.round()];
            return _en ? stage.en : stage.ar;
          },
          onChanged: (value) => _seekStep(value.round()),
        ),
        Wrap(
          spacing: 8,
          children: [
            Chip(
              label: Text(t('الدورة الرئوية', 'Pulmonary circulation')),
              backgroundColor: _flowPosition >= 4 && _flowPosition <= 8
                  ? const Color(0xff28505a)
                  : null,
            ),
            Chip(
              label: Text(t('الدورة الجهازية', 'Systemic circulation')),
              backgroundColor: _flowPosition < 4 || _flowPosition > 8
                  ? const Color(0xff28505a)
                  : null,
            ),
          ],
        ),
        Text(
          '${t('التركيب الحالي', 'Current structure')}: ${_en ? node.en : node.ar}',
          key: const ValueKey('flow-current-structure'),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          '${t('حالة الأكسجة', 'Oxygenation')}: ${node.oxygenation == OxygenationState.oxygenRich ? t('غني بالأكسجين', 'Oxygen-rich convention') : t('أقل أكسجينًا', 'Oxygen-poor convention')} · ${node.oxygenation == OxygenationState.oxygenRich ? 'Red' : 'Blue'}',
          key: const ValueKey('flow-oxygenation'),
          style: const TextStyle(color: Colors.white70),
        ),
        Text(
          '${t('ترتيب المسار', 'Path ordering')}: ${_ordered.length}/${circulationPath.length}',
          style: const TextStyle(color: Colors.white70),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            SizedBox(
              width: 230,
              child: DropdownButton<String>(
                isExpanded: true,
                value: orderChoice,
                hint: Text(t('اختر خطوة', 'Choose a step')),
                items: [
                  for (final n in circulationPath)
                    DropdownMenuItem(
                      value: n.id,
                      child: Text(
                        _en ? n.en : n.ar,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(() => _orderChoice = value),
              ),
            ),
            OutlinedButton(
              onPressed:
                  orderChoice != null &&
                      _ordered.length < circulationPath.length
                  ? () => setState(() {
                      _ordered.add(orderChoice);
                      _orderChoice = null;
                      _orderFeedback = null;
                    })
                  : null,
              child: Text(t('إضافة خطوة', 'Add step')),
            ),
            OutlinedButton(
              onPressed: () => setState(() {
                _ordered = [];
                _orderChoice = null;
                _orderFeedback = null;
              }),
              child: Text(t('مسح', 'Clear')),
            ),
            FilledButton(
              onPressed: () {
                final error = CirculationModel.firstIncorrectTransition(
                  _ordered,
                );
                setState(
                  () => _orderFeedback = error == null
                      ? t('التسلسل صحيح', 'Sequence correct')
                      : '${t('راجع الانتقال', 'Review transition')}: $error',
                );
              },
              child: Text(t('تحقق', 'Check')),
            ),
          ],
        ),
        if (_orderFeedback != null)
          Text(
            _orderFeedback!,
            key: const ValueKey('flow-order-feedback'),
            style: const TextStyle(color: Colors.white),
          ),
        Text(
          t(
            'الأزرق والأحمر اصطلاحان تعليميان لمحتوى الأكسجين؛ الدم ليس أزرق فعليًا. تحدث زيادة الأكسجة في الرئتين ونقصها في أنسجة الجسم.',
            'Blue/red are teaching conventions for oxygen content, not literal blood colors. Oxygenation increases in the lungs and decreases at systemic tissues.',
          ),
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }

  Widget _cardiacLab() {
    final phase = cardiacCycle[_cyclePosition];
    final parameters = CardiacParameters(
      heartRate: _heartRate,
      edv: _edv,
      esv: _esv,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedScale(
          scale: phase.ventriclesContract ? .97 : 1,
          duration: const Duration(milliseconds: 300),
          child: InteractiveHeartView(
            openValveIds: phase.avOpen
                ? const ['tricuspid', 'mitral']
                : phase.semiluarsOpen
                ? const ['pulmonary_valve', 'aortic_valve']
                : const [],
            particleProgress: _clock.value,
          ),
        ),
        Text(
          '${t('المرحلة', 'Current phase')}: ${_en ? phase.phase.en : phase.phase.ar}',
          key: const ValueKey('cardiac-phase'),
          style: const TextStyle(
            color: Color(0xff58e1d5),
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          '${t('الأذينان', 'Atria')}: ${phase.atriaContract ? t('انقباض', 'contracting') : t('ارتخاء', 'relaxed')} · ${t('البطينان', 'Ventricles')}: ${phase.ventriclesContract ? t('انقباض', 'contracting') : t('ارتخاء', 'relaxed')}',
          style: const TextStyle(color: Colors.white),
        ),
        Text(
          '${t('الصمامات الأذينية البطينية', 'AV valves')}: ${phase.avOpen ? t('مفتوحة', 'open') : t('مغلقة', 'closed')} · ${t('الهلالية', 'Semilunar valves')}: ${phase.semiluarsOpen ? t('مفتوحة', 'open') : t('مغلقة', 'closed')}',
        ),
        _controls(
          previous: () => _seekStep(
            (_cyclePosition - 1 + cardiacCycle.length) % cardiacCycle.length,
          ),
          next: () => _seekStep((_cyclePosition + 1) % cardiacCycle.length),
        ),
        SizedBox(
          height: 90,
          child: CustomPaint(
            painter: _VolumePainter(
              fraction: phase.volumeFraction,
              cursor: _playing
                  ? _clock.value
                  : _cyclePosition / cardiacCycle.length,
            ),
          ),
        ),
        SizedBox(
          height: 78,
          child: CustomPaint(
            painter: _EcgPainter(
              cursor: _playing
                  ? _clock.value
                  : _cyclePosition / cardiacCycle.length,
              active: phase.ecgMarker,
            ),
          ),
        ),
        Text('${t('معدل القلب', 'Heart rate')}: ${_heartRate.round()} bpm'),
        Slider(
          key: const ValueKey('cardiac-heart-rate'),
          value: _heartRate,
          min: 40,
          max: 180,
          divisions: 28,
          onChanged: (v) => setState(() {
            _heartRate = v;
            _clock.duration = Duration(
              milliseconds: (60000 / v / _speed).round(),
            );
          }),
        ),
        Text('EDV: ${_edv.round()} mL'),
        Slider(
          key: const ValueKey('cardiac-edv'),
          value: _edv,
          min: 60,
          max: 200,
          divisions: 28,
          onChanged: (v) => setState(() {
            _edv = v;
            _esv = _esv.clamp(0, v).toDouble();
          }),
        ),
        Text('ESV: ${_esv.round()} mL'),
        Slider(
          key: const ValueKey('cardiac-esv'),
          value: _esv,
          min: 0,
          max: _edv,
          divisions: 20,
          onChanged: (v) => setState(() => _esv = v),
        ),
        if (parameters.isValid)
          Text(
            'SV ${parameters.strokeVolume!.toStringAsFixed(0)} mL · CO ${parameters.cardiacOutputLitersPerMinute!.toStringAsFixed(2)} L/min · EF ${parameters.ejectionFractionPercent!.toStringAsFixed(1)}%',
            key: const ValueKey('cardiac-calculations'),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          )
        else
          Text(
            t(
              'تحقق من القيم: EDV موجب و0 ≤ ESV ≤ EDV ومعدل القلب موجب.',
              'Invalid values: EDV and heart rate must be positive, with 0 ≤ ESV ≤ EDV.',
            ),
            key: const ValueKey('cardiac-invalid'),
          ),
        Wrap(
          spacing: 8,
          children: [
            for (final preset in const [
              ('Rest', 72.0, 120.0, 50.0),
              ('Exercise', 120.0, 130.0, 45.0),
              ('Higher rate', 150.0, 120.0, 50.0),
              ('Lower SV', 72.0, 100.0, 65.0),
            ])
              OutlinedButton(
                onPressed: () => setState(() {
                  _heartRate = preset.$2;
                  _edv = preset.$3;
                  _esv = preset.$4;
                  _clock.duration = Duration(
                    milliseconds: (60000 / _heartRate / _speed).round(),
                  );
                }),
                child: Text(_presetLabel(preset.$1)),
              ),
          ],
        ),
        Text(
          t(
            'توقع النتاج بعد زيادة معدل القلب',
            'Predict output after increasing heart rate',
          ),
        ),
        DropdownButton<String>(
          isExpanded: true,
          value: _prediction,
          hint: Text(t('اختر توقعًا', 'Choose prediction')),
          items: [
            DropdownMenuItem(
              value: 'higher',
              child: Text(t('يرتفع', 'Increase')),
            ),
            DropdownMenuItem(
              value: 'same',
              child: Text(t('يبقى كما هو', 'Stay same')),
            ),
            DropdownMenuItem(
              value: 'lower',
              child: Text(t('ينخفض', 'Decrease')),
            ),
          ],
          onChanged: (v) => setState(() {
            _prediction = v;
            _predictionBaseline = parameters.cardiacOutputLitersPerMinute;
            _predictionFeedback = null;
          }),
        ),
        FilledButton(
          key: const ValueKey('cardiac-run-experiment'),
          onPressed: _prediction == null || _predictionBaseline == null
              ? null
              : () {
                  setState(() {
                    _heartRate = math.min(180, _heartRate + 30).toDouble();
                    final result =
                        CardiacParameters(
                          heartRate: _heartRate,
                          edv: _edv,
                          esv: _esv,
                        ).cardiacOutputLitersPerMinute ??
                        0;
                    final observed = result > _predictionBaseline!
                        ? 'higher'
                        : result < _predictionBaseline!
                        ? 'lower'
                        : 'same';
                    _predictionFeedback = observed == _prediction
                        ? t(
                            'توقع صحيح؛ النتاج تغيّر إلى ${result.toStringAsFixed(2)} L/min.',
                            'Prediction matched; output changed to ${result.toStringAsFixed(2)} L/min.',
                          )
                        : t(
                            'توقعك $_prediction؛ الحساب أظهر $observed (${result.toStringAsFixed(2)} L/min).',
                            'You predicted $_prediction; the calculation showed $observed (${result.toStringAsFixed(2)} L/min).',
                          );
                  });
                },
          child: Text(t('تشغيل التجربة', 'Run experiment')),
        ),
        if (_predictionFeedback != null)
          Text(
            _predictionFeedback!,
            key: const ValueKey('cardiac-prediction-feedback'),
            style: const TextStyle(color: Colors.white70),
          ),
        Text(
          t(
            'النموذج لا يربط المتغيرات ببعضها فسيولوجيًا؛ الرسوم والمراحل تقريبية تعليمية.',
            'The selected parameters are not coupled into a full physiological model; phase timing and visual curves are educational approximations.',
          ),
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }

  Widget _conductionLab() {
    final event = conductionEvents[_conductionPosition];
    final time = _eventTimeMs(event);
    final cursor = _conductionEcgCursor;
    final region = _ecgAt(cursor);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InteractiveHeartView(
          canvasId: 'conduction',
          initialSelection: _anatomyId(event.id),
          showConduction: true,
        ),
        Text(
          '${t('التنشيط الحالي', 'Current activation')}: ${_en ? event.en : event.ar} · ${time.round()} ms',
          key: const ValueKey('conduction-event'),
          style: const TextStyle(
            color: Color(0xff58e1d5),
            fontWeight: FontWeight.bold,
          ),
        ),
        _controls(
          previous: () => _seekStep(
            (_conductionPosition - 1)
                .clamp(0, conductionEvents.length - 1)
                .toInt(),
          ),
          next: () => _seekStep(
            (_conductionPosition + 1)
                .clamp(0, conductionEvents.length - 1)
                .toInt(),
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (var i = 0; i < conductionEvents.length; i++)
              ActionChip(
                label: Text(
                  _en ? conductionEvents[i].en : conductionEvents[i].ar,
                ),
                onPressed: () => _seekStep(i),
                backgroundColor: i == _conductionPosition
                    ? const Color(0xff28505a)
                    : null,
              ),
          ],
        ),
        SizedBox(
          height: 140,
          child: LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
              key: const ValueKey('ecg-waveform'),
              onTapUp: (details) {
                final picked = _ecgAt(
                  details.localPosition.dx / constraints.maxWidth,
                );
                final correct = picked == _ecgRegion;
                setState(() {
                  _ecgResponses++;
                  if (correct) _ecgCorrectResponses++;
                  _ecgCorrect = correct;
                  _ecgFeedback = correct
                      ? t('إجابة صحيحة', 'Correct ECG region')
                      : '${t('اخترت', 'You selected')} $picked · ${t('حاول مرة أخرى', 'try again')}';
                });
              },
              child: CustomPaint(
                size: Size(constraints.maxWidth, 140),
                painter: _EcgPainter(cursor: cursor, active: region),
              ),
            ),
          ),
        ),
        Text(
          t(
            'تخطيط قلب تخطيطي تعليمي، وليس أداة تشخيصية. P إزالة استقطاب الأذينين، QRS إزالة استقطاب البطينين، وT إعادة استقطاب البطينين.',
            'Schematic educational ECG, not diagnostic. P represents atrial depolarization, QRS ventricular depolarization, and T ventricular repolarization.',
          ),
          style: const TextStyle(color: Colors.white70),
        ),
        Text(
          '${t('معدل القلب', 'Illustrative rate')}: ${_conductionRate.round()} bpm',
        ),
        Slider(
          key: const ValueKey('conduction-rate'),
          value: _conductionRate,
          min: 40,
          max: 180,
          divisions: 28,
          onChanged: (v) => setState(() {
            _conductionRate = v;
            _clock.duration = Duration(
              milliseconds: (60000 / v / _speed).round(),
            );
          }),
        ),
        Text(
          '${t('تأخر AV التوضيحي', 'Illustrative AV delay')}: ${_avDelay.round()} ms',
        ),
        Slider(
          key: const ValueKey('conduction-delay'),
          value: _avDelay,
          min: 60,
          max: 220,
          divisions: 16,
          onChanged: (v) => setState(() => _avDelay = v),
        ),
        Text(
          '${t('تحدي تخطيط القلب', 'ECG identification')}: ${t('انقر على', 'Tap')} $_ecgRegion ${t('في الموجة أعلاه', 'in the waveform above')}',
        ),
        if (_ecgFeedback != null)
          Text(
            _ecgFeedback!,
            key: const ValueKey('ecg-identification-feedback'),
            style: TextStyle(
              color: _ecgCorrect == true
                  ? Colors.greenAccent
                  : Colors.orangeAccent,
            ),
          ),
        Text(
          '${t('محاولاتك', 'Your attempts')}: $_ecgResponses · ${t('الصحيحة', 'correct')}: $_ecgCorrectResponses',
          style: const TextStyle(color: Colors.white70),
        ),
        TextButton(
          onPressed: () => setState(() {
            _ecgAttempt++;
            _ecgFeedback = null;
          }),
          child: Text(t('تحدٍ آخر', 'Next ECG challenge')),
        ),
      ],
    );
  }

  String _regionName(String id) {
    final item = heartRegions.firstWhere((region) => region.id == id);
    return _en ? item.en : item.ar;
  }

  String _presetLabel(String id) => !_en
      ? switch (id) {
          'Rest' => 'راحة',
          'Exercise' => 'تمرين',
          'Higher rate' => 'معدل أسرع',
          _ => 'حجم ضربة أقل',
        }
      : id;

  String _anatomyId(String eventId) => switch (eventId) {
    'sa_node' => 'sa_node',
    'av_node' => 'av_node',
    'his' => 'his',
    'right_bundle' => 'right_bundle',
    'left_bundle' => 'left_bundle',
    'purkinje' => 'purkinje',
    'ventricles' => 'ventricles',
    _ => 'right_atrium',
  };

  double _eventTimeMs(ConductionEvent event) {
    if (event.id == 'av_node') return _avDelay;
    if (const {
      'his',
      'right_bundle',
      'left_bundle',
      'purkinje',
      'ventricles',
    }.contains(event.id)) {
      return event.timeMs.toDouble() + (_avDelay - 110);
    }
    return event.timeMs.toDouble();
  }

  String _flowAnatomy(String nodeId) => switch (nodeId) {
    'body' => 'aorta',
    'venae_cavae' => 'svc',
    'right_atrium' => 'right_atrium',
    'tricuspid' => 'tricuspid',
    'right_ventricle' => 'right_ventricle',
    'pulmonary_valve' => 'pulmonary_valve',
    'pulmonary_arteries' => 'pulmonary_arteries',
    'lungs' => 'pulmonary_arteries',
    'pulmonary_veins' => 'pulmonary_veins',
    'left_atrium' => 'left_atrium',
    'mitral' => 'mitral',
    'left_ventricle' => 'left_ventricle',
    'aortic_valve' => 'aortic_valve',
    'aorta' => 'aorta',
    _ => 'aorta',
  };

  int? _flowIndexForAnatomy(String id) {
    const mapping = <String, String>{
      'svc': 'venae_cavae',
      'ivc': 'venae_cavae',
      'right_atrium': 'right_atrium',
      'tricuspid': 'tricuspid',
      'right_ventricle': 'right_ventricle',
      'pulmonary_valve': 'pulmonary_valve',
      'pulmonary_arteries': 'pulmonary_arteries',
      'pulmonary_veins': 'pulmonary_veins',
      'left_atrium': 'left_atrium',
      'mitral': 'mitral',
      'left_ventricle': 'left_ventricle',
      'aortic_valve': 'aortic_valve',
      'aorta': 'aorta',
    };
    final nodeId = mapping[id];
    if (nodeId == null) return null;
    return CirculationModel.nodeIds.indexOf(nodeId);
  }

  String _ecgAt(double x) {
    if (x < .12 || x >= .68) return 'baseline';
    if (x < .25) return 'P';
    if (x < .28) return 'PR';
    if (x < .38) return 'QRS';
    if (x < .52) return 'ST';
    return 'T';
  }
}

class _FlowTrackPainter extends CustomPainter {
  const _FlowTrackPainter({
    required this.position,
    required this.progress,
    required this.english,
  });
  final int position;
  final double progress;
  final bool english;
  @override
  void paint(Canvas canvas, Size size) {
    final nodes = circulationPath;
    final paint = Paint()..strokeWidth = 3;
    final dx = size.width / nodes.length;
    for (var i = 0; i < nodes.length; i++) {
      final x = dx * (i + .5);
      final y = i.isEven ? 35.0 : 75.0;
      if (i < nodes.length - 1) {
        paint.color = const Color(0xff54717a);
        canvas.drawLine(
          Offset(x, y),
          Offset(dx * (i + 1.5), i.isEven ? 75 : 35),
          paint,
        );
      }
      final selected = i == position;
      paint.color = selected
          ? const Color(0xff58e1d5)
          : (nodes[i].oxygenation == OxygenationState.oxygenRich
                ? const Color(0xffe96a73)
                : const Color(0xff54a9e8));
      canvas.drawCircle(Offset(x, y), selected ? 11 : 7, paint);
      final text = TextPainter(
        text: TextSpan(
          text: english ? '${i + 1}' : '${i + 1}',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 10,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, Offset(x - text.width / 2, y + 12));
    }
    final x1 = dx * (position + .5);
    final x2 = dx * ((position + 1) % nodes.length + .5);
    final y1 = position.isEven ? 35.0 : 75.0;
    final y2 = position.isEven ? 75.0 : 35.0;
    canvas.drawCircle(
      Offset(x1 + (x2 - x1) * progress, y1 + (y2 - y1) * progress),
      5,
      Paint()
        ..color = nodes[position].oxygenation == OxygenationState.oxygenRich
            ? const Color(0xffe96a73)
            : const Color(0xff54a9e8),
    );
  }

  @override
  bool shouldRepaint(covariant _FlowTrackPainter old) =>
      old.position != position ||
      old.progress != progress ||
      old.english != english;
}

class _VolumePainter extends CustomPainter {
  const _VolumePainter({required this.fraction, required this.cursor});
  final double fraction, cursor;
  @override
  void paint(Canvas canvas, Size size) {
    final base = Paint()
      ..color = const Color(0xff29434d)
      ..strokeWidth = 1;
    canvas.drawLine(const Offset(20, 70), Offset(size.width - 10, 70), base);
    final points = [
      for (var i = 0; i <= 20; i++)
        Offset(
          24 + (size.width - 40) * i / 20,
          65 - 45 * (i / 20 < fraction ? 1 : .4),
        ),
    ];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    final line = Paint()
      ..color = const Color(0xff58e1d5)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, line);
    canvas.drawCircle(
      Offset(
        24 + (size.width - 40) * cursor,
        65 - 45 * (cursor < fraction ? 1 : .4),
      ),
      6,
      Paint()..color = Colors.amberAccent,
    );
  }

  @override
  bool shouldRepaint(covariant _VolumePainter old) =>
      old.fraction != fraction || old.cursor != cursor;
}

class _EcgPainter extends CustomPainter {
  const _EcgPainter({required this.cursor, required this.active});
  final double cursor;
  final String active;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = const Color(0xff203b43)
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 20) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 0.0; y < size.height; y += 20) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final path = Path();
    for (var i = 0; i < schematicEcg.length; i++) {
      final p = Offset(
        12 + schematicEcg[i].$1 * (size.width - 24),
        size.height / 2 - schematicEcg[i].$2 * size.height * .38,
      );
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xff58e1d5)
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke,
    );
    final x = 12 + cursor.clamp(0, 1).toDouble() * (size.width - 24);
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = Colors.amberAccent
        ..strokeWidth = 2,
    );
    final text = TextPainter(
      text: TextSpan(
        text: 'P    PR      QRS        ST       T · $active',
        style: const TextStyle(color: Colors.white70, fontSize: 11),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width);
    text.paint(canvas, const Offset(8, 4));
  }

  @override
  bool shouldRepaint(covariant _EcgPainter old) =>
      old.cursor != cursor || old.active != active;
}
