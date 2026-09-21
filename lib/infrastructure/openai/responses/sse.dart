import 'dart:convert';

class ServerSentEvent {
  const ServerSentEvent(this.data, {this.type});
  final String data;
  final String? type;
}

Stream<ServerSentEvent> decodeServerSentEvents(Stream<List<int>> bytes) async* {
  var data = <String>[];
  String? type;
  var characters = 0;
  await for (final line
      in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (data.isNotEmpty) {
        yield ServerSentEvent(data.join('\n'), type: type);
      }
      data = [];
      type = null;
      characters = 0;
      continue;
    }
    if (line.startsWith(':')) continue;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    if (field == 'data') {
      characters += value.length;
      if (characters > 4 * 1024 * 1024) {
        throw const FormatException('Oversized SSE event.');
      }
      data.add(value);
    } else if (field == 'event') {
      type = value;
    }
  }
  if (data.isNotEmpty) {
    throw const FormatException('Incomplete SSE event at end of stream.');
  }
}
