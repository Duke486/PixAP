import Flutter
import UIKit

enum NativeDialogService {
    static func bind(_ messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "pixez/feedback", binaryMessenger: messenger)
        channel.setMethodCallHandler { call, result in
            guard let presenter = AppRootCoordinator.visibleViewController(),
                  let window = presenter.viewIfLoaded?.window else {
                result(FlutterError(code: "presentation_unavailable", message: nil, details: nil))
                return
            }
            let args = call.arguments as? [String: Any] ?? [:]
            switch call.method {
            case "hud":
                NativeHUD.show(args["text"] as? String ?? "", kind: args["kind"] as? String ?? "info",
                               actions: args["actions"] as? [String] ?? [], in: window) { result($0) }
            case "loading":
                NativeHUD.setLoading(call.arguments as? Bool == true, in: window)
                result(nil)
            case "prompt":
                guard presenter.presentedViewController == nil else {
                    result(nil)
                    return
                }
                let alert = UIAlertController(title: args["title"] as? String, message: args["message"] as? String, preferredStyle: .alert)
                alert.addTextField { $0.placeholder = args["hint"] as? String }
                let cancelTitle = (args["cancel"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Cancel"
                let actionTitle = (args["action"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "OK"
                alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel) { _ in result(nil) })
                alert.addAction(UIAlertAction(title: actionTitle, style: .default) { [weak alert] _ in result(alert?.textFields?.first?.text) })
                presenter.present(alert, animated: true)
            case "confirm":
                guard presenter.presentedViewController == nil else {
                    result(false)
                    return
                }
                let alert = UIAlertController(title: args["title"] as? String, message: args["message"] as? String,
                                              preferredStyle: .alert)
                let cancelTitle = (args["cancel"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Cancel"
                let actionTitle = (args["action"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "OK"
                alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel) { _ in result(false) })
                alert.addAction(UIAlertAction(title: actionTitle,
                    style: args["destructive"] as? Bool == true ? .destructive : .default) { _ in result(true) })
                presenter.present(alert, animated: true)
            case "menu":
                guard presenter.presentedViewController == nil,
                      let labels = args["labels"] as? [String], !labels.isEmpty else {
                    result(nil)
                    return
                }
                let danger = args["destructiveFrom"] as? Int ?? Int.max
                let selectedIndex = args["index"] as? Int
                let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
                for (index, title) in labels.enumerated() {
                    let displayTitle = index == selectedIndex ? "✓ \(title)" : title
                    let style: UIAlertAction.Style = index >= danger ? .destructive : .default
                    sheet.addAction(UIAlertAction(title: displayTitle, style: style) { _ in result(index) })
                }
                let cancelTitle = (args["cancel"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Cancel"
                sheet.addAction(UIAlertAction(title: cancelTitle, style: .cancel) { _ in result(nil) })
                if let popover = sheet.popoverPresentationController {
                    popover.sourceView = presenter.view
                    if let x = args["x"] as? Double, let y = args["y"] as? Double,
                       let shell = window.rootViewController as? PhoneTabShellController {
                        let anchor = shell.flutter.view.convert(CGPoint(x: x, y: y), to: presenter.view)
                        popover.sourceRect = CGRect(x: anchor.x, y: anchor.y, width: 1, height: 1)
                    } else {
                        popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
                    }
                }
                presenter.present(sheet, animated: true)
            case "choose":
                guard presenter.presentedViewController == nil else {
                    result(nil)
                    return
                }
                let labels = args["labels"] as? [String] ?? []
                let sheet = NativeChoiceController(labels: labels, result: result)
                sheet.title = args["title"] as? String
                let navigation = UINavigationController(rootViewController: sheet)
                navigation.modalPresentationStyle = .pageSheet
                if labels.count <= 4 {
                    let compactHeight = CGFloat(max(1, labels.count)) * 52 + 120
                    navigation.sheetPresentationController?.detents = [
                        .custom(identifier: .init("compact")) { context in
                            min(compactHeight, context.maximumDetentValue * 0.6)
                        }
                    ]
                } else {
                    navigation.sheetPresentationController?.detents = [.medium(), .large()]
                }
                navigation.sheetPresentationController?.prefersGrabberVisible = true
                navigation.presentationController?.delegate = sheet
                presenter.present(navigation, animated: true)
            default: result(FlutterMethodNotImplemented)
            }
        }
    }
}

private final class NativeChoiceController: UITableViewController, UIAdaptivePresentationControllerDelegate {
    let labels: [String]
    var result: FlutterResult?
    init(labels: [String], result: @escaping FlutterResult) {
        self.labels = labels
        self.result = result
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("Use init(labels:result:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel,
            primaryAction: UIAction { [weak self] _ in self?.finish(nil) })
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { labels.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "choice") ?? UITableViewCell(style: .default, reuseIdentifier: "choice")
        var content = cell.defaultContentConfiguration()
        content.text = labels[indexPath.row]
        cell.contentConfiguration = content
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) { finish(indexPath.row) }
    private func finish(_ index: Int?) {
        let callback = result
        result = nil
        dismiss(animated: true) { callback?(index) }
    }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        result?(nil)
        result = nil
    }
}
