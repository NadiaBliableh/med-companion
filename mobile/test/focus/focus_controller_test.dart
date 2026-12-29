// حساب الجلسة من الأوقات المحفوظة: إيقاف، هدف، استراحة، خلفية، إعادة تشغيل، حد 3 ساعات،
// والطابور. لا واجهة.
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_models.dart';
import 'package:mobile/focus/focus_store.dart';

import 'focus_fakes.dart';

void main() {
  late FakeFocusServer server;
  late MemoryFocusStore store;
  late FakeDevice device;
  late DateTime now;
  var ids = 0;

  // متحكّم جديد على نفس التخزين = إعادة تشغيل التطبيق.
  Future<FocusController> open() async {
    final c = FocusController(
        send: server.send, store: store, device: device, clock: () => now, newId: () => 'id-${ids++}');
    await c.ready;
    await pumpEventQueue();
    return c;
  }

  void pass(Duration d) => now = now.add(d);

  setUp(() {
    server = FakeFocusServer();
    store = MemoryFocusStore();
    device = FakeDevice();
    now = DateTime.utc(2026, 12, 28, 10);
  });

  test('counts up; pause and resume: only the running time counts, without any tick', () async {
    final c = await open();
    await c.start();
    expect(c.seconds.value, 0);
    pass(const Duration(minutes: 10));
    c.pause();
    expect(c.seconds.value, 600);
    pass(const Duration(minutes: 30));
    c.resume();
    pass(const Duration(minutes: 5));
    c.end();
    await pumpEventQueue();
    expect(server.stored.single, {
      'client_id': c.result!.id,
      'kind': 'in_app',
      'active_seconds': 15 * 60,
      'started_at': '2026-12-28T10:00:00.000Z',
      'ended_at': '2026-12-28T10:45:00.000Z',
    });
    expect((c.result!.status, c.result!.totalSeconds), (FocusSaveStatus.saved, 900));
    expect(c.stored.value, 1);
  });

  test('a second start does nothing while a session runs', () async {
    final c = await open();
    await c.start();
    final id = c.active!.id;
    pass(const Duration(minutes: 3));
    await c.start();
    expect((c.active!.id, c.active!.activeSeconds(now)), (id, 180));
  });

  test('ended while paused: the end is the last moment of study', () async {
    final c = await open();
    await c.start();
    pass(const Duration(minutes: 10));
    c.pause();
    pass(const Duration(hours: 2));
    c.end();
    await pumpEventQueue();
    expect(server.stored.single['ended_at'], '2026-12-28T10:10:00.000Z');
  });

  test('under one minute is not saved and says so; one minute is', () async {
    final c = await open();
    await c.start();
    pass(const Duration(seconds: 59));
    c.end();
    await pumpEventQueue();
    expect(c.result!.status, FocusSaveStatus.tooShort);
    expect((server.calls, c.pendingCount), (0, 0));
    await c.start();
    pass(const Duration(seconds: 60));
    c.end();
    await pumpEventQueue();
    expect(server.stored.single['active_seconds'], 60);
  });

  group('goal', () {
    test('reached: one sound, a short message, and the timer keeps counting', () async {
      final c = await open();
      await c.start();
      c.setGoal(25);
      pass(const Duration(minutes: 25));
      c.tick();
      c.tick();
      expect((device.chimes, c.notice), (1, FocusNotice.goalReached));
      expect(c.active!.running, isTrue);
      pass(FocusController.noticeLength);
      c.tick();
      expect(c.notice, isNull);
      pass(const Duration(minutes: 20));
      c.tick();
      expect(device.chimes, 1);
      c.end();
      await pumpEventQueue();
      expect(server.stored.single['planned_seconds'], 1500);
      expect(server.stored.single['active_seconds'], 45 * 60 + 8);
    });

    test('changed on the way: a higher one rings again, one already passed does not', () async {
      final c = await open();
      await c.start();
      c.setGoal(25);
      pass(const Duration(minutes: 25));
      c.tick();
      c.setGoal(50);
      pass(const Duration(minutes: 25));
      c.tick();
      expect(device.chimes, 2);
      c.setGoal(25);
      c.tick();
      expect((device.chimes, c.notice), (2, null));
      c.setGoal(null);
      c.end();
      await pumpEventQueue();
      expect(server.stored.single.containsKey('planned_seconds'), isFalse);
    });

    test('no sound when it is turned off, and the choice is remembered', () async {
      final c = await open();
      c.setAlerts(false);
      await c.start();
      c.setGoal(25);
      pass(const Duration(minutes: 25));
      c.tick();
      expect((device.chimes, c.notice), (0, FocusNotice.goalReached));
      expect((await open()).alerts, isFalse);
    });

    test('reached in the background: the message on return, no late sound', () async {
      final c = await open();
      await c.start();
      c.setGoal(25);
      pass(const Duration(minutes: 40));
      c.cameBack();
      expect((device.chimes, c.notice, c.seconds.value), (0, FocusNotice.goalReached, 40 * 60));
    });
  });

  group('break', () {
    test('counts down, is not study time, and only the student resumes', () async {
      final c = await open();
      await c.start();
      pass(const Duration(minutes: 10));
      c.startBreak();
      expect((c.onBreak, c.seconds.value), (true, 300));
      pass(const Duration(minutes: 5));
      c.tick();
      expect((c.onBreak, c.notice, device.chimes), (false, FocusNotice.breakOver, 1));
      expect(c.seconds.value, 600);
      pass(const Duration(hours: 1));
      c.tick();
      expect(c.active!.running, isFalse);
      c.resume();
      pass(const Duration(minutes: 1));
      expect(c.active!.activeSeconds(now), 660);
    });

    test('resume cuts it short; a restart in the middle keeps it', () async {
      final c = await open();
      await c.start();
      pass(const Duration(minutes: 10));
      c.startBreak();
      await pumpEventQueue();
      pass(const Duration(minutes: 2));
      final again = await open();
      expect((again.onBreak, again.seconds.value), (true, 180));
      again.resume();
      expect((again.onBreak, again.active!.running, again.seconds.value), (false, true, 600));
    });
  });

  group('background and restart', () {
    test('a long time in the background counts, with no question', () async {
      final c = await open();
      await c.start();
      pass(const Duration(minutes: 70));
      c.cameBack();
      expect((c.active!.running, c.seconds.value), (true, 70 * 60));
    });

    test('killed and opened again: same session, still counting', () async {
      final first = await open();
      await first.start();
      final id = first.active!.id;
      pass(const Duration(minutes: 12));
      final again = await open();
      expect((again.active!.id, again.active!.running, again.seconds.value), (id, true, 12 * 60));
    });

    test('paused stays paused, with its goal', () async {
      final c = await open();
      await c.start();
      c.setGoal(40);
      pass(const Duration(minutes: 2));
      c.pause();
      await pumpEventQueue();
      pass(const Duration(days: 1));
      final again = await open();
      expect((again.active!.running, again.seconds.value, again.active!.goalMinutes), (false, 120, 40));
    });

    test('damaged storage starts clean', () {
      final s = FocusState.fromJson({'active': {'id': 3}, 'queue': 'x'});
      expect((s.active, s.queue.length, s.alerts), (null, 0, true));
    });
  });

  group('three hours', () {
    test('stops in the open app and saves all of them', () async {
      final c = await open();
      await c.start();
      pass(const Duration(hours: 1));
      c.pause();
      pass(const Duration(hours: 4)); // الإيقاف لا يُحتسب
      c.resume();
      pass(const Duration(hours: 2) - const Duration(seconds: 1));
      c.tick();
      expect(c.phase, FocusPhase.session);
      pass(const Duration(seconds: 1));
      c.tick();
      await pumpEventQueue();
      expect((c.phase, c.result!.limitReached, device.chimes), (FocusPhase.done, true, 1));
      expect(server.stored.single['active_seconds'], 3 * 3600);
    });

    test('forgotten overnight with the app closed: three hours, no late sound', () async {
      await (await open()).start();
      await pumpEventQueue();
      pass(const Duration(hours: 9));
      final again = await open();
      expect((again.phase, again.result!.limitReached, device.chimes), (FocusPhase.done, true, 0));
      expect(server.stored.single['active_seconds'], 3 * 3600);
      expect(server.stored.single['ended_at'], '2026-12-28T13:00:00.000Z');
    });

    test('a pause pressed late still ends it', () async {
      final c = await open();
      await c.start();
      pass(const Duration(hours: 5));
      c.pause();
      expect(c.result!.activeSeconds, 3 * 3600);
    });
  });

  test('device clock moved back during a session: never more study time than elapsed time', () async {
    final c = await open();
    await c.start();
    pass(const Duration(minutes: 10));
    c.pause();
    now = now.subtract(const Duration(hours: 1));
    c.resume();
    pass(const Duration(minutes: 2));
    c.end();
    await pumpEventQueue();
    final s = server.stored.single;
    final elapsed = DateTime.parse(s['ended_at'] as String).difference(DateTime.parse(s['started_at'] as String));
    expect(s['active_seconds'], 12 * 60);
    expect(elapsed.inSeconds, greaterThanOrEqualTo(12 * 60));
  });

  group('sending', () {
    Future<void> session(FocusController c, {int minutes = 5}) async {
      await c.start();
      pass(Duration(minutes: minutes));
      c.end();
      await pumpEventQueue();
      pass(const Duration(minutes: 1));
    }

    test('offline: queued on the device, sent once later with the same id', () async {
      server.online = false;
      final c = await open();
      await session(c);
      expect(c.result!.status, FocusSaveStatus.queued);
      await session(c);
      expect(c.pendingCount, 2);

      server.online = true;
      final again = await open(); // تشغيل جديد يرسل الطابور وحده
      expect(again.pendingCount, 0);
      expect(server.stored, hasLength(2));
      await again.flush();
      expect(server.stored, hasLength(2));
    });

    test('a lost answer is not saved twice', () async {
      final c = await open();
      server.online = false;
      await session(c);
      final body = (await store.load()).queue.single;
      server.online = true;
      await server.send(body); // وصل الخادم والرد ضاع
      await c.flush();
      expect(server.stored, hasLength(1));
      expect(c.result!.status, FocusSaveStatus.saved);
    });

    test('an overlap is refused for good, with the reason', () async {
      final c = await open();
      server.stored.add({
        'client_id': 'other-device',
        'started_at': '2026-12-28T09:50:00.000Z',
        'ended_at': '2026-12-28T10:20:00.000Z',
        'active_seconds': 1800,
      });
      await session(c);
      expect((c.result!.status, c.result!.refusal, c.pendingCount), (FocusSaveStatus.refused, 'overlaps', 0));
      expect(c.stored.value, 0);
    });

    test('server errors, an older server and a fast device clock are retried', () async {
      final c = await open();
      for (final reply in const [
        FocusReply(500),
        FocusReply(503),
        FocusReply(429),
        FocusReply(404),
        FocusReply(422, code: 'focus_future'),
      ]) {
        server.forced = reply;
        await session(c);
        expect(c.result!.status, FocusSaveStatus.queued, reason: '${reply.status}');
      }
      server.forced = null;
      await c.flush();
      expect((c.pendingCount, server.stored.length), (0, 5));
    });

    test('new items and cities by name; signing out clears the device', () async {
      server.extra = {
        'new_items': [
          {'id': 'bench', 'name_ar': 'مقعد', 'name_en': 'Bench'}
        ],
        'new_cities': [
          {'id': 'jenin', 'name_ar': 'جنين', 'name_en': 'Jenin'}
        ],
      };
      final c = await open();
      await session(c);
      expect(c.result!.newItems.single.en, 'Bench');
      expect(c.result!.newCities.single.ar, 'جنين');
      server.online = false;
      await session(c);
      await c.clearForSignOut();
      expect((await open()).pendingCount, 0);
    });
  });

  test('labels', () {
    expect([for (final s in [0, 59, 1500, 3900]) clockLabel(s)], ['00:00', '00:59', '25:00', '1:05:00']);
    expect(minutesLabel(1), '1 minute');
  });
}
