// نوع كل بطاقة في «تعلّم» وحالتها: أيقونة واحدة وكلمة قصيرة واحدة، نفسها في كل مكان.
import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';

/// نوع المحتوى كما يراه الطالب.
enum LearnKind {
  lesson(Icons.menu_book_outlined),
  lab(Icons.science_outlined),
  practice(Icons.quiz_outlined),
  oscePrep(Icons.fact_check_outlined),
  patient(Icons.person_outline),
  model3d(Icons.view_in_ar);

  const LearnKind(this.icon);
  final IconData icon;

  String get label => switch (this) {
        LearnKind.lesson => tr('درس', 'Lesson'),
        LearnKind.lab => tr('مختبر', 'Lab'),
        LearnKind.practice => tr('تدريب', 'Practice'),
        LearnKind.oscePrep => tr('تحضير OSCE', 'OSCE Prep'),
        LearnKind.patient => tr('مريض', 'Patient'),
        LearnKind.model3d => tr('نموذج 3D', '3D model'),
      };
}

/// حالة البطاقة عند هذا الحساب على هذا الجهاز.
enum LearnState {
  fresh(Icons.fiber_new_outlined),
  started(Icons.timelapse),
  finished(Icons.check_circle);

  const LearnState(this.icon);
  final IconData icon;

  String get label => switch (this) {
        LearnState.fresh => tr('جديد', 'New'),
        LearnState.started => tr('تم البدء', 'Started'),
        LearnState.finished => tr('مكتمل', 'Finished'),
      };
}

const Color learnFinishedColor = Color(0xFF34D399); // نفس أخضر «مكتمل» في البطاقات

/// أيقونة النوع وكلمته.
class LearnKindBadge extends StatelessWidget {
  const LearnKindBadge(this.kind, {super.key, this.color = pTeal});
  final LearnKind kind;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(kind.icon, color: color, size: 15),
          const SizedBox(width: 4),
          Flexible(
            child: Text(kind.label, style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
        ],
      );
}

/// علامة الحالة: جديد، تم البدء، مكتمل.
class LearnStateMark extends StatelessWidget {
  const LearnStateMark(this.state, {super.key});
  final LearnState state;

  @override
  Widget build(BuildContext context) {
    final color = switch (state) {
      LearnState.fresh => pMuted,
      LearnState.started => pTeal,
      LearnState.finished => learnFinishedColor,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(state.icon, color: color, size: 15),
        const SizedBox(width: 4),
        Flexible(
          child: Text(state.label, style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}

/// سطر البطاقة: النوع ثم الحالة. [state] = null: النوع فقط.
class LearnKindLine extends StatelessWidget {
  const LearnKindLine({super.key, required this.kind, this.state});
  final LearnKind kind;
  final LearnState? state;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          LearnKindBadge(kind),
          if (state != null) LearnStateMark(state!),
        ],
      );
}
