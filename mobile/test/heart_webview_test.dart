import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/learn/chamber_cutaway_stub.dart';
import 'package:mobile/learn/heart_bridge.dart';
import 'package:mobile/learn/heart_url.dart';
import 'package:mobile/learn/heart_webview.dart';
import 'package:mobile/osce/station_url.dart';

String _viewerMsg({
  Object? channel = 'med-companion-heart',
  Object? version = 1,
  Object? attempt = '1',
  Object? type = 'viewer.ready',
  Object? payload = const <String, Object?>{},
}) => jsonEncode({
  'channel': channel,
  'version': version,
  'attempt': attempt,
  'type': type,
  'payload': payload,
});

void main() {
  group('heart URL', () {
    test('production: /heart/ on the station origin', () {
      expect(
        heartBaseUri(configured: '').toString(),
        'https://medcompanion-najah.austriaeast.cloudapp.azure.com/heart/',
      );
    });

    test('local: /heart/ on the API base', () {
      expect(
        heartBaseUri(
          configured: 'local',
          apiBase: 'http://10.0.2.2:8001/',
        ).toString(),
        'http://10.0.2.2:8001/heart/',
      );
    });

    test('custom station URL: sibling /heart/, no query or fragment', () {
      expect(
        heartBaseUri(
          configured: 'https://example.test:8443/station/index.html?x=1#t',
        ).toString(),
        'https://example.test:8443/heart/',
      );
      expect(
        heartBaseUri(configured: 'http://192.168.1.5:5500/').toString(),
        'http://192.168.1.5:5500/heart/',
      );
    });

    test('viewer page with the same query as the web iframe', () {
      final base = heartBaseUri(configured: '');
      final uri = buildHeartUri(
        base: base,
        page: heartViewerPage,
        query: heartViewerQuery(
          view: 'left_ventricle',
          lessonId: 4,
          simulationState: const {'cardiac': true},
          attempt: 3,
        ),
      );
      expect(uri.path, '/heart/heart-natural-separated.html');
      expect(uri.queryParameters, {
        'embed': '1',
        'cardiacLab': '1',
        'view': 'left_ventricle',
        'attempt': '3',
      });
      expect(uri.fragment, isEmpty);
    });

    test('query flags per lesson', () {
      expect(heartViewerQuery(attempt: 1), {'attempt': '1'});
      expect(heartViewerQuery(lessonId: 2, attempt: 1), {
        'embed': '1',
        'valveLab': '1',
        'attempt': '1',
      });
      expect(heartViewerQuery(lessonId: 3, attempt: 1), {
        'embed': '1',
        'circulationLab': '1',
        'attempt': '1',
      });
      expect(heartViewerQuery(lessonId: 4, attempt: 1), {
        'embed': '1',
        'attempt': '1',
      });
    });

    test('cutaway page and page allowlist', () {
      final base = heartBaseUri(configured: '');
      expect(
        buildHeartUri(base: base, page: heartCutawayPage).toString(),
        'https://medcompanion-najah.austriaeast.cloudapp.azure.com/heart/chamber-cutaway.html',
      );
      expect(
        () => buildHeartUri(base: base, page: '../station/index.html'),
        throwsArgumentError,
      );
      expect(
        () => buildHeartUri(base: base, page: 'https://evil.test/x.html'),
        throwsArgumentError,
      );
    });

    test('navigation policy: same origin only, other schemes blocked', () {
      final base = heartBaseUri(configured: '');
      expect(
        decideStationNavigation('${base}chamber-cutaway.html', base),
        StationNavDecision.allow,
      );
      expect(
        decideStationNavigation('about:blank', base),
        StationNavDecision.allow,
      );
      expect(
        decideStationNavigation('https://creativecommons.org/licenses/', base),
        StationNavDecision.openExternally,
      );
      expect(
        decideStationNavigation(
          'https://cdn.example/x',
          base,
          isMainFrame: false,
        ),
        StationNavDecision.block,
      );
      expect(
        decideStationNavigation('javascript:alert(1)', base),
        StationNavDecision.block,
      );
      expect(
        decideStationNavigation('intent://x#Intent;end', base),
        StationNavDecision.block,
      );
    });
  });

  group('viewer bridge', () {
    test('accepts a valid envelope', () {
      final m = parseHeartEnvelope(
        _viewerMsg(type: 'anatomy.selected', payload: {'structureId': 'aorta'}),
        attempt: 1,
      );
      expect(m, isNotNull);
      expect(m!.type, 'anatomy.selected');
      expect(m.payload['structureId'], 'aorta');
    });

    test('rejects wrong channel, version, attempt, type or payload', () {
      final bad = [
        _viewerMsg(channel: 'other'),
        _viewerMsg(version: 2),
        _viewerMsg(version: '1'),
        _viewerMsg(attempt: '2'),
        _viewerMsg(attempt: 1),
        _viewerMsg(type: 5),
        _viewerMsg(payload: null),
        _viewerMsg(payload: const [1]),
        _viewerMsg(payload: 'x'),
        'not json',
        '[1,2]',
        jsonEncode({'channel': 'med-companion-heart'}),
      ];
      for (final raw in bad) {
        expect(parseHeartEnvelope(raw, attempt: 1), isNull, reason: raw);
      }
    });

    test('rejects oversized messages', () {
      final big = _viewerMsg(payload: {'x': 'a' * heartBridgeMaxLength});
      expect(parseHeartEnvelope(big, attempt: 1), isNull);
    });

    test('command envelope round-trips through the same validation', () {
      final env = encodeHeartCommand('simulation.update', {
        'lessonId': 2,
      }, attempt: 7);
      final m = parseHeartEnvelope(env, attempt: 7);
      expect(m!.type, 'simulation.update');
      expect(m.payload, {'lessonId': 2});
    });

    test('command script passes the envelope as an escaped string literal', () {
      final env = encodeHeartCommand('x', {
        's': "');alert(1);//\"</script>",
      }, attempt: 1);
      final script = heartCommandScript(env);
      expect(
        script,
        startsWith('try{if(window.mcHeartFromApp)window.mcHeartFromApp("'),
      );
      final literal = script.substring(
        script.indexOf('mcHeartFromApp(') + 'mcHeartFromApp('.length,
        script.lastIndexOf(');}catch'),
      );
      expect(jsonDecode(literal), env); // one JSON string, nothing else
    });
  });

  group('cutaway bridge', () {
    String msg(Map<String, Object?> m) =>
        jsonEncode({'channel': 'med-companion-chamber-cutaway', ...m});

    test('ready, error and select', () {
      expect(parseCutawayMessage(msg({'type': 'ready'})), isA<CutawayReady>());
      expect(parseCutawayMessage(msg({'type': 'error'})), isA<CutawayError>());
      final s = parseCutawayMessage(
        msg({'type': 'select', 'chamber': 'left_atrium'}),
      );
      expect((s as CutawaySelect).chamber, 'left_atrium');
      final none = parseCutawayMessage(
        msg({'type': 'select', 'chamber': null}),
      );
      expect((none as CutawaySelect).chamber, isNull);
    });

    test('rejects unknown chamber, type, channel and oversize', () {
      expect(
        parseCutawayMessage(msg({'type': 'select', 'chamber': 'aorta'})),
        isNull,
      );
      expect(
        parseCutawayMessage(msg({'type': 'select', 'chamber': 3})),
        isNull,
      );
      expect(parseCutawayMessage(msg({'type': 'highlight'})), isNull);
      expect(
        parseCutawayMessage(
          jsonEncode({'channel': 'med-companion-heart', 'type': 'ready'}),
        ),
        isNull,
      );
      expect(
        parseCutawayMessage(msg({'type': 'ready', 'pad': 'x' * 1100})),
        isNull,
      );
      expect(parseCutawayMessage('{'), isNull);
    });

    test('highlight command', () {
      final m = jsonDecode(
        encodeCutawayHighlight('right_ventricle', 'correct'),
      );
      expect(m, {
        'channel': 'med-companion-chamber-cutaway',
        'type': 'highlight',
        'chamber': 'right_ventricle',
        'tone': 'correct',
      });
      expect(
        cutawayCommandScript('{}'),
        'try{if(window.mcCutawayFromApp)window.mcCutawayFromApp("{}");}catch(e){}',
      );
    });
  });

  group('3D Lab unlock', () {
    test('open when the heart explorer runs on this platform', () {
      expect(threeDLabReady(heart3DAvailable: true), isTrue);
      expect(threeDLabReady(heart3DAvailable: false), isFalse);
      expect(
        threeDLabReady(heart3DAvailable: false, interactiveLessonNumber: 2),
        isTrue,
      );
    });

    test('no WebView platform registered in tests: old fallback stays', () {
      expect(heartWebViewAvailable, isFalse);
      const fallback = SizedBox(key: ValueKey('svg-fallback'));
      final w = chamberCutaway(
        chamber: null,
        tone: 'explore',
        onSelect: (_) {},
        fallback: fallback,
      );
      expect(identical(w, fallback), isTrue);
    });
  });
}
