/// قيمة رقمية داخل نص من نصوص الدرس: حدّ، مجموع مقياس، جرعة، مدة.
/// [start]/[end] موضعها في النص (للإبراز داخله)، و[chip] هل تستحق بطاقة صغيرة.
class PrepValue {
  const PrepValue(this.start, this.end, this.label, {required this.chip});
  final int start;
  final int end;
  final String label;
  final bool chip;
}

// رقم أو مدى (33 to 50، 88 إلى 92، 75/40). لا يلتصق بحرف لاتيني قبله:
// PaCO2 و CHA2DS2 و L3/L4 و B12 أسماء لا قيم.
final RegExp _number = RegExp(
    r'(?<![A-Za-z0-9.,/])\d+(?:\.\d+)?(?:(?:\s*(?:to|إلى|–)\s*|/)\d+(?:\.\d+)?)?');

// الوحدات، الأطول أولًا.
const List<String> _latinUnits = [
  'litres per minute', 'breaths per minute', 'per minute', 'per hour',
  'cells/mm³', 'neutrophils/mm³', '× 10⁹/L', 'mmHg', 'kPa', 'm/s', 'cm²', 'cm', 'mm',
  'mg', 'g/L', 'g', 'minutes', 'minute', 'hours', 'hour', 'days', 'day', 'weeks', 'week',
  'months', 'month', 'years', 'inches', 'beats', 'seconds', 'degrees', //
];
const List<String> _arabicUnits = [
  'لتراً في الدقيقة', 'لترات في الدقيقة', 'نفساً في الدقيقة', 'في الدقيقة', 'في الساعة',
  'خلية/ملم³', 'عدلة/ملم³', '× 10⁹/ل', 'ملم زئبق', 'كيلوباسكال', 'م/ث', 'سم²', 'سم', 'ملم',
  'ملغ', 'غ/ل', 'غرام', 'دقيقة', 'دقائق', 'ساعات', 'ساعة', 'يوماً', 'أيام', 'أسابيع', 'أشهر',
  'شهراً', 'سنة', 'إنشاً', 'نبضات', 'ثانية', 'درجة', //
];

final RegExp _unit = RegExp('^(?:%|\\s?%|\\s(?:'
    '(?:${_latinUnits.map(RegExp.escape).join('|')})(?![A-Za-z])'
    '|(?:${_arabicUnits.map(RegExp.escape).join('|')})(?![\\u0621-\\u0652])'
    '))');

final RegExp _attached = RegExp(r'^(?:-?[A-Za-z]|[⁰¹²³⁴-⁹])');

/// يستخرج القيم الرقمية من [text] بترتيب ورودها.
List<PrepValue> prepValues(String text) {
  final out = <PrepValue>[];
  for (final m in _number.allMatches(text)) {
    // «× 10⁹» جزء من وحدة القيمة التي قبله
    if (m.start >= 2 && text.substring(m.start - 2, m.start) == '× ') continue;
    final rest = text.substring(m.end);
    final unit = _unit.firstMatch(rest);
    if (unit == null && _attached.hasMatch(rest)) continue; // 12-lead، 24-hour
    final end = m.end + (unit?.end ?? 0);
    final number = m.group(0)!;
    final isRange = number.contains(RegExp(r'[^0-9.]'));
    final digits = number.replaceAll(RegExp(r'[^0-9]'), '').length;
    out.add(PrepValue(
      m.start,
      end,
      text.substring(m.start, end),
      chip: unit != null || isRange || number.contains('.') || digits >= 2,
    ));
  }
  return out;
}
