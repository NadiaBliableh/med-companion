import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import 'anatomy/heart_structure_catalog.dart';
import 'heart_bridge.dart';
import 'heart_url.dart';
import 'heart_webview.dart';

enum _ViewerStatus { loading, ready, error }

/// مستكشف القلب على أندرويد/iOS: نفس صفحة iframe الويب من الخادم (/heart/) داخل
/// WebView، بنفس ظرف الرسائل {channel, version, attempt, type, payload}.
/// السلوك والواجهة مطابقان لـheart_explorer_view_web.dart.
class HeartExplorerWebView extends StatefulWidget {
  const HeartExplorerWebView({
    super.key,
    this.view,
    this.lessonId,
    this.simulationState,
    this.onStructureSelected,
    this.onLoadFailed,
    this.lesson = false,
    this.visible = true,
    this.onPartTapped,
  });
  final String? view;
  final int? lessonId;
  final Map<String, Object?>? simulationState;
  final ValueChanged<String>? onStructureSelected;

  /// اختياري: يُستدعى مرة عند فشل تحميل العارض ليعرض المستضيف بديله.
  /// بدونه يعرض العارض رسالته وزر «إعادة المحاولة» كما كان.
  final VoidCallback? onLoadFailed;

  /// درس «المريض أولًا»: الصفحة تُبلغ عن كل ضغطة (حتى ما لا معرّف له) والدرس يملك التظليل.
  final bool lesson;

  /// false: الخطوة الحالية بلا نموذج. يبقى محمَّلًا لكنه لا يُرسم ولا يستقبل اللمس.
  final bool visible;

  /// اسم الجزء المضغوط في الملف، ومعرّفه إن كان في القاموس.
  final HeartPartTapped? onPartTapped;

  @override
  State<HeartExplorerWebView> createState() => _HeartExplorerWebViewState();
}

class _HeartExplorerWebViewState extends State<HeartExplorerWebView> {
  late final Uri _base = heartBaseUri();
  late final HeartWebViewSession _session;
  Timer? _loadTimeout;
  int _attempt = 0;
  _ViewerStatus _status = _ViewerStatus.loading;
  String? _error;
  String? _selected;

  @override
  void initState() {
    super.initState();
    _session = HeartWebViewSession(
      base: _base,
      onMessage: _onMessage,
      onLoadError: () => _fail('network'),
    );
    _loadViewer();
  }

  void _loadViewer() {
    _loadTimeout?.cancel();
    _attempt++;
    _session.load(
      buildHeartUri(
        base: _base,
        page: heartViewerPage,
        query: heartViewerQuery(
          view: widget.view,
          lessonId: widget.lessonId,
          simulationState: widget.simulationState,
          lesson: widget.lesson,
          attempt: _attempt,
        ),
      ),
    );
    _loadTimeout = Timer(const Duration(seconds: 20), () => _fail('timeout'));
  }

  void _fail(String code) {
    if (!mounted || _status == _ViewerStatus.error) return;
    _loadTimeout?.cancel();
    setState(() {
      _status = _ViewerStatus.error;
      _error = code;
    });
    widget.onLoadFailed?.call();
  }

  void _retry() {
    setState(() {
      _status = _ViewerStatus.loading;
      _error = null;
      _selected = null;
    });
    _loadViewer();
  }

  String get _errorMessage => switch (_error) {
    'timeout' => tr(
      'استغرق تحميل مستكشف القلب وقتًا طويلًا.',
      'The heart explorer took too long to load.',
    ),
    'model_load_failed' => tr(
      'تعذّر تحميل نموذج القلب التشريحي.',
      'The anatomical heart model could not be loaded.',
    ),
    'network' => tr(
      'تعذّر الوصول إلى مستكشف القلب. يرجى التأكد من الاتصال ثم إعادة المحاولة.',
      'The heart explorer could not be reached. Please check the connection and try again.',
    ),
    _ => tr(
      'تعذّر تشغيل مستكشف القلب ثلاثي الأبعاد.',
      'The 3D heart explorer could not start.',
    ),
  };

  @override
  void didUpdateWidget(covariant HeartExplorerWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (jsonEncode(widget.simulationState) !=
            jsonEncode(oldWidget.simulationState) ||
        widget.lessonId != oldWidget.lessonId) {
      _send('simulation.update', {
        'lessonId': widget.lessonId,
        ...?widget.simulationState,
      });
    }
    if (widget.visible != oldWidget.visible) {
      _send('viewer.active', {'active': widget.visible});
    }
  }

  void _onMessage(String raw) {
    if (!mounted || _status == _ViewerStatus.error) return;
    final envelope = parseHeartEnvelope(raw, attempt: _attempt);
    if (envelope == null) return;
    final payload = envelope.payload;
    switch (envelope.type) {
      case 'viewer.ready':
        if (_status != _ViewerStatus.loading) return;
        _loadTimeout?.cancel();
        setState(() => _status = _ViewerStatus.ready);
        if (widget.simulationState != null) {
          _send('simulation.update', {
            'lessonId': widget.lessonId,
            ...?widget.simulationState,
          });
        }
        if (!widget.visible) _send('viewer.active', {'active': false});
      case 'viewer.error':
        _fail(
          payload['code'] == 'model_load_failed'
              ? 'model_load_failed'
              : 'viewer_init_failed',
        );
      case 'anatomy.selected':
        final id = payload['structureId'];
        final part = heartPartName(payload);
        if (_status == _ViewerStatus.ready && part != null) {
          widget.onPartTapped?.call(
            id is String && HeartStructureCatalog.supports(id) ? id : null,
            part,
          );
        }
        if (_status == _ViewerStatus.ready &&
            id is String &&
            HeartStructureCatalog.supports(id)) {
          setState(() => _selected = id);
          widget.onStructureSelected?.call(id);
        }
    }
  }

  void _send(String type, Map<String, Object?> payload) {
    if (_status != _ViewerStatus.ready) return;
    final envelope = encodeHeartCommand(type, payload, attempt: _attempt);
    if (envelope.length > heartBridgeMaxLength) return; // الصفحة سترفضه أصلًا
    _session.run(heartCommandScript(envelope));
  }

  @override
  void dispose() {
    _loadTimeout?.cancel();
    unawaited(_session.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Offstage(
        offstage: _status == _ViewerStatus.error || !widget.visible,
        child: HeartWebViewWidget(session: _session),
      ),
      if (_status == _ViewerStatus.loading && widget.visible)
        const ColoredBox(
          color: Color(0xff050608),
          child: Center(child: CircularProgressIndicator()),
        ),
      if (_status == _ViewerStatus.error && widget.visible)
        ColoredBox(
          color: const Color(0xff050608),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    liveRegion: true,
                    label: _errorMessage,
                    excludeSemantics: true,
                    child: Text(
                      _errorMessage,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                  TextButton(
                    onPressed: _retry,
                    child: Text(tr('إعادة المحاولة', 'Retry')),
                  ),
                ],
              ),
            ),
          ),
        ),
      if (_status == _ViewerStatus.ready &&
          !widget.lesson &&
          widget.lessonId != null &&
          widget.lessonId != 3 &&
          widget.onStructureSelected != null)
        Positioned(
          left: 10,
          bottom: 10,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xdd071116),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              child: Text(
                _selected == null
                    ? 'Tap anatomy to select'
                    : 'Selected: ${_selected!.replaceAll('_', ' ')}',
                style: const TextStyle(color: Color(0xffb9d4dc), fontSize: 12),
              ),
            ),
          ),
        ),
    ],
  );
}
