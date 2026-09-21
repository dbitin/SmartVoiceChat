import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/credentials/credentials.dart';
import '../../domain/failure.dart';
import '../../domain/json_fields.dart';
import '../../domain/settings/preferences.dart';

typedef HttpClientFactory = http.Client Function();

http.Request authorizedRequest(
  String method,
  String endpoint,
  ApiCredential credential, {
  Map<String, Object?>? body,
}) {
  final request = http.Request(method, Uri.https('api.openai.com', endpoint))
    ..followRedirects = false
    ..headers['Authorization'] = credential.authorization;
  if (body != null) {
    request.headers['Content-Type'] = 'application/json';
    request.body = jsonEncode(body);
  }
  return request;
}

Future<String> readBody(
  Stream<List<int>> stream, {
  int limit = 1024 * 1024,
}) async {
  final bytes = <int>[];
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > limit) {
      throw const AppFailure(
        FailureKind.protocol,
        'A service response exceeded the permitted message size.',
      );
    }
    bytes.addAll(chunk);
  }
  return utf8.decode(bytes);
}

Future<AppFailure> responseFailure(http.StreamedResponse response) async {
  final text = await readBody(response.stream, limit: 65536);
  String? code;
  if (text.trimLeft().startsWith('{')) {
    try {
      final error = objectValue(objectValue(jsonDecode(text))['error']);
      final value = error['code'];
      if (value is String) code = value;
    } on FormatException {
      return AppFailure.openAi(status: response.statusCode);
    }
  }
  // Never forward provider error messages: they can echo an API key or input.
  return AppFailure.openAi(status: response.statusCode, code: code);
}

AppFailure transportFailure(Object error) {
  if (error is SocketException || error is http.ClientException) {
    return const AppFailure(
      FailureKind.network,
      'The connection to OpenAI failed. Check your network and retry explicitly.',
    );
  }
  return AppFailure.from(error);
}

class OpenAiCredentialVerifier implements CredentialVerifier {
  OpenAiCredentialVerifier({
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
      final response = await client
          .send(authorizedRequest('GET', '/v1/models', credential))
          .timeout(timeout);
      if (response.statusCode == 403) {
        await readBody(response.stream, limit: 65536).timeout(timeout);
        if (!allowLimitedVerification) {
          throw const CredentialAccessWarning(
            FailureKind.permission,
            'This key cannot list models, so its inference access could not be '
            'verified. Save it anyway and check access when you start a conversation?',
          );
        }
        return;
      }
      if (response.statusCode != 200) {
        throw await responseFailure(response).timeout(timeout);
      }
      final body = objectValue(
        jsonDecode(await readBody(response.stream).timeout(timeout)),
      );
      final models = listValue(body['data'])
          .map((item) => stringValue(objectValue(item)['id']))
          .toSet();
      if ((!models.contains(Models.voice) ||
              !models.contains(Models.reasoning)) &&
          !allowLimitedVerification) {
        throw const CredentialAccessWarning(
          FailureKind.permission,
          'The key authenticated, but the required models were not both listed. '
          'Save it anyway? Model access and billing will be checked by your '
          'first conversation, not by this metadata request.',
        );
      }
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(transportFailure(error), stack);
    } finally {
      client.close();
    }
  }
}
