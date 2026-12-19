import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../profile/profile_theme.dart';
import 'prep_lesson_screen.dart';
import 'prep_models.dart';
import 'prep_progress.dart';
import 'prep_repository.dart';
import 'prep_screens.dart';

/// معرّف درس OSCE Prep كما يصل من تقرير المحطة (im.cvs.chest-pain). غير ذلك يُرفض.
final RegExp prepLessonIdPattern = RegExp(r'^[a-z0-9]+(?:[.\-][a-z0-9]+)*$');

bool isPrepLessonId(String id) => id.length <= 100 && prepLessonIdPattern.hasMatch(id);

/// يفتح درسًا بمعرّفه من الفهرس (رابط «درس OSCE Prep» في التقرير النهائي للمحطة).
/// معرّف غير موجود أو درس غير متاح ⇒ رسالة، بلا تعطّل.
class PrepLessonByIdScreen extends StatefulWidget {
  const PrepLessonByIdScreen({
    super.key,
    required this.lessonId,
    this.repository,
    this.loadCases,
    this.progressStore,
  });
  final String lessonId;
  final PrepRepository? repository; // null = ملفات التطبيق (rootBundle)
  final PrepCaseLoader? loadCases;
  final PrepProgressStore? progressStore;

  @override
  State<PrepLessonByIdScreen> createState() => _PrepLessonByIdScreenState();
}

class _PrepLessonByIdScreenState extends State<PrepLessonByIdScreen> {
  late final PrepRepository _repo = widget.repository ?? PrepRepository();
  late Future<PrepLessonRef?> _future = _find();

  Future<PrepLessonRef?> _find() async {
    if (!isPrepLessonId(widget.lessonId)) return null;
    final ref = (await _repo.catalog()).lessonById(widget.lessonId);
    return ref != null && ref.available ? ref : null;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PrepLessonRef?>(
      future: _future,
      builder: (context, snap) {
        final ref = snap.data;
        if (ref != null) {
          return PrepLessonScreen(
            lessonRef: ref,
            repository: _repo,
            loadCases: widget.loadCases,
            progressStore: widget.progressStore,
          );
        }
        return PrepScaffold(
          title: tr('التحضير لـOSCE', 'OSCE Prep'),
          child: snap.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator(color: pTeal))
              : snap.hasError
                  ? ErrorRetry(
                      message: tr('تعذّر تحميل الدرس.', 'Could not load the lesson.'),
                      retryLabel: tr('إعادة المحاولة', 'Retry'),
                      onRetry: () => setState(() => _future = _find()),
                    )
                  : Center(
                      key: const ValueKey('prep-lesson-missing'),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          tr('هذا الدرس غير متاح حاليًا.', 'This lesson is not available yet.'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: pMuted, fontSize: 15),
                        ),
                      ),
                    ),
        );
      },
    );
  }
}
