import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_voice_chat/app/providers.dart';
import 'package:smart_voice_chat/domain/conversation/contracts.dart';
import 'package:smart_voice_chat/domain/conversation/conversation_coordinator.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/domain/settings/preferences.dart';

import '../support/fakes.dart';

void main() {
  late MemoryCredentials openai;
  late MemoryCredentials gemini;
  late MemorySettings settings;
  late FakeVerifier openaiVerifier;
  late FakeVerifier geminiVerifier;
  late FakeVoice voice;
  late FakeHost host;
  late FakeReasoning reasoning;
  late ConversationCoordinator coordinator;
  late ProviderContainer container;

  setUp(() {
    openai = MemoryCredentials(ApiCredential.parse('openai-only-test-key'));
    gemini = MemoryCredentials(ApiCredential.parse('gemini-only-test-key'));
    settings = MemorySettings();
    openaiVerifier = FakeVerifier();
    geminiVerifier = FakeVerifier();
    host = FakeHost();
    voice = FakeVoice();
    reasoning = FakeReasoning();
    coordinator = ConversationCoordinator(
      voices: (_) => voice,
      reasoning: reasoning,
      host: host,
      contextSettleTime: Duration.zero,
    );
    container = ProviderContainer(
      overrides: [
        credentialStoreProvider.overrideWithValue(openai),
        geminiCredentialStoreProvider.overrideWithValue(gemini),
        credentialVerifierProvider.overrideWithValue(openaiVerifier),
        geminiCredentialVerifierProvider.overrideWithValue(geminiVerifier),
        settingsStoreProvider.overrideWithValue(settings),
        coordinatorProvider.overrideWithValue(coordinator),
      ],
    );
  });

  tearDown(() async {
    if (voice.startGate case final gate? when !gate.isCompleted) {
      gate.complete();
    }
    if (voice.closeGate case final gate? when !gate.isCompleted) {
      gate.complete();
    }
    container.dispose();
    await coordinator.dispose();
    await voice.dispose();
  });

  Future<AppController> initialize() async {
    await container.read(appControllerProvider.future);
    return container.read(appControllerProvider.notifier);
  }

  for (final version in [1, 2]) {
    for (final fast in [false, true]) {
      test(
        'schema $version migrates Fast mode $fast without losing settings',
        () {
          final tier = fast ? ServiceTier.fast : ServiceTier.standard;
          final old = Preferences.fromJson({
            'schemaVersion': version,
            'effort': 'xhigh',
            'fastMode': fast,
            if (version == 2) ...{
              'provider': 'gemini',
              'geminiThinking': 'high',
            },
          });
          expect(
            old.provider,
            version == 1 ? VoiceProvider.openai : VoiceProvider.gemini,
          );
          expect(old.effort, ReasoningEffort.xhigh);
          expect(old.serviceTier, tier);
          expect(
            old.geminiThinking,
            version == 1 ? GeminiThinking.medium : GeminiThinking.high,
          );
          expect(old.toJson()['schemaVersion'], 3);
          expect(old.toJson()['serviceTier'], tier.name);
          expect(old.toJson().containsKey('fastMode'), false);
          final revised = old.copyWith(
            provider: VoiceProvider.gemini,
            geminiThinking: GeminiThinking.high,
          );
          final restored = Preferences.fromJson(revised.toJson());
          expect(restored.provider, VoiceProvider.gemini);
          expect(restored.geminiThinking, GeminiThinking.high);
          expect(restored.effort, old.effort);
          expect(restored.serviceTier, tier);
          expect(
            revised.toJson().keys.any(
              (key) => key.toLowerCase().contains('key'),
            ),
            false,
          );
        },
      );
    }
  }

  test(
    'unknown providers and thinking settings are not silently downgraded',
    () {
      for (final value in [
        {...const Preferences().toJson(), 'provider': 'unknown'},
        {...const Preferences().toJson(), 'geminiThinking': 'max'},
      ]) {
        expect(() => Preferences.fromJson(value), throwsA(isA<AppFailure>()));
      }
    },
  );

  test('missing keys disable only their corresponding provider', () async {
    openai.value = null;
    final controller = await initialize();
    final config = container.read(appControllerProvider).requireValue;
    expect(config.hasOpenAiKey, false);
    expect(config.hasGeminiKey, true);
    await expectLater(
      controller.startConversation(),
      throwsA(isA<AppFailure>()),
    );
    expect(voice.started, false);
    await controller.setPreferences(
      settings.value.copyWith(provider: VoiceProvider.gemini),
    );
    await controller.startConversation();
    expect(voice.credential!.storageValue, 'gemini-only-test-key');
    expect(coordinator.state.provider, VoiceProvider.gemini);
    expect(reasoning.requests, isEmpty);
  });

  test(
    'a provider without a key cannot be selected through the controller',
    () async {
      gemini.value = null;
      final controller = await initialize();
      await expectLater(
        controller.setPreferences(
          settings.value.copyWith(provider: VoiceProvider.gemini),
        ),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.authentication,
          ),
        ),
      );
      expect(settings.value.provider, VoiceProvider.openai);
    },
  );

  test('switching is blocked while connecting, active, and awaiting resource shutdown', () async {
    final controller = await initialize();
    voice.startGate = Completer<void>();
    final connecting = controller.startConversation();
    await settleAsync();
    final next = settings.value.copyWith(provider: VoiceProvider.gemini);
    await expectLater(
      controller.setPreferences(next),
      throwsA(isA<AppFailure>()),
    );
    expect(coordinator.canChangeProvider, false);
    voice.startGate!.complete();
    await connecting;
    await expectLater(
      controller.setPreferences(next),
      throwsA(isA<AppFailure>()),
    );
    voice.closeGate = Completer<void>();
    final ending = coordinator.stop();
    await settleAsync();
    expect(coordinator.state.phase, ConversationPhase.ending);
    await expectLater(
      controller.setPreferences(next),
      throwsA(isA<AppFailure>()),
    );
    expect(settings.value.provider, VoiceProvider.openai);
    voice.closeGate!.complete();
    await ending;
    await controller.setPreferences(next);
    expect(settings.value.provider, VoiceProvider.gemini);
    expect(coordinator.state.phase, ConversationPhase.idle);
    expect(coordinator.state.provider, VoiceProvider.gemini);
  });

  test(
    'failed native cleanup prevents switching to another audio engine',
    () async {
      final controller = await initialize();
      await controller.startConversation();
      voice.closure = const SessionClosure(
        finalized: false,
        failure: AppFailure(FailureKind.audio, 'Cleanup failed.'),
      );
      await coordinator.stop();
      await expectLater(
        controller.setPreferences(
          settings.value.copyWith(provider: VoiceProvider.gemini),
        ),
        throwsA(isA<AppFailure>()),
      );
      expect(settings.value.provider, VoiceProvider.openai);
    },
  );

  test('Gemini keys are saved and removed independently without ending an OpenAI session', () async {
    final controller = await initialize();
    await controller.startConversation();
    await controller.saveKey(
      'replacement-gemini',
      provider: VoiceProvider.gemini,
    );
    expect(gemini.value!.storageValue, 'replacement-gemini');
    expect(openai.value!.storageValue, 'openai-only-test-key');
    expect(openaiVerifier.limitedFlags, isEmpty);
    expect(geminiVerifier.limitedFlags, [false]);
    expect(voice.closed, false);
    await controller.removeKey(provider: VoiceProvider.gemini);
    expect(gemini.value, isNull);
    expect(voice.closed, false);
    expect(
      container.read(appControllerProvider).requireValue.hasOpenAiKey,
      true,
    );
  });

  test('failed Gemini key validation preserves both keys', () async {
    final controller = await initialize();
    geminiVerifier.failure = const AppFailure(
      FailureKind.authentication,
      'Invalid key.',
    );
    await expectLater(
      controller.saveKey('invalid-gemini', provider: VoiceProvider.gemini),
      throwsA(isA<AppFailure>()),
    );
    expect(gemini.value!.storageValue, 'gemini-only-test-key');
    expect(openai.value!.storageValue, 'openai-only-test-key');
    expect(gemini.writes, 0);
  });

  test(
    'removing the active Gemini key waits for the Gemini conversation to stop',
    () async {
      settings.value = const Preferences(provider: VoiceProvider.gemini);
      final controller = await initialize();
      await controller.startConversation();
      await controller.removeKey(provider: VoiceProvider.gemini);
      expect(voice.closed, true);
      expect(gemini.value, isNull);
      expect(openai.value, isNotNull);
      expect(container.read(appControllerProvider).requireValue.hasKey, false);
    },
  );

  test(
    'Gemini thinking is fixed while active and Astra settings are preserved',
    () async {
      settings.value = const Preferences(
        provider: VoiceProvider.gemini,
        effort: ReasoningEffort.max,
        serviceTier: ServiceTier.ultrafast,
      );
      final controller = await initialize();
      await controller.startConversation();
      await expectLater(
        controller.setPreferences(
          settings.value.copyWith(geminiThinking: GeminiThinking.high),
        ),
        throwsA(isA<AppFailure>()),
      );
      expect(settings.value.geminiThinking, GeminiThinking.medium);
      expect(settings.value.effort, ReasoningEffort.max);
      expect(settings.value.serviceTier, ServiceTier.ultrafast);
      await expectLater(
        controller.resetPreferences(),
        throwsA(isA<AppFailure>()),
      );
    },
  );

  test('Gemini cannot trigger an Astra request even if an unexpected delegation arrives', () async {
    settings.value = const Preferences(provider: VoiceProvider.gemini);
    final controller = await initialize();
    await controller.startConversation();
    voice.controller.add(const LiveDelegation('unexpected', 100));
    await settleAsync();
    expect(reasoning.requests, isEmpty);
    expect(coordinator.state.phase, ConversationPhase.failed);
  });

  test('failed provider preference persistence does not change the active selection', () async {
    final controller = await initialize();
    settings.writeFailure = const AppFailure(
      FailureKind.storage,
      'Storage unavailable.',
    );
    await expectLater(
      controller.setPreferences(
        settings.value.copyWith(provider: VoiceProvider.gemini),
      ),
      throwsA(isA<AppFailure>()),
    );
    expect(settings.value.provider, VoiceProvider.openai);
    expect(coordinator.state.provider, VoiceProvider.openai);
  });
}
