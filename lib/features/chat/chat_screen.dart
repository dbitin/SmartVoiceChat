import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/ui_actions.dart';
import '../../domain/conversation/contracts.dart';
import '../../domain/failure.dart';
import '../../domain/settings/preferences.dart';
import '../settings/provider_selector.dart';
import 'caption_list.dart';
import 'gemini_panel.dart';
import 'reasoning_answer_view.dart';

class ChatScreen extends ConsumerWidget {
  const ChatScreen({super.key, required this.configuration});
  final AppConfiguration configuration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coordinator = ref.watch(coordinatorProvider);
    final observed = ref.watch(conversationProvider);
    if (observed.hasError) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(AppFailure.from(observed.error!).message),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => uiAction(context, () async {
                  await coordinator.stop();
                  ref.invalidate(conversationProvider);
                }),
                child: const Text('End conversation and restore status'),
              ),
            ],
          ),
        ),
      );
    }
    final state = observed.asData?.value ?? coordinator.state;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _SessionControls(state: state, configuration: configuration),
        ),
        if (state.failure != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(state.failure!.message),
                            if (state.failure!.diagnostics
                                case final String report)
                              TextButton.icon(
                                onPressed: () => uiAction(context, () async {
                                  await Clipboard.setData(
                                    ClipboardData(text: report),
                                  );
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Redacted connection details copied.',
                                        ),
                                      ),
                                    );
                                  }
                                }),
                                icon: const Icon(Icons.copy, size: 16),
                                label: const Text('Copy connection details'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        SliverLayoutBuilder(
          builder: (context, sliver) => SliverToBoxAdapter(
            child: SizedBox(
              height: math.max(
                320.0,
                sliver.viewportMainAxisExtent - sliver.precedingScrollExtent,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final captions = CaptionList(
                    key: const PageStorageKey('captions'),
                    rows: state.captions,
                    assistantLabel: state.provider.assistantLabel,
                  );
                  final Widget reasoning =
                      configuration.preferences.provider == VoiceProvider.gemini
                      ? GeminiPanel(state: state)
                      : _ReasoningPanel(tasks: state.tasks);
                  if (constraints.maxWidth >= 900) {
                    return Row(
                      children: [
                        Expanded(flex: 3, child: captions),
                        const VerticalDivider(width: 1),
                        Expanded(flex: 2, child: reasoning),
                      ],
                    );
                  }
                  return DefaultTabController(
                    length: 2,
                    child: Column(
                      children: [
                        TabBar(
                          tabs: [
                            const Tab(text: 'Conversation'),
                            Tab(
                              text:
                                  configuration.preferences.provider ==
                                      VoiceProvider.gemini
                                  ? 'Gemini activity'
                                  : 'Reasoning (${state.tasks.where((t) => t.busy).length})',
                            ),
                          ],
                        ),
                        Expanded(
                          child: TabBarView(children: [captions, reasoning]),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SessionControls extends ConsumerWidget {
  const _SessionControls({required this.state, required this.configuration});
  final ConversationState state;
  final AppConfiguration configuration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coordinator = ref.watch(coordinatorProvider);
    final label = switch (state.phase) {
      ConversationPhase.idle => 'Ready',
      ConversationPhase.connecting => 'Connecting',
      ConversationPhase.active =>
        state.muted
            ? 'Microphone muted'
            : state.interactionStatus == InteractionStatus.thinking
            ? 'Thinking and listening'
            : 'Listening',
      ConversationPhase.ending => 'Ending conversation',
      ConversationPhase.ended => 'Conversation ended',
      ConversationPhase.failed => 'Conversation interrupted',
    };
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ProviderSelector(),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Chip(
                    avatar: Icon(
                      state.muted ? Icons.mic_off : Icons.mic,
                      size: 18,
                    ),
                    label: Text(label),
                  ),
                  if (configuration.preferences.provider ==
                      VoiceProvider.openai) ...[
                    Chip(
                      label: Text(
                        'Astra: ${configuration.preferences.effort.label}',
                      ),
                    ),
                    Chip(
                      label: Text(
                        configuration.preferences.fastMode
                            ? 'Fast'
                            : 'Standard',
                      ),
                    ),
                  ] else
                    Chip(
                      label: Text(
                        'Gemini: ${configuration.preferences.geminiThinking.label} thinking',
                      ),
                    ),
                  if (state.voiceSeconds != null)
                    Text(
                      'Reported voice: ${state.voiceSeconds!.toStringAsFixed(0)}s'
                      '${state.usageFinal ? ' (final)' : ' (not final)'}',
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (!state.running && state.phase != ConversationPhase.ending)
                    FilledButton.icon(
                      key: const Key('start-conversation'),
                      onPressed:
                          configuration.busy ||
                              !configuration.hasKey ||
                              !coordinator.canChangeProvider
                          ? null
                          : () => uiAction(
                              context,
                              ref
                                  .read(appControllerProvider.notifier)
                                  .startConversation,
                            ),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Start conversation'),
                    ),
                  if (state.phase == ConversationPhase.active)
                    OutlinedButton.icon(
                      onPressed: () => uiAction(
                        context,
                        () => coordinator.setMuted(!state.muted),
                      ),
                      icon: Icon(state.muted ? Icons.mic : Icons.mic_off),
                      label: Text(state.muted ? 'Unmute' : 'Mute'),
                    ),
                  if (state.running || state.phase == ConversationPhase.ending)
                    FilledButton.tonalIcon(
                      key: const Key('end-conversation'),
                      onPressed: state.phase == ConversationPhase.ending
                          ? null
                          : () => uiAction(context, () async {
                              await coordinator.stop();
                            }),
                      icon: const Icon(Icons.stop),
                      label: const Text('End conversation'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (!configuration.hasKey)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '${configuration.preferences.provider.label} conversations are disabled. '
                    'Add its API key in Settings to start.',
                  ),
                ),
              Text(
                'Starting uses your ${configuration.preferences.provider.label} API balance. '
                'An active session can continue '
                'while locked or backgrounded. Muting does not end voice billing. '
                'Web search may add API charges.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReasoningPanel extends ConsumerWidget {
  const _ReasoningPanel({required this.tasks});
  final List<ReasoningTask> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tasks.isEmpty) {
      return const Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(24),
          child: Text(
            'Astra works when the voice model delegates a request.\n\n'
            'Answers and task status appear here. Speech continues independently.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: tasks.length,
      itemBuilder: (context, index) {
        final task = tasks[tasks.length - 1 - index];
        final answer = task.answer;
        final usage = answer?.usage;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (task.busy) ...[
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(child: Text(task.progress)),
                    if (task.busy)
                      IconButton(
                        tooltip: 'Cancel remaining reasoning / delivery',
                        onPressed: () =>
                            ref.read(coordinatorProvider).cancelTask(task.id),
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${task.preferences.effort.label} effort | '
                  'Requested tier: ${task.preferences.serviceTier}'
                  '${answer?.actualTier == null ? '' : ' | Used: ${answer!.actualTier}'}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (answer != null) ...[
                  const Divider(height: 24),
                  ReasoningAnswerView(answer: answer),
                  const SizedBox(height: 12),
                  const Text(
                    'Backend output is not proof that the voice model spoke it.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
                if (usage != null)
                  Text(
                    'Tokens: ${usage.input} input / ${usage.output} output',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (task.failure != null &&
                    task.failure!.kind == FailureKind.network)
                  const Text(
                    'Usage may already have occurred. No automatic retry.',
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
