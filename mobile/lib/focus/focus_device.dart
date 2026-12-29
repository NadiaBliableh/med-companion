import 'focus_device_native.dart' if (dart.library.js_interop) 'focus_device_web.dart' as platform;

/// التنبيه الناعم عند بلوغ الهدف أو انتهاء الاستراحة. بلا أي حزمة جديدة: قناة صغيرة في
/// MainActivity.kt و AppDelegate.swift، وعلى الويب Web Audio.
/// «أفضل جهد»: غياب الدعم لا يؤثر على الجلسة.
abstract class FocusDevice {
  /// يُستدعى من ضغطة زر (المتصفح يسمح بالصوت بعد تفاعل فقط).
  void prepare();
  Future<void> chime(); // صوت + اهتزاز
}

FocusDevice defaultFocusDevice() => platform.createFocusDevice();
