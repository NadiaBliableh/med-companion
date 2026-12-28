import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import '../l10n/app_language.dart';
import 'anatomy/heart_structure_catalog.dart';
import 'heart_bridge.dart' show HeartPartTapped, heartPartName;

int _nextViewId = 0;

enum _ViewerStatus { loading, ready, error }

/// Existing same-origin anatomical viewer with a versioned postMessage bridge.
/// Commands and events use {channel, version, type, payload}; messages are
/// accepted only from this iframe and this application's origin.
Widget heartExplorerView({
  String? view,
  int? lessonId,
  Map<String, Object?>? simulationState,
  ValueChanged<String>? onStructureSelected,
  VoidCallback? onLoadFailed,
  bool lesson = false,
  bool visible = true,
  HeartPartTapped? onPartTapped,
}) => _HeartExplorerFrame(
  view: view,
  lessonId: lessonId,
  simulationState: simulationState,
  onStructureSelected: onStructureSelected,
  onLoadFailed: onLoadFailed,
  lesson: lesson,
  visible: visible,
  onPartTapped: onPartTapped,
);

class _HeartExplorerFrame extends StatefulWidget {
  const _HeartExplorerFrame({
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

  /// Optional: called once when the viewer fails to load, so the host can show
  /// its own fallback. Without it the viewer shows its error and Retry as before.
  final VoidCallback? onLoadFailed;

  /// درس «المريض أولًا»: الصفحة تُبلغ عن كل ضغطة (حتى ما لا معرّف له) والدرس يملك التظليل.
  final bool lesson;

  /// false: الخطوة الحالية بلا نموذج. يبقى محمَّلًا لكنه لا يُرسم ولا يستقبل اللمس.
  final bool visible;

  /// اسم الجزء المضغوط في الملف، ومعرّفه إن كان في القاموس.
  final HeartPartTapped? onPartTapped;

  @override
  State<_HeartExplorerFrame> createState() => _HeartExplorerFrameState();
}

class _HeartExplorerFrameState extends State<_HeartExplorerFrame> {
  late final String _viewType;
  late final web.HTMLIFrameElement _frame;
  late final StreamSubscription<web.MessageEvent> _messages;
  Timer? _loadTimeout;
  int _attempt = 0;
  _ViewerStatus _status = _ViewerStatus.loading;
  String? _error;
  String? _selected;

  @override
  void initState() {
    super.initState();
    final id = _nextViewId++;
    _viewType = 'med-companion-heart-simulation-$id';
    _frame = web.HTMLIFrameElement()
      ..id = _viewType
      ..title = 'Interactive anatomical heart model'
      ..allow = 'fullscreen';
    _frame.style
      ..border = '0'
      ..width = '100%'
      ..height = '100%';
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (_) => _frame);
    _messages = web.window.onMessage.listen(_onMessage);
    _syncVisible();
    _loadViewer();
  }

  // An iframe reloads when Flutter stops painting it, so on steps without the model
  // it stays painted but hidden and deaf to touch.
  void _syncVisible() {
    final shown = widget.visible && _status != _ViewerStatus.error;
    _frame.style.visibility = shown ? 'visible' : 'hidden';
    _frame.style.pointerEvents = shown ? 'auto' : 'none';
  }

  void _loadViewer() {
    _loadTimeout?.cancel();
    _attempt++;
    final query = {
      if (widget.lessonId != null) 'embed': '1',
      if (widget.lessonId == 2) 'valveLab': '1',
      if (widget.lessonId == 3) 'circulationLab': '1',
      if (widget.lessonId == 4 && widget.simulationState?['cardiac'] == true)
        'cardiacLab': '1',
      if (widget.lesson) 'lesson': '1',
      'view': ?widget.view,
      'attempt': '$_attempt',
    };
    _frame.src = Uri(
      path: 'heart_explorer/heart-natural-separated.html',
      queryParameters: query,
    ).toString();
    _loadTimeout = Timer(const Duration(seconds: 20), () => _fail('timeout'));
  }

  void _fail(String code) {
    if (!mounted || _status == _ViewerStatus.error) return;
    _loadTimeout?.cancel();
    setState(() {
      _status = _ViewerStatus.error;
      _error = code;
    });
    _syncVisible();
    widget.onLoadFailed?.call();
  }

  void _retry() {
    setState(() {
      _status = _ViewerStatus.loading;
      _error = null;
      _selected = null;
    });
    _syncVisible();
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
    _ => tr(
      'تعذّر تشغيل مستكشف القلب ثلاثي الأبعاد.',
      'The 3D heart explorer could not start.',
    ),
  };

  @override
  void didUpdateWidget(covariant _HeartExplorerFrame oldWidget) {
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
      _syncVisible();
      _send('viewer.active', {'active': widget.visible});
    }
  }

  void _onMessage(web.MessageEvent event) {
    final target = _frame.contentWindow;
    final message = event.data;
    // Compare the browser WindowProxy objects, including in debug builds.
    if (!mounted ||
        _status == _ViewerStatus.error ||
        target == null ||
        event.origin != web.window.location.origin ||
        !event.source.strictEquals(target).toDart ||
        !message.isA<JSString>()) {
      return;
    }
    try {
      final data = jsonDecode((message as JSString).toDart);
      if (data is! Map<String, dynamic> ||
          data['channel'] != 'med-companion-heart' ||
          data['version'] != 1 ||
          data['attempt'] != '$_attempt' ||
          data['payload'] is! Map<String, dynamic>) {
        return;
      }
      final payload = data['payload'] as Map<String, dynamic>;
      switch (data['type']) {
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
    } on FormatException {
      // Ignore malformed data from the embedded document.
    }
  }

  void _send(String type, Map<String, Object?> payload) {
    final target = _frame.contentWindow;
    if (target == null || _status != _ViewerStatus.ready) return;
    target.postMessage(
      jsonEncode({
        'channel': 'med-companion-heart',
        'version': 1,
        'attempt': '$_attempt',
        'type': type,
        'payload': payload,
      }).toJS,
      web.window.location.origin.toJS,
    );
  }

  @override
  void dispose() {
    _loadTimeout?.cancel();
    _messages.cancel();
    _frame.src = 'about:blank';
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      HtmlElementView(viewType: _viewType),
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
