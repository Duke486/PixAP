import Foundation
import PixAPCore
import SafariServices
import UIKit
import UniformTypeIdentifiers

/// Slim UIKit presentation helper for Settings flows that require system view controllers
/// (`UIDocumentPickerViewController`, `ThemeColorPicker`, `UIAlertController`,
/// `SFSafariViewController`, `UIActivityViewController`).
@MainActor
final class SettingsSystemPresenter: NSObject, UIDocumentPickerDelegate {
    private var pendingImportCompletion: ((Data) -> Void)?
    private var activeColorPicker: ThemeColorPicker?

    func presentColorPicker(currentARGB: Int, onSelect: @escaping (Int) -> Void) {
        guard let presenter = AppRootCoordinator.visibleViewController(),
              !(presenter is UIColorPickerViewController) else { return }
        let picker = ThemeColorPicker()
        picker.onSelectARGB = { [weak self] rgb in
            self?.activeColorPicker = nil
            if let rgb {
                onSelect(rgb)
            }
        }
        picker.delegate = picker
        picker.supportsAlpha = false
        let u = UInt32(bitPattern: Int32(truncatingIfNeeded: currentARGB))
        picker.selectedColor = UIColor(
            red: CGFloat((u >> 16) & 255) / 255,
            green: CGFloat((u >> 8) & 255) / 255,
            blue: CGFloat(u & 255) / 255,
            alpha: 1
        )
        picker.modalPresentationStyle = .pageSheet
        picker.presentationController?.delegate = picker
        activeColorPicker = picker
        presenter.present(picker, animated: true)
    }

    func presentMacSaveFolderOptions(
        isEnglish _: Bool,
        cancelTitle: String,
        onUpdate: @escaping () -> Void
    ) {
        presentMacSaveFolderOptions(
            language: PixAPRuntime.shared.settings.language,
            cancelTitle: cancelTitle,
            onUpdate: onUpdate
        )
    }

    func presentMacSaveFolderOptions(
        language: AppLanguage,
        cancelTitle: String,
        onUpdate: @escaping () -> Void
    ) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        #if targetEnvironment(macCatalyst)
        let sheetStyle: UIAlertController.Style = .alert
        #else
        let sheetStyle: UIAlertController.Style = .actionSheet
        #endif
        let sheet = UIAlertController(
            title: PixAPL10n.text("save_destination", language: language),
            message: MacFinderSaveManager.shared.folderDisplayName.map {
                PixAPL10n.format("current_finder_folder_format", language: language, $0)
            } ?? PixAPL10n.text("currently_saving_to_photos", language: language),
            preferredStyle: sheetStyle
        )
        sheet.addAction(UIAlertAction(title: PixAPL10n.text("choose_finder_folder", language: language), style: .default) { _ in
            guard let host = AppRootCoordinator.visibleViewController() else { return }
            MacFinderSaveManager.shared.presentFolderPicker(from: host) { url in
                if let url {
                    NativeHUD.showSuccess(
                        PixAPL10n.format("saving_to_folder_format", language: language, url.lastPathComponent)
                    )
                }
                onUpdate()
            }
        })
        if MacFinderSaveManager.shared.hasConfiguredFolder {
            #if targetEnvironment(macCatalyst)
            sheet.addAction(
                UIAlertAction(
                    title: PixAPL10n.text("mac_open_save_folder", language: language, fallback: "在访达中打开"),
                    style: .default
                ) { _ in
                    MacFinderSaveManager.shared.openBookmarkedFolderInFinder()
                }
            )
            #endif
            sheet.addAction(UIAlertAction(title: PixAPL10n.text("use_photos_library", language: language), style: .destructive) { _ in
                MacFinderSaveManager.shared.clearFolderBookmark()
                NativeHUD.showSuccess(PixAPL10n.text("restored_photos_library", language: language))
                onUpdate()
            })
        }
        sheet.addAction(UIAlertAction(title: cancelTitle, style: .cancel))
        anchorPopover(of: sheet, to: presenter)
        presenter.present(sheet, animated: true)
    }

    func presentAIShowSettingsSheet(
        title: String,
        showTitle: String,
        partiallyHiddenTitle: String,
        cancelTitle: String,
        errorTitle: String
    ) {
        Task {
            do {
                let current = try await PixAPRuntime.shared.api.getUserAIShowSettings()
                guard let presenter = AppRootCoordinator.visibleViewController() else { return }
                #if targetEnvironment(macCatalyst)
                let sheetStyle: UIAlertController.Style = .alert
                #else
                let sheetStyle: UIAlertController.Style = .actionSheet
                #endif
                let sheet = UIAlertController(title: title, message: nil, preferredStyle: sheetStyle)
                let showOption = (current ? "✓ " : "") + showTitle
                let hideOption = (!current ? "✓ " : "") + partiallyHiddenTitle
                sheet.addAction(UIAlertAction(title: showOption, style: .default) { _ in
                    Task {
                        do {
                            try await PixAPRuntime.shared.api.postUserAIShowSettings(showAI: true)
                            await MainActor.run { NativeHUD.showSuccess(showTitle) }
                        } catch {
                            await MainActor.run { NativeHUD.showError(errorTitle) }
                        }
                    }
                })
                sheet.addAction(UIAlertAction(title: hideOption, style: .default) { _ in
                    Task {
                        do {
                            try await PixAPRuntime.shared.api.postUserAIShowSettings(showAI: false)
                            await MainActor.run { NativeHUD.showSuccess(partiallyHiddenTitle) }
                        } catch {
                            await MainActor.run { NativeHUD.showError(errorTitle) }
                        }
                    }
                })
                sheet.addAction(UIAlertAction(title: cancelTitle, style: .cancel))
                self.anchorPopover(of: sheet, to: presenter)
                presenter.present(sheet, animated: true)
            } catch {
                NativeHUD.showError(errorTitle)
            }
        }
    }

    func presentRestrictedModeSettingsSheet(
        title: String,
        enabledTitle: String,
        disabledTitle: String,
        cancelTitle: String,
        errorTitle: String
    ) {
        Task {
            do {
                let current = try await PixAPRuntime.shared.api.getUserRestrictedModeSettings()
                guard let presenter = AppRootCoordinator.visibleViewController() else { return }
                #if targetEnvironment(macCatalyst)
                let sheetStyle: UIAlertController.Style = .alert
                #else
                let sheetStyle: UIAlertController.Style = .actionSheet
                #endif
                let sheet = UIAlertController(title: title, message: nil, preferredStyle: sheetStyle)
                let onOption = (current ? "✓ " : "") + enabledTitle
                let offOption = (!current ? "✓ " : "") + disabledTitle
                sheet.addAction(UIAlertAction(title: onOption, style: .default) { _ in
                    Task {
                        do {
                            try await PixAPRuntime.shared.api.postUserRestrictedModeSettings(enabled: true)
                            await MainActor.run { NativeHUD.showSuccess(enabledTitle) }
                        } catch {
                            await MainActor.run { NativeHUD.showError(errorTitle) }
                        }
                    }
                })
                sheet.addAction(UIAlertAction(title: offOption, style: .default) { _ in
                    Task {
                        do {
                            try await PixAPRuntime.shared.api.postUserRestrictedModeSettings(enabled: false)
                            await MainActor.run { NativeHUD.showSuccess(disabledTitle) }
                        } catch {
                            await MainActor.run { NativeHUD.showError(errorTitle) }
                        }
                    }
                })
                sheet.addAction(UIAlertAction(title: cancelTitle, style: .cancel))
                self.anchorPopover(of: sheet, to: presenter)
                presenter.present(sheet, animated: true)
            } catch {
                NativeHUD.showError(errorTitle)
            }
        }
    }

    func confirmDestructive(
        title: String,
        message: String?,
        actionTitle: String,
        cancelTitle: String,
        onConfirm: @escaping () -> Void
    ) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel))
        alert.addAction(UIAlertAction(title: actionTitle, style: .destructive) { _ in onConfirm() })
        presenter.present(alert, animated: true)
    }

    func presentAlert(title: String, message: String, okTitle: String) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: okTitle, style: .default))
        presenter.present(alert, animated: true)
    }

    private static let allowedExternalNonHTTPSchemes: Set<String> = [
        "sidestore",
        "altstore",
        "feather",
    ]

    func openExternalURL(_ urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased() else { return }
        if scheme == "http" || scheme == "https" {
            guard let host = url.host, !host.isEmpty else { return }
            PixAPPlatformCapabilities.openWebURL(url, from: AppRootCoordinator.visibleViewController())
            return
        }
        // 用户决策：非 HTTP/HTTPS 外链仅白名单放行自签工具协议（sidestore / altstore / feather），拦截未知危险 Scheme。
        guard Self.allowedExternalNonHTTPSchemes.contains(scheme) else { return }
        UIApplication.shared.open(url)
    }

    func shareActivityItems(_ items: [Any], onComplete: (() -> Void)? = nil) {
        guard let presenter = AppRootCoordinator.visibleViewController() else {
            onComplete?()
            return
        }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let onComplete {
            vc.completionWithItemsHandler = { _, _, _, _ in
                onComplete()
            }
        }
        anchorPopover(of: vc, to: presenter)
        presenter.present(vc, animated: true)
    }

    func shareExportedData(_ data: Data, fileName: String) {
        let safeName = URL(fileURLWithPath: fileName).lastPathComponent
        let resolvedName = safeName.isEmpty ? "pixap_export.json" : safeName
        let exportDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_export_\(UUID().uuidString)", isDirectory: true)
        let fileURL = exportDir.appendingPathComponent(resolvedName, isDirectory: false)
        Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
                try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
                await MainActor.run {
                    #if targetEnvironment(macCatalyst)
                    let cleanup: () -> Void = {
                        Task.detached(priority: .utility) {
                            try? FileManager.default.removeItem(at: fileURL)
                            try? FileManager.default.removeItem(at: exportDir)
                        }
                    }
                    guard let presenter = AppRootCoordinator.visibleViewController() else {
                        cleanup()
                        return
                    }
                    MacFileExportCoordinator.shared.exportFile(at: fileURL, from: presenter, onComplete: cleanup)
                    #else
                    self.shareActivityItems([fileURL]) {
                        Task.detached(priority: .utility) {
                            try? FileManager.default.removeItem(at: fileURL)
                            try? FileManager.default.removeItem(at: exportDir)
                        }
                    }
                    #endif
                }
            } catch {
                try? FileManager.default.removeItem(at: fileURL)
                try? FileManager.default.removeItem(at: exportDir)
                await MainActor.run {
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        }
    }

    func pickJSONFile(completion: @escaping (Data) -> Void) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        pendingImportCompletion = completion
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .plainText, .data], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
    }

    // MARK: - UIDocumentPickerDelegate

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else {
            Task { @MainActor [weak self] in
                self?.pendingImportCompletion = nil
            }
            return
        }
        Task { @MainActor [weak self] in
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer {
                        if scoped {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    return try Data(contentsOf: url)
                }.value
                guard let self else { return }
                let cb = self.pendingImportCompletion
                self.pendingImportCompletion = nil
                cb?(data)
            } catch {
                guard let self else { return }
                self.pendingImportCompletion = nil
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in
            self.pendingImportCompletion = nil
        }
    }

    private func anchorPopover(of controller: UIViewController, to presenter: UIViewController) {
        if let pop = controller.popoverPresentationController {
            pop.sourceView = presenter.view
            pop.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
        }
    }
}
