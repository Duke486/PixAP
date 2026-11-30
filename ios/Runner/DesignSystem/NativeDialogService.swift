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
