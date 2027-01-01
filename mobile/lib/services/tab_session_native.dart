import 'tab_session.dart';

/// الجوال: لا جلسة تبويب. ما يُكتب لا يُقرأ بعد إغلاق التطبيق.
TabSessionStore createTabSessionStore() => _NoTabSession();

class _NoTabSession implements TabSessionStore {
  @override
  String? read() => null;

  @override
  void write(String token) {}

  @override
  void clear() {}
}
