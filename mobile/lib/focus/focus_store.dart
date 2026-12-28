// كل ما يحفظه التركيز على الجهاز، في مفتاح واحد من التخزين الآمن (مثل تقدّم المدرّبات):
// الجلسة غير المنتهية، طابور الجلسات التي لم تصل الخادم، آخر اختيار، وصوت النهاية.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'focus_models.dart';

class FocusState {
  FocusState({this.active, List<Map<String, dynamic>>? queue, this.last = const FocusChoice(), this.alerts = true})
      : queue = queue ?? [];

  FocusSession? active;
  final List<Map<String, dynamic>> queue; // أجسام الطلبات كما تُرسل
  FocusChoice last;
  bool alerts;

  Map<String, dynamic> toJson() => {
        'v': 1,
        if (active != null) 'active': active!.toJson(),
        'queue': queue,
        'last': last.toJson(),
        'alerts': alerts,
      };

  factory FocusState.fromJson(Map<String, dynamic> j) => FocusState(
        active: FocusSession.fromJson(j['active']),
        queue: [
          for (final e in j['queue'] is List ? j['queue'] as List : const [])
            if (e is Map && e['client_id'] is String) Map<String, dynamic>.from(e),
        ],
        last: FocusChoice.fromJson(j['last']),
        alerts: j['alerts'] != false,
      );
}

abstract class FocusStore {
  Future<FocusState> load();
  Future<void> save(FocusState state);
}

class MemoryFocusStore implements FocusStore {
  String? _json;

  @override
  Future<FocusState> load() async =>
      _json == null ? FocusState() : FocusState.fromJson(jsonDecode(_json!) as Map<String, dynamic>);

  @override
  Future<void> save(FocusState state) async => _json = jsonEncode(state.toJson());
}

class SecureFocusStore implements FocusStore {
  SecureFocusStore({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  static const key = 'mc_focus_v1';
  static const _timeout = Duration(seconds: 2); // منصّة بلا دعم: لا نعلّق شيئًا

  final FlutterSecureStorage _storage;

  @override
  Future<FocusState> load() async {
    try {
      final raw = await _storage.read(key: key).timeout(_timeout);
      if (raw != null) return FocusState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
    return FocusState();
  }

  @override
  Future<void> save(FocusState state) async {
    try {
      await _storage.write(key: key, value: jsonEncode(state.toJson())).timeout(_timeout);
    } catch (_) {}
  }
}
