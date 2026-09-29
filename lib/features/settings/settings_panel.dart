import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/ui_actions.dart';
import '../../domain/settings/preferences.dart';
import '../onboarding/key_editor.dart';
import 'provider_selector.dart';

class SettingsPanel extends ConsumerWidget {
  const SettingsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configuration = ref.watch(appControllerProvider).asData?.value;
    if (configuration == null) {
      return const Center(child: CircularProgressIndicator());
    }
    ref.watch(conversationProvider);
    final coordinator = ref.watch(coordinatorProvider);
    final preferences = configuration.preferences;
    final openAiEnabled = configuration.hasOpenAiKey && !configuration.busy;
    final geminiEnabled =
        configuration.hasGeminiKey &&
        !configuration.busy &&
        (coordinator.state.provider != VoiceProvider.gemini ||
            coordinator.canChangeProvider);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ProviderSelector(),
          const Divider(height: 32),
          Text('OpenAI', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
            'GPT-Live-1 handles speech; Astra handles reasoning and hosted web search.',
          ),
          _KeyControls(
            provider: VoiceProvider.openai,
            configuration: configuration,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<ReasoningEffort>(
            key: ValueKey('reasoning-effort-${preferences.effort.name}'),
            initialValue: preferences.effort,
            decoration: const InputDecoration(
              labelText: 'Astra reasoning effort',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final effort in Models.efforts)
                DropdownMenuItem(value: effort, child: Text(effort.label)),
            ],
            onChanged: !openAiEnabled
                ? null
                : (effort) {
                    if (effort != null) {
                      uiAction(
                        context,
                        () => ref
                            .read(appControllerProvider.notifier)
                            .setPreferences(
                              preferences.copyWith(effort: effort),
                            ),
                      );
                    }
                  },
          ),
          const SizedBox(height: 16),
          InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Service tier',
              border: OutlineInputBorder(),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<ServiceTier>(
                key: const Key('service-tier'),
                isExpanded: true,
                isDense: true,
                value: preferences.serviceTier,
                items: [
                  for (final tier in ServiceTier.values)
                    DropdownMenuItem(value: tier, child: Text(tier.label)),
                ],
                onChanged: !openAiEnabled
                    ? null
                    : (tier) async {
                        if (tier == null || tier == preferences.serviceTier) {
                          return;
                        }
                        if (tier != ServiceTier.standard &&
                            !await confirmAction(
                              context,
                              title: 'Use Astra ${tier.label}?',
                              message:
                                  'Future Astra requests will use the higher-priced ${tier.label} tier. '
                                  'This does not change Gemini or speech speed.',
                              confirm: 'Use ${tier.label}',
                            )) {
                          return;
                        }
                        if (!context.mounted) return;
                        await uiAction(
                          context,
                          () => ref
                              .read(appControllerProvider.notifier)
                              .setPreferences(
                                preferences.copyWith(serviceTier: tier),
                              ),
                        );
                      },
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Astra only. Independent of effort; Fast and Ultrafast have higher API pricing.',
          ),
          const Text(
            'Astra changes apply to subsequent requests, not work already running.',
          ),
          const Divider(height: 32),
          Text('Gemini', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
            'Gemini 3.8 Live Extended Thinking handles voice and reasoning '
            'directly, with Google Search grounding. It never calls OpenAI or Astra.',
          ),
          _KeyControls(
            provider: VoiceProvider.gemini,
            configuration: configuration,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<GeminiThinking>(
            key: ValueKey('gemini-thinking-${preferences.geminiThinking.name}'),
            initialValue: preferences.geminiThinking,
            decoration: const InputDecoration(
              labelText: 'Gemini thinking level',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final thinking in GeminiThinking.values)
                DropdownMenuItem(value: thinking, child: Text(thinking.label)),
            ],
            onChanged: !geminiEnabled
                ? null
                : (thinking) {
                    if (thinking != null) {
                      uiAction(
                        context,
                        () => ref
                            .read(appControllerProvider.notifier)
                            .setPreferences(
                              preferences.copyWith(geminiThinking: thinking),
                            ),
                      );
                    }
                  },
          ),
          const SizedBox(height: 8),
          const Text(
            'Gemini thinking is fixed for the conversation. End it before changing '
            'this setting. Astra service tiers do not apply to Gemini.',
          ),
          const Divider(height: 32),
          Text(
            'Audio and privacy',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          const Text(
            'Audio and text are sent only to the selected provider: OpenAI or Google. '
            'Each key is stored separately on this device. No audio or transcripts '
            'are saved to disk by the app. Live sessions and web search may incur charges.\n\n'
            'Active conversations can continue in the background. Use End conversation '
            'or Android\'s Stop notification. Interruptions and network loss may end a session.\n\n'
            'Use headphones if Gemini speaker playback is picked up by the microphone, '
            'especially on Windows. The two providers use different native audio paths.',
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => uiAction(
              context,
              ref.read(backgroundHostProvider).openSystemSettings,
            ),
            icon: const Icon(Icons.settings_voice),
            label: const Text('Open system audio / permission settings'),
          ),
        ],
      ),
    );
  }
}

class _KeyControls extends ConsumerWidget {
  const _KeyControls({required this.provider, required this.configuration});
  final VoiceProvider provider;
  final AppConfiguration configuration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final present = configuration.hasKeyFor(provider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Text(
          present
              ? 'API key saved on this device.'
              : 'Disabled: add an API key to enable this provider.',
        ),
        OutlinedButton.icon(
          key: Key('edit-${provider.name}-key'),
          onPressed: configuration.busy
              ? null
              : () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    scrollable: true,
                    content: SizedBox(
                      width: 460,
                      child: KeyEditor(
                        provider: provider,
                        replacing: present,
                        onSaved: () => Navigator.pop(context),
                      ),
                    ),
                  ),
                ),
          icon: const Icon(Icons.key),
          label: Text(
            '${present ? 'Replace' : 'Add'} ${provider.label} API key',
          ),
        ),
        if (present)
          TextButton.icon(
            key: Key('remove-${provider.name}-key'),
            onPressed: configuration.busy
                ? null
                : () async {
                    if (!await confirmAction(
                          context,
                          title: 'Remove ${provider.label} API key?',
                          message:
                              'This ends any active ${provider.label} conversation and removes '
                              'only this provider\'s key from the device. It does not revoke the key.',
                          confirm: 'Remove key',
                        ) ||
                        !context.mounted) {
                      return;
                    }
                    await uiAction(
                      context,
                      () => ref
                          .read(appControllerProvider.notifier)
                          .removeKey(provider: provider),
                    );
                  },
            icon: const Icon(Icons.delete_outline),
            label: Text('Remove ${provider.label} key'),
          ),
        if (present)
          const Text(
            'Replacing this key ends an active conversation using this provider.',
            style: TextStyle(fontSize: 12),
          ),
      ],
    );
  }
}
