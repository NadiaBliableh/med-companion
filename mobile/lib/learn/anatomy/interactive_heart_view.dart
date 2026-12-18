import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../l10n/app_language.dart';

/// Stable IDs and bounds for the original, simplified heart cutaway.
/// The drawing is viewed anteriorly: anatomical right appears on the viewer's
/// left. Bounds are normalized to a 1000 x 800 design canvas.
class HeartRegion {
  const HeartRegion(
    this.id,
    this.en,
    this.ar,
    this.bounds,
    this.infoEn,
    this.infoAr, {
    this.oxygenated = false,
  });

  final String id;
  final String en;
  final String ar;
  final Rect bounds;
  final String infoEn;
  final String infoAr;
  final bool oxygenated;
}

const heartRegions = <HeartRegion>[
  HeartRegion(
    'svc',
    'Superior vena cava',
    'الوريد الأجوف العلوي',
    Rect.fromLTWH(275, 8, 95, 180),
    'Returns oxygen-poor blood from the upper body to the right atrium.',
    'يعيد الدم الأقل أكسجينًا من الجزء العلوي للجسم إلى الأذين الأيمن.',
  ),
  HeartRegion(
    'ivc',
    'Inferior vena cava',
    'الوريد الأجوف السفلي',
    Rect.fromLTWH(285, 590, 95, 190),
    'Returns oxygen-poor blood from the lower body to the right atrium.',
    'يعيد الدم الأقل أكسجينًا من الجزء السفلي للجسم إلى الأذين الأيمن.',
  ),
  HeartRegion(
    'pulmonary_trunk',
    'Pulmonary trunk',
    'الجذع الرئوي',
    Rect.fromLTWH(405, 15, 105, 235),
    'Carries oxygen-poor blood from the right ventricle toward the lungs.',
    'ينقل الدم الأقل أكسجينًا من البطين الأيمن نحو الرئتين.',
  ),
  HeartRegion(
    'pulmonary_arteries',
    'Pulmonary arteries',
    'الشرايين الرئوية',
    Rect.fromLTWH(500, 10, 220, 125),
    'Carry blood from the pulmonary trunk to the lungs.',
    'تنقل الدم من الجذع الرئوي إلى الرئتين.',
  ),
  HeartRegion(
    'pulmonary_veins',
    'Pulmonary veins',
    'الأوردة الرئوية',
    Rect.fromLTWH(565, 160, 265, 100),
    'Return oxygen-rich blood from the lungs to the left atrium.',
    'تعيد الدم الغني بالأكسجين من الرئتين إلى الأذين الأيسر.',
    oxygenated: true,
  ),
  HeartRegion(
    'aorta',
    'Aorta',
    'الأبهر',
    Rect.fromLTWH(630, 0, 150, 235),
    'Carries oxygen-rich blood from the left ventricle to systemic tissues.',
    'ينقل الدم الغني بالأكسجين من البطين الأيسر إلى أنسجة الجسم.',
    oxygenated: true,
  ),
  HeartRegion(
    'right_atrium',
    'Right atrium',
    'الأذين الأيمن',
    Rect.fromLTWH(220, 200, 210, 205),
    'Receives systemic venous return and passes it through the tricuspid valve.',
    'يستقبل الدم الوريدي الجهازي ويمرره عبر الصمام ثلاثي الشرفات.',
  ),
  HeartRegion(
    'left_atrium',
    'Left atrium',
    'الأذين الأيسر',
    Rect.fromLTWH(565, 205, 205, 190),
    'Receives pulmonary venous blood and passes it through the mitral valve.',
    'يستقبل الدم الوريدي الرئوي ويمرره عبر الصمام التاجي.',
    oxygenated: true,
  ),
  HeartRegion(
    'right_ventricle',
    'Right ventricle',
    'البطين الأيمن',
    Rect.fromLTWH(255, 405, 235, 315),
    'Pumps oxygen-poor blood through the pulmonary valve toward the lungs.',
    'يضخ الدم الأقل أكسجينًا عبر الصمام الرئوي نحو الرئتين.',
  ),
  HeartRegion(
    'left_ventricle',
    'Left ventricle',
    'البطين الأيسر',
    Rect.fromLTWH(500, 395, 250, 335),
    'Pumps oxygen-rich blood through the aortic valve into the aorta.',
    'يضخ الدم الغني بالأكسجين عبر الصمام الأبهري إلى الأبهر.',
    oxygenated: true,
  ),
  HeartRegion(
    'septum',
    'Interventricular septum',
    'الحاجز بين البطينين',
    Rect.fromLTWH(465, 380, 80, 320),
    'Separates the ventricular chambers.',
    'يفصل بين حجرتي البطينين.',
  ),
  HeartRegion(
    'tricuspid',
    'Tricuspid valve',
    'الصمام ثلاثي الشرفات',
    Rect.fromLTWH(365, 365, 100, 85),
    'Between the right atrium and right ventricle; limits backward flow.',
    'بين الأذين الأيمن والبطين الأيمن؛ يحد من رجوع الدم.',
  ),
  HeartRegion(
    'pulmonary_valve',
    'Pulmonary valve',
    'الصمام الرئوي',
    Rect.fromLTWH(420, 205, 105, 90),
    'Between the right ventricle and pulmonary trunk.',
    'بين البطين الأيمن والجذع الرئوي.',
  ),
  HeartRegion(
    'mitral',
    'Mitral valve',
    'الصمام التاجي',
    Rect.fromLTWH(520, 355, 105, 90),
    'Between the left atrium and left ventricle; limits backward flow.',
    'بين الأذين الأيسر والبطين الأيسر؛ يحد من رجوع الدم.',
  ),
  HeartRegion(
    'aortic_valve',
    'Aortic valve',
    'الصمام الأبهري',
    Rect.fromLTWH(570, 210, 100, 90),
    'Between the left ventricle and aorta.',
    'بين البطين الأيسر والأبهر.',
  ),
  HeartRegion(
    'sa_node',
    'SA node',
    'العقدة الجيبية الأذينية',
    Rect.fromLTWH(330, 220, 65, 65),
    'The usual site that initiates the cardiac impulse.',
    'الموضع المعتاد لبدء النبضة القلبية.',
  ),
  HeartRegion(
    'av_node',
    'AV node',
    'العقدة الأذينية البطينية',
    Rect.fromLTWH(420, 335, 70, 70),
    'Conducts the impulse with an illustrative delay before ventricular activation.',
    'تنقل النبضة مع تأخر توضيحي قبل تنشيط البطينين.',
  ),
  HeartRegion(
    'his',
    'Bundle of His',
    'حزمة هِس',
    Rect.fromLTWH(465, 400, 70, 75),
    'Conducts the impulse from the AV node into the interventricular septum.',
    'تنقل النبضة من العقدة الأذينية البطينية إلى الحاجز بين البطينين.',
  ),
  HeartRegion(
    'right_bundle',
    'Right bundle branch',
    'فرع الحزمة الأيمن',
    Rect.fromLTWH(390, 455, 85, 110),
    'Carries activation toward the right ventricle.',
    'ينقل التنشيط نحو البطين الأيمن.',
  ),
  HeartRegion(
    'left_bundle',
    'Left bundle branch',
    'فرع الحزمة الأيسر',
    Rect.fromLTWH(520, 455, 85, 110),
    'Carries activation toward the left ventricle.',
    'ينقل التنشيط نحو البطين الأيسر.',
  ),
  HeartRegion(
    'purkinje',
    'Purkinje fibers',
    'ألياف بوركنجي',
    Rect.fromLTWH(350, 535, 310, 150),
    'Rapidly distributes activation through ventricular myocardium.',
    'توزع التنشيط بسرعة عبر عضلة البطينين.',
  ),
];

HeartRegion? heartRegionAt(Offset normalizedPoint) => heartRegions.reversed
    .where((region) => region.bounds.contains(normalizedPoint))
    .firstOrNull;

class InteractiveHeartView extends StatefulWidget {
  const InteractiveHeartView({
    super.key,
    this.canvasId = '',
    this.onSelected,
    this.initialSelection,
    this.showLabels = true,
    this.showConduction = false,
    this.simulateFlow = false,
    this.openValveId,
    this.openValveIds = const [],
    this.valveTransitionId,
    this.valveOpening = 1,
    this.particleProgress = 0,
  });
  final String canvasId;
  final ValueChanged<HeartRegion>? onSelected;
  final String? initialSelection;
  final bool showLabels;
  final bool showConduction;
  final bool simulateFlow;
  final String? openValveId;
  final List<String> openValveIds;
  final String? valveTransitionId;
  final double valveOpening;
  final double particleProgress;

  @override
  State<InteractiveHeartView> createState() => _InteractiveHeartViewState();
}

class _InteractiveHeartViewState extends State<InteractiveHeartView> {
  static const _accent = Color(0xff58e1d5);
  String? _selected;
  late bool _labels = widget.showLabels;
  bool _flow = true;
  double _scale = 1;
  double _startScale = 1;
  Offset _pan = Offset.zero;
  Offset _startPan = Offset.zero;

  @override
  void didUpdateWidget(covariant InteractiveHeartView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSelection != widget.initialSelection) _selected = null;
  }

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_languageChanged);
  }

  @override
  void dispose() {
    appLanguage.removeListener(_languageChanged);
    super.dispose();
  }

  void _languageChanged() {
    if (mounted) setState(() {});
  }

  HeartRegion? get _region => heartRegions
      .where((e) => e.id == (_selected ?? widget.initialSelection))
      .firstOrNull;

  void _select(Offset local, Size size) {
    final center = size.center(Offset.zero);
    final modelPoint = (local - _pan - center) / _scale + center;
    final x = modelPoint.dx / size.width * 1000;
    final y = modelPoint.dy / size.height * 800;
    final region = heartRegionAt(Offset(x, y));
    if (region != null) {
      setState(() => _selected = region.id);
      widget.onSelected?.call(region);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              isEnglish
                  ? 'Anterior view · anatomical right is viewer-left'
                  : 'منظر أمامي · الجانب الأيمن تشريحيًا على يسار المشاهد',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
          IconButton(
            tooltip: tr('تصغير', 'Zoom out'),
            onPressed: () =>
                setState(() => _scale = math.max(1, _scale - .2).toDouble()),
            icon: const Icon(Icons.zoom_out, color: Colors.white70),
          ),
          IconButton(
            tooltip: tr('تكبير', 'Zoom in'),
            onPressed: () =>
                setState(() => _scale = math.min(2.5, _scale + .2).toDouble()),
            icon: const Icon(Icons.zoom_in, color: Colors.white70),
          ),
          IconButton(
            tooltip: tr('إعادة ضبط العرض', 'Reset view'),
            onPressed: () => setState(() {
              _scale = 1;
              _pan = Offset.zero;
            }),
            icon: const Icon(Icons.center_focus_strong, color: Colors.white70),
          ),
        ],
      ),
      Wrap(
        spacing: 8,
        children: [
          FilterChip(
            label: Text(tr('التسميات', 'Labels')),
            selected: _labels,
            onSelected: (v) => setState(() => _labels = v),
          ),
          FilterChip(
            label: Text(tr('اتجاه التدفق', 'Flow cues')),
            selected: _flow,
            onSelected: (v) => setState(() => _flow = v),
          ),
        ],
      ),
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: AspectRatio(
            aspectRatio: 1.25,
            child: LayoutBuilder(
              builder: (context, c) {
                final size = Size(c.maxWidth, c.maxHeight);
                return RepaintBoundary(
                  child: GestureDetector(
                    key: ValueKey(
                      widget.canvasId.isEmpty
                          ? 'interactive-heart-canvas'
                          : 'interactive-heart-canvas-${widget.canvasId}',
                    ),
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (d) {
                      _startScale = _scale;
                      _startPan = _pan;
                    },
                    onScaleUpdate: (d) => setState(() {
                      _scale = (_startScale * d.scale).clamp(1, 2.5).toDouble();
                      _pan = _startPan + d.focalPointDelta;
                    }),
                    onTapUp: (d) => _select(d.localPosition, size),
                    child: CustomPaint(
                      size: size,
                      painter: _HeartPainter(
                        selected: _selected ?? widget.initialSelection,
                        showLabels: _labels,
                        showFlow: _flow,
                        showConduction: widget.showConduction,
                        simulateFlow: widget.simulateFlow,
                        scale: _scale,
                        pan: _pan,
                        english: isEnglish,
                        openValveIds: {
                          if (widget.openValveId != null) widget.openValveId!,
                          ...widget.openValveIds,
                        },
                        valveTransitionId: widget.valveTransitionId,
                        valveOpening: widget.valveOpening,
                        particleProgress: widget.particleProgress,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      if (_region case final r?)
        Semantics(
          label: isEnglish ? '${r.en}. ${r.infoEn}' : '${r.ar}. ${r.infoAr}',
          child: Container(
            key: ValueKey(
              widget.canvasId.isEmpty
                  ? 'heart-selection-${r.id}'
                  : 'heart-selection-${widget.canvasId}-${r.id}',
            ),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xff172d36),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _accent),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isEnglish ? r.en : r.ar,
                  style: const TextStyle(
                    color: _accent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  isEnglish ? r.infoEn : r.infoAr,
                  style: const TextStyle(color: Colors.white70),
                ),
                Text(
                  isEnglish
                      ? (r.oxygenated
                            ? 'Oxygen-rich convention'
                            : 'Oxygen-poor convention')
                      : (r.oxygenated
                            ? 'تمثيل الدم الغني بالأكسجين'
                            : 'تمثيل الدم الأقل أكسجينًا'),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class _HeartPainter extends CustomPainter {
  _HeartPainter({
    required this.selected,
    required this.showLabels,
    required this.showFlow,
    required this.showConduction,
    required this.simulateFlow,
    required this.scale,
    required this.pan,
    required this.english,
    required this.openValveIds,
    required this.valveTransitionId,
    required this.valveOpening,
    required this.particleProgress,
  });
  final String? selected, valveTransitionId;
  final Set<String> openValveIds;
  final Offset pan;
  final bool showLabels, showFlow, showConduction, simulateFlow, english;
  final double scale, particleProgress, valveOpening;
  static const red = Color(0xffe96a73),
      blue = Color(0xff54a9e8),
      dark = Color(0xff304451);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(pan.dx + size.width / 2, pan.dy + size.height / 2);
    canvas.scale(scale);
    canvas.translate(-size.width / 2, -size.height / 2);
    canvas.scale(size.width / 1000, size.height / 800);
    final fill = Paint()..style = PaintingStyle.fill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    void drawStroke(Path path, Color color, double width) {
      stroke.color = color;
      stroke.strokeWidth = width;
      canvas.drawPath(path, stroke);
    }

    void vessel(Rect r, Color color, {double width = 62}) {
      final p = Path()
        ..moveTo(r.center.dx, r.top)
        ..cubicTo(
          r.left,
          r.top + 70,
          r.left,
          r.bottom - 60,
          r.center.dx,
          r.bottom,
        );
      drawStroke(p, color, width);
    }

    vessel(const Rect.fromLTWH(280, 0, 80, 220), blue);
    vessel(const Rect.fromLTWH(290, 585, 80, 210), blue);
    vessel(const Rect.fromLTWH(420, 0, 90, 260), blue);
    vessel(const Rect.fromLTWH(635, 0, 100, 250), red);
    drawStroke(
      Path()
        ..moveTo(480, 120)
        ..cubicTo(570, 30, 660, 35, 705, 70),
      blue,
      50,
    );
    drawStroke(
      Path()
        ..moveTo(620, 210)
        ..cubicTo(690, 150, 770, 170, 820, 225),
      red,
      38,
    );
    final chambers = <(String, Rect, Color)>[
      ('right_atrium', const Rect.fromLTWH(235, 200, 220, 205), blue),
      ('left_atrium', const Rect.fromLTWH(555, 205, 215, 190), red),
      ('right_ventricle', const Rect.fromLTWH(260, 395, 235, 335), blue),
      ('left_ventricle', const Rect.fromLTWH(500, 390, 260, 345), red),
    ];
    for (final (id, rect, color) in chambers) {
      final path = Path()
        ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(85)));
      final active =
          selected == id ||
          selected == 'ventricles' &&
              (id == 'right_ventricle' || id == 'left_ventricle');
      canvas.drawPath(path, fill..color = color.withValues(alpha: .23));
      drawStroke(
        path,
        active ? const Color(0xff58e1d5) : color,
        active ? 20 : 9,
      );
    }
    stroke.color = dark;
    stroke.strokeWidth = selected == 'septum' ? 25 : 16;
    canvas.drawLine(const Offset(500, 385), const Offset(500, 705), stroke);
    if (showConduction) {
      final conduction = <(String, Offset)>[
        ('sa_node', const Offset(365, 260)),
        ('av_node', const Offset(455, 370)),
        ('his', const Offset(500, 445)),
        ('right_bundle', const Offset(445, 515)),
        ('left_bundle', const Offset(555, 515)),
        ('purkinje', const Offset(500, 625)),
      ];
      final conductionPath = Path()
        ..moveTo(365, 260)
        ..lineTo(455, 370)
        ..lineTo(500, 445)
        ..lineTo(445, 515)
        ..lineTo(500, 625);
      conductionPath.moveTo(500, 445);
      conductionPath.lineTo(555, 515);
      conductionPath.lineTo(500, 625);
      stroke.color = const Color(0xffffd166);
      stroke.strokeWidth = 8;
      canvas.drawPath(conductionPath, stroke);
      for (final (id, center) in conduction) {
        final active = selected == id;
        canvas.drawCircle(
          center,
          active ? 19 : 12,
          Paint()..color = active ? Colors.white : const Color(0xffffd166),
        );
        canvas.drawCircle(
          center,
          active ? 15 : 9,
          Paint()..color = const Color(0xff665529),
        );
      }
    }
    for (final (id, center, color) in <(String, Offset, Color)>[
      ('tricuspid', const Offset(440, 405), blue),
      ('pulmonary_valve', const Offset(470, 265), blue),
      ('mitral', const Offset(555, 405), red),
      ('aortic_valve', const Offset(625, 265), red),
    ]) {
      final openAmount = openValveIds.contains(id)
          ? 1.0
          : valveTransitionId == id
          ? valveOpening.clamp(0, 1).toDouble()
          : 0.0;
      final p = Path();
      if (openAmount > .01) {
        p.moveTo(center.dx - 45, center.dy - 18);
        p.quadraticBezierTo(
          center.dx - 8 * openAmount,
          center.dy - 2,
          center.dx - 5 * openAmount,
          center.dy + 28 * openAmount,
        );
        p.moveTo(center.dx + 45, center.dy - 18);
        p.quadraticBezierTo(
          center.dx + 8 * openAmount,
          center.dy - 2,
          center.dx + 5 * openAmount,
          center.dy + 28 * openAmount,
        );
      } else {
        p.moveTo(center.dx - 48, center.dy);
        p.quadraticBezierTo(
          center.dx,
          center.dy - 42,
          center.dx + 48,
          center.dy,
        );
        p.quadraticBezierTo(
          center.dx,
          center.dy + 42,
          center.dx - 48,
          center.dy,
        );
      }
      stroke.style = PaintingStyle.stroke;
      stroke.color = selected == id ? Colors.white : Colors.white70;
      stroke.strokeWidth = selected == id ? 12 : 6;
      canvas.drawPath(p, stroke);
      if (openAmount > .7) {
        final flowPaint = Paint()..color = color;
        final particle =
            center + Offset(0, -26 + 52 * particleProgress.clamp(0, 1));
        canvas.drawCircle(particle, 13, flowPaint);
      }
    }
    if (showFlow) {
      for (final (a, b, color) in <(Offset, Offset, Color)>[
        (const Offset(345, 330), const Offset(375, 485), blue),
        (const Offset(655, 330), const Offset(640, 485), red),
        (const Offset(450, 450), const Offset(445, 210), blue),
        (const Offset(640, 450), const Offset(660, 210), red),
      ]) {
        stroke.color = color;
        stroke.strokeWidth = 9;
        canvas.drawLine(a, b, stroke);
        final angle = math.atan2(b.dy - a.dy, b.dx - a.dx);
        final tip = b;
        final back = tip - Offset(math.cos(angle), math.sin(angle)) * 22;
        final arrow = Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(
            back.dx + math.cos(angle + 1.2) * 12,
            back.dy + math.sin(angle + 1.2) * 12,
          )
          ..lineTo(
            back.dx + math.cos(angle - 1.2) * 12,
            back.dy + math.sin(angle - 1.2) * 12,
          )
          ..close();
        canvas.drawPath(arrow, fill..color = color);
      }
    }
    if (simulateFlow) {
      const route = <Offset>[
        Offset(100, 400),
        Offset(320, 80),
        Offset(340, 300),
        Offset(440, 405),
        Offset(360, 560),
        Offset(470, 265),
        Offset(680, 90),
        Offset(900, 180),
        Offset(710, 235),
        Offset(650, 300),
        Offset(555, 405),
        Offset(645, 560),
        Offset(625, 265),
        Offset(720, 50),
        Offset(900, 600),
        Offset(100, 400),
      ];
      for (var i = 0; i < 18; i++) {
        final t = (particleProgress + i / 18) % 1;
        final along = t * (route.length - 1);
        final segment = along.floor();
        final fraction = along - segment;
        final point = Offset.lerp(
          route[segment],
          route[segment + 1],
          fraction,
        )!;
        final oxygenRich = segment >= 7 && segment < 14;
        canvas.drawCircle(point, 11, Paint()..color = oxygenRich ? red : blue);
        canvas.drawCircle(
          point,
          4,
          Paint()..color = Colors.white.withValues(alpha: .85),
        );
      }
    }
    if (showLabels) {
      final labels = english
          ? <(String, Offset)>[
              ('RA', const Offset(320, 290)),
              ('RV', const Offset(350, 560)),
              ('LA', const Offset(650, 285)),
              ('LV', const Offset(650, 570)),
              ('Aorta', const Offset(770, 95)),
              ('Pulmonary trunk', const Offset(430, 90)),
            ]
          : <(String, Offset)>[
              ('أيمن', const Offset(320, 290)),
              ('أيمن', const Offset(350, 560)),
              ('أيسر', const Offset(650, 285)),
              ('أيسر', const Offset(650, 570)),
              ('الأبهر', const Offset(770, 95)),
              ('الجذع الرئوي', const Offset(430, 90)),
            ];
      for (final (label, pos) in labels) {
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 25,
              fontWeight: FontWeight.bold,
            ),
          ),
          textDirection: english ? TextDirection.ltr : TextDirection.rtl,
        )..layout(maxWidth: 180);
        tp.paint(canvas, pos);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HeartPainter old) =>
      old.selected != selected ||
      old.showLabels != showLabels ||
      old.showFlow != showFlow ||
      old.showConduction != showConduction ||
      old.simulateFlow != simulateFlow ||
      old.scale != scale ||
      old.pan != pan ||
      old.english != english ||
      old.openValveIds.length != openValveIds.length ||
      !old.openValveIds.containsAll(openValveIds) ||
      old.valveTransitionId != valveTransitionId ||
      old.valveOpening != valveOpening ||
      old.particleProgress != particleProgress;
}
