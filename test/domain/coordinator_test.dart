import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_voice_chat/domain/conversation/contracts.dart';
import 'package:smart_voice_chat/domain/conversation/conversation_coordinator.dart';
import 'package:smart_voice_chat/domain/conversation/transcript.dart';
import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/domain/failure.dart';
import 'package:smart_voice_chat/domain/settings/preferences.dart';

import '../support/fakes.dart';

void main() {
  late FakeHost host;
  late FakeReasoning reasoning;
  late List<FakeVoice> voices;
  late ConversationCoordinator coordinator;

  setUp(() {
    host = FakeHost();
    reasoning = FakeReasoning();
    voices = [];
    coordinator = ConversationCoordinator(
      host: host,
      reasoning: reasoning,
      voices: (_) {
        final voice = FakeVoice();
        voices.add(voice);
        return voice;
      },
      contextSettleTime: Duration.zero,
    );
  });

  tearDown(() async {
    await coordinator.dispose();
    for (final request in reasoning.requests) {
      await request.operation.controller.close();
    }
    for (final voice in voices) {
      await voice.dispose();
    }
  });

  Future<void> startWithText() async {
    await coordinator.start(ApiCredential.parse('test-only-key'));
    voices.last.controller.add(
      const LiveTranscript(
        TranscriptFragment(
          id: 'user_text',
          speaker: Speaker.user,
          startMs: 100,
          endMs: 900,
          text: 'What is six times seven?',
        ),
      ),
    );
  }

  test(
    'start creates one voice session; transcript fragments alone start no task',
    () async {
      await startWithText();
      await settleAsync();
      expect(coordinator.state.phase, ConversationPhase.active);
      expect(host.initializations, 1);
      expect(voices.length, 1);
      expect(reasoning.requests, isEmpty);
      expect(
        coordinator.state.captions.single.text,
        'What is six times seven?',
      );
    },
  );

  test(
    'delegations use timestamped context and settings captured for that task',
    () async {
      await startWithText();
      coordinator.preferences = const Preferences(
        effort: ReasoningEffort.max,
        serviceTier: ServiceTier.ultrafast,
      );
      voices.last.controller.add(const LiveDelegation('task_1', 950));
      coordinator.preferences = const Preferences(effort: ReasoningEffort.low);
      await settleAsync();
      final request = reasoning.requests.single;
      expect(request.preferences.effort, ReasoningEffort.max);
      expect(request.preferences.serviceTier, ServiceTier.ultrafast);
      expect(request.context, contains('950 milliseconds'));
      expect(request.context, contains('What is six times seven?'));
      request.operation.complete();
      await settleAsync();
      expect(voices.last.results.single.id, 'task_1');
      expect(voices.last.results.single.content, 'The answer is 42.');
      expect(coordinator.state.tasks.single.phase, TaskPhase.returned);
      expect(coordinator.state.phase, ConversationPhase.active);
      voices.last.controller.add(const LiveDelegation('task_2', 1000));
      await settleAsync();
      expect(reasoning.requests.length, 2);
      expect(reasoning.requests.last.preferences.effort, ReasoningEffort.low);
      expect(
        reasoning.requests.last.preferences.serviceTier,
        ServiceTier.standard,
      );
      expect(
        coordinator.state.tasks.first.preferences.serviceTier,
        ServiceTier.ultrafast,
      );
    },
  );

  test('repeated delegation IDs are not replayed', () async {
    await startWithText();
    voices.last.controller.add(const LiveDelegation('same', 950));
    voices.last.controller.add(const LiveDelegation('same', 950));
    await settleAsync();
    expect(reasoning.requests.length, 1);
    reasoning.requests.single.operation.complete();
    await settleAsync();
    voices.last.controller.add(const LiveDelegation('same', 950));
    await settleAsync();
    expect(reasoning.requests.length, 1);
  });

  test('web progress and citations stay with the task while only the summary is spoken', () async {
    await startWithText();
    voices.last.controller.add(const LiveDelegation('web_task', 950));
    await settleAsync();
    final operation = reasoning.requests.single.operation;
    operation.controller.add(const ReasoningProgress('Searching the web'));
    await settleAsync();
    expect(coordinator.state.tasks.single.progress, 'Searching the web');
    expect(coordinator.state.phase, ConversationPhase.active);
    final source = WebSource(
      url: Uri.parse('https://example.org/news'),
      title: 'Example news',
      cited: true,
    );
    final answer = ReasoningAnswer(
      spoken: 'The information is current.',
      detail: 'A sourced answer.',
      usedWebSearch: true,
      sources: [source],
      citations: [AnswerCitation(offset: 16, source: source)],
    );
    operation.controller.add(ReasoningCompleted(answer));
    await operation.controller.close();
    await settleAsync();
    expect(coordinator.state.tasks.single.answer, same(answer));
    expect(voices.last.results.single.content, answer.spoken);
    expect(
      voices.last.results.single.content,
      isNot(contains(source.url.toString())),
    );
    expect(coordinator.state.tasks.single.phase, TaskPhase.returned);
  });

  test(
    'separate tasks can overlap and return to their own delegation',
    () async {
      await startWithText();
      voices.last.controller.add(const LiveDelegation('first', 950));
      voices.last.controller.add(const LiveDelegation('second', 1000));
      await settleAsync();
      expect(reasoning.requests.length, 2);
      reasoning.requests[1].operation.complete('Second answer.');
      reasoning.requests[0].operation.complete('First answer.');
      await settleAsync();
      expect(voices.last.results.map((r) => r.id), ['second', 'first']);
    },
  );

  test(
    'display grouping and acknowledgments do not cancel existing reasoning',
    () async {
      await startWithText();
      voices.last.controller.add(const LiveDelegation('task', 950));
      await settleAsync();
      voices.last.controller.add(
        const LiveTranscript(
          TranscriptFragment(
            id: 'ack',
            speaker: Speaker.user,
            startMs: 1100,
            endMs: 1200,
            text: ' Thanks.',
          ),
        ),
      );
      expect(reasoning.requests.single.operation.cancelled, false);
      reasoning.requests.single.operation.complete();
      await settleAsync();
      expect(coordinator.state.tasks.single.phase, TaskPhase.returned);
    },
  );

  test('cancelled tasks cannot inject late answers', () async {
    await startWithText();
    voices.last.controller.add(const LiveDelegation('task', 950));
    await settleAsync();
    coordinator.cancelTask('task');
    expect(reasoning.requests.single.operation.cancelled, true);
    reasoning.requests.single.operation.complete('Stale answer.');
    await settleAsync();
    expect(voices.last.results, isEmpty);
    expect(coordinator.state.tasks.single.phase, TaskPhase.cancelled);
  });

  test('old session results cannot affect a replacement session with the same task ID', () async {
    await startWithText();
    voices.last.controller.add(const LiveDelegation('reused_id', 950));
    await settleAsync();
    final oldOperation = reasoning.requests.single.operation;
    await coordinator.stop();
    await startWithText();
    voices.last.controller.add(const LiveDelegation('reused_id', 950));
    await settleAsync();
    oldOperation.complete('Old session answer.');
    await settleAsync();
    expect(voices.last.results, isEmpty);
    coordinator.cancelTask('reused_id');
    expect(reasoning.requests.last.operation.cancelled, true);
    reasoning.requests.last.operation.complete('New but cancelled answer.');
    await settleAsync();
    expect(voices.last.results, isEmpty);
  });

  test('missing transcript fails rather than inventing task text', () async {
    await coordinator.start(ApiCredential.parse('test-only-key'));
    voices.last.controller.add(const LiveDelegation('missing', 200));
    await settleAsync();
    expect(reasoning.requests, isEmpty);
    expect(coordinator.state.tasks.single.phase, TaskPhase.failed);
    expect(
      coordinator.state.tasks.single.failure!.message,
      contains('transcript'),
    );
    expect(voices.last.results.single.content, contains('could not complete'));
  });

  test(
    'backend errors are visible, not converted to successful answers',
    () async {
      await startWithText();
      voices.last.controller.add(const LiveDelegation('task', 950));
      await settleAsync();
      reasoning.requests.single.operation.fail(
        const AppFailure(FailureKind.service, 'Request failed.'),
      );
      await settleAsync();
      expect(coordinator.state.tasks.single.phase, TaskPhase.failed);
      expect(coordinator.state.tasks.single.answer, isNull);
      expect(voices.last.results.single.content, contains('do not invent'));
    },
  );

  test(
    'usage snapshots replace previous totals rather than being added',
    () async {
      await startWithText();
      voices.last.controller.add(const LiveUsage(10));
      voices.last.controller.add(const LiveUsage(12));
      expect(coordinator.state.voiceSeconds, 12);
      expect(coordinator.state.usageFinal, false);
      await coordinator.stop();
      expect(coordinator.state.voiceSeconds, 12);
      expect(coordinator.state.usageFinal, true);
    },
  );

  test(
    'notification Stop cancels reasoning without UI participation',
    () async {
      await startWithText();
      voices.last.controller.add(const LiveDelegation('task', 950));
      await settleAsync();
      host.controller.add(HostEvent.stop);
      await settleAsync();
      expect(voices.last.closed, true);
      expect(reasoning.requests.single.operation.cancelled, true);
      expect(coordinator.state.phase, ConversationPhase.ended);
    },
  );

  test(
    'an interruption ends the session without automatically starting another',
    () async {
      await startWithText();
      host.controller.add(HostEvent.interrupted);
      await settleAsync();
      expect(voices.length, 1);
      expect(voices.single.closed, true);
      expect(coordinator.state.phase, ConversationPhase.failed);
    },
  );

  test('concurrent stop requests close a session only once', () async {
    await startWithText();
    await Future.wait([
      coordinator.stop(),
      coordinator.stop(),
      coordinator.stop(),
    ]);
    expect(voices.single.closes, 1);
  });

  test(
    'Windows close is acknowledged after the voice session closes',
    () async {
      await startWithText();
      host.controller.add(HostEvent.closeWindow);
      await settleAsync();
      expect(voices.single.closed, true);
      expect(host.windowCloses, 1);
    },
  );

  test(
    'mute requests are serialized and late state cannot alter a new session',
    () async {
      await startWithText();
      final oldVoice = voices.last;
      oldVoice.muteGate = Completer<void>();
      final pending = coordinator.setMuted(true);
      await expectLater(
        coordinator.setMuted(false),
        throwsA(isA<AppFailure>()),
      );
      await coordinator.stop();
      await startWithText();
      final expectation = expectLater(
        pending,
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.cancelled,
          ),
        ),
      );
      oldVoice.muteGate!.complete();
      await expectation;
      expect(coordinator.state.muted, false);
    },
  );

  test('startup diagnostics survive a secondary cleanup warning', () async {
    await startWithText();
    voices.single.closure = const SessionClosure(
      finalized: false,
      failure: AppFailure(FailureKind.network, 'Final usage is unconfirmed.'),
    );
    voices.single.controller.add(
      const LiveFailure(
        AppFailure(
          FailureKind.service,
          'Quota rejected.',
          diagnostics: 'redacted-report',
        ),
        connectionLost: true,
      ),
    );
    await settleAsync();
    expect(coordinator.state.failure!.message, contains('Quota rejected.'));
    expect(coordinator.state.failure!.diagnostics, 'redacted-report');
  });

  test(
    'unconfirmed close remains unconfirmed and exposes the warning',
    () async {
      await startWithText();
      voices.single.closure = const SessionClosure(
        finalized: false,
        failure: AppFailure(FailureKind.network, 'Final usage is unconfirmed.'),
      );
      await coordinator.stop();
      expect(coordinator.state.usageFinal, false);
      expect(coordinator.state.failure!.message, contains('unconfirmed'));
    },
  );
}
