import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/profile/profile_overview.dart';
import 'package:mobile/services/activity_reporter.dart';

/// خادم وهمي: يحفظ الأحداث بـclient_event_id (مثل UNIQUE في الجدول)، ويمكن قطعه.
class FakeServer {
  bool online = true;
  int? forcedStatus; // مثل 429 أو 500 أو 422
  final Map<String, Map<String, dynamic>> stored = {};
  int calls = 0;

  Future<int> send(Map<String, dynamic> body) async {
    calls++;
    if (!online) throw Exception('offline');
    if (forcedStatus != null) return forcedStatus!;
    final id = body['client_event_id'] as String;
    if (stored.containsKey(id)) return 200; // تكرار = بلا تغيير
    stored[id] = Map.of(body);
    return 201;
  }
}

void main() {
  late FakeServer server;
  late MemoryActivityQueueStore store;
  var now = DateTime.utc(2026, 12, 20, 10);

  ActivityReporter reporter() => ActivityReporter(
        send: server.send,
        store: store,
        clock: () => now,
      );

  setUp(() {
    server = FakeServer();
    store = MemoryActivityQueueStore();
    now = DateTime.utc(2026, 12, 20, 10);
  });

  test('online: sent at once with a UUID v4 and UTC occurred_at, nothing queued', () async {
    final r = reporter();
    expect(await r.report(ActivityKind.ecgExercise, 'ptbxl-00003'), isTrue);
    expect(server.stored, hasLength(1));
    final e = server.stored.values.single;
    expect(e['kind'], 'ecg_exercise');
    expect(e['ref'], 'ptbxl-00003');
    expect(
        RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
            .hasMatch(e['client_event_id'] as String),
        isTrue);
    expect(e['occurred_at'], '2026-12-20T10:00:00.000Z');
    expect(await r.pendingCount(), 0);
  });

  test('offline: queued, then retried on next start with the same client_event_id', () async {
    server.online = false;
    final first = reporter();
    expect(await first.report(ActivityKind.abgCase, 'L2-77'), isFalse);
    expect(await first.pendingCount(), 1);
    final queuedId = (await store.load()).single['client_event_id'];

    // تشغيل جديد للتطبيق (نفس التخزين)، والاتصال عاد.
    server.online = true;
    now = now.add(const Duration(hours: 3));
    final second = reporter();
    expect(await second.flush(), 0);
    expect(server.stored.keys, [queuedId]);
    // وقت النشاط الأصلي، لا وقت الإعادة.
    expect(server.stored[queuedId]!['occurred_at'], '2026-12-20T10:00:00.000Z');
    expect(await second.pendingCount(), 0);
  });

  test('retry after a lost response is a no-op on the server (idempotent)', () async {
    final r = reporter();
    server.online = false;
    await r.report(ActivityKind.oscePrepLesson, 'im.cvs.chest-pain');
    final event = (await store.load()).single;
    // الطلب وصل الخادم فعلًا لكن الرد ضاع: الخادم عنده الحدث.
    server.online = true;
    await server.send(event);
    await r.flush();
    expect(server.stored, hasLength(1));
    expect(await r.pendingCount(), 0);
  });

  test('429 and 5xx stay queued; 422 is dropped', () async {
    final r = reporter();
    server.forcedStatus = 429;
    await r.report(ActivityKind.ecgExercise, 'a');
    server.forcedStatus = 500;
    await r.report(ActivityKind.ecgExercise, 'b');
    expect(await r.pendingCount(), 2);

    server.forcedStatus = 422;
    expect(await r.flush(), 0);
    expect(await r.pendingCount(), 0);
  });

  test('events older than 47 h are dropped, not sent to a wrong day', () async {
    server.online = false;
    final r = reporter();
    await r.report(ActivityKind.ecgExercise, 'old');
    server.online = true;
    now = now.add(const Duration(hours: 48));
    final callsBefore = server.calls;
    expect(await reporter().flush(), 0);
    expect(server.calls, callsBefore);
    expect(server.stored, isEmpty);
  });

  test('same activity twice the same day is sent once; next day again', () async {
    final r = reporter();
    await r.report(ActivityKind.oscePrepActivity, 'im.cvs.chest-pain:viva');
    await r.report(ActivityKind.oscePrepActivity, 'im.cvs.chest-pain:viva');
    expect(server.stored, hasLength(1));
    now = now.add(const Duration(days: 1));
    await r.report(ActivityKind.oscePrepActivity, 'im.cvs.chest-pain:viva');
    expect(server.stored, hasLength(2));
  });

  test('queue is capped and concurrent flushes share one run', () async {
    server.online = false;
    final r = reporter();
    for (var i = 0; i < ActivityReporter.maxQueued + 5; i++) {
      await r.report(ActivityKind.ecgExercise, 'e$i');
    }
    expect(await r.pendingCount(), ActivityReporter.maxQueued);
    expect((await store.load()).first['ref'], 'e5'); // الأقدم حُذف

    server.online = true;
    final calls = server.calls;
    final results = await Future.wait([r.flush(), r.flush()]);
    expect(results, [0, 0]);
    expect(server.calls - calls, ActivityReporter.maxQueued); // لا إرسال مضاعف
    expect(server.stored, hasLength(ActivityReporter.maxQueued));
  });

  test('clearPending (logout) empties the queue', () async {
    server.online = false;
    final r = reporter();
    await r.report(ActivityKind.ecgExercise, 'x');
    await r.clearPending();
    expect(await r.pendingCount(), 0);
  });

  test('record() without a configured instance is a silent no-op', () {
    ActivityReporter.instance = null;
    ActivityReporter.record(ActivityKind.ecgExercise, 'x');
  });

  test('DayActivity.studied from the server, with a fallback for older servers', () {
    expect(DayActivity.fromJson({'date': '2026-12-20', 'study_seconds': 0, 'studied': true}).studied,
        isTrue);
    expect(DayActivity.fromJson({'date': '2026-12-20', 'study_seconds': 120}).studied, isTrue);
    expect(DayActivity.fromJson({'date': '2026-12-20', 'study_seconds': 0}).studied, isFalse);
  });
}
