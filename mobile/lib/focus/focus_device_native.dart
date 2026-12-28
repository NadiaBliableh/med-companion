import 'package:flutter/services.dart';

import 'focus_device.dart';

FocusDevice createFocusDevice() => _NativeFocusDevice();

class _NativeFocusDevice implements FocusDevice {
  static const _channel = MethodChannel('med_companion/focus');

  Future<void> _call(String method, [Object? argument]) async {
    try {
      await _channel.invokeMethod<void>(method, argument);
    } on MissingPluginException {
      // سطح المكتب والاختبارات: لا قناة.
    } on PlatformException {
      // لا صوت أو لا نافذة الآن: الجلسة أهم.
    }
  }

  @override
  void prepare() {}

  @override
  Future<void> keepScreenOn(bool on) => _call('keepScreenOn', on);

  @override
  Future<void> chime() async {
    await HapticFeedback.vibrate();
    await _call('chime');
  }
}
