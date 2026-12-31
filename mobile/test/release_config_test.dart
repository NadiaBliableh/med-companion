// Release checks that need no device: what an APK needs from the Android and iOS project
// files and from the default (production) addresses. Files are read from the repo as they
// are; the test runs from `mobile/`.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/body_explorer/body_url.dart';
import 'package:mobile/city/city_url.dart';
import 'package:mobile/lab/lab_url.dart';
import 'package:mobile/learn/heart_url.dart';
import 'package:mobile/osce/station_url.dart';
import 'package:mobile/services/auth_service.dart';

String _read(String path) => File(path).readAsStringSync();

/// `name -> parent` for every <style> in a styles.xml.
Map<String, String> _styleParents(String xml) => {
      for (final m in RegExp(r'<style\s+name="([^"]+)"\s+parent="([^"]+)"').allMatches(xml))
        m.group(1)!: m.group(2)!,
    };

void main() {
  group('Android main manifest (the only one a release build reads)', () {
    final manifest = _read('android/app/src/main/AndroidManifest.xml');

    test('has every permission the app asks for at run time', () {
      for (final permission in const [
        'android.permission.INTERNET', // debug gets it from the debug manifest; release does not
        'android.permission.RECORD_AUDIO', // station microphone inside the WebView
        'android.permission.MODIFY_AUDIO_SETTINGS',
        'android.permission.USE_BIOMETRIC', // app lock
      ]) {
        expect(manifest, contains('<uses-permission android:name="$permission"/>'), reason: permission);
      }
    });

    test('plain http stays blocked', () {
      expect(manifest, isNot(contains('usesCleartextTraffic="true"')));
      expect(manifest, isNot(contains('networkSecurityConfig')));
    });

    test('the launcher shows the app name, not the template name', () {
      expect(manifest, contains('android:label="Med Companion"'));
    });

    test('external links can be handed to a browser', () {
      expect(manifest, contains('<data android:scheme="https"/>'));
    });
  });

  group('app lock on Android', () {
    test('MainActivity is a FragmentActivity (the biometric prompt needs one)', () {
      final activity = _read('android/app/src/main/kotlin/com/example/mobile/MainActivity.kt');
      expect(activity, contains('class MainActivity : FlutterFragmentActivity()'));
    });

    // androidx.biometric draws its own fingerprint dialog below Android 9 and throws
    // "You need to use a Theme.AppCompat theme" under any other theme.
    test('both themes, light and night, descend from Theme.AppCompat', () {
      for (final file in const [
        'android/app/src/main/res/values/styles.xml',
        'android/app/src/main/res/values-night/styles.xml',
      ]) {
        final parents = _styleParents(_read(file));
        expect(parents.keys, containsAll(<String>['LaunchTheme', 'NormalTheme']), reason: file);
        for (final style in const ['LaunchTheme', 'NormalTheme']) {
          expect(parents[style], startsWith('Theme.AppCompat'), reason: '$file $style');
        }
      }
    });
  });

  group('iOS Info.plist', () {
    final plist = _read('ios/Runner/Info.plist');

    String? value(String key) =>
        RegExp('<key>$key</key>\\s*<string>([^<]*)</string>').firstMatch(plist)?.group(1);

    test('Face ID and microphone texts are present (the app is closed by iOS without them)', () {
      expect(value('NSFaceIDUsageDescription'), isNotEmpty);
      expect(value('NSMicrophoneUsageDescription'), isNotEmpty);
    });

    test('the home screen shows the app name', () {
      expect(value('CFBundleDisplayName'), 'Med Companion');
    });
  });

  group('a build with no --dart-define', () {
    const origin = 'https://medcompanion-najah.austriaeast.cloudapp.azure.com';

    test('talks to the production API over https', () {
      expect(AuthService.baseUrl, origin);
    });

    test('opens every server page on the same https origin', () {
      final pages = <String, Uri>{
        '/station/': stationBaseUri(),
        '/heart/': heartBaseUri(),
        '/body/': bodyBaseUri(),
        '/journey/': cityBaseUri(),
        '/lab/': labBaseUri(),
        '/lab-sounds/': labBaseUri(engine: LabEngine.heartSounds),
      };
      pages.forEach((path, uri) {
        expect(uri.toString(), '$origin$path');
        expect(sameOrigin(uri, Uri.parse(AuthService.baseUrl)), isTrue, reason: path);
      });
    });
  });

  group('pubspec assets', () {
    final entries = RegExp(r'^\s{2}- ((?:assets|web)/\S+)\s*$', multiLine: true)
        .allMatches(_read('pubspec.yaml'))
        .map((m) => m.group(1)!)
        .toList();

    test('every listed file or folder exists (a missing one fails the release build)', () {
      expect(entries, isNotEmpty);
      for (final entry in entries) {
        final exists = entry.endsWith('/') ? Directory(entry).existsSync() : File(entry).existsSync();
        expect(exists, isTrue, reason: entry);
      }
    });

    // Folders are listed without their sub-folders, so a file one level down is left out of
    // the APK unless its own folder is listed too.
    // Files directly in assets/ are listed one by one, and only the ones the code loads.
    test('every file in a content folder under assets/ is inside a listed folder', () {
      final folders = entries.where((e) => e.endsWith('/')).toSet();
      final files = entries.where((e) => !e.endsWith('/')).toSet();
      final missing = <String>[];
      for (final entity in Directory('assets').listSync(recursive: true)) {
        if (entity is! File) continue;
        final path = entity.path.replaceAll(r'\', '/');
        final folder = '${path.substring(0, path.lastIndexOf('/'))}/';
        if (folder == 'assets/') continue;
        if (!files.contains(path) && !folders.contains(folder)) missing.add(path);
      }
      expect(missing, isEmpty);
    });
  });
}
