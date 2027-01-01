import 'package:web/web.dart' as web;

import 'tab_session.dart';

TabSessionStore createTabSessionStore() => _WebTabSession();

/// sessionStorage: لهذا التبويب فقط، ويُمسَح مع إغلاقه.
class _WebTabSession implements TabSessionStore {
  static const _key = 'mc_app_session_v1';

  @override
  String? read() => web.window.sessionStorage.getItem(_key);

  @override
  void write(String token) => web.window.sessionStorage.setItem(_key, token);

  @override
  void clear() => web.window.sessionStorage.removeItem(_key);
}
