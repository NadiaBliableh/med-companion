import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';

/// Updated by lesson and simulation screens as the learner navigates.
final ValueNotifier<Map<String, dynamic>> aiTutorContext =
    ValueNotifier<Map<String, dynamic>>(<String, dynamic>{});

class AiTutorLauncher extends StatelessWidget {
  const AiTutorLauncher({super.key, required this.api});
  final ProfileApi api;

  @override
  Widget build(BuildContext context) => FloatingActionButton.small(
    heroTag: 'med-companion-ai-tutor',
    tooltip: tr('افتح المدرّس الذكي', 'Ask Med Companion AI Tutor'),
    backgroundColor: pTeal,
    foregroundColor: const Color(0xFF06202A),
    onPressed: () {
      if (MediaQuery.sizeOf(context).width >= 760) {
        showGeneralDialog<void>(
          context: context,
          barrierLabel: 'AI Tutor',
          barrierDismissible: true,
          barrierColor: Colors.black54,
          transitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (_, _, _) => Align(
            alignment: Alignment.centerRight,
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
              begin: const Offset(1, 0),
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
  const _TutorTurn(this.role, this.content);
  final String role;
  final String content;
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
  List<Map<String, String>> _sources = [];

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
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
      final result =
          await widget.api.postJson(
                '/ai-tutor/chat',
                body: {
                  'message': question,
                  'mode': _mode,
                  'context': aiTutorContext.value,
                  if (_conversationId != null)
                    'conversation_id': _conversationId,
                },
              )
              as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _conversationId = result['conversation_id'] as int?;
        _turns.add(_TutorTurn('assistant', result['answer'] as String));
        _retryQuestion = null;
        _sources = (result['sources'] as List? ?? const [])
            .whereType<Map>()
            .map(
              (s) => {
                'title': '${s['title'] ?? ''}',
                'url': '${s['url'] ?? ''}',
              },
            )
            .toList();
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
            'تعذّر الاتصال بالمدرّس الذكي. حاولي مجدداً.',
            'Could not connect to the AI tutor. Check the connection and retry.',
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
    _sources.clear();
    _error = null;
    _retryQuestion = null;
    _conversationId = null;
  });

  Future<void> _loadConversation(int id) async {
    try {
      final data =
          await widget.api.getJson('/ai-tutor/conversations/$id')
              as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _conversationId = id;
        _error = null;
        _sources.clear();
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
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
        builder: (context) => SafeArea(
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
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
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
      ('explain', tr('اشرح', 'Explain')),
      ('ask', tr('اسألني', 'Ask Me')),
      ('quiz', tr('اختبرني', 'Quiz Me')),
      ('study_guide', tr('دليل الدراسة', 'Study Guide')),
      ('compare', tr('قارن', 'Compare')),
    ];
    return Directionality(
      textDirection: appTextDirection,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .92,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome, color: pTeal),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      tr('مدرّس Med Companion الذكي', 'Med Companion AI Tutor'),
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
                        'اسألي عن الدرس الحالي أو اختاري نمطاً للبدء.',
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
                              : const Color(0xFF10232E),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              turn.content,
                              style: const TextStyle(
                                color: Colors.white,
                                height: 1.45,
                              ),
                            ),
                            if (turn.role == 'assistant')
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: tr('نسخ الإجابة', 'Copy answer'),
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(text: turn.content),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(tr('تم النسخ', 'Copied')),
                                      ),
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.copy,
                                    size: 16,
                                    color: pMuted,
                                  ),
                                ),
                              ),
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
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: pTeal,
                          ),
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
                            onPressed: _retryQuestion == null
                                ? null
                                : () => _send(_retryQuestion),
                            child: Text(tr('إعادة المحاولة', 'Retry')),
                          ),
                        ],
                      ),
                    ),
                  if (_sources.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          Text(
                            tr('المصادر:', 'Sources:'),
                            style: const TextStyle(color: pMuted),
                          ),
                          for (final source in _sources)
                            Chip(
                              label: Text(
                                source['title']!,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      tr(
                        'للاستخدام التعليمي فقط، وليس للتشخيص أو العلاج.',
                        'Educational use only. Not for diagnosis or treatment.',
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
                        textDirection: arabic
                            ? TextDirection.rtl
                            : TextDirection.ltr,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: tr('اكتبي سؤالك…', 'Ask a question…'),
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
