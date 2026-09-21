import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:smart_voice_chat/domain/credentials/credentials.dart';
import 'package:smart_voice_chat/infrastructure/gemini/gemini_transport.dart';
import 'package:smart_voice_chat/platform/audio/pcm_audio.dart';

class FakeGeminiTransport implements GeminiTransport {
  final controller = StreamController<Object>.broadcast(sync: true);
  final sent = <Map<String, Object?>>[];
  ApiCredential? credential;
  bool closed = false;
  bool autoReady = true;
  Completer<void>? connectionGate;
  @override
  Stream<Object> get messages => controller.stream;
  @override
  Future<void> connect(ApiCredential credential) async {
    this.credential = credential;
    await connectionGate?.future;
  }

  @override
  void send(Map<String, Object?> message) {
    if (closed) throw StateError('Transport is closed.');
    sent.add(message);
    if (message.containsKey('setup') && autoReady) {
      receive({'setupComplete': <String, Object?>{}});
    }
  }

  void receive(Map<String, Object?> message) =>
      controller.add(jsonEncode(message));
  @override
  Future<void> close() async {
    closed = true;
    if (connectionGate case final gate? when !gate.isCompleted) gate.complete();
    await controller.close();
  }
}

class FakePcmAudio implements PcmAudio {
  final microphone = StreamController<Uint8List>.broadcast(sync: true);
  final output = <Uint8List>[];
  bool permissionRequested = false;
  bool started = false;
  bool muted = false;
  bool disposed = false;
  bool failDisposal = false;
  int interrupts = 0;
  @override
  Future<void> requestPermission() async {
    permissionRequested = true;
  }

  @override
  Future<Stream<Uint8List>> start() async {
    started = true;
    return microphone.stream;
  }

  @override
  void play(Uint8List pcm) {
    output.add(pcm);
  }

  @override
  void interrupt() {
    interrupts++;
    output.clear();
  }

  @override
  Future<void> setMuted(bool value) async {
    muted = value;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await microphone.close();
    if (failDisposal) throw StateError('PCM cleanup failed.');
  }
}
