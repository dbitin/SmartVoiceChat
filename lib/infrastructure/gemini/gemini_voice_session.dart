import 'dart:async';
import 'dart:typed_data';

import '../../domain/conversation/contracts.dart';
import '../../domain/conversation/transcript.dart';
import '../../domain/credentials/credentials.dart';
import '../../domain/failure.dart';
import '../../domain/settings/preferences.dart';
import '../../platform/audio/pcm_audio.dart';
import 'gemini_http.dart';
import 'gemini_protocol.dart';
import 'gemini_transport.dart';

class GeminiVoiceSession implements VoiceSession {
  GeminiVoiceSession({
    required this._host,
    required this._audio,
    required this._transport,
    required this.thinking,
    this.setupTimeout = const Duration(seconds: 60),
  });

  final BackgroundVoiceHost _host;
  final PcmAudio _audio;
  final GeminiTransport _transport;
  final GeminiThinking thinking;
  final Duration setupTimeout;
  final _events = StreamController<LiveEvent>.broadcast(sync: true);
  final _ready = Completer<void>();
  final _clock = Stopwatch();
  final _pendingAudio = <Uint8List>[];
  int _pendingBytes = 0;
  Uint8List _inputRemainder = Uint8List(0);
  StreamSubscription<Object>? _messages;
  StreamSubscription<Uint8List>? _microphone;
  Future<SessionClosure>? _closingFuture;
  bool _closing = false;
  bool _started = false;
  bool _readyForAudio = false;
  bool _hostRequested = false;
  bool _muted = false;
  bool _failed = false;
  String? _sessionId;
  int _fragment = 0;
  int _reply = 0;
  bool _newReply = true;
  String _replyText = '';
  Map<String, Object?>? _grounding;

  @override
  Stream<LiveEvent> get events => _events.stream;
  @override
  bool get isMuted => _muted;

  @override
  Future<void> start(ApiCredential credential) async {
    if (_started || _closing) throw cancelledFailure;
    _started = true;
    try {
      await Future.wait<void>([
        _open(credential),
        _ready.future,
      ], eagerError: true).timeout(setupTimeout);
    } on Object catch (error, stack) {
      final failure = _closing
          ? cancelledFailure
          : geminiTransportFailure(error);
      await close();
      Error.throwWithStackTrace(failure, stack);
    }
  }

  Future<void> _open(ApiCredential credential) async {
    _hostRequested = true;
    await _host.prepare();
    _checkOpen();
    await _audio.requestPermission();
    _checkOpen();
    await _host.begin();
    _checkOpen();
    _messages = _transport.messages.listen(
      _receive,
      onError: (Object error) => _fail(geminiTransportFailure(error)),
      onDone: () {
        if (!_closing) {
          _fail(
            const AppFailure(
              FailureKind.network,
              'Gemini disconnected. No conversation was restarted.',
            ),
          );
        }
      },
    );
    await _transport.connect(credential);
    _checkOpen();
    _transport.send(GeminiProtocol.setup(thinking));
    await _ready.future;
    _checkOpen();
    _clock.start();
    final microphone = await _audio.start();
    _checkOpen();
    _readyForAudio = true;
    for (final chunk in _pendingAudio) {
      _audio.play(chunk);
    }
    _pendingAudio.clear();
    _pendingBytes = 0;
    _microphone = microphone.listen(
      _sendMicrophone,
      onError: (Object error) => _fail(AppFailure.from(error)),
      onDone: () {
        if (!_closing) {
          _fail(
            const AppFailure(
              FailureKind.audio,
              'The Gemini microphone stream ended.',
            ),
          );
        }
      },
    );
    await _host.connected();
    _checkOpen();
    _events.add(LiveStarted(_sessionId));
  }

  void _checkOpen() {
    if (_closing || _failed) throw cancelledFailure;
  }

  void _sendMicrophone(Uint8List chunk) {
    if (_closing || _failed || _muted || !_readyForAudio) return;
    try {
      if (chunk.length > 160000) {
        throw const AppFailure(
          FailureKind.audio,
          'The microphone stream fell too far behind.',
        );
      }
      final bytes = Uint8List(_inputRemainder.length + chunk.length)
        ..setAll(0, _inputRemainder)
        ..setAll(_inputRemainder.length, chunk);
      var position = 0;
      // 20 ms of mono PCM16 at 16 kHz, including across plugin chunk boundaries.
      while (bytes.length - position >= 640) {
        _transport.send(
          GeminiProtocol.audio(
            Uint8List.sublistView(bytes, position, position + 640),
          ),
        );
        position += 640;
      }
      _inputRemainder = Uint8List.fromList(bytes.sublist(position));
    } on Object catch (error) {
      _fail(geminiTransportFailure(error));
    }
  }

  void _receive(Object frame) {
    if (_closing || _failed) return;
    try {
      final message = GeminiProtocol.decode(frame);
      if (message.setupComplete && !_ready.isCompleted) {
        _sessionId = message.sessionId;
        _ready.complete();
      }
      if (message.interrupted) {
        _pendingAudio.clear();
        _pendingBytes = 0;
        if (_readyForAudio) _audio.interrupt();
        _newReply = true;
      }
      if (_newReply &&
          (message.audio.isNotEmpty ||
              message.outputText?.isNotEmpty == true ||
              message.grounding != null)) {
        _reply++;
        _replyText = '';
        _grounding = null;
        _newReply = false;
      }
      for (final chunk in message.audio) {
        if (_readyForAudio) {
          _audio.play(chunk);
        } else {
          _pendingBytes += chunk.length;
          if (_pendingBytes > 2 * 1024 * 1024) {
            throw const FormatException(
              'Audio arrived before playback was ready.',
            );
          }
          _pendingAudio.add(chunk);
        }
      }
      if (message.inputText case final String text when text.isNotEmpty) {
        _transcript(Speaker.user, text);
      }
      if (message.outputText case final String text when text.isNotEmpty) {
        _replyText += text;
        _transcript(Speaker.assistant, text);
      }
      if (message.grounding != null) _grounding = message.grounding;
      final grounding = _grounding;
      if (grounding != null &&
          (message.grounding != null || message.outputText != null)) {
        _events.add(
          LiveGrounding(
            GeminiProtocol.grounding(
              'gemini_reply_$_reply',
              grounding,
              _replyText,
            ),
          ),
        );
      }
      if (message.status case final InteractionStatus status) {
        _events.add(LiveInteraction(status));
      }
      if (message.usage case final TokenUsage usage) {
        _events.add(LiveTokenUsage(usage));
      }
      if (message.goAway) {
        _events.add(
          const LiveFailure(
            AppFailure(
              FailureKind.service,
              'Gemini says this connection will expire soon. End it and start a new conversation.',
            ),
          ),
        );
      }
      if (message.turnComplete) _newReply = true;
      // turnComplete ends an utterance, not Gemini's background reasoning.
    } on Object catch (error) {
      _fail(geminiTransportFailure(error));
    }
  }

  void _transcript(Speaker speaker, String text) {
    final elapsed = _clock.elapsedMilliseconds;
    _events.add(
      LiveTranscript(
        TranscriptFragment(
          id: 'gemini_fragment_${++_fragment}',
          speaker: speaker,
          startMs: elapsed,
          endMs: elapsed,
          text: text,
        ),
      ),
    );
  }

  void _fail(AppFailure failure) {
    if (_closing || _failed) return;
    _failed = true;
    if (!_ready.isCompleted) _ready.completeError(failure);
    _events.add(LiveFailure(failure, connectionLost: true));
  }

  @override
  Future<void> setMuted(bool muted) async {
    _checkOpen();
    if (!_readyForAudio) {
      throw const AppFailure(
        FailureKind.validation,
        'Gemini audio is not ready.',
      );
    }
    if (muted) {
      _muted = true;
      _inputRemainder = Uint8List(0);
      _transport.send(GeminiProtocol.audioEnd);
    }
    await _audio.setMuted(muted);
    _checkOpen();
    _muted = muted;
  }

  @override
  Future<void> appendResult(String content, String delegationId) async {
    throw const AppFailure(
      FailureKind.protocol,
      'Gemini reasons directly; external reasoning results cannot be injected.',
    );
  }

  @override
  Future<SessionClosure> close() {
    _closing = true;
    _muted = true;
    return _closingFuture ??= Future<SessionClosure>.microtask(_close);
  }

  Future<SessionClosure> _close() async {
    if (_started && !_ready.isCompleted) _ready.completeError(cancelledFailure);
    _pendingAudio.clear();
    _inputRemainder = Uint8List(0);
    _clock.stop();
    final failures = <AppFailure>[];
    Future<void> release(
      Future<void> Function() action,
      FailureKind kind,
    ) async {
      try {
        await action().timeout(const Duration(seconds: 10));
      } on Object {
        failures.add(
          AppFailure(
            kind,
            kind == FailureKind.audio
                ? 'Gemini audio could not fully stop. Close the app before switching providers.'
                : 'Gemini connection closure could not be confirmed.',
          ),
        );
      }
    }

    await release(() async {
      _audio.interrupt();
    }, FailureKind.audio);
    await release(_audio.dispose, FailureKind.audio);
    await release(() async {
      await _microphone?.cancel();
    }, FailureKind.audio);
    await release(_transport.close, FailureKind.network);
    await release(() async {
      await _messages?.cancel();
    }, FailureKind.network);
    if (_hostRequested) await release(_host.end, FailureKind.audio);
    _readyForAudio = false;
    unawaited(_events.close());
    return SessionClosure(
      finalized: false,
      reason: 'close_requested',
      failure:
          failures.where((f) => f.kind == FailureKind.audio).firstOrNull ??
          failures.firstOrNull,
    );
  }
}
