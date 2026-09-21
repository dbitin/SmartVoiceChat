import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/failure.dart';
import '../../domain/json_fields.dart';
import '../../domain/settings/preferences.dart';

class LocalSettingsStore implements SettingsStore {
  LocalSettingsStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  static const key = 'smartvoicechat_preferences_v1';
  final SharedPreferencesAsync _preferences;

  @override
  Future<Preferences> read() async {
    try {
      final value = await _preferences.getString(key);
      return value == null
          ? const Preferences()
          : Preferences.fromJson(objectValue(jsonDecode(value)));
    } on AppFailure {
      rethrow;
    } on Object {
      throw const AppFailure(
        FailureKind.storage,
        'Preferences could not be read. Retry or reset nonsecret preferences.',
      );
    }
  }

  @override
  Future<void> write(Preferences preferences) async {
    try {
      await _preferences.setString(key, jsonEncode(preferences.toJson()));
    } on Object {
      throw const AppFailure(
        FailureKind.storage,
        'Preferences could not be saved. The change was not applied.',
      );
    }
  }
}
