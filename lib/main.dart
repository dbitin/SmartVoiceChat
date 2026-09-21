import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/providers.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final container = ProviderContainer();
  void report(Object error, StackTrace stack) {
    debugPrint('SmartVoiceChat unhandled failure: ${error.runtimeType}');
    debugPrintStack(stackTrace: stack);
    container.read(coordinatorProvider).reportUnexpected(error);
  }

  FlutterError.onError = (details) =>
      report(details.exception, details.stack ?? StackTrace.current);
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    report(error, stack);
    return true;
  };
  ErrorWidget.builder = (_) => const Material(
    child: Center(child: Text('This screen failed. Restart SmartVoiceChat.')),
  );
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SmartVoiceChatApp(),
    ),
  );
}
