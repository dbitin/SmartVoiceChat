import 'dart:async';

import '../credentials/credentials.dart';
import '../failure.dart';
import '../settings/preferences.dart';
import 'contracts.dart';
import 'spoken_chunks.dart';
import 'transcript.dart';

class ConversationCoordinator {
  ConversationCoordinator({
    required this._voices,
    required this._reasoning,
    required this._host,
    this.contextSettleTime = const Duration(milliseconds: 400),
  });

  final VoiceSession Function(Preferences preferences) _voices;
  final ReasoningClient _reasoning;
  final BackgroundVoiceHost _host;
  final Duration contextSettleTime;
  final _changes = StreamController<ConversationState>.broadcast(sync: true);
  final _transcript = TranscriptBuffer();
  final Map<String, ReasoningOperation> _operations = {};
  final Set<String> _delegations = {};
  final Map<String, ReasoningTask> _tasks = {};
  StreamSubscription<LiveEvent>? _voiceEvents;
  bool _voiceEventsClosed = false;
  StreamSubscription<HostEvent>? _hostEvents;
  VoiceSession? _voice;
  ApiCredential? _credential;
  Future<SessionClosure>? _stopping;
  int _generation = 0;
  bool _disposed = false;
  bool _mutePending = false;
  bool _starting = false;
  bool _cleanupFailed = false;
  ConversationState _state = const ConversationState();
  Preferences preferences = const Preferences();

  ConversationState get state => _state;
  Stream<ConversationState> get changes => _changes.stream;
  bool get canChangeProvider =>
      !_starting && !_cleanupFailed && _voice == null && !_state.inConversation;

  void selectProvider(VoiceProvider provider) {
    if (!canChangeProvider) {
      throw const AppFailure(
        FailureKind.validation,
        'End the conversation before switching providers.',
      );
    }
    _transcript.clear();
    _tasks.clear();
    _delegations.clear();
    _emit(ConversationState(provider: provider));
  }

  Future<void> initialize() async {
    if (_hostEvents != null) return;
    await _host.initialize();
    _hostEvents = _host.events.listen(
      (event) => unawaited(_handleHost(event)),
      onError: (Object error, StackTrace stack) {
        unawaited(_endForFailure(AppFailure.from(error)));
      },
    );
  }

  Future<void> start(ApiCredential credential) async {
    if (!canChangeProvider) {
      throw const AppFailure(
        FailureKind.validation,
        'A conversation is already open.',
      );
    }
    _starting = true;
    try {
      await initialize();
    } on Object {
      _starting = false;
      rethrow;
    }
    final sessionPreferences = preferences;
    final generation = ++_generation;
    _stopping = null;
    _mutePending = false;
    _transcript.clear();
    _tasks.clear();
    _delegations.clear();
    _credential = credential;
    _emit(
      ConversationState(
        phase: ConversationPhase.connecting,
        provider: sessionPreferences.provider,
      ),
    );
    try {
      final voice = _voices(sessionPreferences);
      _voice = voice;
      _voiceEventsClosed = false;
      _voiceEvents = voice.events.listen(
        (event) {
          if (generation == _generation) _handleLive(event, generation);
        },
        onError: (Object error, StackTrace stack) {
          if (generation == _generation) {
            unawaited(_endForFailure(AppFailure.from(error)));
          }
        },
        onDone: () {
          if (identical(_voice, voice)) _voiceEventsClosed = true;
          if (generation == _generation &&
              _state.phase == ConversationPhase.active &&
              _stopping == null) {
            unawaited(
              _endForFailure(
                const AppFailure(
                  FailureKind.network,
                  'The voice event stream ended unexpectedly.',
                ),
              ),
            );
          }
        },
      );
      await voice.start(credential);
      if (generation != _generation) throw cancelledFailure;
      _emit(_state.copyWith(phase: ConversationPhase.active));
    } on Object catch (error) {
      if (generation == _generation) {
        await _endForFailure(AppFailure.from(error));
      }
      throw AppFailure.from(error);
    } finally {
      _starting = false;
    }
  }

  void _handleLive(LiveEvent event, int generation) {
    switch (event) {
      case LiveStarted(:final sessionId):
        _emit(
          _state.copyWith(
            phase: ConversationPhase.active,
            sessionId: sessionId,
          ),
        );
      case LiveTranscript(:final fragment):
        _transcript.add(fragment);
        _emit(_state.copyWith(captions: _transcript.rows));
      case LiveUsage(:final seconds):
        _emit(_state.copyWith(voiceSeconds: seconds));
      case LiveInteraction(:final status):
        _emit(_state.copyWith(interactionStatus: status));
      case LiveTokenUsage(:final usage):
        _emit(_state.copyWith(tokenUsage: usage));
      case LiveGrounding(:final grounding):
        final replies = [..._state.groundedReplies];
        final index = replies.indexWhere((item) => item.id == grounding.id);
        if (index < 0) {
          replies.add(grounding);
        } else {
          replies[index] = grounding;
        }
        _emit(_state.copyWith(groundedReplies: List.unmodifiable(replies)));
      case LiveDelegation(:final id, :final offsetMs):
        if (_state.provider != VoiceProvider.openai) {
          unawaited(
            _endForFailure(
              const AppFailure(
                FailureKind.protocol,
                'This voice provider does not support external reasoning delegation.',
              ),
            ),
          );
          return;
        }
        if (!_delegations.add(id)) return;
        _tasks[id] = ReasoningTask(id: id, preferences: preferences);
        _emitTasks();
        unawaited(_runTask(id, offsetMs, generation));
      case LiveClosed(:final closure):
        _emit(
          _state.copyWith(
            voiceSeconds: closure.seconds,
            usageFinal: closure.finalized,
          ),
        );
        unawaited(stop());
      case LiveFailure(:final failure, :final connectionLost):
        if (connectionLost) {
          unawaited(_endForFailure(failure));
        } else {
          _emit(_state.copyWith(failure: failure));
        }
      case LiveAcknowledged():
      case LiveOther():
        break;
    }
  }

  Future<void> _runTask(String id, int offset, int generation) async {
    try {
      await Future<void>.delayed(contextSettleTime);
      if (!_taskCurrent(id, generation)) return;
      if (!_transcript.hasUserText) {
        throw const AppFailure(
          FailureKind.protocol,
          'The request transcript has not arrived. Please repeat the question.',
        );
      }
      final credential = _credential;
      if (credential == null) throw cancelledFailure;
      final operation = _reasoning.start(
        credential: credential,
        preferences: _tasks[id]!.preferences,
        context: _transcript.contextFor(offset),
      );
      _operations[id] = operation;
      var completed = false;
      await for (final event in operation.events) {
        if (!_taskCurrent(id, generation)) {
          operation.cancel();
          return;
        }
        switch (event) {
          case ReasoningProgress(:final label):
            _tasks[id] = _tasks[id]!.copyWith(progress: label);
            _emitTasks();
          case ReasoningCompleted(:final answer):
            completed = true;
            _tasks[id] = _tasks[id]!.copyWith(
              phase: TaskPhase.returning,
              progress: 'Returning answer to voice',
              answer: answer,
            );
            _emitTasks();
            for (final chunk in spokenChunks(answer.spoken)) {
              if (!_taskCurrent(id, generation)) return;
              await _voice!.appendResult(chunk, id);
            }
            if (!_taskCurrent(id, generation)) return;
            _tasks[id] = _tasks[id]!.copyWith(
              phase: answer.refused ? TaskPhase.refused : TaskPhase.returned,
              progress: answer.refused ? 'Request declined' : 'Sent to voice',
            );
            _emitTasks();
        }
      }
      if (!completed && _taskCurrent(id, generation)) {
        throw const AppFailure(
          FailureKind.protocol,
          'Reasoning ended without a completed answer.',
        );
      }
    } on Object catch (error) {
      if (!_taskCurrent(id, generation)) return;
      final failure = AppFailure.from(error);
      _tasks[id] = _tasks[id]!.copyWith(
        phase: failure.kind == FailureKind.cancelled
            ? TaskPhase.cancelled
            : TaskPhase.failed,
        progress: failure.message,
        failure: failure,
      );
      _emitTasks();
      if (failure.kind != FailureKind.cancelled) {
        try {
          await _voice?.appendResult(
            'The backend could not complete this request. '
            'Tell the user it failed; do not invent an answer or a successful action.',
            id,
          );
        } on Object catch (deliveryError) {
          if (generation == _generation) {
            _emit(_state.copyWith(failure: AppFailure.from(deliveryError)));
          }
        }
      }
    } finally {
      if (generation == _generation) _operations.remove(id);
    }
  }

  bool _taskCurrent(String id, int generation) =>
      !_disposed &&
      _stopping == null &&
      generation == _generation &&
      _state.phase == ConversationPhase.active &&
      _tasks[id]?.phase != TaskPhase.cancelled;

  void cancelTask(String id) {
    final task = _tasks[id];
    if (task == null || !task.busy) return;
    _operations[id]?.cancel();
    _tasks[id] = task.copyWith(
      phase: TaskPhase.cancelled,
      progress: 'Cancelled; server-side usage may already have occurred',
    );
    _emitTasks();
  }

  Future<void> setMuted(bool muted) async {
    if (_mutePending) {
      throw const AppFailure(
        FailureKind.validation,
        'Wait for the microphone change to finish.',
      );
    }
    final voice = _voice;
    if (voice == null || _state.phase != ConversationPhase.active) {
      throw const AppFailure(
        FailureKind.validation,
        'Start a conversation first.',
      );
    }
    final generation = _generation;
    _mutePending = true;
    try {
      await voice.setMuted(muted);
      if (generation != _generation) throw cancelledFailure;
      await _host.setMuted(voice.isMuted);
    } on Object catch (error) {
      if (generation == _generation) {
        _emit(_state.copyWith(failure: AppFailure.from(error)));
      }
      rethrow;
    } finally {
      if (generation == _generation) {
        _mutePending = false;
        _emit(_state.copyWith(muted: voice.isMuted));
      }
    }
  }

  Future<SessionClosure> stop() {
    if (_stopping != null) return _stopping!;
    if (_voice == null) {
      return Future.value(const SessionClosure(finalized: false));
    }
    final future = Future<SessionClosure>.microtask(_stop);
    _stopping = future;
    return future;
  }

  Future<SessionClosure> _stop() async {
    ++_generation;
    AppFailure? cleanupFailure;
    for (final id in _tasks.keys.toList()) {
      try {
        cancelTask(id);
      } on Object catch (error) {
        cleanupFailure = AppFailure.from(error);
      }
    }
    _operations.clear();
    _credential = null;
    _emit(_state.copyWith(phase: ConversationPhase.ending));
    var closure = const SessionClosure(finalized: false);
    try {
      closure = await _voice!.close();
    } on Object catch (error) {
      cleanupFailure = AppFailure.from(error);
    } finally {
      try {
        if (!_voiceEventsClosed) await _voiceEvents?.cancel();
      } on Object catch (error) {
        cleanupFailure = AppFailure.from(error);
      }
      _voiceEvents = null;
      _voice = null;
    }
    final failure = cleanupFailure ?? closure.failure ?? _state.failure;
    _cleanupFailed =
        cleanupFailure != null || closure.failure?.kind == FailureKind.audio;
    _emit(
      _state.copyWith(
        phase:
            cleanupFailure == null && closure.failure?.kind != FailureKind.audio
            ? ConversationPhase.ended
            : ConversationPhase.failed,
        muted: true,
        interactionStatus: InteractionStatus.idle,
        voiceSeconds: closure.seconds,
        usageFinal: closure.finalized,
        failure: failure,
      ),
    );
    return closure;
  }

  Future<void> _endForFailure(AppFailure failure) async {
    _credential = null;
    _emit(_state.copyWith(failure: failure));
    try {
      final closure = await stop();
      final closeFailure = closure.failure;
      _emit(
        _state.copyWith(
          phase: ConversationPhase.failed,
          failure:
              closeFailure == null || closeFailure.message == failure.message
              ? failure
              : AppFailure(
                  failure.kind,
                  '${failure.message} ${closeFailure.message}',
                  diagnostics: failure.diagnostics,
                ),
        ),
      );
    } on Object catch (error) {
      _emit(
        _state.copyWith(
          phase: ConversationPhase.failed,
          failure: AppFailure.from(error),
        ),
      );
    }
  }

  Future<void> _handleHost(HostEvent event) async {
    try {
      if (event == HostEvent.bluetoothUnavailable) {
        _emit(
          _state.copyWith(
            failure: const AppFailure(
              FailureKind.permission,
              'Bluetooth permission was not granted. Check the audio route before speaking.',
            ),
          ),
        );
        return;
      }
      if (event == HostEvent.interrupted ||
          event == HostEvent.suspend ||
          event == HostEvent.hostLost) {
        if (_state.running) {
          await _endForFailure(
            const AppFailure(
              FailureKind.audio,
              'The system interrupted background audio. Open the app to start again.',
            ),
          );
        }
      } else {
        await stop();
      }
    } on Object catch (error) {
      _emit(_state.copyWith(failure: AppFailure.from(error)));
    } finally {
      if (event == HostEvent.closeWindow) {
        try {
          await _host.completeWindowClose();
        } on Object catch (error) {
          _emit(_state.copyWith(failure: AppFailure.from(error)));
        }
      }
    }
  }

  void reportUnexpected(Object error) {
    unawaited(_endForFailure(AppFailure.from(error)));
  }

  void _emitTasks() =>
      _emit(_state.copyWith(tasks: List.unmodifiable(_tasks.values)));

  void _emit(ConversationState value) {
    if (_disposed) return;
    _state = value;
    _changes.add(value);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    if (_voice != null) await stop();
    _disposed = true;
    // The host owns its event source; disposing it also closes its subscriptions.
    await _host.dispose();
    _hostEvents = null;
    unawaited(_changes.close());
  }
}
