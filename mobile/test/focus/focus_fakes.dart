import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_device.dart';

class FakeDevice implements FocusDevice {
  int chimes = 0;
  bool screenOn = false;

  @override
  void prepare() {}
  @override
  Future<void> keepScreenOn(bool on) async => screenOn = on;
  @override
  Future<void> chime() async => chimes++;
}

/// خادم وهمي بنفس قواعد الخادم: UNIQUE على client_id، ورفض التداخل.
class FakeFocusServer {
  bool online = true;
  FocusReply? forced;
  int calls = 0;
  final List<Map<String, dynamic>> stored = [];
  Map<String, dynamic> extra = {};

  int get total => stored.fold(0, (sum, s) => sum + (s['active_seconds'] as int));

  Future<FocusReply> send(Map<String, dynamic> body) async {
    calls++;
    if (!online) throw Exception('offline');
    if (forced != null) return forced!;
    DateTime at(Map<String, dynamic> s, String k) => DateTime.parse(s[k] as String);
    if (!stored.any((s) => s['client_id'] == body['client_id'])) {
      final overlap = stored.any((s) =>
          at(s, 'started_at').isBefore(at(body, 'ended_at')) && at(s, 'ended_at').isAfter(at(body, 'started_at')));
      if (overlap) return const FocusReply(409, code: 'focus_overlap', body: {'detail': 'overlaps'});
      stored.add(Map.of(body));
    }
    return FocusReply(201, body: {'total_study_seconds': total, ...extra});
  }
}
