import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene,
      let application = UIApplication.shared.delegate as? AppDelegate else { return }
    let window = UIWindow(windowScene: windowScene)
    application.voiceEngine.viewController = nil
    window.rootViewController = FlutterViewController(
      engine: application.voiceEngine, nibName: nil, bundle: nil
    )
    self.window = window
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    window.makeKeyAndVisible()
  }
}
