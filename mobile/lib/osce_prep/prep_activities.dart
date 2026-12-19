// منطق الأنشطة التفاعلية في OSCE Prep (Dart خالص، بلا واجهة):
// «أسئلة الممتحن» بعدّاد، «اكتشاف الخطأ»، و«رتّب الخطوات».
// الواجهة في prep_activity_widgets.dart تعرض هذه الحالة فقط.

/// تقسيم قائمة إلى شاشات متوازنة، كل شاشة لا تزيد على [max] بندًا
/// (8 بنود بحد 5 ⇒ 4 + 4، لا 5 + 3).
List<List<T>> prepChunks<T>(List<T> items, int max) {
  if (items.isEmpty) return const [];
  final pages = (items.length / max).ceil();
  final base = items.length ~/ pages;
  var extra = items.length % pages;
  final out = <List<T>>[];
  var at = 0;
  for (var p = 0; p < pages; p++) {
    final size = base + (extra > 0 ? 1 : 0);
    if (extra > 0) extra--;
    out.add(items.sublist(at, at + size));
    at += size;
  }
  return out;
}

// ── أسئلة الممتحن ────────────────────────────────────────────────────────────

/// تقييم المتعلّم لنفسه بعد كشف الإجابة.
enum VivaRating {
  knew('knew'),
  unsure('unsure'),
  missed('missed');

  const VivaRating(this.code);
  final String code;
}

enum VivaPhase { ready, running, finished }

/// جلسة «أسئلة الممتحن»: أسئلة سريعة بعدّاد تنازلي. الإجابة مخفية حتى «كشف الإجابة»،
/// ثم تقييم ذاتي ينقل للسؤال التالي. تنتهي بآخر سؤال أو بانتهاء الوقت.
class VivaSession {
  VivaSession({required List<String> questionIds, this.totalSeconds = 150})
      : questionIds = List.unmodifiable(questionIds),
        remainingSeconds = totalSeconds;

  final List<String> questionIds;
  final int totalSeconds;

  VivaPhase phase = VivaPhase.ready;
  int remainingSeconds;
  int index = 0;
  bool revealed = false;
  final Map<String, VivaRating> ratings = {};

  String? get currentId =>
      phase == VivaPhase.running && index < questionIds.length ? questionIds[index] : null;

  bool get timeUp => phase == VivaPhase.finished && remainingSeconds == 0;
  int get answered => ratings.length;
  int count(VivaRating r) => ratings.values.where((v) => v == r).length;

  /// الأسئلة التي قيّمها المتعلّم بـ«لم أعرفها»: تُحفظ في قائمة «للمراجعة لاحقًا».
  List<String> get missedIds =>
      [for (final id in questionIds) if (ratings[id] == VivaRating.missed) id];

  /// الأسئلة التي عُرفت: تُشطب من قائمة المراجعة إن كانت فيها.
  List<String> get knewIds =>
      [for (final id in questionIds) if (ratings[id] == VivaRating.knew) id];

  /// أسئلة لم يصلها المتعلّم قبل انتهاء الوقت.
  List<String> get unreachedIds =>
      [for (final id in questionIds) if (!ratings.containsKey(id)) id];

  /// العدّاد بصيغة 2:30.
  String get clock {
    final m = remainingSeconds ~/ 60;
    final s = remainingSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  void start() {
    if (questionIds.isEmpty) {
      phase = VivaPhase.finished;
      return;
    }
    phase = VivaPhase.running;
    remainingSeconds = totalSeconds;
    index = 0;
    revealed = false;
    ratings.clear();
  }

  /// ثانية واحدة من العدّاد. عند الصفر تنتهي الجلسة.
  void tick() {
    if (phase != VivaPhase.running) return;
    if (remainingSeconds > 0) remainingSeconds--;
    if (remainingSeconds == 0) phase = VivaPhase.finished;
  }

  void reveal() {
    if (phase == VivaPhase.running) revealed = true;
  }

  /// التقييم متاح بعد كشف الإجابة فقط، وينقل للسؤال التالي.
  void rate(VivaRating rating) {
    final id = currentId;
    if (id == null || !revealed) return;
    ratings[id] = rating;
    revealed = false;
    index++;
    if (index >= questionIds.length) phase = VivaPhase.finished;
  }
}

// ── اكتشاف الخطأ ─────────────────────────────────────────────────────────────

/// حكم على جملة بعد «تحقق».
enum SpotVerdict {
  found, // خطأ واختير
  missed, // خطأ ولم يُختر
  falseAlarm, // سليمة واختيرت
  fine, // سليمة ولم تُختر
}

/// جلسة «اكتشاف الخطأ»: المتعلّم يختار الجمل التي يراها خطأ ثم يتحقق.
class SpotSession {
  SpotSession({required Map<String, bool> segments}) : _mistake = Map.unmodifiable(segments);

  /// id الجملة -> هل هي خطأ.
  final Map<String, bool> _mistake;
  final Set<String> selected = {};
  bool checked = false;

  int get mistakeCount => _mistake.values.where((m) => m).length;

  void toggle(String id) {
    if (checked || !_mistake.containsKey(id)) return;
    if (!selected.remove(id)) selected.add(id);
  }

  void check() => checked = true;

  void reset() {
    selected.clear();
    checked = false;
  }

  SpotVerdict verdict(String id) {
    final mistake = _mistake[id] ?? false;
    final picked = selected.contains(id);
    if (mistake) return picked ? SpotVerdict.found : SpotVerdict.missed;
    return picked ? SpotVerdict.falseAlarm : SpotVerdict.fine;
  }

  int _count(SpotVerdict v) => _mistake.keys.where((id) => verdict(id) == v).length;
  int get found => _count(SpotVerdict.found);
  int get missed => _count(SpotVerdict.missed);
  int get falseAlarms => _count(SpotVerdict.falseAlarm);

  /// النتيجة: الأخطاء المكتشفة ناقص الاختيارات الخاطئة، ولا تنزل عن صفر.
  int get score {
    final s = found - falseAlarms;
    return s < 0 ? 0 : s;
  }

  bool get perfect => checked && found == mistakeCount && falseAlarms == 0;
}

// ── رتّب الخطوات ─────────────────────────────────────────────────────────────

/// جلسة «رتّب الخطوات»: الخطوات مخلوطة، والمتعلّم يسحبها إلى ترتيبها الصحيح.
/// التصحيح فوري: [inPlace] لكل موضع بعد كل حركة.
class OrderSession {
  OrderSession({required List<String> correct, int seed = 1})
      : correct = List.unmodifiable(correct),
        current = _shuffled(correct, seed);

  final List<String> correct;
  final List<String> current;
  int moves = 0;

  // خلط ثابت لكل درس (LCG بسيط يعمل كما هو على الويب)، ولا يبدأ محلولًا أبدًا.
  static List<String> _shuffled(List<String> correct, int seed) {
    final list = List<String>.of(correct);
    if (list.length < 2) return list;
    var state = (seed & 0x7fffffff) | 1;
    int next(int n) {
      state = (state * 1103515245 + 12345) & 0x7fffffff;
      return (state >> 8) % n;
    }

    for (var i = list.length - 1; i > 0; i--) {
      final j = next(i + 1);
      final t = list[i];
      list[i] = list[j];
      list[j] = t;
    }
    var same = true;
    for (var i = 0; i < list.length; i++) {
      if (list[i] != correct[i]) same = false;
    }
    if (same) list.add(list.removeAt(0));
    return list;
  }

  /// بذرة ثابتة من نص (id الدرس): نفس الخلط في كل مرة وعلى كل منصّة.
  static int seedOf(String text) {
    var h = 7;
    for (final c in text.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return h;
  }

  bool inPlace(int i) => current[i] == correct[i];
  int get inPlaceCount => [for (var i = 0; i < current.length; i++) if (inPlace(i)) i].length;
  bool get solved => inPlaceCount == current.length;

  /// نقل خطوة من موضعها [from] إلى موضعها النهائي [to] (بمعنى onReorderItem).
  void move(int from, int to) {
    if (solved) return;
    if (from < 0 || from >= current.length) return;
    final target = to.clamp(0, current.length - 1);
    if (target == from) return;
    current.insert(target, current.removeAt(from));
    moves++;
  }

  /// نقل بمعنى onReorder القديم: [to] محسوب قبل حذف الخطوة من موضعها.
  void reorder(int from, int to) => move(from, to > from ? to - 1 : to);

  /// نقل خطوة موضعًا واحدًا للأعلى أو للأسفل (أزرار الأسهم).
  void nudge(int from, int delta) {
    final target = from + delta;
    if (solved || from < 0 || from >= current.length) return;
    if (target < 0 || target >= current.length) return;
    current.insert(target, current.removeAt(from));
    moves++;
  }
}
