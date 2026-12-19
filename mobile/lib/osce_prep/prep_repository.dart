import 'dart:convert';

import 'package:flutter/services.dart';

import 'prep_models.dart';

/// يقرأ محتوى OSCE Prep من ملفات JSON في assets (لا محتوى مكتوب داخل الكود).
class PrepRepository {
  PrepRepository({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  static const String catalogAsset = 'assets/osce_prep/catalog.json';

  final AssetBundle _bundle;

  /// مصدر الملفات نفسه، لتحميل صور الأقسام من حيث يُحمَّل الدرس.
  AssetBundle get bundle => _bundle;
  PrepCatalog? _catalog;

  Future<PrepCatalog> catalog() async {
    return _catalog ??= PrepCatalog.fromJson(
        jsonDecode(await _bundle.loadString(catalogAsset)) as Map<String, dynamic>);
  }

  Future<PrepLesson> lesson(PrepLessonRef ref) async {
    final asset = ref.asset;
    if (asset == null) throw StateError('lesson ${ref.id} has no content file');
    final lesson = PrepLesson.fromJson(
        jsonDecode(await _bundle.loadString(asset)) as Map<String, dynamic>);
    if (lesson.id != ref.id) {
      throw StateError('lesson file id "${lesson.id}" does not match "${ref.id}"');
    }
    return lesson;
  }
}
