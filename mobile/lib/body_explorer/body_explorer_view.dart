import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../profile/profile_theme.dart';
import 'body_bridge.dart';
import 'body_surface.dart';
import 'body_url.dart';

enum _Status { loading, ready, error }

/// العارض نفسه: تحميل، جاهز، أو رسالة مع «إعادة المحاولة».
/// تغيّر الثيم يُرسَل برسالة theme.set فيبقى المكان؛ تغيّر اللغة يعيد التحميل لأن
/// العارض يقرأ `lang` من العنوان فقط.
class BodyExplorerView extends StatefulWidget {
  const BodyExplorerView({
    super.key,
    required this.language,
    required this.active,
  });
  final String language;

  /// التاب ظاهر الآن.
  final bool active;

  /// أول فتح يحمّل نحو 5 MB على شبكة الموبايل، فالمهلة أطول من مهلة القلب.
  static const loadTimeout = Duration(seconds: 60);

  @override
  State<BodyExplorerView> createState() => _BodyExplorerViewState();
}

class _BodyExplorerViewState extends State<BodyExplorerView> {
  BodySurface? _surface;
  Timer? _timeout;
  _Status _status = _Status.loading;
  String? _error;
  String? _language;
  Map<String, String> _theme = const {};
  Map<String, String> _sentTheme = const {};
  bool _started = false;
  bool _onTop = true; // لا شاشة ولا نافذة فوق التاب

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _theme = bodyViewerTheme(context);
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (!_started) {
      _started = true;
      _surface = createBodySurface(
        onMessage: _onMessage,
        onLoadError: () => _fail('network'),
        background: Theme.of(context).scaffoldBackgroundColor,
      );
      _load();
    } else {
      _syncTheme();
    }
    _syncSurface();
  }

  @override
  void didUpdateWidget(covariant BodyExplorerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // اللغة تتغيّر من تاب آخر: إعادة التحميل تنتظر الرجوع لهذا التاب.
    if (widget.active && widget.language != _language) {
      _status = _Status.loading;
      _load();
    }
    _syncSurface();
  }

  void _load() {
    if (_surface == null) return;
    _timeout?.cancel();
    _error = null;
    _language = widget.language;
    _sentTheme = _theme;
    _surface!.load(bodyViewerQuery(language: widget.language, theme: _theme));
    _timeout = Timer(BodyExplorerView.loadTimeout, () => _fail('timeout'));
  }

  void _syncTheme() {
    if (_status != _Status.ready || mapEquals(_theme, _sentTheme)) return;
    _sentTheme = _theme;
    _surface?.send('theme.set', _theme);
  }

  void _syncSurface() => _surface?.setState(
    shown: widget.active && _status != _Status.error,
    interactive: _onTop,
  );

  void _onMessage(BodyMessage message) {
    if (!mounted || _status == _Status.error) return;
    switch (message.type) {
      case 'viewer.ready':
        if (_status != _Status.loading) return;
        _timeout?.cancel();
        setState(() => _status = _Status.ready);
        _syncTheme();
      case 'viewer.error':
        _fail('viewer');
    }
  }

  void _fail(String code) {
    if (!mounted || _status == _Status.error) return;
    _timeout?.cancel();
    setState(() {
      _status = _Status.error;
      _error = code;
    });
    _syncSurface();
  }

  void _retry() {
    setState(() => _status = _Status.loading);
    _load();
    _syncSurface();
  }

  String get _message => switch (_error) {
    'network' => tr(
      'تعذّر الوصول إلى نموذج الجسم. يرجى التأكد من الاتصال ثم إعادة المحاولة.',
      'The body model could not be reached. Please check the connection and try again.',
    ),
    'timeout' => tr(
      'استغرق تحميل نموذج الجسم وقتًا طويلًا. يرجى التأكد من الاتصال ثم إعادة المحاولة.',
      'The body model took too long to load. Please check the connection and try again.',
    ),
    _ => tr(
      'تعذّر تشغيل نموذج الجسم ثلاثي الأبعاد.',
      'The 3D body model could not start.',
    ),
  };

  @override
  void dispose() {
    _timeout?.cancel();
    _surface?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surface = _surface;
    final background = Theme.of(context).scaffoldBackgroundColor;
    if (surface == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            tr(
              'نموذج الجسم ثلاثي الأبعاد متاح على الويب وأندرويد وiOS.',
              'The 3D body model is available on web, Android and iOS.',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4),
          ),
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: !kIsWeb && _status == _Status.error,
          child: surface.build(),
        ),
        if (_status == _Status.loading)
          ColoredBox(
            color: background,
            child: Center(
              child: CircularProgressIndicator(
                color: pTeal,
                semanticsLabel: tr('جارٍ التحميل', 'Loading'),
              ),
            ),
          ),
        if (_status == _Status.error)
          ColoredBox(
            color: background,
            child: Center(
              child: SingleChildScrollView(
                child: Semantics(
                  liveRegion: true,
                  child: ErrorRetry(
                    message: _message,
                    retryLabel: tr('إعادة المحاولة', 'Retry'),
                    onRetry: _retry,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
