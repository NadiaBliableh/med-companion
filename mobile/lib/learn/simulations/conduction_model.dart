class ConductionEvent {
  const ConductionEvent(this.id, this.en, this.ar, this.timeMs, this.ecgRegion);
  final String id;
  final String en;
  final String ar;
  final int timeMs;
  final String ecgRegion;
}

// needs_review: conduction_timing_ms (see simulations/number_review.dart)
const conductionEvents = <ConductionEvent>[
  ConductionEvent('sa_node', 'SA node', 'العقدة الجيبية الأذينية', 0, 'P'),
  ConductionEvent('atria', 'Atrial activation', 'تنشيط الأذينين', 35, 'P'),
  ConductionEvent(
    'av_node',
    'AV node delay',
    'تأخر العقدة الأذينية البطينية',
    110,
    'PR',
  ),
  ConductionEvent('his', 'Bundle of His', 'حزمة هِس', 145, 'QRS'),
  ConductionEvent(
    'right_bundle',
    'Right bundle branch',
    'فرع الحزمة الأيمن',
    160,
    'QRS',
  ),
  ConductionEvent(
    'left_bundle',
    'Left bundle branch',
    'فرع الحزمة الأيسر',
    160,
    'QRS',
  ),
  ConductionEvent('purkinje', 'Purkinje fibers', 'ألياف بوركنجي', 185, 'QRS'),
  ConductionEvent(
    'ventricles',
    'Ventricular activation',
    'تنشيط البطينين',
    210,
    'QRS',
  ),
];

const conductionEdges = <(String, String)>[
  ('sa_node', 'atria'),
  ('atria', 'av_node'),
  ('av_node', 'his'),
  ('his', 'right_bundle'),
  ('his', 'left_bundle'),
  ('right_bundle', 'purkinje'),
  ('left_bundle', 'purkinje'),
  ('purkinje', 'ventricles'),
];

class ConductionController {
  int _index = 0;
  int get index => _index;
  ConductionEvent get current => conductionEvents[_index];
  bool get isComplete => _index == conductionEvents.length - 1;
  ConductionEvent next() {
    _index = (_index + 1).clamp(0, conductionEvents.length - 1).toInt();
    return current;
  }

  ConductionEvent previous() {
    _index = (_index - 1).clamp(0, conductionEvents.length - 1).toInt();
    return current;
  }

  ConductionEvent reset() {
    _index = 0;
    return current;
  }

  ConductionEvent select(int index) {
    _index = index.clamp(0, conductionEvents.length - 1).toInt();
    return current;
  }
}

// needs_review: schematic_ecg_shape (see simulations/number_review.dart)
const schematicEcg = <(double, double)>[
  (0, 0),
  (.12, 0),
  (.16, .08),
  (.2, 0),
  (.25, 0),
  (.28, -.55),
  (.3, 1),
  (.32, -0.25),
  (.37, 0),
  (.48, 0),
  (.52, .22),
  (.57, .3),
  (.62, .22),
  (.68, 0),
  (1, 0),
];
