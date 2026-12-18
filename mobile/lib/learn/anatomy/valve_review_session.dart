class ValveReviewSession {
  ValveReviewSession(Map<String, String> answerKey)
    : _answerKey = Map.unmodifiable(answerKey),
      _queue = answerKey.keys.toList();

  final Map<String, String> _answerKey;
  List<String> _queue;
  final Map<String, String> _submitted = {};
  int _position = 0;

  int get position => _position;
  int get length => _queue.length;
  bool get finished => _position == length;
  String? get currentId => finished ? null : _queue[_position];
  String? get submittedAnswer => _submitted[currentId];
  bool get currentCorrect =>
      submittedAnswer != null && submittedAnswer == _answerKey[currentId];
  int get score => _submitted.entries
      .where((entry) => _answerKey[entry.key] == entry.value)
      .length;
  List<String> get missed => _queue
      .where(
        (id) => _submitted.containsKey(id) && _submitted[id] != _answerKey[id],
      )
      .toList();

  void submit(String questionId, String answerId) {
    if (questionId != currentId || submittedAnswer != null) return;
    _submitted[questionId] = answerId;
  }

  void next(String questionId) {
    if (questionId == currentId && submittedAnswer != null) _position++;
  }

  void retryMissed() {
    if (!finished || missed.isEmpty) return;
    _queue = missed;
    _submitted.clear();
    _position = 0;
  }
}
