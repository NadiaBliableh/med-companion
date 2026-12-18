/// Deterministic postnatal circulation pathway and oxygenation transitions.
enum OxygenationState { oxygenPoor, oxygenRich }

enum CirculationCircuit { full, pulmonary, systemic }

class CirculationNode {
  const CirculationNode(this.id, this.en, this.ar, this.oxygenation);
  final String id;
  final String en;
  final String ar;
  final OxygenationState oxygenation;
}

const circulationPath = <CirculationNode>[
  CirculationNode(
    'body',
    'Body tissues',
    'أنسجة الجسم',
    OxygenationState.oxygenPoor,
  ),
  CirculationNode(
    'venae_cavae',
    'Venae cavae',
    'الوريدان الأجوفان',
    OxygenationState.oxygenPoor,
  ),
  CirculationNode(
    'right_atrium',
    'Right atrium',
    'الأذين الأيمن',
    OxygenationState.oxygenPoor,
  ),
  CirculationNode(
    'tricuspid',
    'Tricuspid valve',
    'الصمام ثلاثي الشرفات',
    OxygenationState.oxygenPoor,
  ),
  CirculationNode(
    'right_ventricle',
    'Right ventricle',
    'البطين الأيمن',
    OxygenationState.oxygenPoor,
  ),
  CirculationNode(
    'pulmonary_valve',
    'Pulmonary valve',
    'الصمام الرئوي',
    OxygenationState.oxygenPoor,
  ),
  CirculationNode(
    'pulmonary_arteries',
    'Pulmonary arteries',
    'الشرايين الرئوية',
    OxygenationState.oxygenPoor,
  ),
  CirculationNode('lungs', 'Lungs', 'الرئتان', OxygenationState.oxygenRich),
  CirculationNode(
    'pulmonary_veins',
    'Pulmonary veins',
    'الأوردة الرئوية',
    OxygenationState.oxygenRich,
  ),
  CirculationNode(
    'left_atrium',
    'Left atrium',
    'الأذين الأيسر',
    OxygenationState.oxygenRich,
  ),
  CirculationNode(
    'mitral',
    'Mitral valve',
    'الصمام التاجي',
    OxygenationState.oxygenRich,
  ),
  CirculationNode(
    'left_ventricle',
    'Left ventricle',
    'البطين الأيسر',
    OxygenationState.oxygenRich,
  ),
  CirculationNode(
    'aortic_valve',
    'Aortic valve',
    'الصمام الأبهري',
    OxygenationState.oxygenRich,
  ),
  CirculationNode('aorta', 'Aorta', 'الأبهر', OxygenationState.oxygenRich),
];

class CirculationModel {
  /// Circuit boundaries follow ventricular outflow to the receiving atrium.
  static List<CirculationNode> route(CirculationCircuit circuit) =>
      switch (circuit) {
        CirculationCircuit.full => [...circulationPath, circulationPath.first],
        CirculationCircuit.pulmonary => circulationPath.sublist(4, 10),
        CirculationCircuit.systemic => [
          ...circulationPath.sublist(11),
          ...circulationPath.take(3),
        ],
      };

  static OxygenationState arrivingAt(CirculationNode node) =>
      node.id == 'body' || node.id == 'lungs'
      ? circulationPath[previousIndex(nodeIds.indexOf(node.id))].oxygenation
      : node.oxygenation;

  static int? firstMistake(CirculationCircuit circuit, List<String> answer) {
    final expected = route(circuit);
    for (var i = 0; i < expected.length || i < answer.length; i++) {
      if (i >= expected.length ||
          i >= answer.length ||
          expected[i].id != answer[i]) {
        return i;
      }
    }
    return null;
  }

  static List<String> get nodeIds => circulationPath.map((n) => n.id).toList();
  static List<(String, String)> get edges => [
    for (var i = 0; i < circulationPath.length - 1; i++)
      (circulationPath[i].id, circulationPath[i + 1].id),
    ('aorta', 'body'),
  ];

  static CirculationNode nodeAt(int index) =>
      circulationPath[index % circulationPath.length];
  static int nextIndex(int index) => (index + 1) % circulationPath.length;
  static int previousIndex(int index) =>
      (index - 1 + circulationPath.length) % circulationPath.length;

  static String? firstIncorrectTransition(List<String> answer) {
    final sharedLength = answer.length < nodeIds.length
        ? answer.length
        : nodeIds.length;
    for (var i = 0; i < sharedLength; i++) {
      if (answer[i] != nodeIds[i]) {
        return 'Expected ${nodeIds[i]} at position ${i + 1}, received ${answer[i]}';
      }
    }
    if (answer.length < nodeIds.length) {
      return 'Missing ${nodeIds[answer.length]}';
    }
    if (answer.length > nodeIds.length) {
      return 'Unexpected extra step ${answer[nodeIds.length]}';
    }
    return null;
  }
}
