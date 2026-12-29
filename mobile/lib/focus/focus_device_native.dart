import 'package:flutter/services.dart';

import 'focus_device.dart';

FocusDevice createFocusDevice() => _NativeFocusDevice();

class _NativeFocusDevice implements FocusDevice {
  static const _channel = MethodChannel('med_companion/focus');

  @override
  void prepare() {}

  @override
  Future<void> chime() async {
    await HapticFeedback.vibrate();
    try {
      await _channel.invokeMethod<void>('chime');
    } on MissingPluginException {
      // سطح المكتب والاختبارات: لا قناة.
    } on PlatformException {
      // لا صوت الآن: الجلسة أهم.
    }
  }
}
