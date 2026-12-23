import 'package:flutter/widgets.dart';

import 'chamber_cutaway_mobile.dart';
import 'heart_webview.dart';

/// غير-ويب: على أندرويد/iOS مقطع الحجرات من الخادم (/heart/) داخل WebView.
/// منصّة بلا WebView (سطح مكتب، flutter test) ⇒ الرسم البديل (SVG).
Widget chamberCutaway({
  required String? chamber,
  required String tone,
  required ValueChanged<String?> onSelect,
  required Widget fallback,
}) => heartWebViewAvailable
    ? ChamberCutawayWebView(
        chamber: chamber,
        tone: tone,
        onSelect: onSelect,
        fallback: fallback,
      )
    : fallback;
