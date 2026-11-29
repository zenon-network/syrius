import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func sceneWillResignActive(_ scene: UIScene) {
    super.sceneWillResignActive(scene)
    SyriusPrivacyOverlayManager.shared.show(in: window)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    SyriusPrivacyOverlayManager.shared.hide(in: window)
    SyriusSecureCaptureManager.shared.reapplyIfNeeded(to: window)
  }
}
