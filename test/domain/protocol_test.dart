import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_voice_chat/domain/conversation/contracts.dart';
import 'package:smart_voice_chat/domain/conversation/spoken_chunks.dart';
import 'package:smart_voice_chat/domain/conversation/transcript.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/domain/settings/preferences.dart';
import 'package:smart_voice_chat/infrastructure/openai/live/live_protocol.dart';
import 'package:smart_voice_chat/infrastructure/openai/live/webrtc_voice_session.dart';

void main() {
  test('preferences expose exactly the documented Astra efforts', () {
    expect(Models.efforts.map((e) => e.name), [
      'low',
      'medium',
      'high',
      'xhigh',
      'max',
    ]);
    const initial = Preferences();
    expect(initial.effort, ReasoningEffort.medium);
  });

  test('service tiers have explicit API values and default to Standard', () {
    expect(ServiceTier.values.map((tier) => tier.label), [
      'Standard',
      'Fast',
      'Ultrafast',
    ]);
    expect(ServiceTier.values.map((tier) => tier.apiValue), [
      'default',
      'fast',
      'ultrafast',
    ]);
    expect(const Preferences().serviceTier, ServiceTier.standard);
  });

  for (final tier in ServiceTier.values) {
    test('${tier.label} persists independently of reasoning effort', () {
      final configured = const Preferences().copyWith(serviceTier: tier);
      final maximum = configured.copyWith(effort: ReasoningEffort.max);
      final restored = Preferences.fromJson(maximum.toJson());
      expect(configured.effort, ReasoningEffort.medium);
      expect(maximum.serviceTier, tier);
      expect(restored.effort, ReasoningEffort.max);
      expect(restored.serviceTier, tier);
      expect(maximum.toJson()['serviceTier'], tier.name);
      expect(maximum.toJson().keys, isNot(contains('fastMode')));
      expect(maximum.toJson().keys, isNot(contains('apiKey')));
    });
  }

  test('unsupported saved settings are not silently defaulted', () {
    expect(
      () => Preferences.fromJson({
        'schemaVersion': 1,
        'effort': 'none',
        'fastMode': true,
      }),
      throwsA(isA<AppFailure>()),
    );
    expect(
      () => Preferences.fromJson({
        'schemaVersion': 99,
        'effort': 'medium',
        'fastMode': false,
      }),
      throwsA(isA<AppFailure>()),
    );
  });

  test('invalid tiers and legacy Fast values are not silently defaulted', () {
    for (final value in ['unknown', 'default', '', true, null]) {
      expect(
        () => Preferences.fromJson({
          ...const Preferences().toJson(),
          'serviceTier': value,
          'fastMode': true,
        }),
        throwsA(isA<AppFailure>()),
      );
    }
    for (final version in [1, 2]) {
      for (final value in ['true', 1, null]) {
        expect(
          () => Preferences.fromJson({
            ...const Preferences().toJson(),
            'schemaVersion': version,
            'fastMode': value,
          }),
          throwsA(isA<AppFailure>()),
        );
      }
    }
  });

  test(
    'credential diagnostics are redacted and header injection is rejected',
    () {
      final credential = ApiCredential.parse('  test-only-key  ');
      expect(credential.authorization, 'Bearer test-only-key');
      expect(credential.toString(), isNot(contains('test-only-key')));
      expect(
        () => ApiCredential.parse('test\r\ninjected'),
        throwsA(isA<AppFailure>()),
      );
      expect(
        () => ApiCredential.parse('test\u0000key'),
        throwsA(isA<AppFailure>()),
      );
      expect(() => ApiCredential.parse(''), throwsA(isA<AppFailure>()));
    },
  );

  test(
    'Live initialization uses its own JSON SDP contract and client delegation',
    () {
      final request = WebRtcVoiceSession.sessionRequest('test-sdp');
      expect(request['transport'], {'type': 'webrtc', 'sdp': 'test-sdp'});
      final session = request['session']! as Map<String, Object?>;
      expect(session['model'], 'gpt-live-1');
      expect(session['delegation'], {'type': 'client'});
      expect(session['store'], false);
      expect(session.containsKey('reasoning'), false);
      expect(
        session['instructions'],
        contains('backend can search the public web'),
      );
      expect(
        session['instructions'],
        contains('Only claim information was checked'),
      );
      expect(
        (session['audio']! as Map<String, Object?>).containsKey('format'),
        false,
      );
    },
  );

  test('delegation metadata is decoded without inventing task text', () {
    final event = LiveProtocol.decode(
      jsonEncode({
        'type': 'session.delegation.created',
        'offset_ms': 1700,
        'delegation': {'id': 'opaque-delegation', 'target': 'client'},
      }),
    );
    expect(event, isA<LiveDelegation>());
    final delegation = event as LiveDelegation;
    expect(delegation.id, 'opaque-delegation');
    expect(delegation.offsetMs, 1700);
  });

  test('transcripts preserve original text and validate intervals', () {
    final event = LiveProtocol.decode(
      jsonEncode({
        'type': 'session.input_transcript.delta',
        'event_id': 'fragment',
        'start_ms': 5,
        'end_ms': 20,
        'delta': ' hello ',
      }),
    ) as LiveTranscript;
    expect(event.fragment.text, ' hello ');
    expect(
      () => LiveProtocol.decode(
        jsonEncode({
          'type': 'session.input_transcript.delta',
          'event_id': 'bad',
          'start_ms': 20,
          'end_ms': 5,
          'delta': 'text',
        }),
      ),
      throwsFormatException,
    );
  });

  test('provider error messages cannot expose a credential', () {
    final event = LiveProtocol.decode(
      jsonEncode({
        'type': 'error',
        'error': {
          'code': 'invalid_api_key',
          'client_event_id': 'command',
          'message': 'Incorrect API key: test-only-key',
        },
      }),
    ) as LiveFailure;
    expect(event.clientEventId, 'command');
    expect(event.failure.kind, FailureKind.authentication);
    expect(event.failure.message, isNot(contains('test-only-key')));
  });

  test('cumulative usage and finalization are distinct', () {
    expect(
      (LiveProtocol.decode(
        '{"type":"session.usage.updated","usage":{"seconds":12}}',
      ) as LiveUsage).seconds,
      12,
    );
    final finalEvent = LiveProtocol.decode(
      '{"type":"session.closed","reason":"connection_lost","usage":{"seconds":13}}',
    ) as LiveClosed;
    expect(finalEvent.closure.finalized, true);
    expect(finalEvent.closure.reason, 'connection_lost');
  });

  test('future event types remain ignorable, not successful commands', () {
    expect(LiveProtocol.decode('{"type":"future.event"}'), isA<LiveOther>());
    expect(
      () => LiveProtocol.decode('{"type":"session.commentary.appended"}'),
      throwsFormatException,
    );
  });

  test('display grouping handles late text, overlap, and stable row IDs', () {
    final buffer = TranscriptBuffer();
    buffer.add(
      const TranscriptFragment(
        id: 'second',
        speaker: Speaker.user,
        startMs: 200,
        endMs: 300,
        text: ' world',
      ),
    );
    final id = buffer.rows.single.id;
    buffer.add(
      const TranscriptFragment(
        id: 'assistant',
        speaker: Speaker.assistant,
        startMs: 250,
        endMs: 350,
        text: 'Yes.',
      ),
    );
    buffer.add(
      const TranscriptFragment(
        id: 'first',
        speaker: Speaker.user,
        startMs: 100,
        endMs: 200,
        text: 'Hello',
      ),
    );
    buffer.add(
      const TranscriptFragment(
        id: 'first',
        speaker: Speaker.user,
        startMs: 100,
        endMs: 200,
        text: 'duplicate',
      ),
    );
    expect(buffer.rows.first.id, id);
    expect(buffer.rows.first.text, 'Hello world');
    expect(buffer.rows.length, 2);
    expect(buffer.contextFor(300), contains('[user 100-200ms] Hello'));
    expect(buffer.contextFor(300), isNot(contains('duplicate')));
  });

  test('spoken appends are lossless UTF-8 bounded strings', () {
    final text = List.filled(500, 'Hello \u4e16\u754c \u{1f30d}. ').join();
    final chunks = spokenChunks(text);
    expect(chunks.join(), text);
    expect(chunks.length, greaterThan(1));
    for (final chunk in chunks) {
      expect(utf8.encode(chunk).length, lessThanOrEqualTo(480));
      expect(utf8.decode(utf8.encode(chunk)), chunk);
    }
    expect(() => spokenChunks('   '), throwsFormatException);
    expect(() => spokenChunks('text', byteLimit: 501), throwsArgumentError);
  });
}
