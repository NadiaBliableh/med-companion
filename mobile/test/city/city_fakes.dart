import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/city/city_bridge.dart';
import 'package:mobile/city/city_surface.dart';
import 'package:mobile/profile/profile_api.dart';

/// JPEG حقيقي 16×9 بترميز base64.
const String tinyJpeg =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABsSFBcUERsXFhceHBsgKEIrKCUlKFE6PTBCYFVlZF9VXVtqeJmBanGQc1tdhbWGkJ6jq62rZ4C8ybqmx5moq6T/2wBDARweHigjKE4rK06kbl1upKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKT/wAARCAAJABADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwAooorkOc//2Q==';

const Map<String, List<String>> _names = {
  'nablus': ['نابلس', 'Nablus'],
  'jenin': ['جنين', 'Jenin'],
  'tulkarm': ['طولكرم', 'Tulkarm'],
};

Map<String, Object> _named(String id) => {'id': id, 'name_ar': _names[id]![0], 'name_en': _names[id]![1]};

Map<String, Object> placed(String item, int x, int z, [int r = 0]) => {'item': item, 'x': x, 'z': z, 'r': r};

/// خادم وهمي: حساب لكل توكن، ونفس شكل ردود /students/me/journey.
class FakeCityServer {
  bool online = true;
  int postStatus = 200; // 422 = رفض، 500 = خطأ مؤقت
  bool stateFails = false;
  int? getStatus; // بدل 200
  final Map<String, int> accounts = {'t': 1, 'other': 2};
  final Map<int, int> seconds = {1: 0, 2: 0};
  final Map<int, Map<String, List<Object?>>> saved = {};
  final List<http.Request> requests = [];
  Future<void>? hold; // يؤخّر ردّ الحفظ

  List<http.Request> get posts => requests.where((r) => r.method == 'POST' && r.url.path.contains('/cities/')).toList();
  List<Object?> itemsOf(http.Request r) => (jsonDecode(r.body) as Map)['items'] as List;

  Map<String, Object?> state(int account) {
    final total = seconds[account]!;
    final n = (1 + total ~/ 144000).clamp(1, 3);
    final open = _names.keys.take(n).toList();
    return {
      'total_study_seconds': total,
      'hours': total / 3600,
      'current_city': _named(open.last),
      'open_cities': open,
      'open_city_names': [for (final id in open) _named(id)],
      'next_city': n == 3 ? null : {..._named(_names.keys.elementAt(n)), 'seconds_left': n * 144000 - total},
      'next_item': n == 3
          ? null
          : {'id': 'bench', 'name_ar': 'مقعد', 'name_en': 'Bench', 'seconds_left': 3600 - total % 3600},
      'cities': {for (final id in _names.keys) id: saved[account]?[id] ?? <Object?>[]},
    };
  }

  http.Response _json(Object body, [int status = 200, String? code]) => http.Response(jsonEncode(body), status,
      headers: {'content-type': 'application/json; charset=utf-8', 'x-error-code': ?code});

  Future<http.Response> _handle(http.Request req) async {
    requests.add(req);
    if (!online) throw http.ClientException('offline');
    final account = accounts[req.headers['Authorization']?.replaceFirst('Bearer ', '')];
    if (account == null) return _json({'detail': 'no'}, 401);
    final path = req.url.path;
    if (path == '/students/me') return _json({'id': account});
    if (path == '/students/me/journey') {
      return stateFails ? _json({'detail': 'x'}, 500) : _json(state(account), getStatus ?? 200);
    }
    if (path.startsWith('/students/me/journey/cities/')) {
      final status = postStatus;
      if (hold != null) await hold;
      if (status == 422) return _json({'detail': 'locked'}, 422, 'journey_locked_item');
      if (status != 200) return _json({'detail': 'x'}, status);
      (saved[account] ??= {})[path.split('/').last] = itemsOf(req);
      return _json({'city': path.split('/').last});
    }
    return _json({'detail': 'missing'}, 404);
  }

  ProfileApi api(String? Function() token, {VoidCallback? onCleared}) => ProfileApi(
        baseUrl: 'http://test.invalid',
        readToken: () async => token(),
        clearToken: () async => onCleared?.call(),
        client: MockClient(_handle),
      );
}

/// صفحة وهمية: تسجّل ما يصلها، والاختبار يرسل باسمها.
class FakeCitySurface implements CitySurface {
  FakeCitySurface(this._onMessage, this.onLoadError);
  final ValueChanged<CityMessage> _onMessage;
  final VoidCallback onLoadError;

  final List<Map<String, String>> loads = [];
  final List<(String, Map<String, Object?>)> sent = [];
  bool interactive = false;
  bool disposed = false;
  bool answersSnapshot = true;
  String snapshotCity = 'nablus';

  List<Map<String, Object?>> get states => [for (final (type, p) in sent) if (type == 'state.set') p];

  void post(String type, [Map<String, Object?> payload = const {}]) => _onMessage(CityMessage(type, payload));
  void layout(String city, List<Map<String, Object>> items) => post('layout.changed', {'city': city, 'items': items});

  @override
  void load(Map<String, String> query) => loads.add(query);
  @override
  void send(String type, Map<String, Object?> payload) {
    sent.add((type, payload));
    if (type == 'snapshot.get' && answersSnapshot) {
      post(citySnapshotType, {'city': snapshotCity, 'items': 1, 'image': 'data:image/jpeg;base64,$tinyJpeg'});
    }
  }

  @override
  void setInteractive(bool on) => interactive = on;
  @override
  Widget build() => const SizedBox.expand();
  @override
  void dispose() => disposed = true;
}
