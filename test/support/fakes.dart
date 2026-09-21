import 'dart:async';
import 'dart:convert';

import 'package:smart_voice_chat/domain/conversation/contracts.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/domain/settings/preferences.dart';

class MemoryCredentials implements CredentialStore {
  MemoryCredentials([this.value]);
  ApiCredential? value;
  AppFailure? readFailure;
  AppFailure? writeFailure;
  AppFailure? deleteFailure;
  int writes = 0;

  @override
  Future<ApiCredential?> read() async {
    if (readFailure != null) throw readFailure!;
    return value;
  }

  @override
  Future<void> write(ApiCredential credential) async {
    if (writeFailure != null) throw writeFailure!;
    writes++;
    value = credential;
  }

  @override
  Future<void> delete() async {
    if (deleteFailure != null) throw deleteFailure!;
    value = null;
  }
}

class MemorySettings implements SettingsStore {
  MemorySettings([this.value = const Preferences()]);
  Preferences value;
  AppFailure? writeFailure;

  @override
  Future<Preferences> read() async => value;
  @override
  Future<void> write(Preferences preferences) async {
    if (writeFailure != null) throw writeFailure!;
    value = preferences;
  }
}

class FakeVerifier implements CredentialVerifier {
  AppFailure? failure;
  final List<bool> limitedFlags = [];

  @override
  Future<void> verify(
    ApiCredential credential, {
    bool allowLimitedVerification = false,
  }) async {
    limitedFlags.add(allowLimitedVerification);
    final error = failure;
    if (error != null) {
      if (error is CredentialAccessWarning && allowLimitedVerification) return;
      throw error;
    }
  }
}

class FakeHost implements BackgroundVoiceHost {
  final controller = StreamController<HostEvent>.broadcast(sync: true);
  int initializations = 0;
  int starts = 0;
  int ends = 0;
  int windowCloses = 0;
  bool muted = false;
  AppFailure? initializeFailure;

  @override
  Stream<HostEvent> get events => controller.stream;
  @override
  Future<void> initialize() async {
    if (initializeFailure != null) throw initializeFailure!;
    initializations++;
  }

  @override
  Future<void> prepare() async {}
  @override
  Future<void> begin() async {
    starts++;
  }

  @override
  Future<void> connected() async {}
  @override
  Future<void> end() async {
    ends++;
  }

  @override
  Future<void> setMuted(bool value) async {
    muted = value;
  }

  @override
  Future<void> completeWindowClose() async {
    windowCloses++;
  }

  @override
  Future<void> openSystemSettings() async {}
  @override
  Future<void> dispose() => controller.close();
}

class FakeVoice implements VoiceSession {
  final controller = StreamController<LiveEvent>.broadcast(sync: true);
  final results = <({String content, String id})>[];
  bool started = false;
  bool closed = false;
  bool muted = false;
  int closes = 0;
  ApiCredential? credential;
  Completer<void>? startGate;
  Completer<void>? closeGate;
  Completer<void>? muteGate;
  AppFailure? closeFailure;
  SessionClosure closure = const SessionClosure(
    finalized: true,
    seconds: 12,
    reason: 'close_requested',
  );

  @override
  Stream<LiveEvent> get events => controller.stream;
  @override
  bool get isMuted => muted;
  @override
  Future<void> start(ApiCredential credential) async {
    this.credential = credential;
    started = true;
    await startGate?.future;
    if (closed) throw cancelledFailure;
    controller.add(const LiveStarted('live_example'));
  }

  @override
  Future<void> setMuted(bool value) async {
    await muteGate?.future;
    muted = value;
  }

  @override
  Future<void> appendResult(String content, String delegationId) async {
    if (utf8.encode(content).length > 480) {
      throw const FormatException('Oversized test append.');
    }
    results.add((content: content, id: delegationId));
  }

  @override
  Future<SessionClosure> close() async {
    closed = true;
    closes++;
    await closeGate?.future;
    if (closeFailure != null) throw closeFailure!;
    await controller.close();
    return closure;
  }

  Future<void> dispose() => controller.close();
}

class FakeOperation implements ReasoningOperation {
  final controller = StreamController<ReasoningEvent>();
  bool cancelled = false;

  @override
  Stream<ReasoningEvent> get events => controller.stream;
  @override
  void cancel() {
    cancelled = true;
  }

  void complete([String spoken = 'The answer is 42.']) {
    controller.add(
      ReasoningCompleted(
        ReasoningAnswer(spoken: spoken, detail: 'A detailed answer.'),
      ),
    );
    unawaited(controller.close());
  }

  void fail(AppFailure failure) {
    controller.addError(failure);
    unawaited(controller.close());
  }
}

class FakeReasoning implements ReasoningClient {
  final requests =
      <({Preferences preferences, String context, FakeOperation operation})>[];

  @override
  ReasoningOperation start({
    required ApiCredential credential,
    required Preferences preferences,
    required String context,
  }) {
    final operation = FakeOperation();
    requests.add((
      preferences: preferences,
      context: context,
      operation: operation,
    ));
    return operation;
  }
}

Future<void> settleAsync() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
