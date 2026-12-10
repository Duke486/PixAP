import Foundation
import PixAPCore
import UIKit
import UniformTypeIdentifiers

extension UIDevice {
    /// True on both iPad and Mac Catalyst (Optimized for Mac / Scaled iPad),
    /// ensuring all wide-canvas layouts, floating rail, split sheets, and grid columns
    /// activate consistently on macOS.
    var isPadOrMac: Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return userInterfaceIdiom == .pad || userInterfaceIdiom == .mac
        #endif
    }

    var isMacCatalystApp: Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }
}

/// Platform capability flags keeping Mac Catalyst sandboxed cleanly (no iOS App Group widget probes).
enum PixAPPlatformCapabilities {
    static var supportsAppGroupWidgets: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return true
        #endif
    }

    /// Returns the shared App Group container URL on iOS/iPadOS only.
    /// Guarded with `#if !targetEnvironment(macCatalyst)` so Mac Catalyst never triggers sandbox denial logs.
    static func appGroupContainerURL(identifier: String = StorageLocations.appGroupIdentifier) -> URL? {
        #if !targetEnvironment(macCatalyst)
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
        #else
        return nil
        #endif
    }
}

extension UIButton {
    /// On Mac Catalyst ("Optimized for Mac"), `UIButton` defaults to AppKit's flat `NSButton`
    /// style, which strips `UIButton.Configuration.glass()` / `.prominentGlass()` refraction and
    /// injects a pull-down bezel on menu buttons. Opting glass buttons into `.pad` behavioral style
    /// keeps true Liquid Glass optics and circular/capsule geometry consistent across iPad & Mac.
    func applyLiquidGlassButtonStyle() {
        #if targetEnvironment(macCatalyst)
        preferredBehavioralStyle = .pad
        #endif
    }
}

/// Manages optional local Finder folder export via Security-Scoped Bookmarks on Mac Catalyst
/// (and Files folder export on iPad/iPhone if desired). When configured, `DownloadManager`
/// saves downloaded artworks directly into the chosen Finder folder preserving filename
/// templates (`{illust_id}_p{part}`, author subfolders, and `sanity/`).
@MainActor
final class MacFinderSaveManager: NSObject, UIDocumentPickerDelegate {
    static let shared = MacFinderSaveManager()

    nonisolated private static let bookmarkKey = "pixap.mac.save_folder_bookmark"
    nonisolated private static let displayNameKey = "pixap.mac.save_folder_display"

    private var pendingCompletion: ((URL?) -> Void)?
    private var hookSyncTask: Task<Void, Never>?

    private override init() {
        super.init()
    }

    var hasConfiguredFolder: Bool {
        UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil
    }

    var folderDisplayName: String? {
        guard hasConfiguredFolder else { return nil }
        return UserDefaults.standard.string(forKey: Self.displayNameKey)
    }

    func saveFolderBookmark(for url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        #if targetEnvironment(macCatalyst)
        guard accessed else {
            throw NSError(
                domain: "PixAP.FinderSave",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "无法获取所选访达目录的访问授权，请重新选择"]
            )
        }
        let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        guard accessed || FileManager.default.isWritableFile(atPath: url.path) else {
            throw NSError(
                domain: "PixAP.FinderSave",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "无法获取所选保存目录的访问授权，请重新选择"]
            )
        }
        let options: URL.BookmarkCreationOptions = []
        #endif
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(
            options: options,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        UserDefaults.standard.set(url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent, forKey: Self.displayNameKey)
        syncDownloadManagerHook()
    }

    func clearFolderBookmark() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.displayNameKey)
        syncDownloadManagerHook()
    }

    /// Synchronizes `PixAPRuntime.shared.downloads.customSaveHandler` with the active Finder bookmark
    /// using a serial task chain so rapid updates or DemoMode resets never overwrite out of order.
    func syncDownloadManagerHook() {
        let hasFolder = hasConfiguredFolder
        let runtime = PixAPRuntime.shared
        let previous = hookSyncTask
        hookSyncTask = Task {
            await previous?.value
            if hasFolder {
                await runtime.downloads.setCustomSaveHandler { data, fileName, _ in
                    try Self.writeToBookmarkedFolder(data: data, relativeFileName: fileName)
                }
            } else {
                await runtime.downloads.setCustomSaveHandler(nil)
            }
        }
    }

    nonisolated static func writeToBookmarkedFolder(data: Data, relativeFileName: String) throws {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else {
            throw NSError(domain: "PixAP.FinderSave", code: 1, userInfo: [NSLocalizedDescriptionKey: "未配置访达保存目录"])
        }
        var isStale = false
        #if targetEnvironment(macCatalyst)
        let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
        let createOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let resolveOptions: URL.BookmarkResolutionOptions = []
        let createOptions: URL.BookmarkCreationOptions = []
        #endif
        let folderURL = try URL(
            resolvingBookmarkData: bookmark,
            options: resolveOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        let granted = folderURL.startAccessingSecurityScopedResource()
        #if targetEnvironment(macCatalyst)
        guard granted else {
            throw NSError(
                domain: "PixAP.FinderSave",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "已配置的访达保存目录授权失效，请在设置中重新选择"]
            )
        }
        #else
        guard granted || FileManager.default.isWritableFile(atPath: folderURL.path) else {
            throw NSError(
                domain: "PixAP.FinderSave",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "已配置的保存目录授权失效，请在设置中重新选择"]
            )
        }
        #endif
        defer { if granted { folderURL.stopAccessingSecurityScopedResource() } }

        if isStale,
           let refreshed = try? folderURL.bookmarkData(
               options: createOptions,
               includingResourceValuesForKeys: nil,
               relativeTo: nil
           ) {
            UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
            let name = folderURL.lastPathComponent.isEmpty ? folderURL.path : folderURL.lastPathComponent
            UserDefaults.standard.set(name, forKey: displayNameKey)
        }

        let cleanedParts = relativeFileName
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        guard !cleanedParts.isEmpty else {
            throw NSError(domain: "PixAP.FinderSave", code: 2, userInfo: [NSLocalizedDescriptionKey: "无效的文件名"])
        }

        var targetURL = folderURL
        for part in cleanedParts {
            targetURL.appendPathComponent(part, isDirectory: false)
        }
        let parentDir = targetURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        try data.write(to: targetURL, options: .atomic)
    }

    func presentFolderPicker(from presenter: UIViewController, completion: @escaping (URL?) -> Void) {
        pendingCompletion?(nil)
        pendingCompletion = completion
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            let done = self.pendingCompletion
            self.pendingCompletion = nil
            guard let url = urls.first else {
                done?(nil)
                return
            }
            do {
                try self.saveFolderBookmark(for: url)
                done?(url)
            } catch {
                NativeHUD.showError(error.localizedDescription)
                done?(nil)
            }
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in
            let done = self.pendingCompletion
            self.pendingCompletion = nil
            done?(nil)
        }
    }
}
