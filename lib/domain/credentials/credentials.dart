import '../failure.dart';

final class ApiCredential {
  ApiCredential._(this._value);

  factory ApiCredential.parse(String input) {
    final value = input.trim();
    if (value.isEmpty || !RegExp(r'^[\x21-\x7e]+$').hasMatch(value)) {
      throw const AppFailure(
        FailureKind.validation,
        'Enter an API key using printable ASCII, without spaces or line breaks.',
      );
    }
    return ApiCredential._(value);
  }

  final String _value;

  String get authorization => 'Bearer $_value';
  String get storageValue => _value;

  @override
  String toString() => 'ApiCredential([redacted])';
}

abstract interface class CredentialStore {
  Future<ApiCredential?> read();
  Future<void> write(ApiCredential credential);
  Future<void> delete();
}

abstract interface class CredentialVerifier {
  Future<void> verify(
    ApiCredential credential, {
    bool allowLimitedVerification = false,
  });
}
