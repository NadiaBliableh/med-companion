import 'package:flutter/widgets.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import 'heart_bridge.dart' show HeartPartTapped;
import 'heart_explorer_view_mobile.dart';
import 'heart_webview.dart';

/// غير-ويب: على أندرويد/iOS نفس صفحة المستكشف من الخادم (/heart/) داخل WebView.
/// منصّة بلا WebView (سطح مكتب، flutter test) ⇒ البديل النصّي القديم.
Widget heartExplorerView({
  String? view,
  int? lessonId,
  Map<String, Object?>? simulationState,
  ValueChanged<String>? onStructureSelected,
  VoidCallback? onLoadFailed,
  bool lesson = false,
  bool visible = true,
  HeartPartTapped? onPartTapped,
}) => heartWebViewAvailable
    ? HeartExplorerWebView(
        view: view,
        lessonId: lessonId,
        simulationState: simulationState,
        onStructureSelected: onStructureSelected,
        onLoadFailed: onLoadFailed,
        lesson: lesson,
        visible: visible,
        onPartTapped: onPartTapped,
      )
    : Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.all(20),
        child: Text(
          tr('المستكشف ثلاثي الأبعاد متاح على نسخة الويب حاليًا.',
              'The 3D explorer is available on the web build for now.'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4),
        ),
      );
