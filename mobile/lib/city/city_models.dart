// حالة «مدينتي» كما يرسلها الخادم (GET /students/me/journey)، بلا واجهة ولا شبكة.
// القواعد (متى يُفتح شيء، وأين يوضع) على الخادم وفي الصفحة فقط، لا هنا.
import '../focus/focus_models.dart' show CityName;
import '../l10n/app_language.dart';

/// عناصر مدينة واحدة: {item, x, z, r}.
typedef CityLayout = List<Map<String, Object>>;

/// أرقام JavaScript قد تصل double: تُحوَّل إلى int كما يطلبها الخادم. الناقص يُترك.
CityLayout parseCityLayout(Object? raw) => [
      for (final e in raw is List ? raw : const [])
        if (e is Map && e['item'] is String && e['x'] is num && e['z'] is num && e['r'] is num)
          {
            'item': e['item'] as String,
            for (final k in const ['x', 'z', 'r']) k: (e[k] as num).toInt(),
          },
    ];

Map<String, CityLayout> parseCityLayouts(Object? raw) => {
      if (raw is Map)
        for (final e in raw.entries)
          if (e.key is String) e.key as String: parseCityLayout(e.value),
    };

/// المدينة أو العنصر التالي، وكم بقي له.
class CityNext {
  const CityNext(this.name, this.secondsLeft);
  final CityName name;
  final int secondsLeft;

  static CityNext? fromJson(Object? j) {
    final name = CityName.listFrom([j]).firstOrNull;
    final left = j is Map ? j['seconds_left'] : null;
    return name == null || left is! num ? null : CityNext(name, left.toInt());
  }
}

class CityState {
  CityState._(this._raw, this.cities);

  final Map<String, dynamic> _raw; // ردّ الخادم كما هو (يُحفَظ على الجهاز)
  final Map<String, CityLayout> cities; // آخر تخطيط يعرفه الخادم

  /// null إن كان الرد ناقصًا.
  static CityState? fromJson(Object? j) {
    if (j is! Map || j['total_study_seconds'] is! num || j['hours'] is! num) return null;
    final current = j['current_city'];
    if (current is! Map || current['id'] is! String || CityName.listFrom([current]).isEmpty) return null;
    return CityState._(Map<String, dynamic>.from(j), parseCityLayouts(j['cities']));
  }

  Map<String, dynamic> toJson() => {..._raw, 'cities': cities};

  int get totalSeconds => (_raw['total_study_seconds'] as num).toInt();
  num get hours => _raw['hours'] as num; // مقرّبة للأسفل على الخادم
  String get currentId => (_raw['current_city'] as Map)['id'] as String;
  CityNext? get nextCity => CityNext.fromJson(_raw['next_city']);
  CityNext? get nextItem => CityNext.fromJson(_raw['next_item']);

  List<String> get openIds => [
        for (final id in _raw['open_cities'] is List ? _raw['open_cities'] as List : const [])
          if (id is String) id,
      ];

  /// اسم مدينة مفتوحة، أو null (الاسم من الخادم فقط).
  CityName? nameOf(String id) {
    final names = _raw['open_city_names'];
    for (final e in [if (names is List) ...names, _raw['current_city']]) {
      if (e is Map && e['id'] == id) return CityName.listFrom([e]).firstOrNull;
    }
    return null;
  }

  CityName get currentName => nameOf(currentId)!;

  /// من آخر مدينة فُتحت إلى التالية، 0–1. طول المدينة من الرد نفسه: المدينة رقم n+1
  /// تُفتح عند n × الطول = المجموع + الباقي.
  double get progress {
    final next = nextCity;
    if (next == null) return 1;
    final n = openIds.length;
    final length = n == 0 ? 0.0 : (totalSeconds + next.secondsLeft) / n;
    return length <= 0 ? 0 : (1 - next.secondsLeft / length).clamp(0.0, 1.0);
  }
}

/// المدة بعد «بعد» / "in": «10 ساعات»، «ساعتين»، «25 دقيقة». ساعة فأكثر: لعُشر ساعة
/// للأعلى، كما تكتبها الصفحة.
String cityTimeLeft(int seconds) {
  String ar(num n, String one, String two, String few, String many) => switch (n) {
        1 => one,
        2 => two,
        >= 3 && <= 10 => '$n $few',
        _ => '$n $many',
      };
  if (seconds < 3600) {
    final m = (seconds / 60).ceil().clamp(1, 60);
    if (m < 60) {
      return tr(ar(m, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة'), m == 1 ? '1 minute' : '$m minutes');
    }
  }
  final tenths = (seconds / 360).ceil();
  final num h = tenths % 10 == 0 ? tenths ~/ 10 : tenths / 10;
  return tr(ar(h, 'ساعة', 'ساعتين', 'ساعات', 'ساعة'), h == 1 ? '1 hour' : '$h hours');
}
