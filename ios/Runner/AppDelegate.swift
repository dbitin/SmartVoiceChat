import Flutter
import AVFAudio
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  let voiceEngine = FlutterEngine(name: "smartvoicechat-runtime", project: nil, allowHeadlessExecution: true)
  private var audioHost: VoiceAudioHost?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    guard voiceEngine.run() else {
      NSLog("SmartVoiceChat: Flutter engine could not start.")
      return false
    }
    GeneratedPluginRegistrant.register(with: voiceEngine)
    audioHost = VoiceAudioHost(messenger: voiceEngine.binaryMessenger)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

private final class VoiceAudioHost {
  private let channel: FlutterMethodChannel
  private var observers: [NSObjectProtocol] = []
  private var active = false
  private var prepared = false
  private var startingTask: UIBackgroundTaskIdentifier = .invalid
  private var pendingBegin: FlutterResult?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "ai.usefulapps.smartvoicechat/background_audio",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "audio_host", message: "Audio host is unavailable.", details: nil))
        return
      }
      self.handle(call, result: result)
    }
    let center = NotificationCenter.default
    observers.append(center.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
    ) { [weak self] notification in
      guard let self, self.active,
        let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
        raw == AVAudioSession.InterruptionType.began.rawValue else { return }
      self.channel.invokeMethod("event", arguments: "interrupted")
    })
    observers.append(center.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
    ) { [weak self] notification in
      guard let self, self.active,
        let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
        raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
      self.channel.invokeMethod("event", arguments: "interrupted")
    })
    observers.append(center.addObserver(
      forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self, self.active else { return }
      self.channel.invokeMethod("event", arguments: "hostLost")
    })
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "initialize":
      result(nil)
    case "prepare":
      guard UIApplication.shared.applicationState == .active else {
        result(FlutterError(code: "foreground_required", message: "Open the app to start voice.", details: nil))
        return
      }
      prepared = true
      result(nil)
    case "begin":
      guard pendingBegin == nil, !active else {
        result(FlutterError(code: "busy", message: "Voice is already starting.", details: nil))
        return
      }
      pendingBegin = result
      beginWhenActive(attempts: 10)
    case "connected":
      finishStartingTask()
      result(nil)
    case "setMuted", "completeWindowClose":
      result(nil)
    case "end":
      let wasActive = active || prepared
      active = false
      prepared = false
      pendingBegin?(FlutterError(code: "cancelled", message: "Voice setup was cancelled.", details: nil))
      pendingBegin = nil
      finishStartingTask()
      do {
        if wasActive {
          try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        result(nil)
      } catch {
        result(FlutterError(code: "audio_session", message: "Audio could not be deactivated.", details: nil))
      }
    case "openSystemSettings":
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(FlutterError(code: "settings", message: "System settings are unavailable.", details: nil))
        return
      }
      UIApplication.shared.open(url) { opened in
        result(opened ? nil : FlutterError(code: "settings", message: "System settings could not open.", details: nil))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func beginWhenActive(attempts: Int) {
    guard let result = pendingBegin else { return }
    if UIApplication.shared.applicationState == .inactive && attempts > 0 {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
        self?.beginWhenActive(attempts: attempts - 1)
      }
      return
    }
    pendingBegin = nil
    guard UIApplication.shared.applicationState == .active else {
      result(FlutterError(code: "foreground_required", message: "Open the app to start voice.", details: nil))
      return
    }
    // The selected provider's audio adapter configures its recording session.
    active = true
    startingTask = UIApplication.shared.beginBackgroundTask(withName: "StartVoiceSession") { [weak self] in
      guard let self else { return }
      self.finishStartingTask()
      self.channel.invokeMethod("event", arguments: "hostLost")
    }
    result(nil)
  }

  private func finishStartingTask() {
    if startingTask != .invalid {
      UIApplication.shared.endBackgroundTask(startingTask)
      startingTask = .invalid
    }
  }

  deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    channel.setMethodCallHandler(nil)
  }
}
