import 'dart:convert';

import '../../domain/credentials/credentials.dart';
import '../../domain/failure.dart';
import 'gemini_http.dart';

class GeminiDiagnostics {
  final _events = <Map<String, Object?>>[];
  String? _secret;
  bool setupComplete = false;

  void begin(ApiCredential credential) {
    _secret = credential.storageValue;
    setupComplete = false;
    _events.clear();
    record('connect_started');
  }

  void forgetCredential() {
    _secret = null;
  }

  String redact(String text) {
    var safe = text;
    final secret = _secret;
    if (secret != null && secret.isNotEmpty) {
      for (final representation in {
        secret,
        Uri.encodeComponent(secret),
        jsonEncode(secret).substring(1, jsonEncode(secret).length - 1),
      }) {
        safe = safe.replaceAll(representation, '[redacted]');
      }
    }
    safe = safe
        .replaceAll(RegExp(r'AIza[0-9A-Za-z_-]{10,}'), '[redacted]')
        .replaceAll(
          RegExp(r'Bearer\s+\S+', caseSensitive: false),
          'Bearer [redacted]',
        )
        .replaceAllMapped(
          RegExp(
            r'''([?&](?:key|api_key|access_token)=)[^&\s"'<>]+''',
            caseSensitive: false,
          ),
          (match) => '${match[1]}[redacted]',
        )
        .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ');
    return String.fromCharCodes(safe.runes.take(1600));
  }

  void record(String event, {int? code, String? detail}) {
    _events.add({
      'utc': DateTime.now().toUtc().toIso8601String(),
      'event': event,
      'setupComplete': setupComplete,
      'code': ?code,
      if (detail != null) 'detail': redact(detail),
    });
    if (_events.length > 32) _events.removeAt(0);
  }

  void sentSetup(Map<String, Object?> message) {
    final setup = message['setup'];
    if (setup is! Map<String, Object?>) return;
    final generation = setup['generationConfig'];
    final thinking = generation is Map<String, Object?>
        ? generation['thinkingConfig']
        : null;
    final speech = generation is Map<String, Object?>
        ? generation['speechConfig']
        : null;
    final voice = speech is Map<String, Object?> ? speech['voiceConfig'] : null;
    final prebuilt = voice is Map<String, Object?>
        ? voice['prebuiltVoiceConfig']
        : null;
    final tools = setup['tools'];
    record(
      'setup_sent',
      detail: jsonEncode({
        'model': setup['model'],
        'thinkingLevel': thinking is Map<String, Object?>
            ? thinking['thinkingLevel']
            : null,
        'voice': prebuilt is Map<String, Object?>
            ? prebuilt['voiceName']
            : null,
        'toolsConfigured': tools is List<Object?> && tools.isNotEmpty,
        'inputTranscription': setup.containsKey('inputAudioTranscription'),
        'outputTranscription': setup.containsKey('outputAudioTranscription'),
        'contextCompression': setup.containsKey('contextWindowCompression'),
      }),
    );
  }

  void received(Object frame) {
    if (setupComplete) return;
    try {
      final String text;
      if (frame is String) {
        text = frame;
      } else if (frame is List<int>) {
        text = utf8.decode(frame);
      } else {
        record('invalid_setup_frame');
        return;
      }
      final value = jsonDecode(text);
      if (value is! Map<String, Object?>) {
        record('invalid_setup_frame');
        return;
      }
      final error = value['error'];
      if (error is Map<String, Object?>) {
        record(
          'server_setup_error',
          code: error['code'] is int ? error['code']! as int : null,
          detail: error['message'] is String
              ? error['message']! as String
              : null,
        );
      }
      if (value['setupComplete'] != null) {
        setupComplete = true;
        record('setup_acknowledged');
      }
    } on FormatException {
      record('malformed_setup_frame');
    }
  }

  AppFailure serverClosed(int? code, String? reason) {
    final quota = isGeminiQuotaReason(reason);
    final safeReason =
        !setupComplete && reason != null && reason.trim().isNotEmpty
        ? redact(reason)
        : null;
    record(
      'server_closed',
      code: code,
      detail:
          safeReason ??
          (quota ? 'Quota rejection; runtime message omitted.' : null),
    );
    final phase = setupComplete ? 'after setup' : 'before setup completed';
    final label = code == null ? 'no close code' : 'WebSocket $code';
    if (quota) {
      return AppFailure(
        FailureKind.service,
        '${geminiFailure(code: 429).message} ($label, $phase.)',
        diagnostics: report,
      );
    }
    return AppFailure(
      code == 1007 || code == 1008 || code == 1011
          ? FailureKind.service
          : FailureKind.network,
      'Gemini closed the connection $phase ($label).'
      '${safeReason == null ? '' : ' Google: $safeReason'} '
      'No session was restarted.',
      diagnostics: report,
    );
  }

  AppFailure attach(AppFailure failure) =>
      AppFailure(failure.kind, failure.message, diagnostics: report);

  String get report => const JsonEncoder.withIndent('  ').convert({
    'format': 'smartvoicechat.gemini.connection.v1',
    'privacy':
        'No keys, audio, transcripts, or system instructions are recorded. '
        'Server error text is retained only before setup completes and is redacted.',
    'events': _events,
  });
}
