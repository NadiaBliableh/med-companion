// حساب الجلسة من الأوقات المحفوظة: إيقاف، هدف، استراحة، خلفية، إعادة تشغيل، حد 3 ساعات،
// والطابور. لا واجهة.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_models.dart';
import 'package:mobile/focus/focus_store.dart';
import 'package:mobile/profile/profile_api.dart';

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

    test('new items and cities by name; what was not sent is still there after a restart', () async {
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
      expect((await open()).pendingCount, 1);
    });
  });

  // ── حسابان على جهاز واحد: ما بدأه حساب يبقى له، لا يراه غيره ولا يرسله، ولا يُحذف ──
  group('two accounts on one device', () {
    late FakeFocusServer serverA, serverB;
    ProfileApi api() => ProfileApi(baseUrl: 'http://test.invalid', readToken: () async => 't', clearToken: () async {});

    // رقم الحساب معروف على الجهاز (الحالة العادية).
    FocusOwnerResolver known(int id, String login, {bool sameLogin = false}) =>
        ({required bool ask}) async => FocusOwner.account(id, login: login, sameLogin: sameLogin);

    Future<FocusController> signIn(FocusOwnerResolver owner, FocusSender send, {ProfileApi? as}) async {
      final c = FocusController(
          send: send, store: store, device: device, clock: () => now, newId: () => 'id-${ids++}', owner: owner);
      if (as != null) FocusController.use(as, c);
      await c.ready;
      await pumpEventQueue();
      return c;
    }

    setUp(() {
      serverA = FakeFocusServer();
      serverB = FakeFocusServer();
    });

    /// جلسة من خمس دقائق تنتهي الآن.
    Future<void> session(FocusController c) async {
      await c.start();
      pass(const Duration(minutes: 5));
      c.end();
      await pumpEventQueue();
    }

    test('an open session stays with its account: the next account starts clean; it is back, paused, when its own account returns',
        () async {
      final a1 = api();
      final a = await signIn(known(1, 'L1'), serverA.send, as: a1);
      await a.start();
      final id = a.active!.id;
      pass(const Duration(minutes: 10));
      FocusController.detach(a1); // خرج الحساب والجلسة مفتوحة (انتهت صلاحية الدخول مثلًا)
      await pumpEventQueue();
      pass(const Duration(hours: 1));

      final b1 = api();
      final b = await signIn(known(2, 'L2'), serverB.send, as: b1);
      expect((b.active, b.pendingCount, b.phase), (null, 0, FocusPhase.idle));
      await b.start();
      expect(b.active!.id, isNot(id));
      pass(const Duration(minutes: 5));
      b.end();
      await pumpEventQueue();
      expect(serverB.stored.single['active_seconds'], 300);
      expect(serverA.calls, 0);
      FocusController.detach(b1);

      pass(const Duration(hours: 2));
      final back = await signIn(known(1, 'L3'), serverA.send); // دخول جديد لنفس الحساب
      expect(back.active!.id, id);
      expect((back.active!.running, back.seconds.value), (false, 600)); // وقت الخروج لم يُحسب
      back.resume();
      pass(const Duration(minutes: 5));
      back.end();
      await pumpEventQueue();
      expect(serverA.stored.single, containsPair('client_id', id));
      expect(serverA.stored.single['active_seconds'], 900);
      expect(serverB.stored, hasLength(1));
      expect(store.owners, containsAll(['a1', 'a2']));
    });

    test('unsent sessions wait for their own account: another account never sees or sends them, and nothing is deleted',
        () async {
      serverA.online = false;
      final a1 = api();
      final a = await signIn(known(1, 'L1'), serverA.send, as: a1);
      await session(a);
      pass(const Duration(minutes: 1));
      await session(a);
      expect(a.pendingCount, 2);
      expect(serverA.stored, isEmpty);
      FocusController.detach(a1);

      final b1 = api();
      final b = await signIn(known(2, 'L2'), serverB.send, as: b1);
      expect(b.pendingCount, 0);
      await b.flush();
      b.cameBack();
      await pumpEventQueue();
      expect(serverB.calls, 0);
      expect(serverB.stored, isEmpty);
      FocusController.detach(b1);
      expect((await store.load('a1')).queue, hasLength(2)); // ما زالت على الجهاز

      serverA.online = true;
      final back = await signIn(known(1, 'L3'), serverA.send);
      await pumpEventQueue();
      expect((back.pendingCount, serverA.stored.length, serverB.calls), (0, 2, 0));
      expect(back.stored.value, 2);
    });

    test('after the account leaves, nothing more is sent, even with a send in flight', () async {
      serverA.online = false;
      final a1 = api();
      var a = await signIn(known(1, 'L1'), serverA.send, as: a1);
      await session(a);
      pass(const Duration(minutes: 1));
      await session(a);
      FocusController.detach(a1);

      // دخول ثانٍ لنفس الحساب، وإرسال بطيء: الحساب يخرج والطلب الأول في الطريق.
      final sent = <Object?>[];
      final gate = <void Function()>[];
      Future<FocusReply> slow(Map<String, dynamic> body) {
        sent.add(body['client_id']);
        final done = Completer<FocusReply>();
        gate.add(() => done.complete(const FocusReply(201, body: {'total_study_seconds': 300})));
        return done.future;
      }

      final a2 = api();
      a = FocusController(send: slow, store: store, device: device, clock: () => now, owner: known(1, 'L2'));
      FocusController.use(a2, a);
      await a.ready;
      await pumpEventQueue();
      expect(sent, hasLength(1));
      FocusController.detach(a2);
      gate.single();
      await pumpEventQueue();
      expect(sent, hasLength(1)); // الثانية لم تُرسل بعد الخروج
      expect((await store.load('a1')).queue, hasLength(1)); // وتنتظر حسابها
    });

    test('account number not known yet (offline): kept under the login, then joined to what the account already had',
        () async {
      // للحساب 1 جلسة قديمة لم تُرسل
      serverA.online = false;
      final old = await signIn(known(1, 'L0'), serverA.send);
      await session(old);
      expect(old.pendingCount, 1);
      pass(const Duration(hours: 1));

      var reachable = false;
      Future<FocusOwner?> owner({required bool ask}) async =>
          ask && reachable ? const FocusOwner.account(1, login: 'L1') : const FocusOwner.login('L1');
      final c = await signIn(owner, serverA.send);
      expect((c.active, c.pendingCount), (null, 0)); // لا يقرأ ما لم يثبت أنه له
      await session(c);
      expect(c.pendingCount, 1);
      expect((await store.load('tL1')).queue, hasLength(1));
      expect((await store.load('a1')).queue, hasLength(1));

      reachable = true;
      serverA.online = true;
      await c.flush();
      await pumpEventQueue();
      expect((c.pendingCount, serverA.stored.length), (0, 2));
      expect(serverA.stored.first['started_at'], '2026-12-28T10:00:00.000Z'); // الأقدم أولًا
      expect((await store.load('tL1')).isEmpty, isTrue);
      expect((await store.load('a1')).isEmpty, isTrue);

      // وإن عُرف الحساب بعد إعادة التشغيل لا قبلها: ما حُفظ باسم جلسة الدخول ينضم عند الفتح
      await store.save(FocusState(active: FocusSession(id: 'held', startedAt: now)), 'tL9');
      final later = await signIn(known(1, 'L9'), serverA.send);
      expect(later.active!.id, 'held');
      expect((await store.load('tL9')).isEmpty, isTrue);
      expect((await store.load('a1')).active!.id, 'held');
    });

    test('a session saved by an older version (one key for the whole device) goes only to the login that was there',
        () async {
      Future<void> oldVersion() => store.save(FocusState(
          active: FocusSession(id: 'old', startedAt: now)..resumeAt(now),
          queue: [
            {'client_id': 'old-q', 'kind': 'in_app', 'active_seconds': 300, 'started_at': 'x', 'ended_at': 'y'}
          ],
          alerts: false));

      // نفس جلسة الدخول التي كانت على الجهاز: تأخذها
      await oldVersion();
      serverA.online = false;
      final same = await signIn(known(1, 'L1', sameLogin: true), serverA.send);
      expect((same.active!.id, same.pendingCount, same.alerts), ('old', 1, false));
      expect((await store.load()).isEmpty, isTrue);
      expect((await store.load('a1')).active!.id, 'old');

      // دخول جديد (قد يكون حسابًا آخر): لا يراها ولا يرسلها، وتبقى محفوظة بلا صاحب
      await oldVersion();
      final fresh = await signIn(known(2, 'L2'), serverB.send);
      await fresh.flush();
      expect((fresh.active, fresh.pendingCount, fresh.alerts, serverB.calls), (null, 0, true, 0));
      expect((await store.load()).isEmpty, isTrue);
      final kept = await store.load(FocusStore.unclaimed);
      expect((kept.active!.id, kept.queue.single['client_id']), ('old', 'old-q'));
      // ولا يأخذها من يفتح بعده
      final next = await signIn(known(3, 'L3', sameLogin: true), serverB.send);
      expect((next.active, next.pendingCount), (null, 0));
      expect((await store.load(FocusStore.unclaimed)).active!.id, 'old');
    });

    test('joining two saved states loses nothing: queues together, and of two open sessions the later one stays open', () {
      final t0 = DateTime.utc(2026, 12, 28, 8);
      Map<String, dynamic> q(String id, String at) => {'client_id': id, 'started_at': at};
      final mine = FocusState(
          active: FocusSession(id: 'late', startedAt: t0.add(const Duration(hours: 1))),
          queue: [q('b', '2026-12-28T07:00:00.000Z'), q('c', '2026-12-28T07:30:00.000Z')]);
      final theirs = FocusState(
          active: FocusSession(id: 'early', startedAt: t0)..resumeAt(t0),
          queue: [q('a', '2026-12-28T06:00:00.000Z'), q('c', '2026-12-28T07:30:00.000Z')],
          alerts: false);
      mine.absorb(theirs, t0.add(const Duration(minutes: 20)));
      expect(mine.active!.id, 'late');
      expect([for (final e in mine.queue) e['client_id']], ['a', 'b', 'c', 'early']);
      expect(mine.queue.last['active_seconds'], 20 * 60);
      expect(mine.alerts, isTrue);
      // جلسة مفتوحة واحدة فقط: تُؤخذ كما هي
      final empty = FocusState()..absorb(FocusState(active: FocusSession(id: 'only', startedAt: t0)), t0, takeAlerts: true);
      expect(empty.active!.id, 'only');
      expect(empty.queue, isEmpty);
      // أقل من دقيقة: لا تدخل الطابور (كما في نهاية أي جلسة)
      final short = FocusState(active: FocusSession(id: 'x', startedAt: t0.add(const Duration(minutes: 5))))
        ..absorb(FocusState(active: FocusSession(id: 'y', startedAt: t0)..resumeAt(t0)), t0.add(const Duration(seconds: 30)));
      expect(short.active!.id, 'x');
      expect(short.queue, isEmpty);
    });
  });

  test('labels', () {
    expect([for (final s in [0, 59, 1500, 3900]) clockLabel(s)], ['00:00', '00:59', '25:00', '1:05:00']);
    expect(minutesLabel(1), '1 minute');
  });
}
