import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_voice_chat/domain/conversation/contracts.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/domain/settings/preferences.dart';
import 'package:smart_voice_chat/infrastructure/openai/openai_http.dart';
import 'package:smart_voice_chat/infrastructure/openai/responses/responses_client.dart';
import 'package:smart_voice_chat/infrastructure/openai/responses/sse.dart';

String frame(Map<String, Object?> value) => 'data: ${jsonEncode(value)}\n\n';

Map<String, Object?> completed({
  bool refusal = false,
  String status = 'completed',
  String serviceTier = 'fast',
  String? outputText,
  List<Map<String, Object?>> annotations = const [],
  List<Map<String, Object?>> precedingOutput = const [],
}) => {
  'type': 'response.completed',
  'response': {
    'status': status,
    'service_tier': serviceTier,
    'usage': {'input_tokens': 30, 'output_tokens': 40},
    'output': [
      ...precedingOutput,
      {
        'type': 'message',
        'content': [
          refusal
              ? {
                  'type': 'refusal',
                  'refusal': 'I cannot help with that request.',
                }
              : {
                  'type': 'output_text',
                  'text':
                      outputText ??
                      jsonEncode({
                        'spoken': 'Hello \u4e16\u754c.',
                        'detail': 'A complete detailed answer.',
                      }),
                  'annotations': annotations,
                },
        ],
      },
    ],
  },
};

Map<String, Object?> searchCall({
  String status = 'completed',
  List<Map<String, Object?>> sources = const [],
}) => {
  'type': 'web_search_call',
  'id': 'ws_test',
  'status': status,
  'action': {'type': 'search', 'sources': sources},
};

Map<String, Object?> citationFor(
  String raw,
  String reference, {
  String url = 'https://example.org/news',
  String title = 'Example news',
}) {
  final start = raw.indexOf(reference);
  if (start < 0) throw ArgumentError('The fixture reference is missing.');
  return {
    'type': 'url_citation',
    'start_index': raw.substring(0, start).runes.length,
    'end_index': raw.substring(0, start + reference.length).runes.length,
    'url': url,
    'title': title,
  };
}

ReasoningOperation operationFor(String wire) =>
    OpenAiReasoningClient(
      clients: () => MockClient.streaming(
        (request, body) async => http.StreamedResponse(
          Stream.fromIterable(utf8.encode(wire).map((byte) => [byte])),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        ),
      ),
    ).start(
      credential: ApiCredential.parse('test-only-key'),
      preferences: const Preferences(
        effort: ReasoningEffort.max,
        serviceTier: ServiceTier.fast,
      ),
      context: 'A synthetic transcript.',
    );

void main() {
  test('key verification times out when response headers arrive but the body stalls', () async {
    final body = StreamController<List<int>>();
    final verifier = OpenAiCredentialVerifier(
      timeout: const Duration(milliseconds: 10),
      clients: () => MockClient.streaming(
        (request, stream) async => http.StreamedResponse(body.stream, 200),
      ),
    );
    try {
      await expectLater(
        verifier.verify(ApiCredential.parse('test-only-key')),
        throwsA(
          isA<AppFailure>().having((e) => e.kind, 'kind', FailureKind.network),
        ),
      );
    } finally {
      await body.close();
    }
  });

  test('SSE joins fragmented UTF-8 and multiline fields correctly', () async {
    final wire =
        ': keepalive\r\nevent: example\r\ndata: hello \u4e16\u754c\r\n'
        'data: second line\r\n\r\ndata: next\n\n';
    final events = await decodeServerSentEvents(
      Stream.fromIterable(utf8.encode(wire).map((byte) => [byte])),
    ).toList();
    expect(events.length, 2);
    expect(events.first.type, 'example');
    expect(events.first.data, 'hello \u4e16\u754c\nsecond line');
    expect(events.last.data, 'next');
  });

  test('an unterminated SSE record is not accepted as complete', () async {
    await expectLater(
      decodeServerSentEvents(Stream.value(utf8.encode('data: truncated')))
          .toList(),
      throwsFormatException,
    );
  });

  test('complete structured answers retain usage and actual tier', () async {
    final events = await operationFor(
      frame({'type': 'response.in_progress'}) + frame(completed()),
    ).events.toList();
    final answer = (events.last as ReasoningCompleted).answer;
    expect(answer.spoken, 'Hello \u4e16\u754c.');
    expect(answer.detail, 'A complete detailed answer.');
    expect(answer.usage!.input, 30);
    expect(answer.usage!.output, 40);
    expect(answer.actualTier, 'fast');
  });

  for (final (tier, apiValue) in [
    (ServiceTier.standard, 'default'),
    (ServiceTier.fast, 'fast'),
    (ServiceTier.ultrafast, 'ultrafast'),
  ]) {
    for (final effort in Models.efforts) {
      test(
        'direct requests send ${tier.label} with ${effort.name} effort without redirects',
        () async {
          final seen = <http.Request>[];
          final client = OpenAiReasoningClient(
            clients: () => MockClient((request) async {
              seen.add(request);
              return http.Response(
                frame(completed(serviceTier: apiValue)),
                200,
                headers: {'content-type': 'text/event-stream; charset=utf-8'},
              );
            }),
          );
          final events = await client
              .start(
                credential: ApiCredential.parse('test-only-key'),
                preferences: Preferences(effort: effort, serviceTier: tier),
                context: 'Synthetic input.',
              )
              .events
              .toList();
          final request = seen.single;
          expect(request.url, Uri.parse('https://api.openai.com/v1/responses'));
          expect(request.followRedirects, false);
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['model'], 'gpt-6-astra');
          expect(body['reasoning'], {'effort': effort.name});
          expect(body['service_tier'], apiValue);
          expect(body['store'], false);
          expect(body['stream'], true);
          expect(body['tools'], [
            {'type': 'web_search', 'external_web_access': true},
          ]);
          expect(body['tool_choice'], 'auto');
          expect(body['include'], ['web_search_call.action.sources']);
          expect(body['instructions'], contains('Use it when'));
          expect(body['instructions'], contains('current UTC date'));
          expect(
            body['instructions'],
            isNot(contains('No external tools are configured')),
          );
          expect(request.body, isNot(contains('test-only-key')));
          expect(
            (events.last as ReasoningCompleted).answer.actualTier,
            apiValue,
          );
        },
      );
    }
  }

  test('default requests use Standard service tier and Medium effort', () {
    final body = OpenAiReasoningClient.requestBody(
      const Preferences(),
      'Synthetic input.',
    );
    expect(body['service_tier'], 'default');
    expect(body['reasoning'], {'effort': 'medium'});
  });

  test(
    'search progress is streamed and final tool usage is preserved',
    () async {
      final events = await operationFor(
        frame({'type': 'response.web_search_call.in_progress'}) +
            frame({'type': 'response.web_search_call.searching'}) +
            frame({'type': 'response.web_search_call.completed'}) +
            frame(completed(precedingOutput: [searchCall()])),
      ).events.toList();
      expect(events.whereType<ReasoningProgress>().map((e) => e.label), [
        'Reasoning',
        'Searching the web',
        'Searching the web',
        'Reviewing web sources',
      ]);
      final answer = (events.last as ReasoningCompleted).answer;
      expect(answer.usedWebSearch, true);
      expect(answer.sources, isEmpty);
    },
  );

  test(
    'answers without a search do not imply that web access was used',
    () async {
      final events = await operationFor(frame(completed())).events.toList();
      final answer = (events.last as ReasoningCompleted).answer;
      expect(answer.usedWebSearch, false);
      expect(answer.sources, isEmpty);
      expect(answer.citations, isEmpty);
    },
  );

  test(
    'URL annotations remain inline through JSON escapes and Unicode',
    () async {
      const marker = '\uE200cite\uE202turn0search0\uE201';
      const detail =
          'A \u{1f30d} update:\n"Confirmed" \u4e16\u754c$marker More text.';
      final raw = jsonEncode({'spoken': 'An update.', 'detail': detail})
          .replaceFirst('"detail"', r'"\u0064etail"')
          .replaceFirst('\u4e16', r'\u4e16');
      final events = await operationFor(
        frame(
          completed(
            outputText: raw,
            annotations: [citationFor(raw, marker), citationFor(raw, marker)],
            precedingOutput: [
              searchCall(
                sources: [
                  {
                    'type': 'url',
                    'url': 'https://example.org/news',
                    'title': 'Search title',
                  },
                  {'type': 'url', 'url': 'https://example.net/other'},
                ],
              ),
            ],
          ),
        ),
      ).events.toList();
      final answer = (events.last as ReasoningCompleted).answer;
      expect(answer.detail, detail);
      expect(answer.usedWebSearch, true);
      expect(answer.sources.length, 2);
      expect(answer.sources.first.cited, true);
      expect(answer.sources.first.title, 'Example news');
      expect(answer.sources.last.cited, false);
      expect(answer.sources.last.title, 'example.net');
      expect(answer.citations.length, 1);
      expect(
        answer.citations.single.offset,
        detail.indexOf(marker) + marker.length,
      );
      expect(
        answer.citations.single.source.url,
        Uri.parse('https://example.org/news'),
      );
      expect(answer.spoken, 'An update.');
    },
  );

  test('citations in spoken text are not read aloud and remain visible as footnotes', () async {
    const marker = '\uE200cite\uE202turn0search0\uE201';
    final raw = jsonEncode({
      'spoken': 'Confirmed.$marker',
      'detail': 'Confirmed in detail.',
    });
    final events = await operationFor(
      frame(
        completed(
          outputText: raw,
          annotations: [citationFor(raw, marker)],
          precedingOutput: [searchCall()],
        ),
      ),
    ).events.toList();
    final answer = (events.last as ReasoningCompleted).answer;
    expect(answer.spoken, 'Confirmed.');
    expect(answer.citations.single.offset, answer.detail.length);
  });

  test(
    'search commentary does not corrupt the final structured answer',
    () async {
      final events = await operationFor(
        frame(
          completed(
            precedingOutput: [
              {
                'type': 'message',
                'phase': 'commentary',
                'content': [
                  {'type': 'output_text', 'text': 'I am checking the web.'},
                ],
              },
              searchCall(),
            ],
          ),
        ),
      ).events.toList();
      expect(
        (events.last as ReasoningCompleted).answer.detail,
        'A complete detailed answer.',
      );
    },
  );

  test(
    'unfinished or failed web tools are not presented as completed research',
    () async {
      for (final status in ['failed', 'in_progress', 'searching']) {
        await expectLater(
          operationFor(
            frame(completed(precedingOutput: [searchCall(status: status)])),
          ).events.toList(),
          throwsA(
            isA<AppFailure>()
                .having((e) => e.kind, 'kind', FailureKind.service)
                .having(
                  (e) => e.message,
                  'search failure',
                  contains('Web search did not complete'),
                ),
          ),
        );
      }
    },
  );

  test('only usable HTTP(S) citations can become clickable sources', () async {
    final raw = jsonEncode({'spoken': 'A fact.', 'detail': 'A sourced fact.'});
    for (final url in [
      'javascript:alert(1)',
      'file:///C:/private.txt',
      'https://user:password@example.org',
      'https:',
      '/relative',
    ]) {
      await expectLater(
        operationFor(
          frame(
            completed(
              outputText: raw,
              annotations: [citationFor(raw, 'sourced fact.', url: url)],
              precedingOutput: [searchCall()],
            ),
          ),
        ).events.toList(),
        throwsA(
          isA<AppFailure>().having((e) => e.kind, 'kind', FailureKind.protocol),
        ),
      );
    }
  });

  test('invalid citation offsets fail explicitly instead of creating misleading links', () async {
    final raw = jsonEncode({'spoken': 'A fact.', 'detail': 'A sourced fact.'});
    final annotation = citationFor(raw, 'sourced fact.');
    annotation['end_index'] = raw.length + 1;
    await expectLater(
      operationFor(frame(completed(outputText: raw, annotations: [annotation])))
          .events
          .toList(),
      throwsA(
        isA<AppFailure>().having((e) => e.kind, 'kind', FailureKind.protocol),
      ),
    );
  });

  test('a refusal is a refusal, not a parsed factual JSON answer', () async {
    final events = await operationFor(frame(completed(refusal: true))).events
        .toList();
    final answer = (events.last as ReasoningCompleted).answer;
    expect(answer.refused, true);
    expect(answer.spoken, contains('cannot help'));
  });

  test(
    'partial output, incomplete response and malformed output fail explicitly',
    () async {
      for (final wire in [
        frame({'type': 'response.output_text.delta', 'delta': 'partial'}),
        frame({'type': 'response.incomplete', 'response': {}}),
        frame(completed(status: 'incomplete')),
        'data: invalid-json\n\n',
        'data: [DONE]\n\n',
      ]) {
        await expectLater(
          operationFor(wire).events.toList(),
          throwsA(isA<AppFailure>()),
        );
      }
    },
  );

  test('cancellation before dispatch makes no request', () async {
    var requests = 0;
    final operation =
        OpenAiReasoningClient(
          clients: () => MockClient((request) async {
            requests++;
            return http.Response('', 200);
          }),
        ).start(
          credential: ApiCredential.parse('test-only-key'),
          preferences: const Preferences(),
          context: 'text',
        );
    operation.cancel();
    await expectLater(
      operation.events.toList(),
      throwsA(
        isA<AppFailure>().having((e) => e.kind, 'kind', FailureKind.cancelled),
      ),
    );
    expect(requests, 0);
  });

  test(
    'cancelling a running web search suppresses late results without replay',
    () async {
      final body = StreamController<List<int>>();
      var requests = 0;
      final operation =
          OpenAiReasoningClient(
            clients: () => MockClient.streaming((request, stream) async {
              requests++;
              return http.StreamedResponse(
                body.stream,
                200,
                headers: {'content-type': 'text/event-stream'},
              );
            }),
          ).start(
            credential: ApiCredential.parse('test-only-key'),
            preferences: const Preferences(),
            context: 'Find a current fact.',
          );
      final searching = Completer<void>();
      final observed = <ReasoningEvent>[];
      final done = Completer<Object?>();
      final subscription = operation.events.listen(
        (event) {
          observed.add(event);
          if (event is ReasoningProgress &&
              event.label == 'Searching the web') {
            searching.complete();
          }
        },
        onError: (Object error) {
          if (!done.isCompleted) done.complete(error);
        },
        onDone: () {
          if (!done.isCompleted) done.complete(null);
        },
      );
      try {
        body.add(
          utf8.encode(frame({'type': 'response.web_search_call.searching'})),
        );
        await searching.future;
        operation.cancel();
        body.add(
          utf8.encode(frame(completed(precedingOutput: [searchCall()]))),
        );
        await body.close();
        expect(
          await done.future,
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.cancelled,
          ),
        );
        expect(observed.whereType<ReasoningCompleted>(), isEmpty);
        expect(requests, 1);
      } finally {
        await subscription.cancel();
        await body.close();
      }
    },
  );

  test('HTTP failures redact provider messages and do not retry', () async {
    var requests = 0;
    final operation =
        OpenAiReasoningClient(
          clients: () => MockClient((request) async {
            requests++;
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'invalid_api_key',
                  'message': 'Leaked test-only-key',
                },
              }),
              401,
            );
          }),
        ).start(
          credential: ApiCredential.parse('test-only-key'),
          preferences: const Preferences(),
          context: 'text',
        );
    await expectLater(
      operation.events.toList(),
      throwsA(
        isA<AppFailure>()
            .having((e) => e.kind, 'kind', FailureKind.authentication)
            .having(
              (e) => e.message,
              'redacted',
              isNot(contains('test-only-key')),
            ),
      ),
    );
    expect(requests, 1);
  });

  test(
    'key verification makes only a non-billable model metadata request',
    () async {
      final verifier = OpenAiCredentialVerifier(
        clients: () => MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/v1/models');
          expect(request.followRedirects, false);
          return http.Response(
            jsonEncode({
              'data': [
                {'id': Models.voice},
                {'id': Models.reasoning},
              ],
            }),
            200,
          );
        }),
      );
      await verifier.verify(ApiCredential.parse('test-only-key'));
    },
  );

  test('restricted-key verification needs explicit acknowledgment', () async {
    final verifier = OpenAiCredentialVerifier(
      clients: () => MockClient(
        (request) async =>
            http.Response('{"error":{"code":"permission_denied"}}', 403),
      ),
    );
    await expectLater(
      verifier.verify(ApiCredential.parse('test-only-key')),
      throwsA(isA<CredentialAccessWarning>()),
    );
    await verifier.verify(
      ApiCredential.parse('test-only-key'),
      allowLimitedVerification: true,
    );
  });

  test(
    'acknowledging limited verification never bypasses invalid authentication',
    () async {
      final verifier = OpenAiCredentialVerifier(
        clients: () => MockClient(
          (request) async =>
              http.Response('{"error":{"code":"invalid_api_key"}}', 401),
        ),
      );
      await expectLater(
        verifier.verify(
          ApiCredential.parse('test-only-key'),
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
    },
  );
}
