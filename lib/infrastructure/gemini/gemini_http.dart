import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/credentials/credentials.dart';
import '../../domain/failure.dart';
import '../../domain/json_fields.dart';
import '../../domain/settings/preferences.dart';
import '../openai/openai_http.dart' show HttpClientFactory, readBody;

AppFailure geminiFailure({int? code, String? status}) {
  if (code == 401 || status == 'UNAUTHENTICATED') {
    return const AppFailure(
      FailureKind.authentication,
      'Gemini rejected the API key. Update the Gemini key in Settings.',
    );
  }
  if (code == 403 || status == 'PERMISSION_DENIED') {
    return const AppFailure(
      FailureKind.permission,
      'The Gemini key or project lacks access. Check its API restrictions and model availability.',
    );
  }
  if (code == 429 || status == 'RESOURCE_EXHAUSTED') {
    return const AppFailure(
      FailureKind.service,
      'Gemini project/model quota is exhausted or unavailable. Check the key\'s '
      'project in Google AI Studio for live-model limits and billing before '
      'retrying. The request was not retried.',
    );
  }
  if (code == 400 ||
      code == 404 ||
      code == 1008 ||
      status == 'INVALID_ARGUMENT') {
    return const AppFailure(
      FailureKind.service,
      'Gemini rejected the key, model, or session configuration. Check API access and settings.',
    );
  }
  return const AppFailure(
    FailureKind.service,
    'Gemini could not complete the operation. No session was restarted automatically.',
  );
}

bool isGeminiQuotaReason(String? reason) {
  if (reason == null) return false;
  return RegExp(
    r'\bquota\b|\bresource_exhausted\b|\brate[- ]limit',
    caseSensitive: false,
  ).hasMatch(reason);
}

AppFailure geminiTransportFailure(Object error) {
  if (error is SocketException ||
      error is http.ClientException ||
      error is WebSocketException ||
      error is HandshakeException) {
    return const AppFailure(
      FailureKind.network,
      'The Gemini connection failed. Check the network and your Gemini key, then retry explicitly.',
    );
  }
  return AppFailure.from(error);
}

class GeminiCredentialVerifier implements CredentialVerifier {
  GeminiCredentialVerifier({
    HttpClientFactory? clients,
    this.timeout = const Duration(seconds: 20),
  }) : _clients = clients ?? http.Client.new;

  final HttpClientFactory _clients;
  final Duration timeout;

  @override
  Future<void> verify(
    ApiCredential credential, {
    bool allowLimitedVerification = false,
  }) async {
    final client = _clients();
    try {
      final request =
          http.Request(
              'GET',
              Uri.https(
                'generativelanguage.googleapis.com',
                '/v1alpha/models/${Models.gemini}',
              ),
            )
            ..followRedirects = false
            ..headers['x-goog-api-key'] = credential.storageValue;
      final response = await client.send(request).timeout(timeout);
      final text = await readBody(
        response.stream,
        limit: 65536,
      ).timeout(timeout);
      if (response.statusCode == 403 || response.statusCode == 404) {
        if (!allowLimitedVerification) {
          throw const CredentialAccessWarning(
            FailureKind.permission,
            'Gemini model access could not be verified with this key. '
            'Save it anyway? Live model access and billing will be checked '
            'only when you start a Gemini conversation.',
          );
        }
        return;
      }
      if (response.statusCode != 200) {
        if (response.statusCode == 400 || response.statusCode == 401) {
          throw geminiFailure(code: 401);
        }
        throw geminiFailure(code: response.statusCode);
      }
      final model = objectValue(jsonDecode(text));
      if (model['name'] != 'models/${Models.gemini}') {
        throw const FormatException('Unexpected Gemini model metadata.');
      }
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(geminiTransportFailure(error), stack);
    } finally {
      client.close();
    }
  }
}
