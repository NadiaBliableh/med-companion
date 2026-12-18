/// GET /learning/lessons/{id} : تفاصيل الدرس (أقسام مرتّبة + مسرد + مصادر).
/// يطابق backend/docs/heart-chambers-lesson-13.json. العناوين إنجليزية دائمًا.
library;

int _int(dynamic v) => (v as num?)?.toInt() ?? 0;

class Segment {
  const Segment({required this.text, this.termId});
  final String text;
  final String? termId; // غير null => كلمة قابلة للنقر تشير لمصطلح في terms

  factory Segment.fromJson(Map<String, dynamic> j) => Segment(
        text: (j['text'] ?? '') as String,
        termId: j['term_id'] as String?,
      );
}

class Comparison {
  const Comparison({required this.columns, required this.rows});
  final List<String> columns;
  final List<List<String>> rows;

  factory Comparison.fromJson(Map<String, dynamic> j) => Comparison(
        columns: ((j['columns'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        rows: ((j['rows'] as List?) ?? const [])
            .map((r) => ((r as List?) ?? const [])
                .map((e) => e.toString())
                .toList())
            .toList(),
      );
}

class ThinkReveal {
  const ThinkReveal({required this.prompt, required this.explanation});
  final String prompt;
  final String explanation;

  factory ThinkReveal.fromJson(Map<String, dynamic> j) => ThinkReveal(
        prompt: (j['prompt'] ?? '') as String,
        explanation: (j['explanation'] ?? '') as String,
      );
}

class GlossaryTerm {
  const GlossaryTerm({required this.id, required this.definition, this.plural});
  final String id;
  final String definition;
  final String? plural;

  factory GlossaryTerm.fromJson(Map<String, dynamic> j) => GlossaryTerm(
        id: (j['id'] ?? '') as String,
        definition: (j['definition'] ?? '') as String,
        plural: j['plural'] as String?,
      );
}

class LessonSource {
  const LessonSource({required this.title, required this.url});
  final String title;
  final String? url;

  factory LessonSource.fromJson(Map<String, dynamic> j) => LessonSource(
        title: (j['title'] ?? '') as String,
        url: j['url'] as String?,
      );
}

class LessonBlock {
  const LessonBlock({
    required this.blockType,
    required this.contentType,
    required this.blockKey,
    required this.displayOrder,
    required this.title,
    required this.text,
    required this.segments,
    required this.structureKey,
    required this.abbreviation,
    required this.keyPoint,
    required this.comparison,
    required this.thinkReveal,
    required this.resourceUrl,
    required this.alternativeText,
  });

  final String blockType;
  final String contentType; // text | intro | chamber | comparison | think_reveal
  final String? blockKey;
  final int displayOrder;
  final String? title;
  final String? text;
  final List<Segment>? segments;
  final String? structureKey; // للحجرات (right_atrium ...) — للربط بالـ3D لاحقًا
  final String? abbreviation; // RA/RV/LA/LV
  final String? keyPoint;
  final Comparison? comparison;
  final ThinkReveal? thinkReveal;
  final String? resourceUrl;
  final String? alternativeText;

  factory LessonBlock.fromJson(Map<String, dynamic> j) => LessonBlock(
        blockType: (j['block_type'] ?? 'text') as String,
        contentType: (j['content_type'] ?? 'text') as String,
        blockKey: j['block_key'] as String?,
        displayOrder: _int(j['display_order']),
        title: j['title'] as String?,
        text: j['text'] as String?,
        segments: (j['segments'] as List?)
            ?.map((e) => Segment.fromJson(e as Map<String, dynamic>))
            .toList(),
        structureKey: j['structure_key'] as String?,
        abbreviation: j['abbreviation'] as String?,
        keyPoint: j['key_point'] as String?,
        comparison: j['comparison'] == null
            ? null
            : Comparison.fromJson(j['comparison'] as Map<String, dynamic>),
        thinkReveal: j['think_reveal'] == null
            ? null
            : ThinkReveal.fromJson(j['think_reveal'] as Map<String, dynamic>),
        resourceUrl: j['resource_url'] as String?,
        alternativeText: j['alternative_text'] as String?,
      );
}

class LessonSection {
  const LessonSection({
    required this.key,
    required this.displayOrder,
    required this.blocks,
  });
  final String key; // overview | core_anatomy | ...
  final int displayOrder;
  final List<LessonBlock> blocks;

  factory LessonSection.fromJson(Map<String, dynamic> j) {
    final blocks = ((j['blocks'] as List?) ?? const [])
        .map((e) => LessonBlock.fromJson(e as Map<String, dynamic>))
        .toList()
      ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
    return LessonSection(
      key: (j['key'] ?? '') as String,
      displayOrder: _int(j['display_order']),
      blocks: blocks,
    );
  }
}

class LessonDetail {
  const LessonDetail({
    required this.id,
    required this.title,
    this.lessonKey,
    required this.description,
    required this.canOpen,
    required this.isAvailable,
    required this.status,
    required this.sections,
    required this.terms,
    required this.sources,
  });

  final int id;
  final String title;
  final String? lessonKey;
  final String? description;
  final bool canOpen;
  final bool isAvailable;
  final String status; // not_started | in_progress | completed
  final List<LessonSection> sections;
  final List<GlossaryTerm> terms;
  final List<LessonSource> sources;

  LessonSection? sectionByKey(String key) {
    for (final s in sections) {
      if (s.key == key) return s;
    }
    return null;
  }

  factory LessonDetail.fromJson(Map<String, dynamic> j) {
    final sections = ((j['sections'] as List?) ?? const [])
        .map((e) => LessonSection.fromJson(e as Map<String, dynamic>))
        .toList()
      ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
    return LessonDetail(
      id: _int(j['id']),
      title: (j['title'] ?? '') as String,
      lessonKey: j['lesson_key'] as String?,
      description: j['description'] as String?,
      canOpen: (j['can_open'] ?? false) as bool,
      isAvailable: (j['is_available'] ?? false) as bool,
      status: (j['status'] ?? 'not_started') as String,
      sections: sections,
      terms: ((j['terms'] as List?) ?? const [])
          .map((e) => GlossaryTerm.fromJson(e as Map<String, dynamic>))
          .toList(),
      sources: ((j['sources'] as List?) ?? const [])
          .map((e) => LessonSource.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
