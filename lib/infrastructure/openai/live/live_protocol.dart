import 'dart:convert';

import '../../../domain/conversation/contracts.dart';
import '../../../domain/conversation/transcript.dart';
import '../../../domain/failure.dart';
import '../../../domain/json_fields.dart';

abstract final class LiveProtocol {
  static LiveEvent decode(String text) {
    final value = objectValue(jsonDecode(text));
    final type = stringValue(value['type']);
    switch (type) {
      case 'session.started':
        return LiveStarted(stringValue(objectValue(value['session'])['id']));
      case 'session.input_transcript.delta':
      case 'session.output_transcript.delta':
        final start = integerValue(value['start_ms']);
        final end = integerValue(value['end_ms']);
        if (end < start) {
          throw const FormatException('Invalid transcript interval.');
        }
        return LiveTranscript(
          TranscriptFragment(
            id: stringValue(value['event_id']),
            speaker: type == 'session.input_transcript.delta'
                ? Speaker.user
                : Speaker.assistant,
            startMs: start,
            endMs: end,
            text: stringValue(value['delta']),
          ),
        );
      case 'session.delegation.created':
        final delegation = objectValue(value['delegation']);
        if (delegation['target'] != 'client') {
          throw const FormatException('Expected client delegation.');
        }
        return LiveDelegation(
          stringValue(delegation['id']),
          integerValue(value['offset_ms']),
        );
      case 'session.usage.updated':
        return LiveUsage(numberValue(objectValue(value['usage'])['seconds']));
      case 'session.closed':
        return LiveClosed(
          SessionClosure(
            finalized: true,
            seconds: numberValue(objectValue(value['usage'])['seconds']),
            reason: stringValue(value['reason']),
          ),
        );
      case 'session.commentary.appended':
      case 'session.thinking.appended':
      case 'session.instructions.appended':
      case 'session.input_audio.muted':
      case 'session.input_audio.unmuted':
        return LiveAcknowledged(type, stringValue(value['client_event_id']));
      case 'error':
        final error = objectValue(value['error']);
        final code = error['code'];
        final id = error['client_event_id'];
        return LiveFailure(
          AppFailure.openAi(code: code == null ? null : stringValue(code)),
          clientEventId: id == null ? null : stringValue(id),
        );
      default:
        return LiveOther(type);
    }
  }
}
