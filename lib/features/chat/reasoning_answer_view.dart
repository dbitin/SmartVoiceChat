import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/ui_actions.dart';
import '../../domain/conversation/contracts.dart';

class ReasoningAnswerView extends ConsumerWidget {
  const ReasoningAnswerView({super.key, required this.answer});

  final ReasoningAnswer answer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(webSourceOpenerProvider);
    final numbers = {
      for (var i = 0; i < answer.sources.length; i++)
        answer.sources[i].url: i + 1,
    };
    final spans = <InlineSpan>[];
    var position = 0;
    final placed = <Uri>{};
    void addCitation(WebSource source) {
      placed.add(source.url);
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Tooltip(
            message: '${source.title}\n${source.url}',
            child: TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                minimumSize: const Size(24, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => uiAction(context, () => open(source)),
              child: Text(
                '[${numbers[source.url]}]',
                semanticsLabel:
                    'Open source ${numbers[source.url]}: ${source.title}',
              ),
            ),
          ),
        ),
      );
    }

    for (final citation in answer.citations) {
      spans.add(
        TextSpan(
          text: AnswerCitation.plainText(
            answer.detail.substring(position, citation.offset),
          ),
        ),
      );
      addCitation(citation.source);
      position = citation.offset;
    }
    spans.add(
      TextSpan(
        text: AnswerCitation.plainText(answer.detail.substring(position)),
      ),
    );
    for (final source in answer.sources) {
      if (source.cited && !placed.contains(source.url)) addCitation(source);
    }
    final cited = answer.sources.where((source) => source.cited).toList();
    final consulted = answer.sources.where((source) => !source.cited).toList();

    Widget sourceLink(WebSource source) => Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: () => uiAction(context, () => open(source)),
        icon: const Icon(Icons.open_in_new, size: 16),
        label: Text(
          '[${numbers[source.url]}] ${source.title} (${source.url.host})',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (answer.usedWebSearch) ...[
          const Row(
            children: [
              Icon(Icons.travel_explore, size: 18),
              SizedBox(width: 8),
              Text('Web search used'),
            ],
          ),
          const SizedBox(height: 12),
        ],
        SelectionArea(child: Text.rich(TextSpan(children: spans))),
        if (cited.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Sources', style: Theme.of(context).textTheme.titleSmall),
          ...cited.map(sourceLink),
        ] else if (answer.usedWebSearch) ...[
          const SizedBox(height: 12),
          const Text(
            'Search ran, but no cited source links were returned.',
            style: TextStyle(fontSize: 12),
          ),
        ],
        if (consulted.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Other consulted sources (${consulted.length})'),
            children: consulted.map(sourceLink).toList(),
          ),
      ],
    );
  }
}
