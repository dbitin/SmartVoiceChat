import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:record/record.dart';

import '../../domain/failure.dart';

abstract interface class PcmAudio {
  Future<void> requestPermission();
  Future<Stream<Uint8List>> start();
  void play(Uint8List pcm);
  void interrupt();
  Future<void> setMuted(bool muted);
  Future<void> dispose();
}

class NativePcmAudio implements PcmAudio {
  NativePcmAudio() {
    _input.onListen = () {
      final failure = _captureFailure;
      if (failure != null) {
        scheduleMicrotask(() {
          if (!_closing && _input.hasListener) _input.addError(failure);
        });
      }
    };
  }

  static const inputConfig = RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: 16000,
    numChannels: 1,
    echoCancel: true,
    noiseSuppress: true,
    autoGain: true,
    audioInterruption: AudioInterruptionMode.none,
    streamBufferSize: 1280,
    androidConfig: AndroidRecordConfig(
      manageBluetooth: false,
      audioSource: AndroidAudioSource.voiceCommunication,
      audioManagerMode: AudioManagerMode.modeNormal,
    ),
  );

  AudioRecorder? _recorderInstance;
  AudioRecorder get _recorder => _recorderInstance ??= AudioRecorder();
  final _player = SoLoud.instance;
  final _input = StreamController<Uint8List>.broadcast(sync: true);
  StreamSubscription<Uint8List>? _capture;
  StreamSubscription<RecordState>? _recordState;
  AudioSource? _output;
  SoundHandle? _handle;
  bool _closing = false;
  bool _muted = false;
  bool _engineRequested = false;
  AppFailure? _captureFailure;
  Future<void>? _initializing;
  Future<void>? _disposing;

  @override
  Future<void> requestPermission() async {
    if (!await _recorder.hasPermission()) {
      throw const AppFailure(
        FailureKind.permission,
        'Allow microphone access in system settings to use Gemini voice.',
      );
    }
    _checkOpen();
  }

  void _checkOpen() {
    if (_closing) throw cancelledFailure;
    if (_captureFailure case final failure?) throw failure;
  }

  void _failCapture(AppFailure failure) {
    if (_closing) return;
    _captureFailure = failure;
    if (_input.hasListener) _input.addError(failure);
  }

  @override
  Future<Stream<Uint8List>> start() async {
    if (_initializing != null) {
      throw StateError('PCM audio was already started.');
    }
    _initializing = _start();
    await _initializing;
    return _input.stream;
  }

  Future<void> _start() async {
    _checkOpen();
    await _recorder.setOnConfigChanged((configuration) {
      if (!_closing &&
          (configuration.sampleRate != 16000 ||
              configuration.numChannels != 1 ||
              configuration.encoder != AudioEncoder.pcm16bits)) {
        _failCapture(
          const AppFailure(
            FailureKind.audio,
            'This microphone could not provide Gemini\'s required 16 kHz mono PCM format.',
          ),
        );
      }
    });
    _checkOpen();
    _recordState = _recorder.onStateChanged().listen(
      (state) {
        if (!_closing &&
            !_muted &&
            _capture != null &&
            state != RecordState.record) {
          _failCapture(
            const AppFailure(
              FailureKind.audio,
              'The system interrupted the microphone. End the conversation and retry.',
            ),
          );
        }
      },
      onError: (Object _) {
        if (!_closing) {
          _failCapture(
            const AppFailure(FailureKind.audio, 'Microphone capture failed.'),
          );
        }
      },
    );
    final stream = await _recorder.startStream(inputConfig);
    _checkOpen();
    _capture = stream.listen(
      (data) {
        if (!_closing && !_muted) _input.add(data);
      },
      onError: (Object _) {
        if (!_closing) {
          _failCapture(
            const AppFailure(FailureKind.audio, 'Microphone capture failed.'),
          );
        }
      },
      onDone: () {
        if (!_closing) {
          _failCapture(
            const AppFailure(FailureKind.audio, 'The microphone stream ended.'),
          );
        }
      },
    );
    _engineRequested = true;
    await _player.init(
      sampleRate: 24000,
      bufferSize: 512,
      channels: Channels.mono,
      androidAAudioAttributes: AndroidAAudioAttributes.mediaMusic,
    );
    _checkOpen();
    _output = _player.setBufferStream(
      sampleRate: 24000,
      channels: Channels.mono,
      format: BufferType.s16le,
      bufferingType: BufferingType.released,
      bufferingTimeNeeds: 0,
      maxBufferSizeDuration: const Duration(seconds: 120),
    );
  }

  @override
  void play(Uint8List pcm) {
    _checkOpen();
    final output = _output;
    if (output == null || pcm.length.isOdd) {
      throw const AppFailure(
        FailureKind.audio,
        'PCM playback is not ready or received invalid audio.',
      );
    }
    // SoLoud buffers float32 samples internally, even for a PCM16 input stream.
    if (_player.getBufferSize(output) + pcm.length * 2 > 24000 * 4 * 120) {
      throw const AppFailure(
        FailureKind.audio,
        'Gemini audio exceeded the playback buffer limit.',
      );
    }
    _player.addAudioDataStream(output, pcm);
    _handle ??= _player.play(output);
  }

  @override
  void interrupt() {
    final output = _output;
    if (output != null && _player.isInitialized) {
      _player.resetBufferStream(output);
    }
  }

  @override
  Future<void> setMuted(bool muted) async {
    _checkOpen();
    if (muted) {
      _muted = true;
      await _recorder.pause();
    } else {
      await _recorder.resume();
      _checkOpen();
      _muted = false;
    }
  }

  @override
  Future<void> dispose() {
    _closing = true;
    return _disposing ??= _dispose();
  }

  Future<void> _dispose() async {
    Object? failure;
    Future<void> release(Future<void> Function() action) async {
      try {
        await action();
      } on Object catch (error) {
        failure ??= error;
      }
    }

    // Wait for native startup before releasing it; a provider switch must not
    // leave an old engine or microphone starting after the new one.
    final initializing = _initializing;
    if (initializing != null) {
      try {
        await initializing;
      } on AppFailure catch (error) {
        if (error.kind != FailureKind.cancelled) failure ??= error;
      } on Object catch (error) {
        failure ??= error;
      }
    }
    await release(() async {
      interrupt();
    });
    if (_engineRequested) await release(_player.deinitAsync);
    final recorder = _recorderInstance;
    if (recorder != null) {
      await release(() async {
        await recorder.stop();
      });
    }
    await release(() async {
      await _capture?.cancel();
    });
    await release(() async {
      await _recordState?.cancel();
    });
    if (recorder != null) await release(recorder.dispose);
    _output = null;
    _handle = null;
    unawaited(_input.close());
    if (failure != null) {
      throw const AppFailure(
        FailureKind.audio,
        'Gemini audio cleanup could not finish. Close the app before switching providers.',
      );
    }
  }
}
