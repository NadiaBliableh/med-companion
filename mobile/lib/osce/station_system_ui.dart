import 'package:flutter/services.dart';

/// اتجاه الشاشة وأشرطة النظام أثناء فتح المحطة داخل التطبيق.
///
/// الدخول: أفقي فقط + immersive (إخفاء شريط الحالة وأزرار التنقّل).
/// الخروج: يرجّع إعدادات التطبيق العادية. التطبيق لا يضبط اتجاهًا ولا أشرطة في
/// أي مكان آخر، فالعادي = كل الاتجاهات ([] = افتراضي النظام) + الشريطان ظاهران.
/// الخروج بلا دخول، أو مرتين، لا يفعل شيئًا (dispose بعد pop مثلًا).
class StationSystemUi {
  StationSystemUi({
    this.appOrientations = const <DeviceOrientation>[],
    this.appOverlays = SystemUiOverlay.values,
  });

  /// ما يرجع إليه التطبيق بعد الخروج.
  final List<DeviceOrientation> appOrientations;
  final List<SystemUiOverlay> appOverlays;

  static const List<DeviceOrientation> stationOrientations = [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];

  bool _active = false;
  bool get active => _active;

  Future<void> enter() async {
    if (_active) return;
    _active = true;
    await SystemChrome.setPreferredOrientations(stationOrientations);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  Future<void> exit() async {
    if (!_active) return;
    _active = false;
    await SystemChrome.setPreferredOrientations(appOrientations);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: appOverlays);
  }
}
