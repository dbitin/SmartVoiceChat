import 'dart:async';

enum FailureKind {
  validation,
  authentication,
  permission,
  network,
  service,
  protocol,
  storage,
  cancelled,
  audio,
  unexpected,
}

class AppFailure implements Exception {
  const AppFailure(this.kind, this.message, {this.diagnostics});

  final FailureKind kind;
  final String message;
  final String? diagnostics;

  static AppFailure from(Object error) => switch (error) {
    AppFailure failure => failure,
    TimeoutException() => const AppFailure(
      FailureKind.network,
      'The operation timed out. Retry explicitly when you are ready.',
    ),
    FormatException() => const AppFailure(
      FailureKind.protocol,
      'A service returned an invalid response. No successful result was assumed.',
    ),
    _ => const AppFailure(
      FailureKind.unexpected,
      'An unexpected error occurred. End the conversation and try again.',
    ),
  };

  static AppFailure openAi({int? status, String? code}) {
    if (status == 401 || code == 'invalid_api_key') {
      return const AppFailure(
        FailureKind.authentication,
        'OpenAI rejected the API key. Update it in Settings.',
      );
    }
    if (status == 403 || code == 'permission_denied') {
      return const AppFailure(
        FailureKind.permission,
        'This key or project does not have the required OpenAI permissions.',
      );
    }
    if (code == 'insufficient_quota') {
      return const AppFailure(
        FailureKind.service,
        'The OpenAI project has insufficient quota. Check its billing and limits.',
      );
    }
    if (status == 429 || code == 'rate_limit_exceeded') {
      return const AppFailure(
        FailureKind.service,
        'OpenAI rate-limited this request. It will not be retried automatically.',
      );
    }
    if (status == 400 || status == 404) {
      return const AppFailure(
        FailureKind.service,
        'OpenAI rejected the model or request options. Check model access, '
        'reasoning effort, and service-tier availability. No setting was downgraded.',
      );
    }
    return const AppFailure(
      FailureKind.service,
      'OpenAI could not complete the operation. No result was assumed.',
    );
  }

  @override
  String toString() => message;
}

class CredentialAccessWarning extends AppFailure {
  const CredentialAccessWarning(super.kind, super.message);
}

const cancelledFailure = AppFailure(
  FailureKind.cancelled,
  'The operation was cancelled.',
);
