import 'focus_device_native.dart' if (dart.library.js_interop) 'focus_device_web.dart' as platform;

/// إبقاء الشاشة مضاءة، والتنبيه الناعم عند النهاية. بلا أي حزمة جديدة: قناة صغيرة في
/// MainActivity.kt و AppDelegate.swift، وعلى الويب Screen Wake Lock وWeb Audio.
/// كلها «أفضل جهد»: غياب الدعم لا يؤثر على الجلسة.
abstract class FocusDevice {
  /// يُستدعى من ضغطة زر البدء (المتصفح يسمح بالصوت بعد تفاعل فقط).
  void prepare();
  Future<void> keepScreenOn(bool on);
  Future<void> chime(); // صوت + اهتزاز
}

FocusDevice defaultFocusDevice() => platform.createFocusDevice();
