import 'dart:async';

import '../credentials/credentials.dart';
import '../failure.dart';
import '../settings/preferences.dart';
import 'transcript.dart';

enum HostEvent {
  stop,
  interrupted,
  closeWindow,
  suspend,
  hostLost,
  bluetoothUnavailable,
}

abstract interface class BackgroundVoiceHost {
  Stream<HostEvent> get events;
  Future<void> initialize();
  Future<void> prepare();
  Future<void> begin();
  Future<void> connected();
  Future<void> end();
  Future<void> setMuted(bool muted);
  Future<void> completeWindowClose();
  Future<void> openSystemSettings();
  Future<void> dispose();
}

sealed class LiveEvent {
  const LiveEvent();
}

class LiveStarted extends LiveEvent {
  const LiveStarted(this.sessionId);
  final String? sessionId;
}

enum InteractionStatus { idle, thinking }

class LiveInteraction extends LiveEvent {
  const LiveInteraction(this.status);
  final InteractionStatus status;
}

class LiveTokenUsage extends LiveEvent {
  const LiveTokenUsage(this.usage);
  final TokenUsage usage;
}

class LiveGrounding extends LiveEvent {
  const LiveGrounding(this.grounding);
  final GroundedReply grounding;
}

class GroundedReply {
  const GroundedReply({
    required this.id,
    required this.answer,
    this.searchEntryPoint,
  });
  final String id;
  final ReasoningAnswer answer;
  final String? searchEntryPoint;
}

class LiveTranscript extends LiveEvent {
  const LiveTranscript(this.fragment);
  final TranscriptFragment fragment;
}

class LiveDelegation extends LiveEvent {
  const LiveDelegation(this.id, this.offsetMs);
  final String id;
  final int offsetMs;
}

class LiveUsage extends LiveEvent {
  const LiveUsage(this.seconds);
  final double seconds;
}

class SessionClosure {
  const SessionClosure({
    required this.finalized,
    this.seconds,
    this.reason,
    this.failure,
  });
  final bool finalized;
  final double? seconds;
  final String? reason;
  final AppFailure? failure;
}

class LiveClosed extends LiveEvent {
  const LiveClosed(this.closure);
  final SessionClosure closure;
}

class LiveAcknowledged extends LiveEvent {
  const LiveAcknowledged(this.type, this.clientEventId);
  final String type;
  final String clientEventId;
}

class LiveFailure extends LiveEvent {
  const LiveFailure(
    this.failure, {
    this.clientEventId,
    this.connectionLost = false,
  });
  final AppFailure failure;
  final String? clientEventId;
  final bool connectionLost;
}

class LiveOther extends LiveEvent {
  const LiveOther(this.type);
  final String type;
}

abstract interface class VoiceSession {
  Stream<LiveEvent> get events;
  bool get isMuted;
  Future<void> start(ApiCredential credential);
  Future<void> setMuted(bool muted);
  Future<void> appendResult(String content, String delegationId);
  Future<SessionClosure> close();
}

class TokenUsage {
  const TokenUsage(this.input, this.output);
  final int input;
  final int output;
}

class WebSource {
  WebSource({required this.url, required this.title, this.cited = false}) {
    if ((url.scheme != 'https' && url.scheme != 'http') ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      throw const FormatException('Expected a public web source URL.');
    }
  }

  final Uri url;
  final String title;
  final bool cited;
}

class AnswerCitation {
  const AnswerCitation({required this.offset, required this.source});

  final int offset;
  final WebSource source;

  static String plainText(String text) =>
      text.replaceAll(RegExp(r'\uE200cite\uE202[^\uE201]*\uE201'), '');
}

class ReasoningAnswer {
  const ReasoningAnswer({
    required this.spoken,
    required this.detail,
    this.refused = false,
    this.usage,
    this.actualTier,
    this.usedWebSearch = false,
    this.sources = const [],
    this.citations = const [],
  });
  final String spoken;
  final String detail;
  final bool refused;
  final TokenUsage? usage;
  final String? actualTier;
  final bool usedWebSearch;
  final List<WebSource> sources;
  final List<AnswerCitation> citations;
}

sealed class ReasoningEvent {
  const ReasoningEvent();
}

class ReasoningProgress extends ReasoningEvent {
  const ReasoningProgress(this.label);
  final String label;
}

class ReasoningCompleted extends ReasoningEvent {
  const ReasoningCompleted(this.answer);
  final ReasoningAnswer answer;
}

abstract interface class ReasoningOperation {
  Stream<ReasoningEvent> get events;
  void cancel();
}

abstract interface class ReasoningClient {
  ReasoningOperation start({
    required ApiCredential credential,
    required Preferences preferences,
    required String context,
  });
}

enum ConversationPhase { idle, connecting, active, ending, ended, failed }

enum TaskPhase { reasoning, returning, returned, refused, failed, cancelled }

class ReasoningTask {
  const ReasoningTask({
    required this.id,
    required this.preferences,
    this.phase = TaskPhase.reasoning,
    this.progress = 'Reasoning',
    this.answer,
    this.failure,
  });
  final String id;
  final Preferences preferences;
  final TaskPhase phase;
  final String progress;
  final ReasoningAnswer? answer;
  final AppFailure? failure;
  bool get busy => phase == TaskPhase.reasoning || phase == TaskPhase.returning;

  ReasoningTask copyWith({
    TaskPhase? phase,
    String? progress,
    ReasoningAnswer? answer,
    AppFailure? failure,
  }) => ReasoningTask(
    id: id,
    preferences: preferences,
    phase: phase ?? this.phase,
    progress: progress ?? this.progress,
    answer: answer ?? this.answer,
    failure: failure ?? this.failure,
  );
}

class ConversationState {
  const ConversationState({
    this.phase = ConversationPhase.idle,
    this.captions = const [],
    this.tasks = const [],
    this.muted = false,
    this.sessionId,
    this.voiceSeconds,
    this.usageFinal = false,
    this.failure,
    this.provider = VoiceProvider.openai,
    this.interactionStatus = InteractionStatus.idle,
    this.tokenUsage,
    this.groundedReplies = const [],
  });
  final ConversationPhase phase;
  final List<CaptionRow> captions;
  final List<ReasoningTask> tasks;
  final bool muted;
  final String? sessionId;
  final double? voiceSeconds;
  final bool usageFinal;
  final AppFailure? failure;
  final VoiceProvider provider;
  final InteractionStatus interactionStatus;
  final TokenUsage? tokenUsage;
  final List<GroundedReply> groundedReplies;
  bool get inConversation => running || phase == ConversationPhase.ending;
  bool get running =>
      phase == ConversationPhase.connecting ||
      phase == ConversationPhase.active;

  ConversationState copyWith({
    ConversationPhase? phase,
    List<CaptionRow>? captions,
    List<ReasoningTask>? tasks,
    bool? muted,
    String? sessionId,
    double? voiceSeconds,
    bool? usageFinal,
    AppFailure? failure,
    bool clearFailure = false,
    VoiceProvider? provider,
    InteractionStatus? interactionStatus,
    TokenUsage? tokenUsage,
    List<GroundedReply>? groundedReplies,
  }) => ConversationState(
    phase: phase ?? this.phase,
    captions: captions ?? this.captions,
    tasks: tasks ?? this.tasks,
    muted: muted ?? this.muted,
    sessionId: sessionId ?? this.sessionId,
    voiceSeconds: voiceSeconds ?? this.voiceSeconds,
    usageFinal: usageFinal ?? this.usageFinal,
    failure: clearFailure ? null : failure ?? this.failure,
    provider: provider ?? this.provider,
    interactionStatus: interactionStatus ?? this.interactionStatus,
    tokenUsage: tokenUsage ?? this.tokenUsage,
    groundedReplies: groundedReplies ?? this.groundedReplies,
  );
}
