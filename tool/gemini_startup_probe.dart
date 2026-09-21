import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/infrastructure/credentials/secure_credential_store.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_diagnostics.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_protocol.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_transport.dart';
import 'package:smart_voice_chat/infrastructure/settings/local_settings_store.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (arguments.length != 2 || arguments.first != '--output') exit(64);
  final output = File(arguments[1]);
  if (await output.exists()) exit(73);
  final diagnostics = GeminiDiagnostics();
  final transport = GeminiWebSocket(diagnostics: diagnostics);
  final ready = Completer<void>();
  AppFailure? failure;
  bool acknowledged = false;
  final subscription = transport.messages.listen(
    (frame) {
      try {
        final message = GeminiProtocol.decode(frame);
        if (message.setupComplete && !ready.isCompleted) {
          acknowledged = true;
          ready.complete();
        }
      } on Object catch (error) {
        failure = AppFailure.from(error);
        if (!ready.isCompleted) ready.complete();
      }
    },
    onError: (Object error) {
      failure = AppFailure.from(error);
      if (!ready.isCompleted) ready.complete();
    },
    onDone: () {
      if (!ready.isCompleted) ready.complete();
    },
  );
  try {
    final credential = await SecureCredentialStore(
      storageKey: SecureCredentialStore.geminiKey,
    ).read();
    if (credential == null) {
      throw const AppFailure(
        FailureKind.authentication,
        'No saved Gemini key is available to the app.',
      );
    }
    final preferences = await LocalSettingsStore().read();
    await (() async {
      await transport.connect(credential);
      transport.send(GeminiProtocol.setup(preferences.geminiThinking));
      await ready.future;
      if (acknowledged && failure == null) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    })().timeout(const Duration(seconds: 26));
  } on Object catch (error) {
    failure ??= AppFailure.from(error);
    diagnostics.record('probe_failed', detail: failure!.message);
  } finally {
    try {
      await transport.close();
    } on Object catch (error) {
      failure ??= AppFailure.from(error);
      diagnostics.record(
        'probe_close_failed',
        detail: error.runtimeType.toString(),
      );
    }
    await subscription.cancel();
  }
  final report = {
    'setupAcknowledged': acknowledged,
    'succeeded': acknowledged && failure == null,
    'failure': failure?.message,
    'diagnostics': jsonDecode(diagnostics.report),
  };
  await output.writeAsString(
    const JsonEncoder.withIndent('  ').convert(report),
    flush: true,
  );
  exit(acknowledged && failure == null ? 0 : 2);
}
