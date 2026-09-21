import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_voice_chat/app/providers.dart';
import 'package:smart_voice_chat/domain/conversation/contracts.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/features/chat/reasoning_answer_view.dart';

void main() {
  final source = WebSource(
    url: Uri.parse('https://example.org/news'),
    title: 'Verified news',
    cited: true,
  );

  Future<void> mount(
    WidgetTester tester,
    ReasoningAnswer answer,
    WebSourceOpener open,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [webSourceOpenerProvider.overrideWithValue(open)],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 360,
                child: ReasoningAnswerView(answer: answer),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'cited results show clickable inline references and source titles',
    (tester) async {
      const marker = '\uE200cite\uE202turn0search0\uE201';
      const detail = 'Current fact.$marker More detail.';
      final opened = <Uri>[];
      await mount(
        tester,
        ReasoningAnswer(
          spoken: 'Current fact.',
          detail: detail,
          usedWebSearch: true,
          sources: [source],
          citations: [
            AnswerCitation(
              offset: detail.indexOf(marker) + marker.length,
              source: source,
            ),
          ],
        ),
        (source) async {
          opened.add(source.url);
        },
      );
      expect(find.text('Web search used'), findsOneWidget);
      expect(find.text('Sources'), findsOneWidget);
      expect(find.text('[1]'), findsOneWidget);
      expect(find.text('[1] Verified news (example.org)'), findsOneWidget);
      final rendered = tester
          .widgetList<RichText>(find.byType(RichText))
          .map((widget) => widget.text.toPlainText())
          .join('\n');
      expect(rendered, contains('Current fact.'));
      expect(rendered, contains(' More detail.'));
      expect(rendered, isNot(contains(marker)));
      expect(opened, isEmpty);
      await tester.tap(find.text('[1]'));
      await tester.pumpAndSettle();
      expect(opened, [source.url]);
      await tester.tap(find.text('[1] Verified news (example.org)'));
      await tester.pumpAndSettle();
      expect(opened, [source.url, source.url]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('consulted URLs are not mislabeled as citations', (tester) async {
    final consulted = WebSource(
      url: Uri.parse('https://example.net/'),
      title: 'Other page',
    );
    final opened = <Uri>[];
    await mount(
      tester,
      ReasoningAnswer(
        spoken: 'An answer.',
        detail: 'An answer.',
        usedWebSearch: true,
        sources: [consulted],
      ),
      (source) async {
        opened.add(source.url);
      },
    );
    expect(find.text('Sources'), findsNothing);
    expect(
      find.text('Search ran, but no cited source links were returned.'),
      findsOneWidget,
    );
    expect(find.text('Other consulted sources (1)'), findsOneWidget);
    await tester.tap(find.text('Other consulted sources (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('[1] Other page (example.net)'));
    await tester.pumpAndSettle();
    expect(opened, [consulted.url]);
  });

  testWidgets('opening failures are surfaced, not ignored', (tester) async {
    await mount(
      tester,
      ReasoningAnswer(spoken: 'Answer.', detail: 'Answer.', sources: [source]),
      (_) async {
        throw const AppFailure(
          FailureKind.service,
          'The browser could not open.',
        );
      },
    );
    await tester.tap(find.text('[1]'));
    await tester.pumpAndSettle();
    expect(find.text('The browser could not open.'), findsOneWidget);
  });

  testWidgets('ordinary reasoning does not claim to have searched', (
    tester,
  ) async {
    await mount(
      tester,
      const ReasoningAnswer(spoken: '42.', detail: 'The result is 42.'),
      (_) async {
        fail('No source should be opened.');
      },
    );
    expect(find.text('Web search used'), findsNothing);
    expect(find.text('Sources'), findsNothing);
    expect(find.text('The result is 42.', findRichText: true), findsOneWidget);
  });
}
