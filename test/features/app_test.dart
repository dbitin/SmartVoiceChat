import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_voice_chat/app/app.dart';
import 'package:smart_voice_chat/app/providers.dart';
import 'package:smart_voice_chat/domain/conversation/conversation_coordinator.dart';
import 'package:smart_voice_chat/domain/conversation/contracts.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/domain/settings/preferences.dart';

import '../support/fakes.dart';

void main() {
  late MemoryCredentials credentials;
  late MemoryCredentials geminiCredentials;
  late MemorySettings settings;
  late FakeVerifier verifier;
  late FakeVerifier geminiVerifier;
  late FakeHost host;
  late FakeReasoning reasoning;
  late FakeVoice voice;
  late ConversationCoordinator coordinator;

  setUp(() {
    credentials = MemoryCredentials();
    geminiCredentials = MemoryCredentials();
    settings = MemorySettings();
    verifier = FakeVerifier();
    geminiVerifier = FakeVerifier();
  });

  void appTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      host = FakeHost();
      reasoning = FakeReasoning();
      voice = FakeVoice();
      coordinator = ConversationCoordinator(
        voices: (_) => voice,
        reasoning: reasoning,
        host: host,
        contextSettleTime: Duration.zero,
      );
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await coordinator.dispose();
        await voice.dispose();
        for (final request in reasoning.requests) {
          await request.operation.controller.close();
        }
      }
    });
  }

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1100, 850),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          credentialStoreProvider.overrideWithValue(credentials),
          geminiCredentialStoreProvider.overrideWithValue(geminiCredentials),
          settingsStoreProvider.overrideWithValue(settings),
          credentialVerifierProvider.overrideWithValue(verifier),
          geminiCredentialVerifierProvider.overrideWithValue(geminiVerifier),
          backgroundHostProvider.overrideWithValue(host),
          coordinatorProvider.overrideWithValue(coordinator),
        ],
        child: const SmartVoiceChatApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openKey(WidgetTester tester, VoiceProvider provider) async {
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    final editor = find.byKey(Key('edit-${provider.name}-key'));
    await tester.ensureVisible(editor);
    await tester.tap(editor);
    await tester.pumpAndSettle();
  }

  Future<void> closeSettings(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Close settings'));
    await tester.pumpAndSettle();
  }

  Future<void> selectTier(WidgetTester tester, ServiceTier tier) async {
    final selector = find.byKey(const Key('service-tier'));
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text(tier.label).last);
    await tester.pumpAndSettle();
  }

  appTest(
    'first run opens the app with unavailable providers disabled and no key prompt',
    (tester) async {
      await mount(tester);
      expect(find.byKey(const Key('api-key-input')), findsNothing);
      expect(find.byTooltip('Settings'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('start-conversation')))
            .onPressed,
        isNull,
      );
      final selector = tester.widget<DropdownButton<VoiceProvider>>(
        find.byKey(const Key('voice-provider')),
      );
      expect(selector.items!.every((item) => !item.enabled), true);
      expect(verifier.limitedFlags, isEmpty);
      expect(geminiVerifier.limitedFlags, isEmpty);
      expect(voice.started, false);
      expect(host.starts, 0);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      final tierSelector = tester.widget<DropdownButton<ServiceTier>>(
        find.byKey(const Key('service-tier')),
      );
      expect(tierSelector.value, ServiceTier.standard);
      expect(tierSelector.onChanged, isNull);
    },
  );

  appTest('saving a key moves to chat without starting a paid session', (
    tester,
  ) async {
    await mount(tester);
    await openKey(tester, VoiceProvider.openai);
    final input = tester.widget<TextField>(
      find.byKey(const Key('api-key-input')),
    );
    expect(input.obscureText, true);
    expect(input.enableSuggestions, false);
    expect(input.enableIMEPersonalizedLearning, false);
    await tester.enterText(
      find.byKey(const Key('api-key-input')),
      'test-only-key',
    );
    await tester.tap(find.byKey(const Key('save-api-key')));
    await tester.pumpAndSettle();
    await closeSettings(tester);
    expect(credentials.value!.storageValue, 'test-only-key');
    expect(find.byKey(const Key('start-conversation')), findsOneWidget);
    expect(find.byKey(const Key('api-key-input')), findsNothing);
    expect(voice.started, false);
  });

  for (final tier in ServiceTier.values) {
    appTest(
      'a stored key skips onboarding; ${tier.label} restores independently',
      (tester) async {
        credentials.value = ApiCredential.parse('already-stored-test-key');
        settings.value = Preferences(
          effort: ReasoningEffort.max,
          serviceTier: tier,
        );
        await mount(tester);
        expect(find.byKey(const Key('api-key-input')), findsNothing);
        expect(find.text('Astra: Maximum'), findsOneWidget);
        expect(find.text(tier.label), findsOneWidget);
        expect(verifier.limitedFlags, isEmpty);
        expect(voice.started, false);
      },
    );
  }

  appTest(
    'effort and all three service tiers persist independently without starting requests',
    (tester) async {
      credentials.value = ApiCredential.parse('stored-test-key');
      await mount(tester);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      final tierSelector = tester.widget<DropdownButton<ServiceTier>>(
        find.byKey(const Key('service-tier')),
      );
      expect(tierSelector.value, ServiceTier.standard);
      expect(tierSelector.items!.map((item) => item.value), ServiceTier.values);
      expect(find.text('Service tier'), findsOneWidget);
      expect(find.text('Fast mode'), findsNothing);
      await tester.ensureVisible(
        find.byType(DropdownButtonFormField<ReasoningEffort>),
      );
      await tester.tap(find.byType(DropdownButtonFormField<ReasoningEffort>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Maximum').last);
      await tester.pumpAndSettle();
      expect(settings.value.effort, ReasoningEffort.max);
      expect(settings.value.serviceTier, ServiceTier.standard);
      for (final tier in [
        ServiceTier.fast,
        ServiceTier.ultrafast,
        ServiceTier.standard,
      ]) {
        await selectTier(tester, tier);
        if (tier != ServiceTier.standard) {
          expect(find.text('Use Astra ${tier.label}?'), findsOneWidget);
          await tester.tap(find.text('Use ${tier.label}'));
          await tester.pumpAndSettle();
        } else {
          expect(find.byType(AlertDialog), findsNothing);
        }
        expect(settings.value.serviceTier, tier);
        expect(settings.value.effort, ReasoningEffort.max);
        expect(coordinator.preferences.serviceTier, tier);
        expect(
          tester
              .widget<DropdownButton<ServiceTier>>(
                find.byKey(const Key('service-tier')),
              )
              .value,
          tier,
        );
      }
      expect(voice.started, false);
      expect(reasoning.requests, isEmpty);
    },
  );

  for (final tier in [ServiceTier.fast, ServiceTier.ultrafast]) {
    appTest('declining ${tier.label} keeps the saved and displayed tier', (
      tester,
    ) async {
      credentials.value = ApiCredential.parse('stored-test-key');
      await mount(tester);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await selectTier(tester, tier);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(settings.value.serviceTier, ServiceTier.standard);
      expect(coordinator.preferences.serviceTier, ServiceTier.standard);
      expect(
        tester
            .widget<DropdownButton<ServiceTier>>(
              find.byKey(const Key('service-tier')),
            )
            .value,
        ServiceTier.standard,
      );
      expect(reasoning.requests, isEmpty);
    });
  }

  appTest('failed key replacement retains the stored key and shows an error', (
    tester,
  ) async {
    credentials.value = ApiCredential.parse('old-test-key');
    verifier.failure = const AppFailure(
      FailureKind.authentication,
      'Key rejected.',
    );
    await mount(tester);
    await openKey(tester, VoiceProvider.openai);
    await tester.enterText(
      find.byKey(const Key('api-key-input')),
      'new-test-key',
    );
    await tester.tap(find.byKey(const Key('save-api-key')));
    await tester.pumpAndSettle();
    expect(credentials.value!.storageValue, 'old-test-key');
    expect(find.text('Key rejected.'), findsOneWidget);
    expect(credentials.writes, 0);
  });

  appTest(
    'removing a key ends the session and disables its start without onboarding',
    (tester) async {
      credentials.value = ApiCredential.parse('stored-test-key');
      await mount(tester);
      await tester.tap(find.byKey(const Key('start-conversation')));
      await tester.pumpAndSettle();
      expect(voice.started, true);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('remove-openai-key')));
      await tester.tap(find.byKey(const Key('remove-openai-key')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove key').last);
      await tester.pumpAndSettle();
      expect(voice.closed, true);
      expect(credentials.value, isNull);
      await closeSettings(tester);
      expect(find.byKey(const Key('api-key-input')), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('start-conversation')))
            .onPressed,
        isNull,
      );
    },
  );

  appTest('secure-store failure is an error, not a fresh-install fallback', (
    tester,
  ) async {
    credentials.readFailure = const AppFailure(
      FailureKind.storage,
      'Storage unavailable.',
    );
    await mount(tester);
    expect(find.text('Storage unavailable.'), findsOneWidget);
    expect(find.byKey(const Key('api-key-input')), findsNothing);
    expect(find.text('Retry initialization'), findsOneWidget);
    expect(voice.started, false);
  });

  appTest('failed settings persistence does not apply the requested change', (
    tester,
  ) async {
    credentials.value = ApiCredential.parse('stored-test-key');
    settings.writeFailure = const AppFailure(
      FailureKind.storage,
      'Preferences not saved.',
    );
    await mount(tester);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byType(DropdownButtonFormField<ReasoningEffort>),
    );
    await tester.tap(find.byType(DropdownButtonFormField<ReasoningEffort>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maximum').last);
    await tester.pumpAndSettle();
    expect(settings.value.effort, ReasoningEffort.medium);
    expect(coordinator.preferences.effort, ReasoningEffort.medium);
    expect(find.text('Preferences not saved.'), findsOneWidget);
  });

  appTest(
    'failed service tier persistence keeps the saved and displayed tier',
    (tester) async {
      credentials.value = ApiCredential.parse('stored-test-key');
      settings.writeFailure = const AppFailure(
        FailureKind.storage,
        'Preferences not saved.',
      );
      await mount(tester);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await selectTier(tester, ServiceTier.ultrafast);
      await tester.tap(find.text('Use Ultrafast'));
      await tester.pumpAndSettle();
      expect(settings.value.serviceTier, ServiceTier.standard);
      expect(coordinator.preferences.serviceTier, ServiceTier.standard);
      expect(
        tester
            .widget<DropdownButton<ServiceTier>>(
              find.byKey(const Key('service-tier')),
            )
            .value,
        ServiceTier.standard,
      );
      expect(find.text('Preferences not saved.'), findsOneWidget);
    },
  );

  appTest('narrow-screen chat and provider key settings remain usable', (
    tester,
  ) async {
    await mount(tester, size: const Size(360, 740));
    expect(tester.takeException(), isNull);
    await openKey(tester, VoiceProvider.openai);
    await tester.enterText(
      find.byKey(const Key('api-key-input')),
      'test-only-key',
    );
    await tester.ensureVisible(find.byKey(const Key('save-api-key')));
    await tester.tap(find.byKey(const Key('save-api-key')));
    await tester.pumpAndSettle();
    await closeSettings(tester);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await selectTier(tester, ServiceTier.ultrafast);
    await tester.tap(find.text('Use Ultrafast'));
    await tester.pumpAndSettle();
    await closeSettings(tester);
    expect(settings.value.serviceTier, ServiceTier.ultrafast);
    expect(find.text('Conversation'), findsOneWidget);
    expect(find.text('Reasoning (0)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(740, 360);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  appTest('Gemini-only setup enables Gemini without creating an OpenAI key', (
    tester,
  ) async {
    await mount(tester);
    await openKey(tester, VoiceProvider.gemini);
    await tester.enterText(
      find.byKey(const Key('api-key-input')),
      'gemini-test-key',
    );
    await tester.tap(find.byKey(const Key('save-api-key')));
    await tester.pumpAndSettle();
    await closeSettings(tester);
    expect(credentials.value, isNull);
    expect(geminiCredentials.value!.storageValue, 'gemini-test-key');
    expect(verifier.limitedFlags, isEmpty);
    expect(geminiVerifier.limitedFlags, [false]);
    await tester.tap(find.byKey(const Key('voice-provider')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(VoiceProvider.gemini.description).last);
    await tester.pumpAndSettle();
    expect(settings.value.provider, VoiceProvider.gemini);
    expect(find.text('Gemini: Medium thinking'), findsOneWidget);
    expect(find.text('Standard'), findsNothing);
    await tester.tap(find.byKey(const Key('start-conversation')));
    await tester.pumpAndSettle();
    expect(voice.credential!.storageValue, 'gemini-test-key');
    expect(coordinator.state.provider, VoiceProvider.gemini);
    expect(reasoning.requests, isEmpty);
    expect(
      tester
          .widget<DropdownButton<VoiceProvider>>(
            find.byKey(const Key('voice-provider')),
          )
          .onChanged,
      isNull,
    );
  });

  appTest(
    'the provider selector is enabled again only after ending the conversation',
    (tester) async {
      credentials.value = ApiCredential.parse('openai-test-key');
      geminiCredentials.value = ApiCredential.parse('gemini-test-key');
      await mount(tester);
      await tester.tap(find.byKey(const Key('start-conversation')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButton<VoiceProvider>>(
              find.byKey(const Key('voice-provider')),
            )
            .onChanged,
        isNull,
      );
      await tester.tap(find.byKey(const Key('end-conversation')));
      await tester.pumpAndSettle();
      expect(coordinator.state.phase, ConversationPhase.ended);
      await tester.tap(find.byKey(const Key('voice-provider')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(VoiceProvider.gemini.description).last);
      await tester.pumpAndSettle();
      expect(settings.value.provider, VoiceProvider.gemini);
      expect(coordinator.state.captions, isEmpty);
    },
  );

  appTest(
    'connection details are available to copy without exposing credentials',
    (tester) async {
      credentials.value = ApiCredential.parse('openai-test-key');
      await mount(tester);
      await tester.tap(find.byKey(const Key('start-conversation')));
      await tester.pumpAndSettle();
      const report =
          '{"format":"connection-test","code":1011,"reason":"quota"}';
      voice.controller.add(
        const LiveFailure(
          AppFailure(
            FailureKind.service,
            'Gemini quota is unavailable.',
            diagnostics: report,
          ),
          connectionLost: true,
        ),
      );
      await tester.pumpAndSettle();
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied =
                (call.arguments as Map<Object?, Object?>)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.ensureVisible(find.text('Copy connection details'));
      await tester.tap(find.text('Copy connection details'));
      await tester.pumpAndSettle();
      expect(copied, report);
      expect(copied, isNot(contains('openai-test-key')));
      expect(find.text('Redacted connection details copied.'), findsOneWidget);
    },
  );
}
