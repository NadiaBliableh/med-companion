/// Node names verified in `web/heart_explorer/heart-natural.glb` (glTF JSON).
/// Keep this catalog aligned with the embedded viewer's `STRUCTURE_NODES` map.
class HeartStructureCatalog {
  HeartStructureCatalog._();

  static const Map<String, List<String>> glbNodeNames = {
    'right_atrium': ['Right atrium'],
    'right_ventricle': ['Right ventricle'],
    'left_atrium': ['Left atrium'],
    'left_ventricle': ['Left ventricle'],
    'tricuspid': [
      'Inferior leaflet of right atrioventricular valve',
      'Septal leaflet of right atrioventricular valve',
    ],
    'pulmonary_valve': [
      'Anterior semilunar leaflet of pulmonary valve',
      'Left semilunar leaflet of pulmonary valve',
      'Right semilunar leaflet of pulmonary valve',
    ],
    'mitral': ['Posterior leaflet of left atrioventricular valve'],
    'aortic_valve': [
      'Left coronary leaflet',
      'Non-coronary leaflet',
      'Right coronary leaflet',
    ],
    'pulmonary_arteries': ['Pulmonary trunk', 'Bifurcation of pulmonary trunk'],
    'pulmonary_veins': [
      'Left inferior pulmonary vein',
      'Left superior pulmonary vein',
      'Right inferior pulmonary vein',
      'Right superior pulmonary vein',
    ],
    'venae_cavae': ['Superior vena cava'],
    'aorta': ['Ascending aorta', 'Aortic arch', 'Thoracic aorta'],
    'coronary_sinus': ['Coronary sinus'],
    // Coronary arteries: the viewer maps these only after a lesson sends
    // `coronary: true` (CORONARY_NODES in the page), so other lessons are unchanged.
    'left_coronary_artery': ['Left coronary artery'],
    'anterior_interventricular_artery': [
      'Anterior interventricular artery',
      'Septal branches of anterior interventricular artery',
    ],
    'circumflex_artery': ['Circumflex artery of heart'],
    'right_coronary_artery': [
      'Right coronary artery',
      'Right inferolateral branch of right coronary artery',
    ],
  };

  static const Set<String> schematicOnly = {
    'body',
    'lungs',
    'inferior_vena_cava',
    'sa_node',
    'av_node',
    'his',
    'right_bundle',
    'left_bundle',
    'purkinje',
    'atria',
    'ventricles',
  };

  static bool supports(String id) => glbNodeNames.containsKey(id);
}
