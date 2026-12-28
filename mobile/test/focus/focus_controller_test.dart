// حساب الجلسة من الأوقات المحفوظة: إيقاف، إضافة، خلفية، إعادة تشغيل، والطابور. لا واجهة.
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
  const inApp = FocusChoice(activity: FocusActivity.plan, minutes: 25);
  const outside = FocusChoice(activity: FocusActivity.outside, minutes: 25);

  setUp(() {
    server = FakeFocusServer();
    store = MemoryFocusStore();
    device = FakeDevice();
    now = DateTime.utc(2026, 12, 28, 10);
  });

  test('pause and resume: only the running time counts, without any tick', () async {
    final c = await open();
    await c.start(outside);
    expect(device.screenOn, isTrue);
    pass(const Duration(minutes: 10));
    c.pause();
    expect(device.screenOn, isFalse);
    pass(const Duration(minutes: 30));
    c.resume();
    pass(const Duration(minutes: 5));
    c.end();
    await pumpEventQueue();
    final s = server.stored.single;
    expect(s['active_seconds'], 15 * 60);
    expect(s['started_at'], '2026-12-28T10:00:00.000Z');
    expect(s['ended_at'], '2026-12-28T10:45:00.000Z');
    expect((s['kind'], s['activity'], s['planned_seconds']), ('outside', 'outside', 1500));
    expect(c.result!.status, FocusSaveStatus.saved);
    expect(c.result!.totalSeconds, 900);
  });

  test('ended while paused: the end is the last moment of study', () async {
    final c = await open();
    await c.start(outside);
    pass(const Duration(minutes: 10));
    c.pause();
    pass(const Duration(hours: 2));
    c.end();
    await pumpEventQueue();
    expect(server.stored.single['ended_at'], '2026-12-28T10:10:00.000Z');
  });

  test('+5 minutes, and never over three hours in total', () async {
    final c = await open();
    await c.start(outside);
    c.addFive();
    pass(const Duration(minutes: 28));
    c.tick();
    expect(c.phase, FocusPhase.session);
    pass(const Duration(minutes: 2));
    c.tick();
    await pumpEventQueue();
    expect(server.stored.single['planned_seconds'], 1800);
    expect(server.stored.single['active_seconds'], 1800);

    c.close();
    await c.start(const FocusChoice(activity: FocusActivity.outside, minutes: 175));
    c.addFive();
    expect(c.active!.canExtend, isFalse);
    c.addFive();
    expect(c.active!.plannedSeconds, 180 * 60);
  });

  test('the end rings once; not when turned off', () async {
    final c = await open();
    await c.start(outside);
    pass(const Duration(minutes: 25));
    c.tick();
    c.tick();
    expect(device.chimes, 1);
    c.close();
    c.setAlerts(false);
    await c.start(outside);
    pass(const Duration(minutes: 25));
    c.tick();
    expect(device.chimes, 1);
    expect((await open()).alerts, isFalse);
  });

  test('ended early keeps the minutes; under one minute is not saved and says so', () async {
    final c = await open();
    await c.start(inApp);
    pass(const Duration(seconds: 59));
    c.end();
    await pumpEventQueue();
    expect(c.result!.status, FocusSaveStatus.tooShort);
    expect((server.calls, c.pendingCount), (0, 0));
    await c.start(inApp);
    pass(const Duration(seconds: 60));
    c.end();
    await pumpEventQueue();
    expect(server.stored.single['active_seconds'], 60);
  });

  group('background', () {
    test('in-app: a short absence is fine, a long one stops after 10 seconds and asks', () async {
      final c = await open();
      await c.start(inApp);
      pass(const Duration(minutes: 5));
      c.wentToBackground();
      pass(const Duration(seconds: 9));
      c.cameBack();
      expect(c.active!.running, isTrue);
      expect(c.active!.askContinue, isFalse);

      c.wentToBackground();
      pass(const Duration(hours: 1));
      c.cameBack();
      expect(c.active!.running, isFalse);
      expect(c.active!.askContinue, isTrue);
      expect(c.active!.activeSeconds(now), 5 * 60 + 9 + 10);
      c.resume();
      expect(c.active!.askContinue, isFalse);
      pass(const Duration(minutes: 1));
      expect(c.active!.activeSeconds(now), 6 * 60 + 19);
    });

    test('in-app: a hidden page that still ticks also stops at 10 seconds', () async {
      final c = await open();
      await c.start(inApp);
      c.wentToBackground();
      for (var i = 0; i < 60; i++) {
        pass(const Duration(seconds: 1));
        c.tick();
      }
      expect(c.active!.activeSeconds(now), 10);
    });

    test('outside: keeps running', () async {
      final c = await open();
      await c.start(outside);
      c.wentToBackground();
      pass(const Duration(minutes: 20));
      c.cameBack();
      expect(c.active!.running, isTrue);
      expect(c.active!.activeSeconds(now), 20 * 60);
    });
  });

  group('app restart', () {
    test('outside, still running: same session, time kept', () async {
      await (await open()).start(outside);
      pass(const Duration(minutes: 12));
      final again = await open();
      expect(again.phase, FocusPhase.session);
      expect(again.active!.id, startsWith('id-'));
      expect(again.remaining.value, 13 * 60);
    });

    test('outside, ended while the app was closed: planned length only, no late sound', () async {
      final c = await open();
      await c.start(outside);
      c.addFive();
      await pumpEventQueue();
      pass(const Duration(hours: 9));
      final again = await open();
      await pumpEventQueue();
      expect(again.phase, FocusPhase.done);
      final s = server.stored.single;
      expect(s['active_seconds'], 30 * 60);
      expect(s['ended_at'], '2026-12-28T10:30:00.000Z');
      expect(device.chimes, 0);
    });

    test('in-app, closed from the background: stops after the grace and asks', () async {
      final c = await open();
      await c.start(inApp);
      pass(const Duration(minutes: 3));
      c.wentToBackground();
      await pumpEventQueue();
      pass(const Duration(hours: 5));
      final again = await open();
      expect(again.active!.askContinue, isTrue);
      expect(again.active!.activeSeconds(now), 3 * 60 + 10);
    });

    test('in-app, killed without warning: counts up to the last heartbeat', () async {
      final c = await open();
      await c.start(inApp);
      for (var i = 0; i < 100; i++) {
        pass(const Duration(seconds: 1));
        c.tick();
      }
      await pumpEventQueue();
      pass(const Duration(hours: 5));
      final again = await open();
      expect(again.active!.activeSeconds(now), 90);
    });

    test('paused stays paused; the last choice is remembered', () async {
      final c = await open();
      await c.start(const FocusChoice(activity: FocusActivity.quiz, minutes: 40));
      pass(const Duration(minutes: 2));
      c.pause();
      await pumpEventQueue();
      pass(const Duration(days: 1));
      final again = await open();
      expect(again.active!.running, isFalse);
      expect(again.active!.activeSeconds(now), 120);
      expect((again.last.activity, again.last.minutes), (FocusActivity.quiz, 40));
    });

    test('damaged storage starts clean', () {
      final s = FocusState.fromJson({'active': {'id': 3}, 'queue': 'x', 'last': 5});
      expect(s.active, isNull);
      expect(s.queue, isEmpty);
      expect(s.last.minutes, 25);
    });
  });

  test('device clock moved back during a session: never more study time than elapsed time', () async {
    final c = await open();
    await c.start(outside);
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
      await c.start(outside);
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
