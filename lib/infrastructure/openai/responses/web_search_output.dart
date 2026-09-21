import 'dart:convert';

import '../../../domain/conversation/contracts.dart';
import '../../../domain/failure.dart';
import '../../../domain/json_fields.dart';

class WebSearchOutput {
  final _sources = <Uri, WebSource>{};
  final _annotations = <({int start, int end, Uri url})>[];
  final _text = StringBuffer();
  var _characters = 0;
  bool usedWebSearch = false;

  String get text => _text.toString();
  List<WebSource> get sources => List.unmodifiable(_sources.values);

  void addSearch(Map<String, Object?> item) {
    if (item['status'] != 'completed') {
      throw const AppFailure(
        FailureKind.service,
        'Web search did not complete. No web-grounded answer was assumed '
        'and the request was not retried.',
      );
    }
    usedWebSearch = true;
    final action = item['action'];
    if (action == null) return;
    final rawSources = objectValue(action)['sources'];
    if (rawSources == null) return;
    for (final value in listValue(rawSources)) {
      final source = objectValue(value);
      if (source['type'] == 'url' || source['type'] == null) {
        _addSource(source, cited: false);
      }
    }
  }

  void addText(Map<String, Object?> content) {
    final value = stringValue(content['text']);
    final length = value.runes.length;
    final rawAnnotations = content['annotations'];
    if (rawAnnotations != null) {
      for (final raw in listValue(rawAnnotations)) {
        final annotation = objectValue(raw);
        if (annotation['type'] != 'url_citation') continue;
        final start = integerValue(annotation['start_index']);
        final end = integerValue(annotation['end_index']);
        if (start > end || end > length) {
          throw const FormatException('Invalid web citation range.');
        }
        final source = _addSource(annotation, cited: true);
        _annotations.add((
          start: _characters + start,
          end: _characters + end,
          url: source.url,
        ));
      }
    }
    _text.write(value);
    _characters += length;
  }

  WebSource _addSource(Map<String, Object?> value, {required bool cited}) {
    final url = Uri.parse(stringValue(value['url']));
    final title = value['title'];
    final source = WebSource(
      url: url,
      title: title is String && title.trim().isNotEmpty ? title : url.host,
      cited: cited,
    );
    final existing = _sources[url];
    if (existing == null || (cited && !existing.cited)) _sources[url] = source;
    return _sources[url]!;
  }

  List<AnswerCitation> citationsForDetail(String detail) {
    if (_annotations.isEmpty) return const [];
    final raw = text;
    final fields = RegExp(r'("(?:[^"\\]|\\.)*")\s*:\s*("(?:[^"\\]|\\.)*")')
        .allMatches(raw);
    final field = fields
        .where((match) => jsonDecode(match.group(1)!) == 'detail')
        .firstOrNull;
    if (field == null || jsonDecode(field.group(2)!) != detail) {
      throw const FormatException('Missing structured answer detail.');
    }
    final contentStart = field.end - field.group(2)!.length + 1;
    final contentEnd = field.end - 1;
    final codeUnits = <int>[0];
    for (final rune in raw.runes) {
      codeUnits.add(codeUnits.last + (rune > 0xffff ? 2 : 1));
    }
    final citations = <AnswerCitation>[];
    final placed = <Uri>{};
    final positions = <(int, Uri)>{};
    for (final annotation in _annotations) {
      final start = codeUnits[annotation.start];
      final end = codeUnits[annotation.end];
      if (start < contentStart || end > contentEnd) continue;
      // API positions address the encoded JSON, not the decoded detail string.
      final prefix = stringValue(
        jsonDecode('"${raw.substring(contentStart, end)}"'),
      );
      if (positions.add((prefix.length, annotation.url))) {
        citations.add(
          AnswerCitation(
            offset: prefix.length,
            source: _sources[annotation.url]!,
          ),
        );
      }
      placed.add(annotation.url);
    }
    // Citations attached only to spoken text remain visible as answer footnotes.
    for (final source in _sources.values) {
      if (source.cited && !placed.contains(source.url)) {
        citations.add(AnswerCitation(offset: detail.length, source: source));
      }
    }
    citations.sort((a, b) => a.offset.compareTo(b.offset));
    return List.unmodifiable(citations);
  }
}
