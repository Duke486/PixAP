import Flutter
import UIKit

// Flutter owns the pages. UIKit owns the bar, including the separate search tab.
@available(iOS 26, *)
final class SystemPhoneTabs: NSObject, FlutterPlatformView, UITabBarControllerDelegate {
    private let controller = UITabBarController()
    private let container: TabControllerContainer
    private let channel: FlutterMethodChannel
    private let symbols = ["house", "chart.bar", "heart", "magnifyingglass", "ellipsis"]
    private var destinations: [UITab] = []

    init(_ frame: CGRect, _ id: Int64, _ args: [String: Any], _ messenger: FlutterBinaryMessenger) {
        container = TabControllerContainer(frame: frame, controller: controller)
        channel = FlutterMethodChannel(name: "pixez/glassRail/\(id)", binaryMessenger: messenger)
        super.init()
        controller.mode = .tabBar
        controller.tabBarMinimizeBehavior = .never
        controller.delegate = self
        controller.view.backgroundColor = .clear
        update(args)
        channel.setMethodCallHandler { [weak self] call, result in
            if call.method == "update", let args = call.arguments as? [String: Any] {
                self?.update(args)
            } else if call.method == "page", let page = call.arguments as? NSNumber {
                self?.select(Int(page.doubleValue.rounded()))
            } else {
                result(FlutterMethodNotImplemented)
                return
            }
            result(nil)
        }
    }

    private func update(_ args: [String: Any]) {
        guard let labels = args["labels"] as? [String], labels.count == symbols.count else { return }
        controller.view.tintColor = navigationTint(args)
        if destinations.isEmpty {
            let page: (UITab) -> UIViewController = { _ in
                let child = UIViewController()
                child.view.backgroundColor = .clear
                return child
            }
            destinations = labels.enumerated().map { index, title in
                if index == 3 {
                    let search = UISearchTab(viewControllerProvider: page)
                    // Flutter handles text entry when the search destination opens.
                    search.automaticallyActivatesSearch = true
                    search.title = title
                    return search
                }
                return UITab(title: title, image: UIImage(systemName: symbols[index]),
                             identifier: symbols[index], viewControllerProvider: page)
            }
            controller.tabs = [0, 1, 2, 4, 3].map { destinations[$0] }
            if #available(iOS 27, *) { controller.prominentTabIdentifier = destinations[3].identifier }
        } else {
            for (tab, title) in zip(destinations, labels) where tab.title != title { tab.title = title }
        }
        if let index = args["index"] as? Int { select(index) }
    }

    private func select(_ index: Int) {
        guard destinations.indices.contains(index), controller.selectedTab !== destinations[index] else { return }
        controller.selectedTab = destinations[index]
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        if let index = destinations.firstIndex(where: { $0 === tab }) {
            channel.invokeMethod("select", arguments: index)
        }
        return true
    }

    deinit { channel.setMethodCallHandler(nil) }
    func view() -> UIView { container }
}

private final class TabControllerContainer: UIView {
    private let controller: UIViewController
    init(frame: CGRect, controller: UIViewController) {
        self.controller = controller
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        var responder: UIResponder? = window == nil ? nil : superview
        while responder != nil && !(responder is UIViewController) { responder = responder?.next }
        let parent = responder as? UIViewController
        guard controller.parent !== parent else { return }
        if controller.parent != nil {
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
        if let parent {
            parent.addChild(controller)
            controller.view.frame = bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(controller.view)
            controller.didMove(toParent: parent)
        }
    }
}
