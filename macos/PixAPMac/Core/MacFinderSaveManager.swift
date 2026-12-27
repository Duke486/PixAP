import AppKit
import Foundation
import PixAPCore

/// Manages persistent Security-Scoped Bookmarks for the user-selected macOS download directory
/// and handles safe Finder export & file reveal operations.
@MainActor
final class MacFinderSaveManager: ObservableObject {
    static let shared = MacFinderSaveManager()

    private static let bookmarkKey = "pixap.macos_download_folder_bookmark"

    @Published private(set) var selectedFolderDisplayName: String = ""

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refreshDisplayName()
    }

    var defaultDownloadDirectoryURL: URL {
        if let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            return downloads
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("Downloads", isDirectory: true)
    }

    @discardableResult
    func chooseDownloadFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = PixAPL10n.text(
            "mac_choose_folder_prompt",
            language: PixAPRuntime.shared.settings.language,
            fallback: "选择"
        )
        panel.message = PixAPL10n.text(
            "mac_choose_download_folder_message",
            language: PixAPRuntime.shared.settings.language,
            fallback: "选择用于保存作品的文件夹"
        )
        if let current = resolveDownloadDirectoryURL(refreshStaleBookmark: false)?.url {
            panel.directoryURL = current
        } else {
            panel.directoryURL = defaultDownloadDirectoryURL
        }

        guard panel.runModal() == .OK, let chosenURL = panel.url else {
            return nil
        }
        persistBookmark(for: chosenURL)
        refreshDisplayName()
        return chosenURL
    }

    func revealDownloadFolder() {
        do {
            try withDownloadDirectoryAccess { dirURL in
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                NSWorkspace.shared.open(dirURL)
            }
        } catch {
            NSWorkspace.shared.open(defaultDownloadDirectoryURL)
        }
    }

    func revealFile(at url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Executes `body` with balanced `startAccessingSecurityScopedResource` /
    /// `stopAccessingSecurityScopedResource` around the resolved download directory.
    /// If sandbox permissions deny writing, prompts the user to authorize a folder and retries once.
    func withDownloadDirectoryAccess<T>(_ body: (URL) throws -> T) throws -> T {
        do {
            return try performDownloadDirectoryAccess(body)
        } catch {
            guard Self.isPermissionError(error), chooseDownloadFolder() != nil else {
                throw error
            }
            return try performDownloadDirectoryAccess(body)
        }
    }

    private func performDownloadDirectoryAccess<T>(_ body: (URL) throws -> T) throws -> T {
        if let resolved = resolveDownloadDirectoryURL(refreshStaleBookmark: true) {
            let didStart = resolved.isSecurityScoped ? resolved.url.startAccessingSecurityScopedResource() : false
            defer {
                if didStart {
                    resolved.url.stopAccessingSecurityScopedResource()
                }
            }
            return try body(resolved.url)
        }
        let fallback = defaultDownloadDirectoryURL
        try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return try body(fallback)
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            if nsError.code == NSFileWriteNoPermissionError
                || nsError.code == NSFileReadNoPermissionError
                || nsError.code == NSFileWriteVolumeReadOnlyError {
                return true
            }
        }
        if nsError.domain == NSPOSIXErrorDomain {
            if nsError.code == Int(EACCES) || nsError.code == Int(EPERM) {
                return true
            }
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }

    nonisolated static func sanitizedRelativeSegments(from relativeFileName: String) -> [String] {
        relativeFileName
            .split(separator: "/")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    nonisolated static func resolvedFileURL(in rootURL: URL, relativeFileName: String) -> URL? {
        let segments = sanitizedRelativeSegments(from: relativeFileName)
        guard !segments.isEmpty else { return nil }
        return segments.reduce(rootURL) { $0.appendingPathComponent($1, isDirectory: false) }
    }

    /// Safely writes downloaded artwork bytes into the active Finder download directory,
    /// preserving sanitized nested subfolder segments (e.g. `sanity/` or `artist_id/`).
    @discardableResult
    func saveImageData(_ data: Data, relativeFileName: String, sanityLevel: Int) throws -> URL {
        try withDownloadDirectoryAccess { rootURL in
            let fm = FileManager.default
            let destination = Self.resolvedFileURL(in: rootURL, relativeFileName: relativeFileName)
                ?? rootURL.appendingPathComponent("pixap_\(Int(Date().timeIntervalSince1970)).jpg", isDirectory: false)

            let parentDir = destination.deletingLastPathComponent()
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

            let finalURL = uniqueDestinationURL(for: destination)
            try data.write(to: finalURL, options: [.atomic])
            return finalURL
        }
    }

    // MARK: - Private Helpers

    private func persistBookmark(for url: URL) {
        do {
            let data = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            defaults.set(data, forKey: Self.bookmarkKey)
        } catch {
            // Non-sandboxed local development builds may reject `.withSecurityScope`; fall back cleanly.
            if let fallbackData = try? url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            ) {
                defaults.set(fallbackData, forKey: Self.bookmarkKey)
            }
        }
    }

    private func resolveDownloadDirectoryURL(refreshStaleBookmark: Bool) -> (url: URL, isSecurityScoped: Bool)? {
        guard let data = defaults.data(forKey: Self.bookmarkKey) else {
            return nil
        }
        var isStale = false
        if let scopedURL = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            if isStale && refreshStaleBookmark {
                let started = scopedURL.startAccessingSecurityScopedResource()
                persistBookmark(for: scopedURL)
                if started { scopedURL.stopAccessingSecurityScopedResource() }
            }
            return (scopedURL, true)
        }
        if let plainURL = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            if isStale && refreshStaleBookmark {
                persistBookmark(for: plainURL)
            }
            return (plainURL, false)
        }
        return nil
    }

    private func refreshDisplayName() {
        let dirURL = resolveDownloadDirectoryURL(refreshStaleBookmark: false)?.url ?? defaultDownloadDirectoryURL
        selectedFolderDisplayName = dirURL.lastPathComponent.isEmpty ? dirURL.path : dirURL.lastPathComponent
    }

    private func uniqueDestinationURL(for proposed: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: proposed.path) else {
            return proposed
        }
        let dir = proposed.deletingLastPathComponent()
        let ext = proposed.pathExtension
        let stem = proposed.deletingPathExtension().lastPathComponent
        for index in 1...999 {
            let candidateName = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            let candidate = dir.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return proposed
    }
}
