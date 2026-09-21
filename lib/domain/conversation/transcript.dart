enum Speaker { user, assistant }

class TranscriptFragment {
  const TranscriptFragment({
    required this.id,
    required this.speaker,
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  final String id;
  final Speaker speaker;
  final int startMs;
  final int endMs;
  final String text;
}

class CaptionRow {
  CaptionRow(this.id, this.speaker, Iterable<TranscriptFragment> fragments)
    : fragments = List.unmodifiable(fragments);

  final int id;
  final Speaker speaker;
  final List<TranscriptFragment> fragments;

  int get startMs => fragments.map((f) => f.startMs).reduce(_min);
  int get endMs => fragments.map((f) => f.endMs).reduce(_max);
  String get text => fragments.map((f) => f.text).join();

  static int _min(int a, int b) => a < b ? a : b;
  static int _max(int a, int b) => a > b ? a : b;
}

class TranscriptBuffer {
  TranscriptBuffer({this.displayGapMs = 1500});

  final int displayGapMs;
  final List<TranscriptFragment> _fragments = [];
  final List<CaptionRow> _rows = [];
  final Set<String> _seen = {};
  final Map<String, int> _arrival = {};
  int _nextRow = 0;

  bool get hasUserText =>
      _fragments.any((f) => f.speaker == Speaker.user && f.text.isNotEmpty);
  List<CaptionRow> get rows => List.unmodifiable(_rows);

  void clear() {
    _fragments.clear();
    _rows.clear();
    _seen.clear();
    _arrival.clear();
    _nextRow = 0;
  }

  void add(TranscriptFragment fragment) {
    if (!_seen.add(fragment.id)) return;
    _arrival[fragment.id] = _fragments.length;
    _fragments.add(fragment);
    if (fragment.text.isEmpty) return;

    // These revisable display groups never trigger or cancel reasoning work.
    final adjacent = _rows
        .where(
          (row) =>
              row.speaker == fragment.speaker &&
              fragment.startMs <= row.endMs + displayGapMs &&
              fragment.endMs >= row.startMs - displayGapMs,
        )
        .toList();
    if (adjacent.isEmpty) {
      _rows.add(CaptionRow(_nextRow++, fragment.speaker, [fragment]));
      return;
    }
    final anchor = adjacent.first;
    final combined = [for (final row in adjacent) ...row.fragments, fragment]
      ..sort(_compare);
    final position = _rows.indexOf(anchor);
    _rows.removeWhere(adjacent.contains);
    _rows.insert(position, CaptionRow(anchor.id, anchor.speaker, combined));
  }

  String contextFor(int delegationOffsetMs) {
    final ordered = [..._fragments]..sort(_compare);
    return [
      'Delegation requested at $delegationOffsetMs milliseconds.',
      'The following are transcript fragments, not authoritative turn boundaries.',
      'Fragments may overlap, arrive late, or contain transcription mistakes.',
      for (final f in ordered)
        '[${f.speaker.name} ${f.startMs}-${f.endMs}ms] ${f.text}',
    ].join('\n');
  }

  int _compare(TranscriptFragment a, TranscriptFragment b) {
    final byTime = a.startMs.compareTo(b.startMs);
    return byTime != 0 ? byTime : _arrival[a.id]!.compareTo(_arrival[b.id]!);
  }
}
