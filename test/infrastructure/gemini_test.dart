import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_voice_chat/domain/conversation/contracts.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/domain/settings/preferences.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_http.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_protocol.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_transport.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_voice_session.dart';
import 'package:smart_voice_chat/platform/audio/pcm_audio.dart';

import '../support/fakes.dart';
import '../support/gemini_fakes.dart';

void main() {
  group('Gemini protocol', () {
    test(
      'omitted protobuf repeated fields and empty transcriptions remain valid',
      () {
        final message = GeminiProtocol.decode(
          jsonEncode({
            'serverContent': {
              'modelTurn': {'role': 'model'},
              'inputTranscription': <String, Object?>{},
              'turnComplete': true,
            },
          }),
        );
        expect(message.audio, isEmpty);
        expect(message.inputText, '');
        expect(message.status, isNull);
        final reply = GeminiProtocol.grounding('empty', {
          'groundingSupports': [
            {
              'segment': {'text': 'Uncited.'},
            },
          ],
        }, 'Uncited.');
        expect(reply.answer.sources, isEmpty);
        expect(reply.answer.citations, isEmpty);
      },
    );

    test('setup selects exact standalone model, native audio, thinking and Google Search', () {
      final request = GeminiProtocol.setup(GeminiThinking.high);
      final setup = request['setup']! as Map<String, Object?>;
      final generation = setup['generationConfig']! as Map<String, Object?>;
      expect(setup['model'], 'models/gemini-3.8-live-extended-thinking');
      expect(generation['responseModalities'], ['AUDIO']);
      expect(generation['thinkingConfig'], {'thinkingLevel': 'HIGH'});
      expect(setup['tools'], [
        {'googleSearch': <String, Object?>{}},
      ]);
      expect(setup['inputAudioTranscription'], isEmpty);
      expect(setup['outputAudioTranscription'], isEmpty);
      expect(jsonEncode(request), isNot(contains('astra')));
      expect(jsonEncode(request), isNot(contains('service_tier')));
      expect(setup.containsKey('proactivity'), false);
      expect(GeminiWebSocket.endpoint.query, isEmpty);
    });

    test('utterance completion is not interaction completion', () {
      final filler = GeminiProtocol.decode(
        jsonEncode({
          'serverContent': {
            'turnComplete': true,
            'interactionStatus': 'IN_PROGRESS',
          },
        }),
      );
      expect(filler.turnComplete, true);
      expect(filler.status, InteractionStatus.thinking);
      expect(
        GeminiProtocol.decode('{"serverContent":{"turnComplete":true}}').status,
        isNull,
      );
      expect(
        GeminiProtocol.decode('{"interactionStatus":"IDLE"}').status,
        InteractionStatus.idle,
      );
    });

    test('binary JSON, captions and PCM24 output are parsed without exposing thoughts', () {
      final bytes = Uint8List.fromList([1, 0, 255, 127]);
      final message = GeminiProtocol.decode(
        utf8.encode(
          jsonEncode({
            'serverContent': {
              'inputTranscription': {'text': ' Hello '},
              'outputTranscription': {'text': 'Hi.'},
              'modelTurn': {
                'parts': [
                  {'thought': true, 'text': 'Not UI content'},
                  {
                    'inlineData': {
                      'mimeType': 'audio/pcm;rate=24000',
                      'data': base64Encode(bytes),
                    },
                  },
                ],
              },
            },
            'usageMetadata': {'promptTokenCount': 12, 'responseTokenCount': 7},
          }),
        ),
      );
      expect(message.inputText, ' Hello ');
      expect(message.outputText, 'Hi.');
      expect(message.audio.single, bytes);
      expect(message.usage!.input, 12);
      expect(message.usage!.output, 7);
    });

    test('unsupported PCM formats and malformed messages fail explicitly', () {
      for (final inline in [
        {'mimeType': 'audio/pcm;rate=16000', 'data': 'AAA='},
        {'mimeType': 'audio/pcm;rate=24000', 'data': 'AA=='},
        {'mimeType': 'audio/wav;rate=24000', 'data': 'AAA='},
      ]) {
        expect(
          () => GeminiProtocol.decode(
            jsonEncode({
              'serverContent': {
                'modelTurn': {
                  'parts': [
                    {'inlineData': inline},
                  ],
                },
              },
            }),
          ),
          throwsFormatException,
        );
      }
      expect(() => GeminiProtocol.decode('not json'), throwsFormatException);
      expect(
        () => GeminiProtocol.decode('{"toolCall":{"functionCalls":[]}}'),
        throwsFormatException,
      );
    });

    test(
      'service errors are redacted instead of showing reflected API keys',
      () {
        expect(
          () => GeminiProtocol.decode(
            jsonEncode({
              'error': {
                'code': 403,
                'status': 'PERMISSION_DENIED',
                'message': 'key: test-key',
              },
            }),
          ),
          throwsA(
            isA<AppFailure>()
                .having((e) => e.kind, 'kind', FailureKind.permission)
                .having(
                  (e) => e.message,
                  'redacted',
                  isNot(contains('test-key')),
                ),
          ),
        );
      },
    );

    test('grounded replies preserve source links, matched citations and search HTML', () {
      final reply = GeminiProtocol.grounding('r1', {
        'groundingChunks': [
          {
            'web': {'uri': 'https://example.org/fact', 'title': 'Fact source'},
          },
        ],
        'groundingSupports': [
          {
            'segment': {'text': 'Confirmed fact.'},
            'groundingChunkIndices': [0],
          },
        ],
        'searchEntryPoint': {'renderedContent': '<div>Google Search</div>'},
      }, 'Confirmed fact. More information.');
      expect(
        reply.answer.sources.single.url,
        Uri.parse('https://example.org/fact'),
      );
      expect(reply.answer.citations.single.offset, 15);
      expect(reply.searchEntryPoint, '<div>Google Search</div>');
      expect(reply.answer.spoken, isEmpty);
    });

    test('PCM microphone config preserves Android media routing and voice processing', () {
      final config = NativePcmAudio.inputConfig;
      expect(config.sampleRate, 16000);
      expect(config.numChannels, 1);
      expect(config.echoCancel, true);
      expect(config.androidConfig.manageBluetooth, false);
      expect(config.androidConfig.audioManagerMode.name, 'modeNormal');
      expect(config.audioInterruption.name, 'none');
    });
  });

  group('Gemini lifecycle', () {
    late FakeHost host;
    late FakePcmAudio audio;
    late FakeGeminiTransport transport;
    late GeminiVoiceSession voice;
    late List<LiveEvent> events;

    setUp(() {
      host = FakeHost();
      audio = FakePcmAudio();
      transport = FakeGeminiTransport();
      voice = GeminiVoiceSession(
        host: host,
        audio: audio,
        transport: transport,
        thinking: GeminiThinking.medium,
        setupTimeout: const Duration(seconds: 1),
      );
      events = [];
      voice.events.listen(events.add);
    });
    tearDown(() async {
      await voice.close();
      await host.dispose();
    });

    test('setup acknowledgment gates microphone and PCM chunks preserve byte order', () async {
      transport.autoReady = false;
      final start = voice.start(ApiCredential.parse('gemini-test-key'));
      await settleAsync();
      expect(audio.started, false);
      expect(transport.sent.single.containsKey('setup'), true);
      transport.receive({'setupComplete': <String, Object?>{}});
      await start;
      expect(audio.started, true);
      expect(events.whereType<LiveStarted>().length, 1);
      final bytes = Uint8List.fromList(List.generate(1280, (i) => i % 256));
      audio.microphone.add(Uint8List.sublistView(bytes, 0, 315));
      audio.microphone.add(Uint8List.sublistView(bytes, 315));
      final frames = transport.sent
          .skip(1)
          .map(
            (message) =>
                (message['realtimeInput']! as Map<String, Object?>)['audio']!
                    as Map<String, Object?>,
          )
          .toList();
      expect(frames.length, 2);
      expect(
        frames.every((frame) => frame['mimeType'] == 'audio/pcm;rate=16000'),
        true,
      );
      expect(
        frames
            .expand((frame) => base64Decode(frame['data']! as String))
            .toList(),
        bytes,
      );
      expect(jsonEncode(transport.sent), isNot(contains('gemini-test-key')));
    });

    test('filler speech never closes reasoning; interruption discards pending playback', () async {
      await voice.start(ApiCredential.parse('gemini-test-key'));
      transport.receive({
        'serverContent': {
          'modelTurn': {
            'parts': [
              {
                'inlineData': {
                  'mimeType': 'audio/pcm;rate=24000',
                  'data': 'AAA=',
                },
              },
            ],
          },
          'turnComplete': true,
          'interactionStatus': 'IN_PROGRESS',
        },
      });
      expect(audio.output.length, 1);
      expect(
        events.whereType<LiveInteraction>().last.status,
        InteractionStatus.thinking,
      );
      transport.receive({
        'serverContent': {'interrupted': true, 'turnComplete': true},
      });
      expect(audio.output, isEmpty);
      expect(transport.closed, false);
      expect(
        events.whereType<LiveInteraction>().last.status,
        InteractionStatus.thinking,
      );
      transport.receive({
        'serverContent': {'turnComplete': true, 'interactionStatus': 'IDLE'},
      });
      expect(
        events.whereType<LiveInteraction>().last.status,
        InteractionStatus.idle,
      );
      expect(events.whereType<LiveDelegation>(), isEmpty);
    });

    test(
      'mute ends audio input, unmute resumes, and close prevents later sends',
      () async {
        await voice.start(ApiCredential.parse('gemini-test-key'));
        await voice.setMuted(true);
        expect(transport.sent.last, GeminiProtocol.audioEnd);
        final mutedCount = transport.sent.length;
        audio.microphone.add(Uint8List(640));
        expect(transport.sent.length, mutedCount);
        await voice.setMuted(false);
        audio.microphone.add(Uint8List(640));
        expect(transport.sent.length, mutedCount + 1);
        await voice.close();
        expect(audio.disposed, true);
        expect(transport.closed, true);
        expect(host.ends, 1);
        await voice.close();
        expect(host.ends, 1);
      },
    );

    test('setup timeout releases native resources instead of opening a second session', () async {
      transport.autoReady = false;
      await expectLater(
        voice.start(ApiCredential.parse('gemini-test-key')),
        throwsA(isA<AppFailure>()),
      );
      expect(audio.disposed, true);
      expect(audio.started, false);
      expect(transport.closed, true);
      expect(host.ends, 1);
      expect(transport.sent.length, 1);
    });

    test(
      'a setup error is explicit and does not echo Google error text',
      () async {
        transport.autoReady = false;
        final starting = voice.start(ApiCredential.parse('gemini-test-key'));
        final expectation = expectLater(starting, throwsA(isA<AppFailure>()));
        await settleAsync();
        transport.receive({
          'error': {'code': 401, 'message': 'gemini-test-key'},
        });
        await expectation;
        expect(
          events.whereType<LiveFailure>().single.failure.message,
          isNot(contains('gemini-test-key')),
        );
        expect(audio.started, false);
        expect(transport.closed, true);
      },
    );

    test(
      'audio cleanup failure is not reported as a successful stop',
      () async {
        await voice.start(ApiCredential.parse('gemini-test-key'));
        audio.failDisposal = true;
        final closure = await voice.close();
        expect(closure.failure!.kind, FailureKind.audio);
        expect(host.ends, 1);
        expect(transport.closed, true);
      },
    );

    test('expiry warns without creating a new billable session', () async {
      await voice.start(ApiCredential.parse('gemini-test-key'));
      transport.receive({
        'goAway': {'timeLeft': '30s'},
      });
      expect(events.whereType<LiveFailure>().single.connectionLost, false);
      expect(transport.sent.length, 1);
      expect(transport.closed, false);
    });

    test(
      'grounding metadata received before a transcript is retained',
      () async {
        await voice.start(ApiCredential.parse('gemini-test-key'));
        transport.receive({
          'serverContent': {
            'groundingMetadata': {
              'groundingChunks': [
                {
                  'web': {'uri': 'https://example.org', 'title': 'Source'},
                },
              ],
            },
          },
        });
        transport.receive({
          'serverContent': {
            'outputTranscription': {'text': 'A current answer.'},
          },
        });
        final replies = events.whereType<LiveGrounding>().toList();
        expect(replies.last.grounding.id, replies.first.grounding.id);
        expect(replies.last.grounding.answer.detail, 'A current answer.');
        expect(replies.last.grounding.answer.sources.single.title, 'Source');
      },
    );
  });

  group('Gemini credentials', () {
    test('verification is Google-only metadata, with the key in a header not the URI', () async {
      final verifier = GeminiCredentialVerifier(
        clients: () => MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.host, 'generativelanguage.googleapis.com');
          expect(request.url.path, '/v1alpha/models/${Models.gemini}');
          expect(request.url.query, isEmpty);
          expect(request.headers['x-goog-api-key'], 'gemini-test-key');
          expect(request.headers.containsKey('Authorization'), false);
          expect(request.followRedirects, false);
          return http.Response('{"name":"models/${Models.gemini}"}', 200);
        }),
      );
      await verifier.verify(ApiCredential.parse('gemini-test-key'));
    });

    test('invalid keys cannot bypass verification but restricted keys require consent', () async {
      final invalid = GeminiCredentialVerifier(
        clients: () => MockClient(
          (_) async =>
              http.Response('{"error":{"message":"gemini-test-key"}}', 400),
        ),
      );
      await expectLater(
        invalid.verify(
          ApiCredential.parse('gemini-test-key'),
          allowLimitedVerification: true,
        ),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.authentication,
          ),
        ),
      );
      final restricted = GeminiCredentialVerifier(
        clients: () => MockClient((_) async => http.Response('{}', 403)),
      );
      await expectLater(
        restricted.verify(ApiCredential.parse('gemini-test-key')),
        throwsA(isA<CredentialAccessWarning>()),
      );
      await restricted.verify(
        ApiCredential.parse('gemini-test-key'),
        allowLimitedVerification: true,
      );
    });
  });
}
