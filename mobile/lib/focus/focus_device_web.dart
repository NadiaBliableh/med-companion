import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'focus_device.dart';

FocusDevice createFocusDevice() => _WebFocusDevice();

class _WebFocusDevice implements FocusDevice {
  web.AudioContext? _audio;

  @override
  void prepare() {
    try {
      final audio = _audio ??= web.AudioContext();
      audio.resume();
    } catch (_) {}
  }

  @override
  Future<void> chime() async {
    try {
      web.window.navigator.vibrate(200.toJS);
    } catch (_) {}
    try {
      final audio = _audio ??= web.AudioContext();
      // نغمتان هادئتان تتلاشيان.
      for (final (i, hz) in [523.25, 659.25].indexed) {
        final at = audio.currentTime + i * 0.35;
        final gain = audio.createGain();
        gain.gain.setValueAtTime(0.0001, at);
        gain.gain.exponentialRampToValueAtTime(0.12, at + 0.05);
        gain.gain.exponentialRampToValueAtTime(0.0001, at + 1.1);
        gain.connect(audio.destination);
        final tone = audio.createOscillator();
        tone.frequency.value = hz;
        tone.connect(gain);
        tone.start(at);
        tone.stop(at + 1.2);
      }
    } catch (_) {}
  }
}
