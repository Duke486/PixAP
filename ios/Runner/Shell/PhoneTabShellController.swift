import Flutter
import UIKit

/// Each tab owns its navigation controller. The selected tab hosts the same
/// Flutter controller, including the engine, raster surface and Dart state.
class PhoneTabShellController: UITabBarController, UITabBarControllerDelegate {
    let flutter: FlutterViewController
    let channel: FlutterMethodChannel
    private var destinations: [UITab] = []
    private var hosts: [FlutterContentViewController] = []
    private var routeID: Int?
    private weak var activeChromeNav: UINavigationController?
    #if targetEnvironment(simulator)
    private var reportedStartup = false
    #endif
    private var chromeVisible = false
    private var restoreSidebar = false

    init(flutter: FlutterViewController) {
        self.flutter = flutter
        channel = FlutterMethodChannel(name: "pixez/rootShell", binaryMessenger: flutter.binaryMessenger)
        super.init(nibName: nil, bundle: nil)
        delegate = self
        mode = .tabBar
        tabBarMinimizeBehavior = .automatic
        let symbols = ["house", "chart.bar", "heart", "magnifyingglass", "ellipsis"]
        for (index, symbol) in symbols.enumerated() {
            let host = FlutterContentViewController()
            hosts.append(host)
            let nav = UINavigationController(rootViewController: host)
            nav.setNavigationBarHidden(true, animated: false)
            let provider: (UITab) -> UIViewController = { _ in nav }
            let tab: UITab
            if index == 3 {
                let search = UISearchTab(viewControllerProvider: provider)
                search.automaticallyActivatesSearch = false
                tab = search
            } else {
                tab = UITab(title: "", image: UIImage(systemName: symbol), identifier: symbol,
                            viewControllerProvider: provider)
            }
            destinations.append(tab)
        }
        tabs = [0, 1, 2, 4, 3].map { destinations[$0] }
        prominentTabIdentifier = destinations[3].identifier
        selectedTab = destinations[0]
        setTabBarHidden(true, animated: false)
        let toolbar = FlutterMethodChannel(name: "pixez/contentChrome", binaryMessenger: flutter.binaryMessenger)
        toolbar.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            if call.method == "clear" {
                if self.routeID == call.arguments as? Int {
                    self.routeID = nil
                    let nav = self.activeChromeNav ?? (self.selectedViewController as? UINavigationController)
                    self.activeChromeNav = nil
                    nav?.setNavigationBarHidden(true, animated: true)
                }
            } else if call.method == "set", let args = call.arguments as? [String: Any],
                      let id = args["id"] as? Int,
                      let nav = self.selectedViewController as? UINavigationController,
                      let host = nav.topViewController as? FlutterContentViewController {
                if let previousNav = self.activeChromeNav, previousNav !== nav {
                    previousNav.setNavigationBarHidden(true, animated: false)
                }
                self.routeID = id
                self.activeChromeNav = nav
                let events = FlutterMethodChannel(name: "pixez/contentChrome/\(id)", binaryMessenger: self.flutter.binaryMessenger)
                let back = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"),
                    primaryAction: UIAction { _ in events.invokeMethod("back", arguments: nil) })
                back.accessibilityLabel = args["back"] as? String
                let item = host.navigationItem
                item.title = args["title"] as? String
                item.leftBarButtonItem = back
                let actions = args["actions"] as? [[String: String]] ?? []
                item.rightBarButtonItems = actions.enumerated().reversed().map { index, spec in
                    let bar = UIBarButtonItem(image: UIImage(systemName: spec["symbol"] ?? "ellipsis"),
                        primaryAction: UIAction { _ in events.invokeMethod("action", arguments: index) })
                    bar.accessibilityLabel = spec["label"]
                    if let alternate = spec["alternate"] {
                        bar.menu = UIMenu(children: [UIAction(title: alternate) { _ in
                            events.invokeMethod("alternate", arguments: index)
                        }])
                    }
                    return bar
                }
                nav.setNavigationBarHidden(false, animated: true)
            } else { result(FlutterMethodNotImplemented); return }
            result(nil)
        }
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            switch call.method {
            case "configure":
                guard let args = call.arguments as? [String: Any],
                      let titles = args["labels"] as? [String], titles.count == self.destinations.count,
                      let index = args["index"] as? Int, self.hosts.indices.contains(index)
                else { result(FlutterError(code: "invalid_shell_state", message: nil, details: nil)); return }
                for (tab, title) in zip(self.destinations, titles) where tab.title != title { tab.title = title }
                if let tint = args["tint"] as? NSNumber {
                    let rgb = tint.uint32Value
                    self.view.tintColor = UIColor(red: CGFloat(rgb >> 16 & 255) / 255,
                        green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
                }
                let appearance: UIUserInterfaceStyle
                switch args["appearance"] as? String {
                case "dark": appearance = .dark
                case "light": appearance = .light
                default: appearance = .unspecified
                }
                self.view.window?.overrideUserInterfaceStyle = appearance
                self.select(index)
                self.setChromeVisible(args["visible"] as? Bool == true)
                self.updateAccount(args)
                #if targetEnvironment(simulator)
                if !self.reportedStartup, self.chromeVisible, self.view.window?.rootViewController === self,
                   self.flutter.parent === self.hosts[index] {
                    self.reportedStartup = true
                    NSLog("PixAP shell ready: %@, %ld destinations", String(describing: type(of: self)), self.tabs.count)
                }
                #endif
                result(nil)
            case "visibility":
                self.setChromeVisible(call.arguments as? Bool == true)
                result(nil)
            case "scroll":
                result(nil)
            default: result(FlutterMethodNotImplemented)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(flutter:)") }

    func mountContent() { hosts[0].attach(flutter) }

    func updateAccount(_ args: [String: Any]) {}

    private func setChromeVisible(_ visible: Bool) {
        guard visible != chromeVisible else { return }
        chromeVisible = visible
        if mode == .tabSidebar {
            if !visible { restoreSidebar = !sidebar.isHidden; sidebar.isHidden = true }
            else if restoreSidebar { sidebar.isHidden = false }
        }
        setTabBarHidden(!visible, animated: view.window != nil)
    }

    private func select(_ index: Int) {
        let tab = destinations[index]
        if selectedTab !== tab { selectedTab = tab }
        hosts[index].attach(flutter)
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        guard let index = destinations.firstIndex(of: tab) else { return false }
        UISelectionFeedbackGenerator().selectionChanged()
        if selectedTab === tab {
            hosts[index].attach(flutter)
            channel.invokeMethod("select", arguments: index)
        }
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        guard let index = destinations.firstIndex(of: selectedTab) else { return }
        hosts[index].attach(flutter)
        channel.invokeMethod("select", arguments: index)
    }
}

final class FlutterContentViewController: UIViewController {
    override func loadView() {
        view = UIView()
        view.backgroundColor = .systemBackground
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let child = children.first, child.view.superview === view {
            child.view.frame = view.bounds
        }
    }

    func attach(_ content: FlutterViewController) {
        loadViewIfNeeded()
        if content.parent === self {
            if content.view.superview !== view {
                view.addSubview(content.view)
            }
            content.view.frame = view.bounds
            return
        }
        if content.parent != nil {
            content.willMove(toParent: nil)
            content.view.removeFromSuperview()
            content.removeFromParent()
        }
        addChild(content)
        content.view.translatesAutoresizingMaskIntoConstraints = true
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.view.frame = view.bounds
        view.addSubview(content.view)
        content.didMove(toParent: self)
    }

    override var childForStatusBarHidden: UIViewController? { children.first }
    override var childForStatusBarStyle: UIViewController? { children.first }
}
