package com.example.mobile

import android.media.RingtoneManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// local_auth (قفل التطبيق بالبصمة) يعرض BiometricPrompt، وهذا يحتاج FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    // جلسة التركيز (lib/focus/focus_device_native.dart): صوت الإشعار الافتراضي عند بلوغ
    // الهدف. بلا أذونات ولا حزمة جديدة.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "med_companion/focus")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "chime" -> {
                        val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                        RingtoneManager.getRingtone(applicationContext, sound)?.play()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
