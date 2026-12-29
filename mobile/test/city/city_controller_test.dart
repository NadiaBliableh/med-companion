// رسائل صفحة المدينة، والمتحكّم: الحفظ، الرفض، بلا اتصال، prevHours مرة واحدة، وحسابان.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/city/city_bridge.dart';
import 'package:mobile/city/city_controller.dart';
import 'package:mobile/city/city_models.dart';
import 'package:mobile/city/city_store.dart';
import 'package:mobile/city/city_url.dart';
import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_models.dart';
import 'package:mobile/l10n/app_language.dart';

import '../focus/focus_fakes.dart';
import 'city_fakes.dart';

void main() {
  late FakeCityServer server;
  late MemoryCityStore store;
  late String token;

  setUp(() {
    appLanguage.value = 'en';
    server = FakeCityServer()..seconds[1] = 3600 * 12;
    store = MemoryCityStore();
    token = 't';
  });
  tearDown(() => appLanguage.value = 'en');

  // متحكّم جديد = تطبيق فُتح من جديد، بنفس التخزين.
  CityController open() => CityController(api: server.api(() => token), store: store);

  group('messages', () {
    String raw(String type, Map<String, Object?> payload, {String source = 'city-journey'}) =>
        jsonEncode({'source': source, 'type': type, 'payload': payload});

    test('only this page is accepted, as text or as an object', () {
      expect(parseCityMessage(raw('journey.ready', {'hours': 1}))!.type, 'journey.ready');
      expect(parseCityMessage({'source': 'city-journey', 'type': 'journey.ready'})!.payload, isEmpty);
      expect(parseCityMessage(raw('journey.ready', {}, source: 'body-explorer')), isNull);
      for (final bad in ['not json', '[1]', null, 5, jsonEncode({'source': 'city-journey'})]) {
        expect(parseCityMessage(bad), isNull);
      }
    });

    test('the larger size is for the picture only', () {
      final image = 'data:image/jpeg;base64,${'A' * 90000}';
      final picture = parseCityMessage(raw(citySnapshotType, {'city': 'nablus', 'items': 3, 'image': image}))!;
      expect(citySnapshotFrom(picture)!.$2, hasLength(90000));
      expect(parseCityMessage(raw('layout.changed', {'city': 'nablus', 'x': 'A' * 13000})), isNull);
      expect(parseCityMessage(raw(citySnapshotType, {'city': 'nablus', 'image': 'A' * 400001})), isNull);
      for (final bad in ['data:text/html;base64,AAAA', 'https://x.test/a.jpg', 5, null]) {
        expect(citySnapshotFrom(CityMessage(citySnapshotType, {'city': 'nablus', 'image': bad})), isNull);
      }
    });

    test('a full city of 80 items fits, and web doubles become integers', () {
      final items = [for (var i = 0; i < 80; i++) placed('nablus_project_building', -12, 10, 3)];
      final message = parseCityMessage(raw('layout.changed', {'city': 'nablus', 'items': items}))!;
      expect(cityLayoutFrom(message)!.$2, items);
      final web = cityLayoutFrom(const CityMessage('layout.changed', {
        'city': 'nablus',
        'items': [
          {'item': 'tree', 'x': 1.0, 'z': -1.0, 'r': 0.0},
          {'item': 'tree', 'x': 'bad'},
        ],
      }))!;
      expect(jsonEncode(web.$2), jsonEncode([placed('tree', 1, -1)]));
      expect(cityLayoutFrom(const CityMessage('layout.changed', {'items': []})), isNull);
    });

    test('commands reach the page as an object, with text escaped', () {
      final script = cityCommandScript('state.set', {'city': "x'\");alert(1)//"});
      final inner = RegExp(r"JSON\.parse\((.*)\),'\*'\)").firstMatch(script)!.group(1)!;
      expect(jsonDecode(jsonDecode(inner) as String), {
        'target': 'city-journey',
        'type': 'state.set',
        'payload': {'city': "x'\");alert(1)//"},
      });
    });

    test('served at /journey/ on the station origin', () {
      expect(cityBaseUri(configured: '').path, '/journey/');
      expect(cityBaseUri(configured: 'local', apiBase: 'http://10.0.2.2:8001').toString(),
          'http://10.0.2.2:8001/journey/');
    });
  });

  test('time left: rounded up like the page, in both languages', () {
    String en(num hours) => cityTimeLeft((hours * 3600).round());
    expect([en(10), en(1), en(9.41), en(0.5), en(0.999), en(1 / 3600)],
        ['10 hours', '1 hour', '9.5 hours', '30 minutes', '1 hour', '1 minute']);
    appLanguage.value = 'ar';
    expect([en(1), en(2), en(10), en(25), en(2 / 60), en(5 / 60)],
        ['ساعة', 'ساعتين', '10 ساعات', '25 ساعة', 'دقيقتين', '5 دقائق']);
  });

  test('progress is measured from the last opened city', () async {
    final c = open();
    await c.refresh();
    expect(c.state!.progress, closeTo(12 / 40, 1e-9));
    server.seconds[1] = 3600 * 50;
    await c.refresh();
    expect(c.state!.progress, closeTo(10 / 40, 1e-9));
    server.seconds[1] = 3600 * 90;
    await c.refresh();
    expect(c.state!.nextCity, isNull);
    expect(c.state!.progress, 1);
  });

  group('saving', () {
    test('a change is saved on the server and nothing stays waiting', () async {
      final c = open();
      expect(await c.refresh(), isTrue);
      await c.layoutChanged('nablus', [placed('tree', 1, 1)]);
      expect(server.saved[1]!['nablus'], [placed('tree', 1, 1)]);
      expect(server.posts.single.url.path, '/students/me/journey/cities/nablus');
      expect(c.waiting, isFalse);
      expect((c.statePayload()['cities'] as Map)['nablus'], [placed('tree', 1, 1)]);
    });

    test('changes during a request: only the newest follows', () async {
      final c = open();
      await c.refresh();
      final gate = Completer<void>();
      server.hold = gate.future;
      final first = c.layoutChanged('nablus', [placed('tree', 1, 1)]);
      await pumpEventQueue();
      final second = c.layoutChanged('nablus', [placed('tree', 2, 1)]);
      final third = c.layoutChanged('nablus', [placed('tree', 3, 1)]);
      await pumpEventQueue();
      expect(server.posts, hasLength(1));
      gate.complete();
      await Future.wait([first, second, third]);
      expect(server.posts, hasLength(2));
      expect(server.saved[1]!['nablus'], [placed('tree', 3, 1)]);
      expect(c.waiting, isFalse);
    });

    test('rejected: the page gets the server state again, and the bad layout is dropped', () async {
      server.saved[1] = {
        'nablus': [placed('tree', 5, 5)]
      };
      final c = open();
      await c.refresh();
      var resets = 0;
      c.onReset = () => resets++;
      server.postStatus = 422;
      await c.layoutChanged('nablus', [placed('imaging', 0, 0)]);
      expect(resets, 1);
      expect(c.rejected, isTrue);
      expect(c.waiting, isFalse);
      expect((c.statePayload()['cities'] as Map)['nablus'], [placed('tree', 5, 5)]);
      expect(c.statePayload().containsKey('city'), isFalse); // تبقى على المدينة المعروضة

      server.postStatus = 200;
      await c.layoutChanged('nablus', [placed('tree', 6, 6)]);
      expect(c.rejected, isFalse);
      expect(resets, 1);
    });

    test('rejected, then the state cannot be read: the last known server state is used', () async {
      final c = open();
      await c.refresh();
      var resets = 0;
      c.onReset = () => resets++;
      server
        ..postStatus = 422
        ..stateFails = true;
      await c.layoutChanged('nablus', [placed('imaging', 0, 0)]);
      expect(resets, 1);
      expect((c.statePayload()['cities'] as Map)['nablus'], isEmpty);
    });

    test('a server error or an older server is not a rejection', () async {
      for (final status in [500, 404]) {
        final c = open();
        await c.refresh();
        c.onReset = () => fail('reset on $status');
        server.postStatus = status;
        await c.layoutChanged('nablus', [placed('tree', 1, 1)]);
        expect(c.waiting, isTrue);
        server.postStatus = 200;
        await c.flush();
        expect(c.waiting, isFalse);
      }
    });
  });

  group('offline', () {
    test('the newest layout of each city is kept through a restart and sent later', () async {
      server.seconds[1] = 3600 * 50;
      final c = open();
      await c.refresh();
      server.online = false;
      await c.layoutChanged('nablus', [placed('tree', 1, 1)]);
      await c.layoutChanged('nablus', [placed('tree', 2, 2)]);
      await c.layoutChanged('jenin', [placed('tent', 0, 0)]);
      expect(c.waiting, isTrue);

      final again = open();
      expect(await again.refresh(), isFalse);
      expect(again.state!.totalSeconds, 3600 * 50); // المحفوظ
      final cities = again.statePayload(first: true)['cities'] as Map;
      expect(cities['nablus'], [placed('tree', 2, 2)]);
      expect(cities['jenin'], [placed('tent', 0, 0)]);

      server.online = true;
      server.requests.clear();
      await again.flush();
      expect(server.posts, hasLength(2));
      expect(server.saved[1], {
        'nablus': [placed('tree', 2, 2)],
        'jenin': [placed('tent', 0, 0)],
      });
      expect(again.waiting, isFalse);
      expect((await store.load(1)).pending, isEmpty);
    });

    test('nothing known on the device: no state', () async {
      server.online = false;
      final c = open();
      expect(await c.refresh(), isFalse);
      expect(c.state, isNull);
      expect(c.loaded, isTrue);
    });
  });

  group('another account on the same device', () {
    test('sees nothing of the first, and never sends its layouts', () async {
      final first = open();
      await first.refresh();
      await first.savePicture('nablus', tinyJpeg);
      first.markTipsSeen();
      server.online = false;
      await first.layoutChanged('nablus', [placed('tree', 1, 1)]);

      server.online = true;
      token = 'other';
      final second = open();
      await second.refresh();
      expect(second.state!.totalSeconds, 0);
      expect(second.picture, isNull);
      expect(second.tipsSeen, isFalse);
      await second.flush();
      expect(server.posts.where((r) => r.headers['Authorization'] == 'Bearer other'), isEmpty);
      expect(server.saved[2], isNull);

      token = 't';
      final back = open();
      await back.refresh();
      expect(server.saved[1]!['nablus'], [placed('tree', 1, 1)]);
      expect(back.picture, isNotNull);
      expect(back.tipsSeen, isTrue);
    });

    test('one controller follows the signed-in account', () async {
      final c = open();
      await c.refresh();
      expect(c.state!.totalSeconds, 3600 * 12);
      token = 'other';
      await c.refresh();
      expect(c.state!.totalSeconds, 0);
    });

    test('offline with an unknown sign-in: the other account\'s city is not shown', () async {
      await open().refresh();
      server.online = false;
      token = 'other';
      final c = open();
      await c.refresh();
      expect(c.state, isNull);
    });

    test('the token itself is never stored', () async {
      token = 'secret-token-value';
      server.accounts[token] = 1;
      await open().refresh();
      expect(store.values, isNotEmpty);
      expect(store.values.toString(), isNot(contains(token)));
    });
  });

  group('prevHours', () {
    test('sent once, only with fresh hours, and kept until the city opens', () async {
      final c = open();
      await c.sessionStored({'total_study_seconds': 3600 * 39, 'active_seconds': 3600});
      await c.sessionStored({'total_study_seconds': 3600 * 41, 'active_seconds': 7200});
      server.seconds[1] = 3600 * 41;

      final later = open();
      await later.refresh();
      expect(later.statePayload(first: true).containsKey('prevHours'), isFalse); // ساعات محفوظة قديمة
      expect(later.statePayload(first: true, fresh: true)['prevHours'], 38);
      expect(later.statePayload(first: true, fresh: true).containsKey('prevHours'), isFalse);
      await pumpEventQueue();
      final reopened = open();
      await reopened.refresh();
      expect(reopened.statePayload(first: true, fresh: true).containsKey('prevHours'), isFalse);
    });

    test('a focus session hands over the hours before it', () async {
      final replies = <Map<String, dynamic>>[];
      final fake = FakeFocusServer()..extra = {'active_seconds': 1500, 'total_study_seconds': 5100};
      var now = DateTime.utc(2026, 12, 28, 10);
      final focus = FocusController(
          send: fake.send, onStored: (r) async => replies.add(r), device: FakeDevice(), clock: () => now, newId: () => 'a');
      await focus.start(const FocusChoice(activity: FocusActivity.outside));
      fake.online = false;
      now = now.add(const Duration(minutes: 25));
      focus.tick();
      await focus.flush();
      expect(replies, isEmpty);
      fake.online = true;
      await focus.flush();
      expect(replies.single['total_study_seconds'], 5100);

      final c = open();
      await c.sessionStored(replies.single);
      await c.refresh();
      expect(c.statePayload(fresh: true)['prevHours'], 1);
    });
  });

  test('the first city shown is the one in the picture while it is open, else the current one', () async {
    server.seconds[1] = 3600 * 50;
    final c = open();
    await c.refresh();
    expect(c.statePayload(first: true)['city'], 'jenin');
    await c.savePicture('nablus', tinyJpeg);
    expect(c.statePayload(first: true)['city'], 'nablus');
    await c.savePicture('tulkarm', tinyJpeg);
    expect(c.statePayload(first: true)['city'], 'jenin');
  });
}
