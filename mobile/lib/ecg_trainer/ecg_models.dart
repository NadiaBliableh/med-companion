import '../l10n/app_language.dart';
import 'ecg_calipers.dart';

/// نص بلغتين من ملفات المحتوى: {"ar": "...", "en": "..."}.
class EcgText {
  const EcgText(this.ar, this.en);
  final String ar;
  final String en;

  factory EcgText.fromJson(Object? j) {
    if (j is String) return EcgText(j, j);
    final m = (j as Map?) ?? const {};
    final ar = (m['ar'] ?? '') as String;
    final en = (m['en'] ?? '') as String;
    return EcgText(ar.isEmpty ? en : ar, en.isEmpty ? ar : en);
  }

  String get text => tr(ar, en);
}

/// النظم الأربعة في التمارين. [code] هو نفس القيمة في exercises.json.
enum EcgRhythm {
  norm('NORM', 'طبيعي (Sinus)', 'Normal (Sinus)'),
  sbrad('SBRAD', 'بطء (Sinus brady)', 'Slow (Sinus brady)'),
  stach('STACH', 'تسارع (Sinus tachy)', 'Fast (Sinus tachy)'),
  afib('AFIB', 'رجفان أذيني (AF)', 'Atrial fibrillation (AF)');

  const EcgRhythm(this.code, this.ar, this.en);
  final String code;
  final String ar;
  final String en;

  String get label => tr(ar, en);

  static EcgRhythm fromCode(Object? code) => EcgRhythm.values.firstWhere(
        (r) => r.code == code,
        orElse: () => throw FormatException('unknown rhythm "$code"'),
      );
}

/// تمرين واحد من assets/ecg_trainer/exercises.json (يكتبه export_exercises.py).
class EcgExercise {
  EcgExercise({
    required this.id,
    required this.ecgId,
    required this.rhythm,
    required this.hrTrue,
    required this.hrImage,
    required this.rrCv,
    required this.reason,
    required this.source,
    required this.strip,
    required this.stages,
    this.stageCaptions = const {},
    this.imageAspects = const {},
    this.rPeaksS = const [],
    this.paper = const EcgPaper(),
  });

  final String id;
  final int ecgId;
  final EcgRhythm rhythm;
  final double hrTrue; // من الإشارة الأصلية
  final double hrImage; // ما قرأه النظام من الصورة
  final double rrCv;
  final EcgText reason;
  final String source;
  final String strip; // اسم الملف داخل مجلد التمرين
  final List<String> stages;

  /// شرح خاص بهذا التمرين لمرحلة (مثل أعداد البكسلات في cleaned_diff)، يتقدّم على guide.json.
  final Map<String, EcgText> stageCaptions;

  /// عرض ÷ ارتفاع كل صورة، حتى تأخذ الصورة مكانها الصحيح قبل أن تُفك.
  final Map<String, double> imageAspects;

  /// قمم R كما وجدها النظام (ثوانٍ من paper.t0Px)، لزر «قارن مع النظام».
  final List<double> rPeaksS;

  /// هندسة الشريط: بكسل/mm و25 mm/s و10 mm/mV وموضع t = 0.
  final EcgPaper paper;

  static const String root = 'assets/ecg_trainer';
  static const double fallbackAspect = 4.0;

  String asset(String file) => '$root/$id/$file';
  String get stripAsset => asset(strip);

  double aspect(String file) => imageAspects[file] ?? fallbackAspect;

  /// شرح المرحلة: الخاص بالتمرين أولًا، ثم العام من guide.json.
  EcgText? caption(String file, EcgGuide guide) => stageCaptions[file] ?? guide.stage(file)?.caption;

  factory EcgExercise.fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    if (id is! String || id.isEmpty) throw const FormatException('exercise without id');
    return EcgExercise(
      id: id,
      ecgId: (j['ecg_id'] as num).toInt(),
      rhythm: EcgRhythm.fromCode(j['rhythm']),
      hrTrue: (j['hr_true'] as num).toDouble(),
      hrImage: (j['hr_image'] as num).toDouble(),
      rrCv: (j['rr_cv'] as num).toDouble(),
      reason: EcgText((j['reason_ar'] ?? '') as String, (j['reason_en'] ?? '') as String),
      source: (j['source'] ?? '') as String,
      strip: (j['strip'] ?? 'strip.webp') as String,
      stages: ((j['stages'] as List?) ?? const []).cast<String>(),
      stageCaptions: {
        for (final e in ((j['stage_captions'] as Map?) ?? const {}).entries)
          e.key as String: EcgText.fromJson(e.value),
      },
      rPeaksS: [for (final p in (j['r_peaks_s'] as List?) ?? const []) (p as num).toDouble()],
      paper: EcgPaper.fromJson(j['strip_geometry']),
      imageAspects: {
        for (final e in ((j['image_sizes'] as Map?) ?? const {}).entries)
          if (e.value is List &&
              (e.value as List).length == 2 &&
              ((e.value as List)[1] as num) > 0)
            e.key as String: ((e.value as List)[0] as num) / ((e.value as List)[1] as num),
      },
    );
  }

  static List<EcgExercise> listFromJson(Object? j) {
    final list = j as List;
    final out = [for (final e in list) EcgExercise.fromJson((e as Map).cast<String, dynamic>())];
    final ids = <String>{};
    for (final e in out) {
      if (!ids.add(e.id)) throw FormatException('repeated exercise id "${e.id}"');
    }
    return out;
  }
}

/// مرحلة من مراحل قراءة النظام للصورة (صورة + عنوان + شرح سطر أو سطرين).
class EcgStage {
  EcgStage({required this.file, required this.title, required this.caption});
  final String file;
  final EcgText title;
  final EcgText caption;

  factory EcgStage.fromJson(Map<String, dynamic> j) => EcgStage(
        file: j['file'] as String,
        title: EcgText.fromJson(j['title']),
        caption: EcgText.fromJson(j['caption']),
      );
}

/// نصوص المسطرة في guide.json (needs_review).
class EcgCaliperGuide {
  const EcgCaliperGuide({
    this.help = const EcgText('', ''),
    this.together = const EcgText('', ''),
    this.compare = const EcgText('', ''),
  });
  final EcgText help; // ما هي وكيف تُستعمل
  final EcgText together; // التحريك معًا: فحص الانتظام
  final EcgText compare; // ما هي علامات النظام

  factory EcgCaliperGuide.fromJson(Object? j) {
    final m = (j as Map?) ?? const {};
    return EcgCaliperGuide(
      help: EcgText.fromJson(m['help']),
      together: EcgText.fromJson(m['together']),
      compare: EcgText.fromJson(m['compare']),
    );
  }
}

/// assets/ecg_trainer/guide.json: التلميح وشرح المراحل والمصادر.
class EcgGuide {
  EcgGuide({
    required this.stripInfo,
    required this.hrHint,
    required this.hrToleranceBpm,
    required this.stages,
    required this.sources,
    this.calipers = const EcgCaliperGuide(),
  });
  final EcgText stripInfo;
  final EcgText hrHint;
  final double hrToleranceBpm;
  final List<EcgStage> stages;
  final List<String> sources;
  final EcgCaliperGuide calipers;

  EcgStage? stage(String file) {
    for (final s in stages) {
      if (s.file == file) return s;
    }
    return null;
  }

  factory EcgGuide.fromJson(Map<String, dynamic> j) => EcgGuide(
        stripInfo: EcgText.fromJson(j['strip_info']),
        hrHint: EcgText.fromJson(j['hr_hint']),
        hrToleranceBpm: ((j['hr_tolerance_bpm'] ?? 10) as num).toDouble(),
        stages: [
          for (final s in (j['stages'] as List? ?? const []))
            EcgStage.fromJson((s as Map).cast<String, dynamic>())
        ],
        sources: ((j['sources'] as List?) ?? const []).cast<String>(),
        calipers: EcgCaliperGuide.fromJson(j['calipers']),
      );
}
