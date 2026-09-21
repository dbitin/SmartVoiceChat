import 'package:flutter/material.dart';

import '../../domain/conversation/contracts.dart';
import 'reasoning_answer_view.dart';
import 'search_suggestions.dart';

class GeminiPanel extends StatelessWidget {
  const GeminiPanel({super.key, required this.state});
  final ConversationState state;

  @override
  Widget build(BuildContext context) {
    final usage = state.tokenUsage;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Gemini activity', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        Text(
          state.interactionStatus == InteractionStatus.thinking
              ? 'Gemini is reasoning or searching while the voice session continues.'
              : 'Gemini handles speech and reasoning directly. No Astra calls are made.',
        ),
        const SizedBox(height: 8),
        const Text(
          'A spoken filler can finish while reasoning continues. '
          'Activity reflects Gemini\'s interaction status, not just the end of speech.',
        ),
        if (usage != null) ...[
          const SizedBox(height: 12),
          Text(
            'Last reported tokens: ${usage.input} input / ${usage.output} output. '
            'This is a usage snapshot, not a final bill.',
          ),
        ],
        const SizedBox(height: 16),
        for (final reply in state.groundedReplies.reversed)
          Card(
            key: ValueKey(reply.id),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ReasoningAnswerView(answer: reply.answer),
                  if (reply.searchEntryPoint case final String html
                      when html.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SearchSuggestions(html: html),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
