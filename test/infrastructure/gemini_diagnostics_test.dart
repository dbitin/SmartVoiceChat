import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/settings/preferences.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_diagnostics.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_protocol.dart';

void main() {
  test('observed Google 1011 quota close is an actionable service error, not a network failure', () {
    final diagnostic = GeminiDiagnostics()
      ..begin(ApiCredential.parse('synthetic-key'));
    final failure = diagnostic.serverClosed(
      1011,
      'You exceeded your current quota, please check your plan and billing details. '
      'For more information on this error, head to: h',
    );
    expect(failure.kind.name, 'service');
    expect(failure.message, contains('project/model quota'));
    expect(failure.message, contains('Google AI Studio'));
    expect(failure.message, contains('WebSocket 1011'));
    expect(failure.message, isNot(contains('head to: h')));
    expect(failure.diagnostics, contains('You exceeded your current quota'));
  });

  test(
    'runtime quota classification does not retain private server detail',
    () {
      final diagnostic = GeminiDiagnostics()
        ..begin(ApiCredential.parse('synthetic-key'));
      diagnostic.received('{"setupComplete":{}}');
      final failure = diagnostic.serverClosed(
        1011,
        'Quota exceeded while handling private utterance',
      );
      expect(failure.message, contains('quota'));
      expect(diagnostic.report, isNot(contains('private utterance')));
    },
  );

  test('startup close code and reason are retained with the exact credential redacted', () {
    final diagnostic = GeminiDiagnostics()
      ..begin(ApiCredential.parse('synthetic-private-key'))
      ..record('http_upgrade_response', code: 101)
      ..sentSetup(GeminiProtocol.setup(GeminiThinking.medium));
    final failure = diagnostic.serverClosed(
      1007,
      'Unsupported setup option. API key synthetic-private-key',
    );
    expect(failure.message, contains('WebSocket 1007'));
    expect(failure.message, contains('Unsupported setup option'));
    expect(failure.message, isNot(contains('synthetic-private-key')));
    expect(failure.diagnostics, isNot(contains('synthetic-private-key')));
    expect(failure.diagnostics, contains('setup_sent'));
    expect(diagnostic.report, isNot(contains('You are SmartVoiceChat')));
  });

  test('encoded keys and other obvious key/token forms are redacted', () {
    final diagnostic = GeminiDiagnostics()
      ..begin(ApiCredential.parse('synthetic-key&value'));
    final googlePattern = 'AIza${List.filled(35, 'X').join()}';
    final text = diagnostic.redact(
      'synthetic-key&value synthetic-key%26value $googlePattern '
      'https://example.org?key=another-secret&x=1 Bearer secret-token',
    );
    expect(text, isNot(contains('synthetic-key')));
    expect(text, isNot(contains(googlePattern)));
    expect(text, isNot(contains('another-secret')));
    expect(text, isNot(contains('secret-token')));
    expect(text, contains('[redacted]'));
  });

  test(
    'audio and transcripts are not logged and runtime close text is omitted',
    () {
      final diagnostic = GeminiDiagnostics()
        ..begin(ApiCredential.parse('synthetic-key'));
      diagnostic.received('{"setupComplete":{}}');
      diagnostic.received(
        jsonEncode({
          'serverContent': {
            'inputTranscription': {'text': 'private spoken content'},
            'modelTurn': {
              'parts': [
                {
                  'inlineData': {'data': 'sensitive-audio'},
                },
              ],
            },
          },
        }),
      );
      final failure = diagnostic.serverClosed(1011, 'private spoken content');
      expect(failure.message, isNot(contains('private spoken content')));
      expect(diagnostic.report, isNot(contains('private spoken content')));
      expect(diagnostic.report, isNot(contains('sensitive-audio')));
      expect(diagnostic.report, contains('setup_acknowledged'));
      expect(diagnostic.report, contains('1011'));
    },
  );

  test(
    'structured startup errors are redacted and diagnostic history is bounded',
    () {
      final diagnostic = GeminiDiagnostics()
        ..begin(ApiCredential.parse('synthetic-key'));
      diagnostic.received(
        '{"error":{"code":400,"message":"invalid synthetic-key"}}',
      );
      expect(diagnostic.report, contains('server_setup_error'));
      expect(diagnostic.report, isNot(contains('synthetic-key')));
      for (var i = 0; i < 50; i++) {
        diagnostic.record('test_event', code: i);
      }
      final report = jsonDecode(diagnostic.report) as Map<String, Object?>;
      expect((report['events']! as List).length, 32);
    },
  );
}
