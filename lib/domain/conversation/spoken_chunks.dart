import 'dart:convert';

List<String> spokenChunks(String text, {int byteLimit = 480}) {
  if (byteLimit < 4 || byteLimit > 480) {
    throw ArgumentError.value(
      byteLimit,
      'byteLimit',
      'Must be between 4 and 480',
    );
  }
  if (text.trim().isEmpty) {
    throw const FormatException(
      'The reasoning response has no spoken content.',
    );
  }
  // A UTF-8 byte ceiling is conservative for byte-tokenized text, including CJK
  // and emoji. It avoids estimating the documented 500-token append limit.
  final chunks = <String>[];
  final runes = text.runes.toList();
  final boundary = RegExp(r'[\s.!?;:\u3002\uff01\uff1f]');
  var start = 0;
  while (start < runes.length) {
    var end = start;
    var bytes = 0;
    var lastBoundary = start;
    while (end < runes.length) {
      final character = String.fromCharCode(runes[end]);
      final size = utf8.encode(character).length;
      if (bytes + size > byteLimit) break;
      bytes += size;
      end++;
      if (boundary.hasMatch(character)) lastBoundary = end;
    }
    if (end < runes.length && lastBoundary > start) end = lastBoundary;
    chunks.add(String.fromCharCodes(runes.sublist(start, end)));
    start = end;
  }
  return chunks;
}
