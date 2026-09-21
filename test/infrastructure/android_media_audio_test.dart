import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:smart_voice_chat/platform/audio/android_media_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('FlutterWebRTC.Method');
  const events = MethodChannel('FlutterWebRTC.Event');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late bool previouslyInitialized;

  setUp(() {
    previouslyInitialized = WebRTC.initialized;
    WebRTC.initialized = false;
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(events, (_) async => null);
  });

  tearDown(() {
    WebRTC.initialized = previouslyInitialized;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(events, null);
  });

  test('native playback is initialized with media attributes before microphone access', () async {
    await configureAndroidMediaAudio();
    await WebRTC.invokeMethod<void, Object?>('getUserMedia', {
      'constraints': {'audio': true, 'video': false},
    });

    expect(calls.first.method, 'initialize');
    final arguments = calls.first.arguments as Map<Object?, Object?>;
    final options = arguments['options']! as Map<Object?, Object?>;
    expect(options['androidAudioConfiguration'], {
      'manageAudioFocus': false,
      'androidAudioMode': 'normal',
      'androidAudioStreamType': 'music',
      'androidAudioAttributesUsageType': 'media',
      'androidAudioAttributesContentType': 'speech',
      'forceHandleAudioRouting': false,
    });
    expect(options['bypassVoiceProcessing'], false);
    expect(options.containsKey('androidUseHardwareAudioProcessing'), false);
    expect(calls.last.method, 'getUserMedia');
    expect(calls.where((call) => call.method == 'initialize').length, 1);
  });

  test(
    'later sessions do not create a second native WebRTC audio device',
    () async {
      await configureAndroidMediaAudio();
      await configureAndroidMediaAudio();
      expect(calls.where((call) => call.method == 'initialize').length, 1);
      expect(WebRTC.initialized, true);
    },
  );

  test(
    'native initialization failures propagate and do not mark playback ready',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'initialize') {
          throw PlatformException(code: 'audio_initialization_failed');
        }
        return null;
      });
      await expectLater(
        configureAndroidMediaAudio(),
        throwsA(isA<PlatformException>()),
      );
      expect(WebRTC.initialized, false);
      expect(calls.map((call) => call.method), ['initialize']);
    },
  );
}
