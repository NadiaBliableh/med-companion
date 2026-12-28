// التكيّف مع العرض (آيباد، التقسيم، الدوران): المكان الوحيد لأحجام النافذة وعروض المحتوى.
// القرار بالعرض المتاح لا بنوع الجهاز، بفئات Material: compact < 600، medium 600–839،
// expanded ≥ 840. الهاتف (compact) يبقى كما كان: عمود واحد بنفس الهوامش.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

enum WindowSize {
  compact,
  medium,
  expanded;

  static const double mediumFrom = 600;
  static const double expandedFrom = 840;

  static WindowSize forWidth(double width) =>
      width < mediumFrom ? compact : (width < expandedFrom ? medium : expanded);

  /// عرض النافذة كلها. داخل عمود أو لوحة: [forWidth] مع عرض LayoutBuilder.
  static WindowSize of(BuildContext context) => forWidth(MediaQuery.sizeOf(context).width);
}

/// هامش جانبي حول القوائم والشبكات (أكبر قيمة مستعملة في الشاشات).
const double pageMargin = 20;

/// أقصى عرض للمحتوى حسب نوعه.
abstract final class PageWidth {
  /// نماذج (دخول، حساب): ضيقة وفي الوسط.
  static const double form = 520;

  /// نص للقراءة، أسئلة: نحو 80 حرفًا في السطر.
  static const double text = 680;

  /// نص بجانب نموذج 3D أو عمودان.
  static const double panes = 1200;

  /// شبكات البطاقات.
  static const double grid = 1200;
}

/// عدد أعمدة شبكة بطاقات: ما يتّسع له العرض دون أن يضيق العمود عن [minItemWidth] (يكبر مع
/// حجم الخط)، بحد [maxColumns] وبعدد البطاقات. الهاتف عمود واحد دائمًا؛ مع القيم الافتراضية
/// تخرج نافذة medium بعمودين و expanded بثلاثة.
int gridColumns(
  double width, {
  required int count,
  int maxColumns = 3,
  double minItemWidth = 270,
  double spacing = 12,
  double textScale = 1,
}) {
  if (width < WindowSize.mediumFrom - 2 * pageMargin) return 1; // نافذة compact بهوامشها
  final item = minItemWidth * textScale.clamp(1, 2);
  final fits = ((width + spacing) / (item + spacing)).floor();
  return math.max(1, [maxColumns, fits, count].reduce(math.min));
}

double textScaleOf(BuildContext context) => MediaQuery.textScalerOf(context).scale(14) / 14;

/// ارتفاع عارض ثلاثي الأبعاد داخل صفحة تُمرَّر: [phone] كما هو على الهاتف وعلى الشاشات
/// القصيرة، ويكبر مع ارتفاع التابلت.
double modelHeight(BuildContext context, double phone, {double share = 0.45, double max = 640}) {
  final size = MediaQuery.sizeOf(context);
  if (WindowSize.forWidth(size.width) == WindowSize.compact) return phone;
  return math.max(phone, math.min(size.height * share, max));
}

/// محتوى للقراءة داخل صفحة عريضة: عمود في الوسط لا يتجاوز [maxWidth].
class ReadingWidth extends StatelessWidget {
  const ReadingWidth({super.key, required this.child, this.maxWidth = PageWidth.text + 2 * pageMargin});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      );
}

/// بطاقات في شبكة: صفوف متساوية الارتفاع، وعمود واحد على الهاتف. الأبناء يبقون في مكانهم
/// من الشجرة حين يتغيّر عدد الأعمدة، فلا تضيع حالة بطاقة عند الدوران.
class AdaptiveGrid extends StatelessWidget {
  const AdaptiveGrid({
    super.key,
    required this.children,
    this.maxColumns = 3,
    this.minItemWidth = 270,
    this.spacing = 12,
  });
  final List<Widget> children;
  final int maxColumns;
  final double minItemWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) => _Grid(
        maxColumns: maxColumns,
        minItemWidth: minItemWidth,
        spacing: spacing,
        textScale: textScaleOf(context),
        textDirection: Directionality.of(context),
        children: children,
      );
}

class _Grid extends MultiChildRenderObjectWidget {
  const _Grid({
    required this.maxColumns,
    required this.minItemWidth,
    required this.spacing,
    required this.textScale,
    required this.textDirection,
    required super.children,
  });
  final int maxColumns;
  final double minItemWidth;
  final double spacing;
  final double textScale;
  final TextDirection textDirection;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGrid(maxColumns, minItemWidth, spacing, textScale, textDirection);

  @override
  void updateRenderObject(BuildContext context, _RenderGrid renderObject) =>
      renderObject.update(maxColumns, minItemWidth, spacing, textScale, textDirection);
}

class _GridParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderGrid extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _GridParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _GridParentData> {
  _RenderGrid(this._maxColumns, this._minItemWidth, this._spacing, this._textScale, this._direction);

  int _maxColumns;
  double _minItemWidth;
  double _spacing;
  double _textScale;
  TextDirection _direction;

  void update(int maxColumns, double minItemWidth, double spacing, double textScale, TextDirection direction) {
    if (maxColumns == _maxColumns &&
        minItemWidth == _minItemWidth &&
        spacing == _spacing &&
        textScale == _textScale &&
        direction == _direction) {
      return;
    }
    _maxColumns = maxColumns;
    _minItemWidth = minItemWidth;
    _spacing = spacing;
    _textScale = textScale;
    _direction = direction;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _GridParentData) child.parentData = _GridParentData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    assert(width.isFinite, 'AdaptiveGrid needs a bounded width');
    final columns = gridColumns(width,
        count: childCount,
        maxColumns: _maxColumns,
        minItemWidth: _minItemWidth,
        spacing: _spacing,
        textScale: _textScale);
    final item = (width - _spacing * (columns - 1)) / columns;
    final boxes = getChildrenAsList();
    var y = 0.0;
    for (var start = 0; start < boxes.length; start += columns) {
      final row = boxes.sublist(start, math.min(start + columns, boxes.length));
      var height = 0.0;
      for (final box in row) {
        box.layout(BoxConstraints.tightFor(width: item), parentUsesSize: true);
        height = math.max(height, box.size.height);
      }
      for (var c = 0; c < row.length; c++) {
        // الصف كله بارتفاع أطول بطاقة فيه.
        if (row[c].size.height != height) {
          row[c].layout(BoxConstraints.tightFor(width: item, height: height), parentUsesSize: true);
        }
        final x = c * (item + _spacing);
        (row[c].parentData! as _GridParentData).offset =
            Offset(_direction == TextDirection.rtl ? width - x - item : x, y);
      }
      y += height + _spacing;
    }
    size = constraints.constrain(Size(width, boxes.isEmpty ? 0 : y - _spacing));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
