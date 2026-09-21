import 'package:flutter/material.dart';

import '../../domain/conversation/transcript.dart';

class CaptionList extends StatefulWidget {
  const CaptionList({
    super.key,
    required this.rows,
    this.assistantLabel = 'GPT-Live',
  });
  final List<CaptionRow> rows;
  final String assistantLabel;

  @override
  State<CaptionList> createState() => _CaptionListState();
}

class _CaptionListState extends State<CaptionList> {
  final _scroll = ScrollController();
  bool _follow = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final follow = !_scroll.hasClients || _scroll.position.extentAfter < 80;
      if (mounted && follow != _follow) setState(() => _follow = follow);
    });
  }

  @override
  void didUpdateWidget(CaptionList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_follow && !identical(oldWidget.rows, widget.rows)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _follow && _scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.rows.isEmpty) {
      return const Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.graphic_eq, size: 64),
              SizedBox(height: 16),
              Text('A conversation, with room to think.'),
              SizedBox(height: 8),
              Text(
                'Start a conversation, then speak. Captions appear here.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        if (!_follow)
          TextButton.icon(
            onPressed: () {
              _scroll.jumpTo(_scroll.position.maxScrollExtent);
              setState(() => _follow = true);
            },
            icon: const Icon(Icons.arrow_downward),
            label: const Text('Jump to latest'),
          ),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.all(16),
            itemCount: widget.rows.length,
            itemBuilder: (context, index) {
              final row = widget.rows[index];
              final user = row.speaker == Speaker.user;
              return Align(
                key: ValueKey(row.id),
                alignment: user ? Alignment.centerRight : Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 650),
                  child: Card(
                    color: user
                        ? Theme.of(context).colorScheme.primaryContainer
                        : Theme.of(context).colorScheme.surfaceContainerHigh,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${user ? 'You' : widget.assistantLabel}  '
                            '${(row.startMs / 1000).toStringAsFixed(1)}s',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          const SizedBox(height: 8),
                          SelectableText(row.text),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
