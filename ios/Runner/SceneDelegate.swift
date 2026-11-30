//
//  SceneDelegate.swift
//  Runner
//
//  Created by Perol Notsf on 2026/6/2.
//

import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
    private var privacyCovers: [UIView] = []

    override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                        options connectionOptions: UIScene.ConnectionOptions) {
        super.scene(scene, willConnectTo: session, options: connectionOptions)
        if let window, let flutter = window.rootViewController as? FlutterViewController {
            install(flutter, in: window)
        }
    }

    func install(_ flutter: FlutterViewController, in window: UIWindow) {
        registerSceneLifeCycle(with: flutter.engine)
        let shell = UIDevice.current.userInterfaceIdiom == .pad
            ? PadSplitShellController(flutter: flutter) : PhoneTabShellController(flutter: flutter)
        window.rootViewController = shell
        shell.mountContent()
        window.makeKeyAndVisible()
    }

    override func sceneWillResignActive(_ scene: UIScene) {
        super.sceneWillResignActive(scene)
        guard UserDefaults.standard.bool(forKey: "flutter.nsfw_mask"),
              let windowScene = scene as? UIWindowScene, privacyCovers.isEmpty else { return }
        for window in windowScene.windows where !window.isHidden {
            let cover = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
            cover.frame = window.bounds
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.addSubview(cover)
            privacyCovers.append(cover)
        }
    }

    override func sceneDidBecomeActive(_ scene: UIScene) {
        super.sceneDidBecomeActive(scene)
        privacyCovers.forEach { $0.removeFromSuperview() }
        privacyCovers.removeAll()
    }

    @available(iOS 26.0, *)
    override func preferredWindowingControlStyle(for windowScene: UIWindowScene) -> UIWindowScene.WindowingControlStyle {
        return .minimal
    }
}
