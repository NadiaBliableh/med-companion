// جلسة الدخول لهذا التبويب من المتصفح فقط (I-002): إعادة تحميل الصفحة لا تُخرج الطالب/ة.
// مثل صفحة المحطة: sessionStorage، فيُمسَح مع إغلاق التبويب ولا يصل تبويبًا آخر.
// على الجوال لا شيء يُحفَظ هنا (هناك قفل البصمة وحده يحفظ الجلسة، كما كان).
import 'tab_session_native.dart' if (dart.library.js_interop) 'tab_session_web.dart' as platform;

abstract class TabSessionStore {
  String? read();
  void write(String token);
  void clear();
}

class TabSession {
  /// يُبدَّل في الاختبارات.
  static TabSessionStore store = platform.createTabSessionStore();

  static String? read() {
    try {
      final token = store.read();
      return token == null || token.isEmpty ? null : token;
    } catch (_) {
      return null;
    }
  }

  /// null = خروج: تُمسَح الجلسة المحفوظة.
  static void keep(String? token) {
    try {
      if (token == null || token.isEmpty) {
        store.clear();
      } else {
        store.write(token);
      }
    } catch (_) {}
  }
}

/// في الذاكرة: للجوال (لا يُحفَظ شيء بين تشغيلين) وللاختبارات.
class MemoryTabSessionStore implements TabSessionStore {
  MemoryTabSessionStore([this.token]);
  String? token;

  @override
  String? read() => token;

  @override
  void write(String token) => this.token = token;

  @override
  void clear() => token = null;
}
