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
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PixezGlassRail") {
            registrar.register(FormControlFactory(registrar.messenger()), withId: "pixez/formControl")
            registrar.register(GlassSurfaceFactory(), withId: "pixez/glassSurface")
        }
        NativeDialogService.bind(engineBridge.applicationRegistrar.messenger())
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
        channel.setMethodCallHandler { [weak self] call, result in
            if call.method == "pickSource" {
                guard let self else {
                    result(nil)
                    return
                }
                self.presentSauceNaoSource(call.arguments, result: result)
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

    private func presentSauceNaoSource(_ arguments: Any?, result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any],
              let x = args["x"] as? Double, let y = args["y"] as? Double,
              let width = args["width"] as? Double, let height = args["height"] as? Double,
              let photos = args["photos"] as? String, let files = args["files"] as? String,
              let presenter = AppRootCoordinator.visibleViewController(),
              let sourceView = presenter.viewIfLoaded, let window = sourceView.window,
              presenter.presentedViewController == nil
        else {
            result(FlutterError(code: "picker_unavailable", message: nil, details: nil))
            return
        }
        let picker = SauceNaoSourcePopover(photos: photos, files: files, hint: args["hint"] as? String ?? "", result: result)
        picker.modalPresentationStyle = .popover
        let popover = picker.popoverPresentationController
        popover?.sourceView = sourceView
        let anchor = CGRect(x: x, y: y, width: width, height: height).intersection(window.bounds)
        let windowRect = anchor.isEmpty
            ? CGRect(x: window.bounds.midX, y: window.safeAreaInsets.top, width: 1, height: 1)
            : anchor
        popover?.sourceRect = sourceView.convert(windowRect, from: window)
        popover?.permittedArrowDirections = [.up, .down]
        popover?.delegate = picker
        presenter.present(picker, animated: true)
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
                .first(where: { $0.activationState == .foregroundActive && $0.keyWindow != nil })?.keyWindow
            guard let args = call.arguments as? [String: Any],
                  let presenter = foregroundWindow?.rootViewController ?? AppRootCoordinator.visibleViewController(),
                  presenter.viewIfLoaded?.window != nil,
                  presenter.presentedViewController == nil,
                  let picker = RankDatePickerController(arguments: args, result: result) else {
                result(FlutterError(code: "picker_unavailable", message: nil, details: nil))
                return
            }
            let navigation = UINavigationController(rootViewController: picker)
            navigation.overrideUserInterfaceStyle = (args["dark"] as? Bool ?? false) ? .dark : .light
            navigation.modalPresentationStyle = .formSheet
            navigation.preferredContentSize = CGSize(width: 420, height: 300)
            navigation.presentationController?.delegate = picker
            presenter.present(navigation, animated: true)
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
