#if targetEnvironment(macCatalyst)
import Darwin
#endif
import Foundation
import PixAPCore
import SafariServices
import UIKit
import UniformTypeIdentifiers

extension UIDevice {
    /// Minimum short-side dimension (in points) that identifies an unfolded foldable
    /// inner display (e.g. iPhone Duo inner screen 669×951pt). Ordinary candybar iPhones
    /// (up to 440pt short side) and folded outer screens (466×678pt) stay well below this.
    static let unfoldedInnerScreenShortSideThreshold: CGFloat = 550

    /// True only on physical iPad or Mac Catalyst (independent of current window geometry).
    var isNativePadOrMac: Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return userInterfaceIdiom == .pad || userInterfaceIdiom == .mac
        #endif
    }

    /// Active foreground main application window scene (excludes external displays / CarPlay).
    @MainActor
    private static func activeApplicationWindowScene() -> UIWindowScene? {
        let appScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        return appScenes.first(where: { $0.activationState == .foregroundActive }) ?? appScenes.first
    }

    /// True when the given canvas size belongs to a full-screen (non-split, non-windowed)
    /// unfolded foldable inner display (e.g. iPhone Duo inner screen 669×951pt / 951×669pt).
    @MainActor
    private static func matchesFullScreenUnfoldedInnerDisplay(
        canvasSize: CGSize?,
        in scene: UIWindowScene?
    ) -> Bool {
        guard let scene else { return false }
        let screenSize = scene.screen.bounds.size
        guard screenSize.width > 1, screenSize.height > 1 else { return false }
        let screenMin = min(screenSize.width, screenSize.height)
        let screenMax = max(screenSize.width, screenSize.height)
        guard screenMin >= unfoldedInnerScreenShortSideThreshold else { return false }

        let resolvedCanvas: CGSize
        if let canvasSize, canvasSize.width > 1, canvasSize.height > 1 {
            resolvedCanvas = canvasSize
        } else if let keyBounds = scene.windows.first(where: {
            $0.windowLevel == .normal && $0.isKeyWindow && $0.bounds.width > 1 && $0.bounds.height > 1
        })?.bounds {
            resolvedCanvas = keyBounds.size
        } else if let normalBounds = scene.windows.first(where: {
            $0.windowLevel == .normal && $0.bounds.width > 1 && $0.bounds.height > 1
        })?.bounds {
            resolvedCanvas = normalBounds.size
        } else if scene.effectiveGeometry.coordinateSpace.bounds.width > 1,
                  scene.effectiveGeometry.coordinateSpace.bounds.height > 1 {
            resolvedCanvas = scene.effectiveGeometry.coordinateSpace.bounds.size
        } else {
            return false
        }

        // 严格校验当前窗口占满整个内屏（排除分屏、Stage Manager / Resizable 自由窗口化等非全屏形态）；
        // 比较排序后的 (min, max) 以兼容横竖屏旋转过渡帧。
        let canvasMin = min(resolvedCanvas.width, resolvedCanvas.height)
        let canvasMax = max(resolvedCanvas.width, resolvedCanvas.height)
        return abs(canvasMin - screenMin) <= 2 && abs(canvasMax - screenMax) <= 2
    }

    /// True when running full-screen (non-split, non-windowed) on an unfolded foldable iPhone inner display.
    @MainActor
    var isUnfoldedInnerScreen: Bool {
        guard !isNativePadOrMac, userInterfaceIdiom == .phone else { return false }
        return Self.matchesFullScreenUnfoldedInnerDisplay(
            canvasSize: nil,
            in: Self.activeApplicationWindowScene()
        )
    }

    // 用户决策：仅对 iPhone Duo 展开内屏且处于全屏（非分屏、非窗口化）状态直接按 iPad 处理，
    // 所有壳层、一级页面与交互统一复用 iPad 逻辑，同时避免误杀其他窗口化/分屏场景。
    /// True on iPad, Mac Catalyst, and full-screen unfolded foldable iPhone inner displays (e.g. iPhone Duo).
    @MainActor
    var isPadOrMac: Bool {
        isNativePadOrMac || isUnfoldedInnerScreen
    }

    /// Geometry-aware overload avoiding stale window bounds during live fold/unfold/rotation transitions.
    @MainActor
    func isPadOrMac(for size: CGSize) -> Bool {
        if isNativePadOrMac { return true }
        guard userInterfaceIdiom == .phone else { return false }
        return Self.matchesFullScreenUnfoldedInnerDisplay(
            canvasSize: (size.width > 1 && size.height > 1) ? size : nil,
            in: Self.activeApplicationWindowScene()
        )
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

    static var isMacCatalyst: Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }

    static var appLockUnavailableKey: String { isMacCatalyst ? "app_lock_unavailable_mac" : "app_lock_unavailable" }
    static var appLockUnavailableFallback: String { isMacCatalyst ? "请先在系统设置中启用触控 ID 或登录密码" : "请先在系统设置中启用设备密码或面容 ID" }
    static var appLockSubtitleKey: String { isMacCatalyst ? "app_lock_subtitle_mac" : "app_lock_subtitle" }
    static var appLockSubtitleFallback: String { isMacCatalyst ? "使用触控 ID 或系统密码解锁" : "使用面容 ID、触控 ID 或密码解锁" }
    static var statsPasscodeAdvisoryKey: String { isMacCatalyst ? "stats_passcode_advisory_mac" : "stats_passcode_advisory" }
    static var statsPasscodeAdvisoryFallback: String { isMacCatalyst ? "开启触控 ID 或系统密码后可自动锁定本页" : "开启系统密码或面容 ID 后可自动锁定本页" }
    static var oobeBiometricSymbol: String { isMacCatalyst ? "touchid" : "faceid" }
    static var oobeBiometricTitleKey: String { isMacCatalyst ? "oobe_stats_tip_touchid_title" : "oobe_stats_tip_faceid_title" }
    static var oobeBiometricTitleFallback: String { isMacCatalyst ? "触控 ID 与密码保护" : "面容 ID 保护" }
    static var oobeBiometricDetailKey: String { isMacCatalyst ? "oobe_stats_tip_touchid_detail" : "oobe_stats_tip_faceid_detail" }
    static var oobeBiometricDetailFallback: String { isMacCatalyst ? "每次进入「统计」页均需触控 ID 或系统密码验证。" : "每次进入「统计」页均需生物识别或设备密码验证。" }

    /// Opens an HTTP/HTTPS web URL: directly hands off to the default desktop browser on Mac Catalyst
    /// (avoiding empty SFSafariViewController modal flashes), while preserving in-app SFSafariViewController on iOS/iPadOS.
    @MainActor
    static func openWebURL(
        _ url: URL,
        from presenter: UIViewController?,
        modalPresentationStyle: UIModalPresentationStyle? = nil
    ) {
        #if targetEnvironment(macCatalyst)
        UIApplication.shared.open(url)
        #else
        if let presenter, !(presenter is SFSafariViewController) {
            let safari = SFSafariViewController(url: url)
            if let style = modalPresentationStyle {
                safari.modalPresentationStyle = style
            }
            presenter.present(safari, animated: true)
        } else {
            UIApplication.shared.open(url)
        }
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

    /// Triggers the first visible `UIRefreshControl` inside a pushed/presented controller on Mac Catalyst
    /// so `Cmd+R` also refreshes secondary screens (artist profile, search results, manga feed, novels, etc.).
    @MainActor
    @discardableResult
    static func triggerVisibleRefreshControl(in viewController: UIViewController) -> Bool {
        #if targetEnvironment(macCatalyst)
        if let refreshable = findMacRefreshable(in: viewController), refreshable.performMacRefresh() {
            return true
        }
        #endif
        guard let rootView = viewController.viewIfLoaded else { return false }
        func findRefreshControl(in view: UIView) -> UIRefreshControl? {
            if view.isHidden || view.alpha < 0.01 { return nil }
            if let scroll = view as? UIScrollView, let rc = scroll.refreshControl, !rc.isRefreshing {
                return rc
            }
            for sub in view.subviews {
                if let hit = findRefreshControl(in: sub) { return hit }
            }
            return nil
        }
        guard let rc = findRefreshControl(in: rootView) else { return false }
        rc.beginRefreshing()
        rc.sendActions(for: .valueChanged)
        return true
    }

    #if targetEnvironment(macCatalyst)
    @MainActor
    private static func findMacRefreshable(in viewController: UIViewController) -> MacRefreshable? {
        if let direct = viewController as? MacRefreshable {
            return direct
        }
        if let nav = viewController as? UINavigationController,
           let top = nav.topViewController,
           let found = findMacRefreshable(in: top) {
            return found
        }
        for child in viewController.children {
            if child.viewIfLoaded?.window != nil,
               let found = findMacRefreshable(in: child) {
                return found
            }
        }
        return nil
    }

    /// Returns whether `viewController` (or its active child) can respond to Mac `Cmd+R` refresh.
    @MainActor
    static func canRefreshOnMac(in viewController: UIViewController) -> Bool {
        if findMacRefreshable(in: viewController) != nil {
            return true
        }
        guard let rootView = viewController.viewIfLoaded else { return false }
        func hasRefreshControl(in view: UIView) -> Bool {
            if view.isHidden || view.alpha < 0.01 { return false }
            if let scroll = view as? UIScrollView, scroll.refreshControl != nil {
                return true
            }
            return view.subviews.contains(where: hasRefreshControl(in:))
        }
        return hasRefreshControl(in: rootView)
    }

    /// Resolves the current Mac window size without ever falling back to the full desktop monitor dimensions.
    @MainActor
    static func macPreferredWindowSize(for viewController: UIViewController?) -> CGSize? {
        if let winSize = viewController?.viewIfLoaded?.window?.bounds.size,
           winSize.width > 1, winSize.height > 1 {
            return winSize
        }
        let appScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        let activeScene = appScenes.first(where: { $0.activationState == .foregroundActive }) ?? appScenes.first
        if let keyBounds = activeScene?.windows.first(where: {
            $0.windowLevel == .normal && $0.isKeyWindow && $0.bounds.width > 1 && $0.bounds.height > 1
        })?.bounds.size {
            return keyBounds
        }
        if let normalBounds = activeScene?.windows.first(where: {
            $0.windowLevel == .normal && $0.bounds.width > 1 && $0.bounds.height > 1
        })?.bounds.size {
            return normalBounds
        }
        if let geoSize = activeScene?.effectiveGeometry.coordinateSpace.bounds.size,
           geoSize.width > 1, geoSize.height > 1 {
            return geoSize
        }
        return nil
    }
    #endif
}

#if targetEnvironment(macCatalyst)
/// Adopted by Mac Catalyst view controllers that support `Cmd+R` refresh without leaking to hidden tabs.
@MainActor
protocol MacRefreshable: AnyObject {
    @discardableResult
    func performMacRefresh() -> Bool
}

extension Notification.Name {
    /// Broadcast on Mac Catalyst when the user triggers `Cmd+R` while a SwiftUI split detail pane (Jobs/Board) is active.
    static let pixapMacRefreshDetailRequested = Notification.Name("com.duke486.pixap.macRefreshDetailRequested")
}

/// Presents native macOS Save panels (`UIDocumentPickerViewController(forExporting:asCopy: true)`) on Mac Catalyst
/// for exported files (Backup JSON, Multi-page PDF) since Mac `UIActivityViewController` has no "Save to Files".
@MainActor
final class MacFileExportCoordinator: NSObject, UIDocumentPickerDelegate {
    static let shared = MacFileExportCoordinator()

    private var activeCleanup: (() -> Void)?

    private override init() {
        super.init()
    }

    func exportFile(
        at tempURL: URL,
        from presenter: UIViewController,
        onComplete: (() -> Void)? = nil
    ) {
        activeCleanup?()
        activeCleanup = onComplete
        let picker = UIDocumentPickerViewController(forExporting: [tempURL], asCopy: true)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            let cleanup = self.activeCleanup
            self.activeCleanup = nil
            cleanup?()
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in
            let cleanup = self.activeCleanup
            self.activeCleanup = nil
            cleanup?()
        }
    }
}
#endif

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
    nonisolated private static let bookmarkStateLock = NSLock()
    nonisolated(unsafe) private static var bookmarkGeneration: UInt64 = 0
    #if targetEnvironment(macCatalyst)
    nonisolated private static let fileWriteLock = NSLock()
    #endif

    private var pendingCompletion: ((URL?) -> Void)?
    private var hookSyncTask: Task<Void, Never>?

    private override init() {
        super.init()
    }

    var hasConfiguredFolder: Bool {
        Self.bookmarkStateLock.lock()
        defer { Self.bookmarkStateLock.unlock() }
        return UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil
    }

    var folderDisplayName: String? {
        Self.bookmarkStateLock.lock()
        defer { Self.bookmarkStateLock.unlock() }
        guard UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil else { return nil }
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
        let displayName = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        Self.bookmarkStateLock.lock()
        UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        UserDefaults.standard.set(displayName, forKey: Self.displayNameKey)
        Self.bookmarkGeneration &+= 1
        Self.bookmarkStateLock.unlock()
        syncDownloadManagerHook()
    }

    func clearFolderBookmark() {
        Self.bookmarkStateLock.lock()
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.displayNameKey)
        Self.bookmarkGeneration &+= 1
        Self.bookmarkStateLock.unlock()
        syncDownloadManagerHook()
    }

    /// Saves a rendered `UIImage` directly into the user's configured Finder folder when active on Mac Catalyst.
    /// Returns `true` if handled via Finder folder (caller should skip `PHPhotoLibrary`); returns `false` otherwise.
    @discardableResult
    func saveImageIfConfigured(
        _ image: UIImage,
        fileName: String,
        asPNG: Bool = false,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) -> Bool {
        #if targetEnvironment(macCatalyst)
        guard hasConfiguredFolder else { return false }
        Task.detached(priority: .userInitiated) {
            do {
                let data: Data? = asPNG ? image.pngData() : image.jpegData(compressionQuality: 0.95)
                guard let data else {
                    throw NSError(domain: "PixAP.FinderSave", code: 4, userInfo: [NSLocalizedDescriptionKey: "图片编码失败"])
                }
                try Self.writeToBookmarkedFolder(data: data, relativeFileName: fileName)
                await completion(.success(()))
            } catch {
                await completion(.failure(error))
            }
        }
        return true
        #else
        return false
        #endif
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
        bookmarkStateLock.lock()
        let bookmark = UserDefaults.standard.data(forKey: bookmarkKey)
        let snapshotGeneration = bookmarkGeneration
        bookmarkStateLock.unlock()
        guard let bookmark else {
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
            let name = folderURL.lastPathComponent.isEmpty ? folderURL.path : folderURL.lastPathComponent
            bookmarkStateLock.lock()
            if bookmarkGeneration == snapshotGeneration,
               UserDefaults.standard.data(forKey: bookmarkKey) == bookmark {
                UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
                UserDefaults.standard.set(name, forKey: displayNameKey)
            }
            bookmarkStateLock.unlock()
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
        #if targetEnvironment(macCatalyst)
        try writeAtomicallyWithoutOverwriting(data: data, desiredURL: targetURL)
        #else
        try data.write(to: targetURL, options: .atomic)
        #endif
    }

    #if targetEnvironment(macCatalyst)
    /// Saves arbitrary binary file data (such as exported multi-page PDFs) into the configured Finder folder on Mac.
    @discardableResult
    func saveFileDataIfConfigured(
        _ data: Data,
        fileName: String,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) -> Bool {
        guard hasConfiguredFolder else { return false }
        Task.detached(priority: .userInitiated) {
            do {
                try Self.writeToBookmarkedFolder(data: data, relativeFileName: fileName)
                await completion(.success(()))
            } catch {
                await completion(.failure(error))
            }
        }
        return true
    }

    /// Opens the user's configured Finder save folder directly in macOS Finder.
    func openBookmarkedFolderInFinder() {
        Self.bookmarkStateLock.lock()
        let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey)
        Self.bookmarkStateLock.unlock()
        guard let bookmark else {
            NativeHUD.showError("未配置访达保存目录")
            return
        }
        var isStale = false
        do {
            let folderURL = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            let granted = folderURL.startAccessingSecurityScopedResource()
            UIApplication.shared.open(folderURL, options: [:]) { success in
                if granted {
                    folderURL.stopAccessingSecurityScopedResource()
                }
                if !success {
                    Task { @MainActor in
                        NativeHUD.showError("无法在访达中打开已配置的保存目录")
                    }
                }
            }
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private nonisolated static func candidateURL(
        directory: URL,
        stem: String,
        ext: String,
        desiredURL: URL,
        attempt: Int
    ) -> URL {
        if attempt == 0 {
            return desiredURL
        }
        if attempt <= 999 {
            let name = ext.isEmpty ? "\(stem) (\(attempt))" : "\(stem) (\(attempt)).\(ext)"
            return directory.appendingPathComponent(name, isDirectory: false)
        }
        let token = UUID().uuidString.prefix(8)
        let fallbackName = ext.isEmpty ? "\(stem)_\(token)" : "\(stem)_\(token).\(ext)"
        return directory.appendingPathComponent(fallbackName, isDirectory: false)
    }

    /// Writes `data` atomically without ever overwriting an existing file at `desiredURL`,
    /// serializing candidate selection + POSIX `link()` (with `O_CREAT | O_EXCL` fallback for
    /// volumes without hard-link support) so concurrent saves with identical names never clobber.
    private nonisolated static func writeAtomicallyWithoutOverwriting(
        data: Data,
        desiredURL: URL
    ) throws {
        let directory = desiredURL.deletingLastPathComponent()
        let tempURL = directory.appendingPathComponent(".pixap-tmp-\(UUID().uuidString)", isDirectory: false)
        defer {
            tempURL.withUnsafeFileSystemRepresentation { ptr in
                if let ptr { _ = Darwin.unlink(ptr) }
            }
        }

        try data.write(to: tempURL, options: .withoutOverwriting)

        fileWriteLock.lock()
        defer { fileWriteLock.unlock() }

        let ext = desiredURL.pathExtension
        let stem = desiredURL.deletingPathExtension().lastPathComponent
        var fallbackToExclusiveOpen = false

        for attempt in 0..<1016 {
            let candidate = candidateURL(
                directory: directory,
                stem: stem,
                ext: ext,
                desiredURL: desiredURL,
                attempt: attempt
            )
            let linkResult: Int32 = tempURL.withUnsafeFileSystemRepresentation { tempPtr in
                guard let tempPtr else {
                    errno = EINVAL
                    return -1
                }
                return candidate.withUnsafeFileSystemRepresentation { candPtr in
                    guard let candPtr else {
                        errno = EINVAL
                        return -1
                    }
                    return Darwin.link(tempPtr, candPtr)
                }
            }
            if linkResult == 0 {
                return
            }
            let err = errno
            if err == EEXIST {
                continue
            }
            if err == ENOTSUP || err == EOPNOTSUPP || err == EPERM || err == EINVAL || err == EXDEV {
                fallbackToExclusiveOpen = true
                break
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        if fallbackToExclusiveOpen {
            for attempt in 0..<1016 {
                let candidate = candidateURL(
                    directory: directory,
                    stem: stem,
                    ext: ext,
                    desiredURL: desiredURL,
                    attempt: attempt
                )
                let fd: Int32 = candidate.withUnsafeFileSystemRepresentation { candPtr in
                    guard let candPtr else {
                        errno = EINVAL
                        return -1
                    }
                    return Darwin.open(candPtr, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
                }
                if fd >= 0 {
                    var succeeded = false
                    defer {
                        _ = Darwin.close(fd)
                        if !succeeded {
                            candidate.withUnsafeFileSystemRepresentation { ptr in
                                if let ptr { _ = Darwin.unlink(ptr) }
                            }
                        }
                    }
                    try writeAllBytes(data, toFileDescriptor: fd)
                    succeeded = true
                    return
                }
                let err = errno
                if err == EEXIST {
                    continue
                }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
            }
        }

        throw NSError(domain: NSPOSIXErrorDomain, code: Int(EEXIST))
    }

    private nonisolated static func writeAllBytes(_ data: Data, toFileDescriptor fd: Int32) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var remaining = rawBuffer.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, baseAddress.advanced(by: offset), remaining)
                if written > 0 {
                    offset += written
                    remaining -= written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
            }
        }
    }
    #endif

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
