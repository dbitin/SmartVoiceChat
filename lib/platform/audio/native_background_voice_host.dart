import 'dart:async';

import 'package:flutter/services.dart';

import '../../domain/conversation/contracts.dart';
import '../../domain/failure.dart';

class NativeBackgroundVoiceHost implements BackgroundVoiceHost {
  NativeBackgroundVoiceHost({
    this._channel = const MethodChannel(
      'ai.usefulapps.smartvoicechat/background_audio',
    ),
  }) {
    _channel.setMethodCallHandler(_receive);
  }

  final MethodChannel _channel;
  final _events = StreamController<HostEvent>.broadcast(sync: true);

  @override
  Stream<HostEvent> get events => _events.stream;

  Future<void> _receive(MethodCall call) async {
    if (_events.isClosed) return;
    if (call.method != 'event') {
      throw MissingPluginException('Unsupported background-host message.');
    }
    final event = switch (call.arguments) {
      'stop' => HostEvent.stop,
      'interrupted' => HostEvent.interrupted,
      'closeWindow' => HostEvent.closeWindow,
      'suspend' => HostEvent.suspend,
      'hostLost' => HostEvent.hostLost,
      'bluetoothUnavailable' => HostEvent.bluetoothUnavailable,
      _ => null,
    };
    if (event == null) {
      _events.addError(
        const AppFailure(
          FailureKind.protocol,
          'Invalid native audio-host event.',
        ),
      );
    } else if (!_events.isClosed) {
      _events.add(event);
    }
  }

  Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException catch (error) {
      final message = switch (error.code) {
        'notifications_required' => 'Allow notifications in system settings to use background voice controls.',
        'microphone_required' => 'Microphone permission is required.',
        'foreground_required' =>
          'Open the app before starting a new voice conversation.',
        _ => 'Native background audio could not complete the operation.',
      };
      throw AppFailure(FailureKind.audio, message);
    } on MissingPluginException {
      throw const AppFailure(
        FailureKind.audio,
        'The native audio host is unavailable. Use a supported native app build.',
      );
    }
  }

  @override
  Future<void> initialize() => _invoke('initialize');
  @override
  Future<void> prepare() => _invoke('prepare');
  @override
  Future<void> begin() => _invoke('begin');
  @override
  Future<void> connected() => _invoke('connected');
  @override
  Future<void> end() => _invoke('end');
  @override
  Future<void> setMuted(bool muted) => _invoke('setMuted', muted);
  @override
  Future<void> completeWindowClose() => _invoke('completeWindowClose');
  @override
  Future<void> openSystemSettings() => _invoke('openSystemSettings');

  @override
  Future<void> dispose() async {
    _channel.setMethodCallHandler(null);
    await _events.close();
  }
}
