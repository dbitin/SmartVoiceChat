import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../domain/conversation/contracts.dart';
import '../domain/conversation/conversation_coordinator.dart';
import '../domain/credentials/credentials.dart';
import '../domain/failure.dart';
import '../domain/settings/preferences.dart';
import '../infrastructure/credentials/secure_credential_store.dart';
import '../infrastructure/gemini/gemini_http.dart';
import '../infrastructure/gemini/gemini_transport.dart';
import '../infrastructure/gemini/gemini_voice_session.dart';
import '../infrastructure/openai/live/webrtc_voice_session.dart';
import '../infrastructure/openai/openai_http.dart';
import '../infrastructure/openai/responses/responses_client.dart';
import '../infrastructure/settings/local_settings_store.dart';
import '../platform/audio/native_background_voice_host.dart';
import '../platform/audio/pcm_audio.dart';

final credentialStoreProvider = Provider<CredentialStore>(
  (ref) => SecureCredentialStore(),
);
final credentialVerifierProvider = Provider<CredentialVerifier>(
  (ref) => OpenAiCredentialVerifier(),
);
final geminiCredentialStoreProvider = Provider<CredentialStore>(
  (ref) => SecureCredentialStore(storageKey: SecureCredentialStore.geminiKey),
);
final geminiCredentialVerifierProvider = Provider<CredentialVerifier>(
  (ref) => GeminiCredentialVerifier(),
);
final settingsStoreProvider = Provider<SettingsStore>(
  (ref) => LocalSettingsStore(),
);
final backgroundHostProvider = Provider<BackgroundVoiceHost>(
  (ref) => NativeBackgroundVoiceHost(),
);
final reasoningClientProvider = Provider<ReasoningClient>(
  (ref) => OpenAiReasoningClient(),
);
typedef WebSourceOpener = Future<void> Function(WebSource source);

final webSourceOpenerProvider = Provider<WebSourceOpener>((ref) {
  return (source) async {
    try {
      if (!await launchUrl(source.url, mode: LaunchMode.externalApplication)) {
        throw const AppFailure(
          FailureKind.service,
          'The source could not be opened in your browser.',
        );
      }
    } on AppFailure {
      rethrow;
    } on Object catch (_, stack) {
      Error.throwWithStackTrace(
        const AppFailure(
          FailureKind.service,
          'The source could not be opened in your browser.',
        ),
        stack,
      );
    }
  };
});
final coordinatorProvider = Provider<ConversationCoordinator>((ref) {
  final host = ref.watch(backgroundHostProvider);
  final coordinator = ConversationCoordinator(
    voices: (preferences) => switch (preferences.provider) {
      VoiceProvider.openai => WebRtcVoiceSession(host: host),
      VoiceProvider.gemini => GeminiVoiceSession(
        host: host,
        audio: NativePcmAudio(),
        transport: GeminiWebSocket(),
        thinking: preferences.geminiThinking,
      ),
    },
    reasoning: ref.watch(reasoningClientProvider),
    host: host,
  );
  ref.onDispose(() {
    unawaited(
      coordinator.dispose().catchError((Object error, StackTrace stack) {
        debugPrint('SmartVoiceChat cleanup failure: ${error.runtimeType}');
        debugPrintStack(stackTrace: stack);
      }),
    );
  });
  return coordinator;
});

final conversationProvider = StreamProvider<ConversationState>((ref) async* {
  final coordinator = ref.watch(coordinatorProvider);
  yield coordinator.state;
  yield* coordinator.changes;
});

class AppConfiguration {
  const AppConfiguration({
    required this.preferences,
    required this.hasOpenAiKey,
    required this.hasGeminiKey,
    this.busy = false,
  });
  final Preferences preferences;
  final bool hasOpenAiKey;
  final bool hasGeminiKey;
  final bool busy;
  bool get hasKey => hasKeyFor(preferences.provider);
  bool hasKeyFor(VoiceProvider provider) => switch (provider) {
    VoiceProvider.openai => hasOpenAiKey,
    VoiceProvider.gemini => hasGeminiKey,
  };

  AppConfiguration copyWith({
    Preferences? preferences,
    bool? hasOpenAiKey,
    bool? hasGeminiKey,
    bool? busy,
  }) => AppConfiguration(
    preferences: preferences ?? this.preferences,
    hasOpenAiKey: hasOpenAiKey ?? this.hasOpenAiKey,
    hasGeminiKey: hasGeminiKey ?? this.hasGeminiKey,
    busy: busy ?? this.busy,
  );

  AppConfiguration withKey(VoiceProvider provider, bool present) => copyWith(
    hasOpenAiKey: provider == VoiceProvider.openai ? present : null,
    hasGeminiKey: provider == VoiceProvider.gemini ? present : null,
  );
}

final appControllerProvider =
    AsyncNotifierProvider<AppController, AppConfiguration>(AppController.new);

class AppController extends AsyncNotifier<AppConfiguration> {
  @override
  Future<AppConfiguration> build() async {
    final coordinator = ref.watch(coordinatorProvider);
    await coordinator.initialize();
    final preferences = await ref.read(settingsStoreProvider).read();
    final credential = await ref.read(credentialStoreProvider).read();
    final geminiCredential = await ref
        .read(geminiCredentialStoreProvider)
        .read();
    coordinator.preferences = preferences;
    if (coordinator.canChangeProvider &&
        coordinator.state.provider != preferences.provider) {
      coordinator.selectProvider(preferences.provider);
    }
    return AppConfiguration(
      preferences: preferences,
      hasOpenAiKey: credential != null,
      hasGeminiKey: geminiCredential != null,
    );
  }

  CredentialStore _store(VoiceProvider provider) => ref.read(
    provider == VoiceProvider.openai
        ? credentialStoreProvider
        : geminiCredentialStoreProvider,
  );

  CredentialVerifier _verifier(VoiceProvider provider) => ref.read(
    provider == VoiceProvider.openai
        ? credentialVerifierProvider
        : geminiCredentialVerifierProvider,
  );

  AppConfiguration _beginChange() {
    final before = state.requireValue;
    if (before.busy) {
      throw const AppFailure(
        FailureKind.validation,
        'Wait for the current change to finish.',
      );
    }
    state = AsyncData(before.copyWith(busy: true));
    return before;
  }

  Future<void> setPreferences(Preferences preferences) async {
    final before = _beginChange();
    try {
      final coordinator = ref.read(coordinatorProvider);
      final changedProvider =
          before.preferences.provider != preferences.provider;
      if (changedProvider && !coordinator.canChangeProvider) {
        throw const AppFailure(
          FailureKind.validation,
          'End the conversation before switching providers.',
        );
      }
      if (changedProvider && !before.hasKeyFor(preferences.provider)) {
        throw AppFailure(
          FailureKind.authentication,
          'Add a ${preferences.provider.label} API key in Settings first.',
        );
      }
      if (before.preferences.geminiThinking != preferences.geminiThinking &&
          coordinator.state.provider == VoiceProvider.gemini &&
          !coordinator.canChangeProvider) {
        throw const AppFailure(
          FailureKind.validation,
          'End the Gemini conversation before changing its thinking level.',
        );
      }
      await ref.read(settingsStoreProvider).write(preferences);
      if (!ref.mounted) return;
      if (changedProvider) coordinator.selectProvider(preferences.provider);
      coordinator.preferences = preferences;
      state = AsyncData(before.copyWith(preferences: preferences));
    } on Object catch (error) {
      if (ref.mounted) state = AsyncData(before);
      throw AppFailure.from(error);
    }
  }

  Future<void> saveKey(
    String input, {
    VoiceProvider provider = VoiceProvider.openai,
    bool allowLimitedVerification = false,
  }) async {
    final before = _beginChange();
    try {
      final credential = ApiCredential.parse(input);
      await _verifier(
        provider,
      ).verify(credential, allowLimitedVerification: allowLimitedVerification);
      if (!ref.mounted) throw cancelledFailure;
      await _endProviderSession(provider);
      await _store(provider).write(credential);
      if (ref.mounted) state = AsyncData(before.withKey(provider, true));
    } on Object catch (error) {
      if (ref.mounted) state = AsyncData(before);
      throw AppFailure.from(error);
    }
  }

  Future<void> removeKey({
    VoiceProvider provider = VoiceProvider.openai,
  }) async {
    final before = _beginChange();
    try {
      await _endProviderSession(provider);
      await _store(provider).delete();
      if (ref.mounted) state = AsyncData(before.withKey(provider, false));
    } on Object catch (error) {
      if (ref.mounted) state = AsyncData(before);
      throw AppFailure.from(error);
    }
  }

  Future<void> _endProviderSession(VoiceProvider provider) async {
    final coordinator = ref.read(coordinatorProvider);
    if (coordinator.state.provider == provider &&
        !coordinator.canChangeProvider) {
      await coordinator.stop();
      if (!coordinator.canChangeProvider) {
        throw const AppFailure(
          FailureKind.audio,
          'The active conversation has not fully stopped. Close the app before changing its key.',
        );
      }
    }
  }

  Future<void> startConversation() async {
    final before = _beginChange();
    try {
      final provider = before.preferences.provider;
      final credential = await _store(provider).read();
      if (credential == null) {
        if (ref.mounted) state = AsyncData(before.withKey(provider, false));
        throw AppFailure(
          FailureKind.authentication,
          'Add a ${provider.label} API key in Settings first.',
        );
      }
      if (!ref.mounted) throw cancelledFailure;
      await ref.read(coordinatorProvider).start(credential);
    } on Object catch (error) {
      throw AppFailure.from(error);
    } finally {
      if (ref.mounted) {
        final current = state.asData?.value;
        if (current != null) state = AsyncData(current.copyWith(busy: false));
      }
    }
  }

  Future<void> resetPreferences() async {
    if (!ref.read(coordinatorProvider).canChangeProvider) {
      throw const AppFailure(
        FailureKind.validation,
        'End the conversation before resetting preferences.',
      );
    }
    await ref.read(settingsStoreProvider).write(const Preferences());
    if (ref.mounted) ref.invalidateSelf();
  }
}
