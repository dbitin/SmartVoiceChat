import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/ui_actions.dart';
import '../../domain/settings/preferences.dart';

class ProviderSelector extends ConsumerWidget {
  const ProviderSelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configuration = ref.watch(appControllerProvider).asData?.value;
    if (configuration == null) return const SizedBox.shrink();
    ref.watch(conversationProvider);
    final canSwitch = ref.watch(coordinatorProvider).canChangeProvider;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InputDecorator(
          decoration: const InputDecoration(
            labelText: 'Conversation provider',
            border: OutlineInputBorder(),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<VoiceProvider>(
              key: const Key('voice-provider'),
              isExpanded: true,
              value: configuration.preferences.provider,
              items: [
                for (final provider in VoiceProvider.values)
                  DropdownMenuItem(
                    value: provider,
                    enabled: configuration.hasKeyFor(provider),
                    child: Text(
                      '${provider.description}${configuration.hasKeyFor(provider) ? '' : ' (key missing)'}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: configuration.busy || !canSwitch
                  ? null
                  : (provider) {
                      if (provider == null) return;
                      uiAction(
                        context,
                        () => ref
                            .read(appControllerProvider.notifier)
                            .setPreferences(
                              configuration.preferences.copyWith(
                                provider: provider,
                              ),
                            ),
                      );
                    },
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          canSwitch
              ? 'Add each provider\'s API key in Settings to enable it.'
              : 'End the conversation before switching providers.',
        ),
      ],
    );
  }
}
