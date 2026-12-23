import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_language.dart';
import 'heart_bridge.dart';
import 'heart_url.dart';
import 'heart_webview.dart';

/// مقطع الحجرات على أندرويد/iOS: chamber-cutaway.html من الخادم (/heart/) داخل
/// WebView، بنفس رسائل قناة med-companion-chamber-cutaway. الواجهة والسلوك
/// مطابقان لـchamber_cutaway_web.dart (والرسم SVG بديل عند الفشل).
class ChamberCutawayWebView extends StatefulWidget {
  const ChamberCutawayWebView({
    super.key,
    required this.chamber,
    required this.tone,
    required this.onSelect,
    required this.fallback,
  });

  final String? chamber;
  final String tone;
  final ValueChanged<String?> onSelect;
  final Widget fallback;

  @override
  State<ChamberCutawayWebView> createState() => _ChamberCutawayWebViewState();
}

class _ChamberCutawayWebViewState extends State<ChamberCutawayWebView> {
  late final Uri _base = heartBaseUri();
  HeartWebViewSession? _session;
  Timer? _timeout;
  bool _ready = false;
  bool _diagram = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _start3D();
  }

  /// جلسة جديدة لكل محاولة (القديمة أُغلقت بـabout:blank).
  void _start3D() {
    final session = HeartWebViewSession(
      base: _base,
      onMessage: _receive,
      onLoadError: () => _showDiagram(failed: true),
    );
    _session = session;
    _ready = false;
    session.load(buildHeartUri(base: _base, page: heartCutawayPage));
    _timeout?.cancel();
    _timeout = Timer(
      const Duration(seconds: 20),
      () => _showDiagram(failed: true),
    );
  }

  void _receive(String raw) {
    if (!mounted || _diagram) return;
    switch (parseCutawayMessage(raw)) {
      case CutawayReady():
        _timeout?.cancel();
        setState(() => _ready = true);
        _sendSelection();
      case CutawayError():
        _showDiagram(failed: true);
      case CutawaySelect(:final chamber):
        if (_ready) widget.onSelect(chamber);
      case null:
        return;
    }
  }

  void _sendSelection() {
    if (!_ready) return;
    _session?.run(
      cutawayCommandScript(encodeCutawayHighlight(widget.chamber, widget.tone)),
    );
  }

  @override
  void didUpdateWidget(covariant ChamberCutawayWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chamber != widget.chamber || oldWidget.tone != widget.tone) {
      _sendSelection();
    }
  }

  void _showDiagram({bool failed = false}) {
    if (!mounted || _diagram) return;
    _timeout?.cancel();
    final session = _session;
    _session = null;
    if (session != null) unawaited(session.close());
    setState(() {
      _ready = false;
      _diagram = true;
      _failed = failed;
    });
  }

  void _retry() {
    _start3D();
    setState(() {
      _diagram = false;
      _failed = false;
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    final session = _session;
    _session = null;
    if (session != null) unawaited(session.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_diagram || session == null) ...[
          if (_failed)
            Text(
              tr(
                'تعذّر تحميل النموذج ثلاثي الأبعاد.',
                'The 3D model could not load.',
              ),
            ),
          widget.fallback,
          TextButton(
            onPressed: _retry,
            child: Text(tr('إعادة المحاولة', 'Retry 3D cutaway')),
          ),
        ] else ...[
          SizedBox(
            height: 360,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Semantics(
                  label: tr(
                    'مقطع تفاعلي لحجرات القلب',
                    'Interactive heart chamber cutaway',
                  ),
                  child: HeartWebViewWidget(
                    key: ObjectKey(session),
                    session: session,
                  ),
                ),
                if (!_ready)
                  const ColoredBox(
                    color: Color(0xFF071319),
                    child: Center(child: CircularProgressIndicator()),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            tr(
              'أُخفيت الأوعية والصمامات لإظهار جدران الحجرات. اسحب للتدوير، ومرّر أو باعد إصبعيك للتكبير، واضغط لاختيار حجرة.',
              'Vessels and valves are hidden to show chamber walls. Drag to rotate, scroll or pinch to zoom, and tap a chamber to select it.',
            ),
            style: const TextStyle(color: Color(0xFFB3CBD0), fontSize: 12),
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => launchUrl(
                  Uri.https('creativecommons.org', '/licenses/by-sa/4.0/'),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFB3CBD0),
                ),
                child: const Text(
                  'Z-Anatomy by Lluís Vinent Juanico · CC BY-SA 4.0 · Sectioned at runtime',
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
