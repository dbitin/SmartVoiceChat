import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../domain/credentials/credentials.dart';
import '../../domain/failure.dart';

class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore({
    this._storageKey = key,
    this._storage = const FlutterSecureStorage(
      aOptions: AndroidOptions(resetOnError: false),
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.unlocked_this_device,
        synchronizable: false,
      ),
    ),
  });

  static const key = 'openai_api_key';
  static const geminiKey = 'gemini_api_key';
  final String _storageKey;
  final FlutterSecureStorage _storage;

  @override
  Future<ApiCredential?> read() async {
    try {
      final value = await _storage.read(key: _storageKey);
      return value == null ? null : ApiCredential.parse(value);
    } on Object {
      throw const AppFailure(
        FailureKind.storage,
        'The secure credential store could not be read. Unlock the device and retry.',
      );
    }
  }

  @override
  Future<void> write(ApiCredential credential) async {
    try {
      await _storage.write(key: _storageKey, value: credential.storageValue);
    } on Object {
      throw const AppFailure(
        FailureKind.storage,
        'The API key could not be saved securely. It was not saved in preferences.',
      );
    }
  }

  @override
  Future<void> delete() async {
    try {
      await _storage.delete(key: _storageKey);
    } on Object {
      throw const AppFailure(
        FailureKind.storage,
        'The API key could not be removed from secure storage.',
      );
    }
  }
}
