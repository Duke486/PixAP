import Flutter
import SafariServices
import UIKit
import UniformTypeIdentifiers

/// Pure Apple-native platform services replacing cross-platform Flutter plugins
/// (`url_launcher`, `share_plus`, `file_picker`, `image_picker`, `permission_handler`).
@MainActor
final class NativeApplePlatformBridge: NSObject, UIDocumentPickerDelegate {
    private static let shared = NativeApplePlatformBridge()
    private var pendingPickResult: FlutterResult?

    nonisolated static func bind(_ messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "pixez/applePlatform", binaryMessenger: messenger)
        channel.setMethodCallHandler { call, result in
            Task { @MainActor in
                Self.shared.handle(call, result: result)
            }
        }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "openUrl":
            guard let args = call.arguments as? [String: Any],
                  let raw = args["url"] as? String,
                  let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                result(false)
                return
            }
            let inApp = (args["inApp"] as? Bool) ?? false
            let scheme = url.scheme?.lowercased() ?? ""
            if inApp, (scheme == "http" || scheme == "https"),
               let presenter = topPresenter() {
                let safari = SFSafariViewController(url: url)
                safari.modalPresentationStyle = .pageSheet
                presenter.present(safari, animated: true) {
                    result(true)
                }
                return
            }
            UIApplication.shared.open(url, options: [:]) { success in
                result(success)
            }

        case "share":
            guard let args = call.arguments as? [String: Any],
                  let presenter = topPresenter() else {
                result(false)
                return
            }
            var items: [Any] = []
            if let filePath = args["filePath"] as? String, !filePath.isEmpty {
                items.append(URL(fileURLWithPath: filePath))
            }
            if let text = args["text"] as? String, !text.isEmpty {
                items.append(text)
            }
            guard !items.isEmpty else {
                result(false)
                return
            }
            let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if let subject = args["subject"] as? String, !subject.isEmpty {
                activity.setValue(subject, forKey: "subject")
            }
            if let popover = activity.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(
                    x: presenter.view.bounds.midX,
                    y: presenter.view.bounds.midY,
                    width: 1,
                    height: 1
                )
                popover.permittedArrowDirections = []
            }
            presenter.present(activity, animated: true) {
                result(true)
            }

        case "pickFile":
            guard let presenter = topPresenter() else {
                result(nil)
                return
            }
            pendingPickResult?(nil)
            pendingPickResult = result

            let args = call.arguments as? [String: Any]
            let exts = args?["extensions"] as? [String]
            var contentTypes: [UTType] = []
            if let exts, !exts.isEmpty {
                contentTypes = exts.compactMap { UTType(filenameExtension: $0) }
            }
            if contentTypes.isEmpty {
                contentTypes = [.item, .data, .json, .plainText]
            }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
            picker.delegate = self
            picker.allowsMultipleSelection = false
            presenter.present(picker, animated: true)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func topPresenter() -> UIViewController? {
        guard var current = AppRootCoordinator.visibleViewController() else {
            return nil
        }
        while let presented = current.presentedViewController, !presented.isBeingDismissed {
            current = presented
        }
        return current
    }

    // MARK: - UIDocumentPickerDelegate

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            let finish = self.pendingPickResult
            self.pendingPickResult = nil
            guard let url = urls.first else {
                finish?(nil)
                return
            }
            let granted = url.startAccessingSecurityScopedResource()
            defer {
                if granted { url.stopAccessingSecurityScopedResource() }
            }
            if let data = try? Data(contentsOf: url) {
                finish?(FlutterStandardTypedData(bytes: data))
            } else {
                finish?(nil)
            }
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in
            let finish = self.pendingPickResult
            self.pendingPickResult = nil
            finish?(nil)
        }
    }
}
