import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';

/// سياق الشاشة الحالية للمدرّس الذكي. شاشات الدرس والمحاكاة تحدّثه أثناء التنقّل.
/// الخادم يعتمد 'lesson_key' (مفتاح الدرس الثابت) فقط لاختيار الدرس.
final ValueNotifier<Map<String, dynamic>> aiTutorContext =
    ValueNotifier<Map<String, dynamic>>(<String, dynamic>{});

/// مهلة سؤال المدرّس (أطول من باقي الطلبات لأن الإجابة تُولَّد).
const Duration kTutorTimeout = Duration(seconds: 60);

class AiTutorLauncher extends StatelessWidget {
  const AiTutorLauncher({super.key, required this.api});
  final ProfileApi api;

  @override
  Widget build(BuildContext context) => FloatingActionButton.small(
    heroTag: 'med-companion-ai-tutor',
    tooltip: tr('المدرّس الذكي', 'AI Tutor'),
    backgroundColor: pTeal,
    foregroundColor: const Color(0xFF06202A),
    onPressed: () {
      if (MediaQuery.sizeOf(context).width >= 760) {
        showGeneralDialog<void>(
          context: context,
          barrierLabel: tr('المدرّس الذكي', 'AI Tutor'),
          barrierDismissible: true,
          barrierColor: Colors.black54,
          transitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (_, _, _) => Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Material(
              color: pCard,
              child: SizedBox(
                width: 440,
                height: double.infinity,
                child: _TutorSheet(api: api),
              ),
            ),
          ),
          transitionBuilder: (_, animation, _, child) => SlideTransition(
            position: Tween(
              begin: Offset(appTextDirection == TextDirection.rtl ? -1 : 1, 0),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        );
      } else {
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: pCard,
          builder: (_) => _TutorSheet(api: api),
        );
      }
    },
    child: const Icon(Icons.auto_awesome),
  );
}

class _TutorSheet extends StatefulWidget {
  const _TutorSheet({required this.api});
  final ProfileApi api;
  @override
  State<_TutorSheet> createState() => _TutorSheetState();
}

class _TutorTurn {
  const _TutorTurn(
    this.role,
    this.content, {
    this.lessonTitle,
    this.sources = const [],
    this.refused = false,
  });
  final String role;
  final String content;

  /// عنوان الدرس الذي استُخدمت أقسامه في الإجابة (من الخادم).
  final String? lessonTitle;
  final List<({String title, String url})> sources;
  final bool refused;
}

class _TutorSheetState extends State<_TutorSheet> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_TutorTurn> _turns = [];
  bool _sending = false;
  String? _error;
  String? _retryQuestion;
  int? _conversationId;
  String _mode = 'ask';

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _detail(List<int> bodyBytes) {
    try {
      final body = jsonDecode(utf8.decode(bodyBytes));
      final detail = body is Map ? body['detail'] : null;
      if (detail is String && detail.isNotEmpty) return detail;
    } catch (_) {}
    return '';
  }

  String _minutes(int m) {
    if (appLanguage.value != 'ar') return m == 1 ? '1 minute' : '$m minutes';
    if (m == 1) return 'دقيقة واحدة';
    if (m == 2) return 'دقيقتين';
    if (m <= 10) return '$m دقائق';
    return '$m دقيقة';
  }

  Future<void> _send([String? prompt]) async {
    final question = (prompt ?? _input.text).trim();
    if (question.isEmpty || _sending) return;
    setState(() {
      if (_retryQuestion == question &&
          _turns.isNotEmpty &&
          _turns.last.role == 'user' &&
          _turns.last.content == question) {
        _turns.removeLast();
      }
      _sending = true;
      _error = null;
      _turns.add(_TutorTurn('user', question));
      _input.clear();
    });
    try {
      // lesson_id/lesson_title محليان؛ الخادم يختار الدرس بـlesson_key فقط.
      final screen = Map<String, dynamic>.of(aiTutorContext.value)
        ..remove('lesson_id')
        ..remove('lesson_title');
      final res = await widget.api.send(
        'POST',
        '/ai-tutor/chat',
        body: {
          'message': question,
          'mode': _mode,
          'context': screen,
          if (_conversationId != null) 'conversation_id': _conversationId,
        },
        timeout: kTutorTimeout,
      );
      if (!mounted) return;
      if (res.statusCode == 429) {
        final seconds = int.tryParse(res.headers['retry-after'] ?? '') ?? 0;
        final wait = seconds > 0
            ? ' ${tr('المحاولة ممكنة بعد', 'Try again in')} ${_minutes((seconds / 60).ceil())}.'
            : '';
        setState(() {
          _error = '${_detail(res.bodyBytes)}$wait'.trim();
          _retryQuestion = question;
        });
        return;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final detail = _detail(res.bodyBytes);
        setState(() {
          _error = detail.isNotEmpty
              ? detail
              : tr(
                  'تعذّر الحصول على إجابة. يُرجى المحاولة مجددًا.',
                  'Could not get an answer. Please try again.',
                );
          _retryQuestion = question;
        });
        return;
      }
      final result =
          jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final lesson = result['lesson'];
      final lessonTitle = lesson is Map
          ? tr('${lesson['title_ar'] ?? ''}', '${lesson['title'] ?? ''}').trim()
          : '';
      setState(() {
        _conversationId = result['conversation_id'] as int?;
        _turns.add(
          _TutorTurn(
            'assistant',
            result['answer'] as String,
            lessonTitle: lessonTitle.isEmpty ? null : lessonTitle,
            refused: result['refused'] == true,
            sources: (result['sources'] as List? ?? const [])
                .whereType<Map>()
                .map((s) => (title: '${s['title'] ?? ''}', url: '${s['url'] ?? ''}'))
                .where((s) => s.title.isNotEmpty)
                .toList(),
          ),
        );
        _retryQuestion = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _retryQuestion = question;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = tr(
            'تعذّر الاتصال بالمدرّس الذكي. يُرجى التأكد من الاتصال والمحاولة مجددًا.',
            'Could not connect to the AI tutor. Check the connection and try again.',
          );
          _retryQuestion = question;
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _newConversation() => setState(() {
    _turns.clear();
    _error = null;
    _retryQuestion = null;
    _conversationId = null;
  });

  Future<void> _loadConversation(int id) async {
    try {
      final data =
          await widget.api.getJson(
                '/ai-tutor/conversations/$id',
                notFoundMessage: tr('المحادثة غير موجودة.', 'Conversation not found.'),
              )
              as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _conversationId = id;
        _error = null;
        _turns
          ..clear()
          ..addAll(
            (data['messages'] as List).whereType<Map>().map(
              (m) => _TutorTurn('${m['role']}', '${m['content']}'),
            ),
          );
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _showHistory() async {
    try {
      final list = await widget.api.getJson('/ai-tutor/conversations') as List;
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: pCard,
        builder: (context) => Directionality(
          textDirection: appTextDirection,
          child: SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(
                    tr('المحادثات السابقة', 'Conversations'),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                if (list.isEmpty)
                  ListTile(
                    title: Text(
                      tr('لا توجد محادثات بعد', 'No conversations yet'),
                      style: const TextStyle(color: pMuted),
                    ),
                  ),
                for (final row in list.whereType<Map>())
                  ListTile(
                    title: Text(
                      '${row['title'] ?? ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white),
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      _loadConversation(row['id'] as int);
                    },
                  ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _openSource(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http')) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _assistantFooter(_TutorTurn turn) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (turn.lessonTitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                const Icon(Icons.menu_book_outlined, size: 14, color: pMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${tr('من درس:', 'From lesson:')} ${turn.lessonTitle}',
                    style: const TextStyle(color: pMuted, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        if (turn.sources.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  tr('المصادر:', 'Sources:'),
                  style: const TextStyle(color: pMuted, fontSize: 12),
                ),
                for (final source in turn.sources)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(source.title, style: const TextStyle(fontSize: 11)),
                    onPressed: source.url.isEmpty ? null : () => _openSource(source.url),
                  ),
              ],
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: tr('نسخ الإجابة', 'Copy answer'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: turn.content));
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(tr('تم النسخ', 'Copied'))));
            },
            icon: const Icon(Icons.copy, size: 16, color: pMuted),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final arabic = appLanguage.value == 'ar';
    final suggestions = arabic
        ? [
            'لماذا تتأخر الإشارة في العقدة الأذينية البطينية؟',
            'ما الفرق بين النشاط الكهربائي والانقباض؟',
          ]
        : [
            'Why does the AV node delay the signal?',
            'How is electrical activity different from contraction?',
          ];
    final modes = [
      ('explain', tr('شرح', 'Explain')),
      ('ask', tr('سؤال', 'Ask')),
      ('quiz', tr('أسئلة تدريب', 'Practice questions')),
      ('study_guide', tr('دليل دراسة', 'Study guide')),
      ('compare', tr('مقارنة', 'Compare')),
    ];
    return Directionality(
      textDirection: appTextDirection,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .92,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome, color: pTeal),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      tr('المدرّس الذكي', 'AI Tutor'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('محادثة جديدة', 'New conversation'),
                    onPressed: _sending ? null : _newConversation,
                    icon: const Icon(Icons.add_comment_outlined, color: pMuted),
                  ),
                  IconButton(
                    tooltip: tr('المحادثات السابقة', 'Conversation history'),
                    onPressed: _showHistory,
                    icon: const Icon(Icons.history, color: pMuted),
                  ),
                  IconButton(
                    tooltip: tr('إغلاق', 'Close'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, color: pMuted),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFF243541)),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  for (final m in modes)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: ChoiceChip(
                        label: Text(m.$2),
                        selected: _mode == m.$1,
                        onSelected: (_) => setState(() => _mode = m.$1),
                        selectedColor: pTeal.withValues(alpha: .28),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                children: [
                  if (_turns.isEmpty) ...[
                    Text(
                      tr(
                        'يمكن السؤال عن الدرس الحالي، أو البدء بأحد الاقتراحات.',
                        'Ask about the current lesson or choose a prompt to begin.',
                      ),
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                    const SizedBox(height: 12),
                    for (final suggestion in suggestions)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ActionChip(
                            label: Text(suggestion),
                            onPressed: () => _send(suggestion),
                          ),
                        ),
                      ),
                  ],
                  for (final turn in _turns)
                    Align(
                      alignment: turn.role == 'user'
                          ? AlignmentDirectional.centerEnd
                          : AlignmentDirectional.centerStart,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 620),
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: turn.role == 'user'
                              ? pTeal.withValues(alpha: .16)
                              : turn.refused
                              ? const Color(0xFF3A3220)
                              : const Color(0xFF10232E),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              turn.content,
                              style: const TextStyle(color: Colors.white, height: 1.45),
                            ),
                            if (turn.role == 'assistant') _assistantFooter(turn),
                          ],
                        ),
                      ),
                    ),
                  if (_sending)
                    const Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Padding(
                        padding: EdgeInsets.all(10),
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: pTeal),
                        ),
                      ),
                    ),
                  if (_error != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF442729),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          TextButton(
                            onPressed: _retryQuestion == null || _sending
                                ? null
                                : () => _send(_retryQuestion),
                            child: Text(tr('إعادة المحاولة', 'Retry')),
                          ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      tr(
                        'للاستخدام التعليمي فقط، وليس للتشخيص أو العلاج. تُرسَل الأسئلة إلى خدمة ذكاء اصطناعي خارجية، فلا تُكتب فيها معلومات شخصية.',
                        'Educational use only, not for diagnosis or treatment. Questions are sent to an external AI service, so do not include personal information.',
                      ),
                      style: const TextStyle(color: pMuted, fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  8,
                  12,
                  12 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        minLines: 1,
                        maxLines: 4,
                        maxLength: 2000,
                        buildCounter:
                            (_, {required currentLength, required isFocused, maxLength}) =>
                                null,
                        textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: tr('السؤال هنا…', 'Ask a question…'),
                          filled: true,
                          fillColor: const Color(0xFF081922),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: tr('إرسال', 'Send'),
                      onPressed: _sending ? null : _send,
                      style: IconButton.styleFrom(
                        backgroundColor: pTeal,
                        foregroundColor: const Color(0xFF06202A),
                      ),
                      icon: const Icon(Icons.send),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
