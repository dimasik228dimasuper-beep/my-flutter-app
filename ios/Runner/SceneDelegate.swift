import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    let appDelegate = UIApplication.shared.delegate as? AppDelegate
    for context in connectionOptions.urlContexts {
      _ = appDelegate?.handleDeepLink(context.url)
    }
    for activity in connectionOptions.userActivities {
      if let url = activity.webpageURL {
        _ = appDelegate?.handleDeepLink(url)
      }
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    var handled = false
    if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
      for context in URLContexts {
        if appDelegate.handleDeepLink(context.url) {
          handled = true
        }
      }
    }
    if !handled {
      super.scene(scene, openURLContexts: URLContexts)
    }
  }

  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    if let url = userActivity.webpageURL,
       let appDelegate = UIApplication.shared.delegate as? AppDelegate,
       appDelegate.handleDeepLink(url) {
      return
    }
    super.scene(scene, continue: userActivity)
  }
}
