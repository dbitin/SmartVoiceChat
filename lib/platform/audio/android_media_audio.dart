import 'package:flutter_webrtc/flutter_webrtc.dart';

Future<void> configureAndroidMediaAudio() async {
  final configuration = AndroidAudioConfiguration(
    manageAudioFocus: false,
    androidAudioMode: AndroidAudioMode.normal,
    androidAudioStreamType: AndroidAudioStreamType.music,
    androidAudioAttributesUsageType: AndroidAudioAttributesUsageType.media,
    androidAudioAttributesContentType: AndroidAudioAttributesContentType.speech,
    forceHandleAudioRouting: false,
  );

  // Playback attributes are immutable after the native audio device is created.
  // Applying only Helper's runtime configuration leaves WebRTC on call volume.
  await WebRTC.initialize(
    options: {
      'androidAudioConfiguration': configuration.toMap(),
      'bypassVoiceProcessing': false,
    },
  );
  await Helper.setAndroidAudioConfiguration(configuration);
}
