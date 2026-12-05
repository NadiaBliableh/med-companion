// ---------------------------------------------------------------------------
// Heart Explorer — DATA ONLY (kept separate from the viewer code so Nadia can
// later replace this file with a fetch to the backend; the shape mirrors the
// Core Anatomy content served by GET /learning/lessons/{id}).
//
// `nodes` are the EXACT node names inside heart-natural.glb that represent each
// chamber wall (verified by inspecting the GLB). A chamber may map to several
// node names; the viewer supports arrays. Valves and papillary muscles are NOT
// chambers and are intentionally excluded.
//
// Educational text is summarised in our own words from the cited sources
// (not copied). It has NOT been medically reviewed — do not show
// "Medically reviewed" / "Doctor approved".
// ---------------------------------------------------------------------------

export const SOURCES = {
  nhlbi: {
    title: "NIH / NHLBI — What the Heart Looks Like",
    url: "https://www.nhlbi.nih.gov/health/heart/anatomy",
  },
  seer: {
    title: "NCI / SEER — Structure of the Heart",
    url: "https://www.training.seer.cancer.gov/anatomy/cardiovascular/heart/structure.html",
  },
  statpearls: {
    title: "StatPearls — Anatomy, Thorax, Heart",
    url: "https://www.ncbi.nlm.nih.gov/books/NBK470256/",
  },
};

export const chambers = [
  {
    key: "right_atrium",
    name: "Right Atrium",
    abbr: "RA",
    nodes: ["Right atrium"],
    description:
      "The right atrium receives oxygen-poor blood returning from the body " +
      "through the superior and inferior venae cavae, and from the heart " +
      "muscle through the coronary sinus. Blood then passes through the " +
      "tricuspid valve into the right ventricle.",
    receivesFrom: "Superior & inferior venae cavae, and the coronary sinus",
    sendsTo: "Right ventricle (through the tricuspid valve)",
    keyPoint:
      "The right atrium receives returning blood; it does not pump directly " +
      "to the lungs.",
    sources: [SOURCES.seer, SOURCES.nhlbi, SOURCES.statpearls],
  },
  {
    key: "right_ventricle",
    name: "Right Ventricle",
    abbr: "RV",
    nodes: ["Right ventricle"],
    description:
      "The right ventricle receives blood from the right atrium and pumps it " +
      "through the pulmonary valve into the pulmonary trunk, which carries it " +
      "to the lungs to pick up oxygen.",
    receivesFrom: "Right atrium",
    sendsTo: "Lungs (through the pulmonary valve → pulmonary trunk)",
    keyPoint: "The right ventricle supplies the pulmonary circulation.",
    sources: [SOURCES.seer, SOURCES.nhlbi, SOURCES.statpearls],
  },
  {
    key: "left_atrium",
    name: "Left Atrium",
    abbr: "LA",
    nodes: ["Left atrium"],
    description:
      "The left atrium receives oxygen-rich blood returning from the lungs " +
      "through the pulmonary veins. Blood then passes through the mitral " +
      "valve into the left ventricle.",
    receivesFrom: "Pulmonary veins",
    sendsTo: "Left ventricle (through the mitral valve)",
    keyPoint: "Pulmonary veins carry oxygen-rich blood toward the heart.",
    sources: [SOURCES.seer, SOURCES.nhlbi, SOURCES.statpearls],
  },
  {
    key: "left_ventricle",
    name: "Left Ventricle",
    abbr: "LV",
    nodes: ["Left ventricle"],
    description:
      "The left ventricle receives blood from the left atrium and pumps it " +
      "through the aortic valve into the aorta for the systemic circulation. " +
      "Its wall is the most muscular because it generates the higher pressure " +
      "needed to supply the body.",
    receivesFrom: "Left atrium",
    sendsTo: "Body / systemic circulation (through the aortic valve → aorta)",
    keyPoint: "The left ventricle supplies the systemic circulation.",
    sources: [SOURCES.seer, SOURCES.nhlbi, SOURCES.statpearls],
  },
];

// 3D model attribution — separate from the educational sources above.
// NOTE: the GLB carries no embedded license/author metadata (only a Blender
// glTF exporter tag). The anatomical naming strongly matches the open-source
// Z-Anatomy project (CC BY-SA 4.0). Confirm the exact origin/license before
// any public release; fields marked "unconfirmed" are not verified from the
// file itself.
export const modelCredits = {
  file: "heart-natural.glb",
  likelySource: "Z-Anatomy (open-source anatomy atlas)",
  likelySourceUrl: "https://www.z-anatomy.com/",
  license: "CC BY-SA 4.0 (unconfirmed — not embedded in the file)",
  modifications:
    "The file is named “heart-natural”, indicating natural-color " +
    "materials were applied; the exact recoloring vs. the original could not " +
    "be verified from the binary.",
  missing:
    "Author name, original download URL, and an explicit license file are " +
    "not present alongside the model and should be added before release.",
};
