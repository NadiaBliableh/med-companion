import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:web/web.dart' as web;

import '../l10n/app_language.dart';

Widget chamberCutaway({
  required String? chamber,
  required String tone,
  required ValueChanged<String?> onSelect,
  required Widget fallback,
}) => _Cutaway(chamber, tone, onSelect, fallback);

class _Cutaway extends StatefulWidget {
  const _Cutaway(this.chamber, this.tone, this.onSelect, this.fallback);

  final String? chamber;
  final String tone;
  final ValueChanged<String?> onSelect;
  final Widget fallback;

  @override
  State<_Cutaway> createState() => _CutawayState();
}

class _CutawayState extends State<_Cutaway> {
  static const _channel = 'med-companion-chamber-cutaway';
  static const _chambers = {
    'right_atrium',
    'right_ventricle',
    'left_atrium',
    'left_ventricle',
  };
  web.HTMLIFrameElement? _frame;
  late final StreamSubscription<web.MessageEvent> _messages;
  Timer? _timeout;
  bool _ready = false;
  bool _diagram = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _messages = web.window.onMessage.listen(_receive);
  }

  void _receive(web.MessageEvent event) {
    final source = _frame?.contentWindow;
    final data = event.data;
    if (!mounted ||
        source == null ||
        event.origin != web.window.location.origin ||
        !event.source.strictEquals(source).toDart ||
        !data.isA<JSString>()) {
      return;
    }
    final encoded = (data as JSString).toDart;
    if (encoded.length > 1024) return;
    try {
      final message = jsonDecode(encoded);
      if (message is! Map<String, dynamic> || message['channel'] != _channel) {
        return;
      }
      switch (message['type']) {
        case 'ready':
          _timeout?.cancel();
          setState(() => _ready = true);
          _sendSelection();
        case 'error':
          _showDiagram(failed: true);
        case 'select':
          final id = message['chamber'];
          if (_ready &&
              (id == null || id is String && _chambers.contains(id))) {
            widget.onSelect(id as String?);
          }
      }
    } on FormatException {
      return;
    }
  }

  void _sendSelection() {
    if (!_ready) return;
    _frame?.contentWindow?.postMessage(
      jsonEncode({
        'channel': _channel,
        'type': 'highlight',
        'chamber': widget.chamber,
        'tone': widget.tone,
      }).toJS,
      web.window.location.origin.toJS,
    );
  }

  @override
  void didUpdateWidget(covariant _Cutaway oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chamber != widget.chamber || oldWidget.tone != widget.tone) {
      _sendSelection();
    }
  }

  void _showDiagram({bool failed = false}) {
    _timeout?.cancel();
    _frame?.src = 'about:blank';
    _frame = null;
    setState(() {
      _ready = false;
      _diagram = true;
      _failed = failed;
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _messages.cancel();
    _frame?.src = 'about:blank';
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_diagram) ...[
        if (_failed)
          Text(
            tr(
              'تعذّر تحميل النموذج ثلاثي الأبعاد.',
              'The 3D model could not load.',
            ),
          ),
        widget.fallback,
        TextButton(
          onPressed: () => setState(() => _diagram = false),
          child: Text(tr('إعادة المحاولة', 'Retry 3D cutaway')),
        ),
      ] else ...[
        SizedBox(
          height: 360,
          child: Stack(
            fit: StackFit.expand,
            children: [
              HtmlElementView.fromTagName(
                tagName: 'iframe',
                onElementCreated: (element) {
                  if (!mounted || _diagram) return;
                  final frame = element as web.HTMLIFrameElement;
                  _frame = frame;
                  frame.title = tr(
                    'مقطع تفاعلي لحجرات القلب',
                    'Interactive heart chamber cutaway',
                  );
                  frame.style
                    ..width = '100%'
                    ..height = '100%'
                    ..border = '0';
                  frame.src = 'heart_explorer/chamber-cutaway.html';
                  _timeout = Timer(
                    const Duration(seconds: 20),
                    () => _showDiagram(failed: true),
                  );
                },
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
