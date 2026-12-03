#if canImport(Flutter) && !targetEnvironment(macCatalyst)
import Flutter
import UIKit

/// Strictly LAZY Flutter host used ONLY when the user explicitly opens the legacy Novel
/// module (or a `pixiv.net/novel/...` deep link) prior to P5's native Novel rewrite.
///
/// On cold boot and throughout 100% of illustration, ranking, search, quick view, detail,
/// comments, profile, spotlight, history, download, and settings flows, `FlutterEngine` is
/// NEVER instantiated!
@MainActor
final class LazyFlutterNovelPresenter {
    static let shared = LazyFlutterNovelPresenter()

    private var engine: FlutterEngine?
    private weak var presentedNav: UINavigationController?
    private weak var presentedFlutterVC: FlutterViewController?
    private var activeChromeRouteId: Int?

    private init() {}

    func present(from presenter: UIViewController, initialNovelURL: String? = nil) {
        if let existing = presentedNav, existing.presentingViewController != nil {
            if let url = initialNovelURL, let eng = engine {
                FlutterMethodChannel(name: "pixez/novelHost", binaryMessenger: eng.binaryMessenger)
                    .invokeMethod("openNovelUrl", arguments: url)
            }
            return
        }

        let eng: FlutterEngine
        if let existingEngine = engine {
            eng = existingEngine
        } else {
            let newEngine = FlutterEngine(name: "com.duke486.pixap.lazy_novel")
            newEngine.run(withEntrypoint: "novelMain")
            GeneratedPluginRegistrant.register(with: newEngine)
            bindMinimalChannels(on: newEngine)
            engine = newEngine
            eng = newEngine
        }

        let flutterVC = FlutterViewController(engine: eng, nibName: nil, bundle: nil)
        flutterVC.isViewOpaque = true
        presentedFlutterVC = flutterVC

        let nav = UINavigationController(rootViewController: flutterVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        presentedNav = nav

        presenter.present(nav, animated: true) {
            if let url = initialNovelURL {
                FlutterMethodChannel(name: "pixez/novelHost", binaryMessenger: eng.binaryMessenger)
                    .invokeMethod("openNovelUrl", arguments: url)
            }
        }
    }

    func dismissIfPresented() {
        presentedNav?.dismiss(animated: true)
        presentedNav = nil
        presentedFlutterVC = nil
    }

    private func bindMinimalChannels(on engine: FlutterEngine) {
        let messenger = engine.binaryMessenger

        let novelHost = FlutterMethodChannel(name: "pixez/novelHost", binaryMessenger: messenger)
        novelHost.setMethodCallHandler { [weak self] call, result in
            if call.method == "dismiss" {
                DispatchQueue.main.async { self?.dismissIfPresented() }
                result(nil)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }

        // Forward illustration/author/search/spotlight links tapped inside legacy Novel pages
        // straight onto our pure-Swift native presenters!
        let rootShell = FlutterMethodChannel(name: "pixez/rootShell", binaryMessenger: messenger)
        rootShell.setMethodCallHandler { call, result in
            switch call.method {
            case "openArtworkById":
                if let dict = call.arguments as? [String: Any], let id = dict["id"] as? Int, id > 0 {
                    PixAPNavigationBus.post(PixAPNavigationBus.openArtworkById, userInfo: dict)
                }
                result(nil)
            case "openUserProfile":
                if let id = call.arguments as? Int, id > 0 {
                    PixAPNavigationBus.post(PixAPNavigationBus.openUserProfile, userInfo: ["id": id])
                } else if let dict = call.arguments as? [String: Any], let id = dict["id"] as? Int, id > 0 {
                    PixAPNavigationBus.post(PixAPNavigationBus.openUserProfile, userInfo: dict)
                }
                result(nil)
            case "openSearchResult":
                if let word = call.arguments as? String, !word.isEmpty {
                    PixAPNavigationBus.post(PixAPNavigationBus.openSearchResult, userInfo: ["word": word])
                } else if let dict = call.arguments as? [String: Any], let word = dict["word"] as? String, !word.isEmpty {
                    PixAPNavigationBus.post(PixAPNavigationBus.openSearchResult, userInfo: ["word": word])
                }
                result(nil)
            case "openSpotlight":
                if let dict = call.arguments as? [String: Any],
                   JSONSerialization.isValidJSONObject(dict),
                   let data = try? JSONSerialization.data(withJSONObject: dict),
                   let item = try? JSONDecoder().decode(SpotlightItem.self, from: data) {
                    PixAPNavigationBus.post(PixAPNavigationBus.openSpotlight, userInfo: ["item": item])
                }
                result(nil)
            default:
                result(nil)
            }
        }

        let device = FlutterMethodChannel(name: "pixez/device", binaryMessenger: messenger)
        device.setMethodCallHandler { call, result in
            result(call.method == "isPhone" ? (UIDevice.current.userInterfaceIdiom == .phone) : FlutterMethodNotImplemented)
        }

        let session = FlutterMethodChannel(name: "pixez/demoSession", binaryMessenger: messenger)
        session.setMethodCallHandler { call, result in
            if call.method == "active" {
                result(UserDefaults.standard.bool(forKey: "flutter.demo_mode_enabled"))
            } else {
                result(nil)
            }
        }

        let chrome = FlutterMethodChannel(name: "pixez/contentChrome", binaryMessenger: messenger)
        chrome.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            if call.method == "clear" {
                if self.activeChromeRouteId == call.arguments as? Int {
                    self.activeChromeRouteId = nil
                    self.presentedNav?.setNavigationBarHidden(true, animated: true)
                }
            } else if call.method == "set",
                      let args = call.arguments as? [String: Any],
                      let id = args["id"] as? Int,
                      let vc = self.presentedFlutterVC {
                self.activeChromeRouteId = id
                let events = FlutterMethodChannel(name: "pixez/contentChrome/\(id)", binaryMessenger: messenger)
                let back = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"),
                    primaryAction: UIAction { _ in events.invokeMethod("back", arguments: nil) })
                vc.navigationItem.title = args["title"] as? String
                vc.navigationItem.leftBarButtonItem = back
                let actions = args["actions"] as? [[String: String]] ?? []
                vc.navigationItem.rightBarButtonItems = actions.enumerated().reversed().map { idx, spec in
                    let bar = UIBarButtonItem(image: UIImage(systemName: spec["symbol"] ?? "ellipsis"),
                        primaryAction: UIAction { _ in events.invokeMethod("action", arguments: idx) })
                    bar.accessibilityLabel = spec["label"]
                    if let alt = spec["alternate"] {
                        bar.menu = UIMenu(children: [UIAction(title: alt) { _ in
                            events.invokeMethod("alternate", arguments: idx)
                        }])
                    }
                    return bar
                }
                self.presentedNav?.setNavigationBarHidden(false, animated: true)
            }
            result(nil)
        }

        NativeDialogService.bind(messenger)
        NativeApplePlatformBridge.bind(messenger)
        DocumentPlugin.bindMessenger(messenger)
        Task { @MainActor in
            TranslationService.shared.bindBridge(messenger)
        }
    }
}
#else
import UIKit

/// Pure-Swift Mac Catalyst stub (zero Flutter dependency) prior to P5's native SwiftUI Novel reader.
@MainActor
final class LazyFlutterNovelPresenter {
    static let shared = LazyFlutterNovelPresenter()
    private init() {}

    func present(from presenter: UIViewController, initialNovelURL: String? = nil) {
        NativeHUD.showInfo("Mac 原生小说阅读器将在 P5 阶段上线")
    }

    func dismissIfPresented() {}
}
#endif
