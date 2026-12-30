// نموذج الجسم ثلاثي الأبعاد داخل درس «المريض أولًا» (explore.model = "body").
// نفس صفحة تاب التشريح (/body/) ونفس الرسائل الموثّقة في mobile/web/body_explorer/README.md:
//   systems.show {ids} مرة بعد viewer.ready، structure.highlight {id} عند تغيّر المظلَّل،
//   view.reset حين يزول التظليل (مهمة جديدة: الجسم كله من جديد، بلا تحديد)،
//   structures.done {ids} في درس «بناء»: هذه تبقى بلونها والباقي باهت (بلا ids = الألوان العادية)،
//   lesson.stage {look, colors, show, frame} في درس له «مسرح»: أجزاء مختارة مقرَّبة بمظهر درس القلب،
//   و anatomy.selected {id, name, side} من الصفحة = ضغطة الطالب.
// الصفحة تُحمَّل مرة واحدة ما دام الودجت قائمًا (الدرس يبقيه محمّلًا ومخفيًا بين الخطوات).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../body_explorer/body_bridge.dart';
import '../body_explorer/body_surface.dart';
import '../body_explorer/body_url.dart';
import '../l10n/app_language.dart';
import '../learn/heart_bridge.dart' show HeartPartTapped;
import '../profile/profile_theme.dart';

/// `?mode=case`: تخطيط بلا اللوحة الجانبية ولا شيء محمَّل؛ الدرس يختار الأجهزة برسالة.
/// المحتوى إنجليزي، فالعارض إنجليزي دائمًا.
Map<String, String> pfBodyQuery(Map<String, String> theme, {required String sex}) =>
    {'mode': 'case', 'lang': 'en', 'body': sex, ...theme};

/// بطاقة معلومات العارض تغطّي نموذجًا صغيرًا داخل الدرس، والدرس يعرض الاسم بنفسه.
const String pfBodyLessonCss = '#card{display:none!important}';

/// الاسم كما يراه الطالب: "Radius (right)".
String pfBodyName(Map<Object?, Object?> payload) {
  final name = payload['name'];
  final side = payload['side'];
  final text = name is String && name.isNotEmpty ? name : '${payload['id'] ?? ''}';
  return side == 'left' || side == 'right' ? '$text ($side)' : text;
}

class PfBodyView extends StatefulWidget {
  const PfBodyView({
    super.key,
    required this.sex,
    required this.systems,
    required this.highlight,
    required this.visible,
    required this.onPartTapped,
    required this.onLoadFailed,
    this.done,
    this.stage,
    this.surfaceFactory,
  });

  final String sex;
  final List<String> systems;

  /// معرّف البنية المظلَّلة الآن (null = لا شيء جديد).
  final String? highlight;

  /// درس «بناء»: ما يبقى بلونه والباقي باهت. null = الألوان العادية.
  final List<String>? done;

  /// درس له «مسرح»: حمولة lesson.stage للخطوة الحالية. null = لا مسرح (أو لا تغيير في خطوة مخفية).
  final Map<String, Object?>? stage;
  final bool visible;
  final HeartPartTapped onPartTapped;
  final VoidCallback onLoadFailed;
  final BodySurfaceFactory? surfaceFactory; // يُستبدَل في الاختبارات

  static const loadTimeout = Duration(seconds: 60);

  /// صدى structure.highlight: الصفحة تردّ بـanatomy.selected لنفس المعرّف، وليس ضغطة.
  static const echoWindow = Duration(seconds: 3);

  @override
  State<PfBodyView> createState() => _PfBodyViewState();
}

class _PfBodyViewState extends State<PfBodyView> {
  BodySurface? _surface;
  Timer? _timeout;
  bool _started = false;
  bool _ready = false;
  bool _failed = false;
  String? _sent; // آخر معرّف أُرسل للتظليل
  DateTime? _sentAt;
  String? _stageSent; // آخر مسرح أُرسل (JSON)، حتى لا يُعاد إرساله بلا تغيير

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final surface = (widget.surfaceFactory ?? createBodySurface)(
      onMessage: _onMessage,
      onLoadError: _fail,
      background: Theme.of(context).scaffoldBackgroundColor,
    );
    _surface = surface;
    if (surface == null) {
      // منصّة بلا WebView: يُبلَّغ الدرس بعد أول إطار فينتقل إلى البديل.
      WidgetsBinding.instance.addPostFrameCallback((_) => _fail());
      return;
    }
    surface.load(pfBodyQuery(bodyViewerTheme(context), sex: widget.sex));
    surface.setState(shown: widget.visible, interactive: widget.visible);
    _timeout = Timer(PfBodyView.loadTimeout, _fail);
  }

  @override
  void didUpdateWidget(covariant PfBodyView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _surface?.setState(shown: widget.visible && !_failed, interactive: widget.visible);
    if (!listEquals(widget.systems, oldWidget.systems) && _ready) {
      _surface?.send('systems.show', {'ids': widget.systems});
    }
    final doneChanged = !listEquals(widget.done, oldWidget.done);
    _syncStage(); // قبل view.reset: العودة تكون إلى إطار المسرح الجديد
    if (_ready && oldWidget.highlight != null && widget.highlight == null) {
      // مهمة جديدة أو خطوة بلا تظليل: العودة إلى الجسم كله. ضغطة خاطئة لا تمرّ من هنا، فتبقى الكاميرا مكانها.
      _sent = null;
      _sentAt = null;
      _surface?.send('view.reset', const {});
      if (widget.done != null || doneChanged) _sendDone(); // العودة إلى الجسم كله لا تُرجع الألوان
    } else if (_ready && doneChanged) {
      _sendDone();
    }
    _syncHighlight();
  }

  /// المسرح يُرسَل عند تغيّره فقط (مهمة جديدة = أجزاء وتقريب جديدان)، وبعد كل تحميل للصفحة.
  /// داخل المسرح رسالة view.reset تُرجع الكاميرا إلى إطاره، لا إلى الجسم كله.
  void _syncStage({bool force = false}) {
    final stage = widget.stage;
    if (!_ready || stage == null) return;
    final text = jsonEncode(stage);
    if (!force && text == _stageSent) return;
    _stageSent = text;
    _surface?.send('lesson.stage', stage);
  }

  /// ما بُني حتى الآن. يُرسَل بعد كل تحميل للصفحة وبعد كل view.reset، فلا يضيع.
  void _sendDone() {
    final ids = widget.done;
    _surface?.send('structures.done', ids == null ? const {} : {'ids': ids});
  }

  void _syncHighlight() {
    final id = widget.highlight;
    if (!_ready || id == null || id == _sent) return;
    _sent = id;
    _sentAt = DateTime.now();
    _surface?.send('structure.highlight', {'id': id});
  }

  void _onMessage(BodyMessage message) {
    if (!mounted || _failed) return;
    switch (message.type) {
      case 'viewer.ready':
        if (_ready) {
          // الصفحة أُعيد تحميلها (iframe على الويب): ما بُني يُرسَل من جديد، وإلا رجعت الألوان العادية.
          if (widget.done == null && widget.stage == null) return;
          _surface?.addStyle(pfBodyLessonCss);
          _surface?.send('systems.show', {'ids': widget.systems});
          if (widget.done != null) _sendDone();
          _syncStage(force: true);
          _sent = null;
          _syncHighlight();
          return;
        }
        _timeout?.cancel();
        _surface?.addStyle(pfBodyLessonCss);
        _surface?.send('systems.show', {'ids': widget.systems});
        if (widget.done != null) _sendDone();
        setState(() => _ready = true);
        _syncStage(force: true);
        _syncHighlight();
      case 'viewer.error':
        _fail();
      case 'anatomy.selected':
        final id = message.payload['id'];
        if (id is! String) return;
        final at = _sentAt;
        if (id == _sent && at != null && DateTime.now().difference(at) < PfBodyView.echoWindow) {
          _sentAt = null; // الصدى مرة واحدة؛ ضغطة لاحقة على نفس البنية تمرّ
          return;
        }
        _sent = id; // الصفحة ظلّلتها بنفسها
        _sentAt = null;
        widget.onPartTapped(id, pfBodyName(message.payload));
    }
  }

  void _fail() {
    if (!mounted || _failed) return;
    _timeout?.cancel();
    _failed = true;
    widget.onLoadFailed();
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _surface?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surface = _surface;
    if (surface == null) return const SizedBox.shrink();
    return Stack(
      fit: StackFit.expand,
      children: [
        surface.build(),
        if (!_ready)
          ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Center(
              child: CircularProgressIndicator(color: pTeal, semanticsLabel: tr('جارٍ التحميل', 'Loading')),
            ),
          ),
      ],
    );
  }
}
