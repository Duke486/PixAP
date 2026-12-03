import Flutter
import LocalAuthentication
import UIKit
import ImageIO
import WidgetKit

private enum DeviceRequest: String { case isPhone }

final class PixezDataBridge {
    func bind(_ engineBridge: FlutterImplicitEngineBridge) {
        let device = FlutterMethodChannel(name: "pixez/device",
            binaryMessenger: engineBridge.applicationRegistrar.messenger())
        device.setMethodCallHandler { call, result in
            guard DeviceRequest(rawValue: call.method) == .isPhone else {
                result(FlutterMethodNotImplemented)
                return
            }
            result(UIDevice.current.userInterfaceIdiom == .phone)
        }
        let session = FlutterMethodChannel(name: "pixez/demoSession",
            binaryMessenger: engineBridge.applicationRegistrar.messenger())
        session.setMethodCallHandler { call, result in
            let key = "flutter.demo_mode_enabled"
            if call.method == "active" {
                result(UserDefaults.standard.bool(forKey: key))
                return
            }
            guard call.method == "restart", let enabled = call.arguments as? Bool,
                  let window = AppRootCoordinator.visibleViewController()?.view.window else {
                result(FlutterError(code: "restart_unavailable", message: nil, details: nil))
                return
            }
            let defaults = UserDefaults.standard
            if enabled {
                for name in ["language_num", "cross_count", "h_cross_count", "theme_mode"] {
                    if let value = defaults.object(forKey: "flutter." + name) {
                        defaults.set(value, forKey: "pixap.demo." + name)
                    }
                }
            }
            defaults.set(enabled, forKey: key)
            result(nil)
            DispatchQueue.main.async {
                guard let scene = window.windowScene?.delegate as? SceneDelegate,
                      let flutter = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? FlutterViewController else { return }
                if let shell = window.rootViewController as? PhoneTabShellController {
                    scene.unregisterSceneLifeCycle(with: shell.flutter.engine)
                }
                scene.install(flutter, in: window)
            }
        }
        let batteryChannel = FlutterMethodChannel(name: "samples.flutter.dev/battery",
                                                  binaryMessenger: engineBridge.applicationRegistrar.messenger())
        batteryChannel.setMethodCallHandler({
            (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
            guard call.method == "getBatteryLevel" else {
                result(FlutterMethodNotImplemented)
                return
            }
            guard let args = call.arguments as? [String: Any],
                  let path = args["path"] as? String, let delay = args["delay"] as? Int,
                  let message = args["savedMessage"] as? String else {
                result(FlutterError(code: "invalid_arguments", message: nil, details: nil))
                return
            }
            GIFExporter.save(path: path, delay: delay, message: message, result: result)
        })
        NativeDialogService.bind(engineBridge.applicationRegistrar.messenger())
        NativeApplePlatformBridge.bind(engineBridge.applicationRegistrar.messenger())
        DocumentPlugin.bind(engineBridge)
        DeepLinkPlugin.register(with: engineBridge.pluginRegistry.registrar(forPlugin: "DeepLinkPlugin")!)
        bindAppWidgetChannel(engineBridge)
        let colors = FlutterMethodChannel(name: "pixez/themeColor", binaryMessenger: engineBridge.applicationRegistrar.messenger())
        colors.setMethodCallHandler { call, result in
            guard call.method == "pick", let value = call.arguments as? NSNumber,
                  let presenter = AppRootCoordinator.visibleViewController(), !(presenter is UIColorPickerViewController) else {
                result(nil)
                return
            }
            let picker = ThemeColorPicker()
            picker.complete = result
            picker.delegate = picker
            picker.supportsAlpha = false
            let rgb = value.uint32Value
            picker.selectedColor = UIColor(red: CGFloat(rgb >> 16 & 255) / 255,
                green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
            picker.modalPresentationStyle = .pageSheet
            presenter.present(picker, animated: true)
            picker.presentationController?.delegate = picker
        }
        bindRankDatePicker(engineBridge)
        bindSauceNaoImagePreparation(engineBridge)
        let translationMessenger = engineBridge.applicationRegistrar.messenger()
        Task { @MainActor in
            TranslationService.shared.bindBridge(translationMessenger)
        }
        let historyChannel = FlutterMethodChannel(
            name: "pixez/historyPrivacy",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        historyChannel.setMethodCallHandler { call, result in
            guard call.method == "authenticate" else {
                result(FlutterMethodNotImplemented)
                return
            }
            let auth = LAContext()
            auth.localizedFallbackTitle = ""
            guard auth.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
                  auth.biometryType == .faceID else {
                result(false)
                return
            }
            auth.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                localizedReason: call.arguments as? String ?? "View browsing history") { success, _ in
                DispatchQueue.main.async { result(success) }
            }
        }
    }
    private func bindSauceNaoImagePreparation(_ engineBridge: FlutterImplicitEngineBridge) {
        let channel = FlutterMethodChannel(
            name: "pixez/sauceNaoImage",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        channel.setMethodCallHandler { call, result in
            if call.method == "pickSource" {
                result(nil)
                return
            }
            guard call.method == "prepare" else {
                result(FlutterMethodNotImplemented)
                return
            }
            guard let path = call.arguments as? String, !path.isEmpty else {
                result(FlutterError(code: "invalid_path", message: nil, details: nil))
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let jpeg = autoreleasepool {
                    Self.prepareThumbnailJPEG(
                        at: URL(fileURLWithPath: path), maxPixelSize: 1440, compressionQuality: 0.78
                    )
                }
                DispatchQueue.main.async {
                    guard let jpeg else {
                        result(FlutterError(code: "unsupported_image", message: nil, details: nil))
                        return
                    }
                    result(FlutterStandardTypedData(bytes: jpeg))
                }
            }
        }
    }

    private static func prepareThumbnailJPEG(at url: URL, maxPixelSize: Int, compressionQuality: CGFloat) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: compressionQuality)
    }

    private static func presentSafelyAfterMenuDismissal(
        _ controller: UIViewController,
        from root: UIViewController,
        attemptsLeft: Int = 18,
        onFailed: (() -> Void)? = nil
    ) {
        // Walk ONLY public, non-dismissing modal presenters (NEVER private `_UIContextMenu...` controllers!)
        var presenter: UIViewController = root
        while let presented = presenter.presentedViewController {
            let typeName = String(describing: type(of: presented))
            if presented.isBeingDismissed || typeName.hasPrefix("_UIContextMenu") || typeName.contains("ContextMenu") {
                if attemptsLeft > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        presentSafelyAfterMenuDismissal(
                            controller,
                            from: root,
                            attemptsLeft: attemptsLeft - 1,
                            onFailed: onFailed
                        )
                    }
                } else {
                    onFailed?()
                }
                return
            }
            presenter = presented
        }
        guard presenter.viewIfLoaded?.window != nil else {
            onFailed?()
            return
        }
        presenter.present(controller, animated: true)
    }

    private func bindRankDatePicker(_ engineBridge: FlutterImplicitEngineBridge) {
        let channel = FlutterMethodChannel(name: "pixez/rankDatePicker",
                                           binaryMessenger: engineBridge.applicationRegistrar.messenger())
        channel.setMethodCallHandler { call, result in
            guard call.method == "pick" else {
                result(FlutterMethodNotImplemented)
                return
            }
            let foregroundWindow = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first(where: { $0.isKeyWindow }) ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first
            guard let args = call.arguments as? [String: Any],
                  let root = foregroundWindow?.rootViewController ?? AppRootCoordinator.visibleViewController(),
                  let picker = RankDatePickerController(arguments: args, result: result) else {
                result(FlutterError(code: "picker_unavailable", message: nil, details: nil))
                return
            }
            picker.configureSheetIfNeeded()
            Self.presentSafelyAfterMenuDismissal(picker, from: root) {
                result(nil)
            }
        }
    }

    private func bindAppWidgetChannel(_ engineBridge: FlutterImplicitEngineBridge) {
        let appWidgetChannel = FlutterMethodChannel(name: "com.perol.dev/app_widget",
                                                    binaryMessenger: engineBridge.applicationRegistrar.messenger())
        appWidgetChannel.setMethodCallHandler { call, result in
            let appGroup = "group.com.duke486.pixez.ipad"
            switch call.method {
            case "databaseDirectory":
                guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
                    result(FlutterError(code: "widget_container_unavailable", message: nil, details: nil))
                    return
                }
                let directory = container.appendingPathComponent("DB", isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    result(directory.path)
                } catch {
                    result(FlutterError(code: "widget_directory_unavailable", message: error.localizedDescription, details: nil))
                }
            case "makeThumbnail":
                guard let path = call.arguments as? String else {
                    result(FlutterError(code: "bad_args", message: "path is required", details: nil))
                    return
                }
                DispatchQueue.global(qos: .utility).async {
                    let data = autoreleasepool {
                        Self.prepareThumbnailJPEG(
                            at: URL(fileURLWithPath: path), maxPixelSize: 1024, compressionQuality: 0.82
                        )
                    }
                    DispatchQueue.main.async { result(data.map { FlutterStandardTypedData(bytes: $0) }) }
                }
            case "setRecommendType":
                guard let args = call.arguments as? [String: Any], let type = args["type"] as? String else {
                    result(FlutterError(code: "bad_args", message: "type is required", details: nil))
                    return
                }
                UserDefaults(suiteName: appGroup)?.set(type, forKey: "widget_illust_type")
                WidgetCenter.shared.reloadTimelines(ofKind: "Tinker")
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }


}
