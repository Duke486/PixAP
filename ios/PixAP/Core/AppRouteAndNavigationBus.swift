import Foundation
import PixAPCore

/// Strongly-typed navigation routes dispatched over `PixAPNavigationBus`.
/// Note: `.illustSeries` is presented via `DeepLinkRouter`'s transition-safe retry helper in Wave 2
/// so `PhoneTabShellController.handleRoute(_:)` exhaustive switching remains source-compatible across parallel fixes.
enum AppRoute: Sendable {
    case userProfile(id: Int, name: String? = nil, avatarPath: String? = nil, avatarUrl: String? = nil, isFollowed: Bool? = nil)
    case artwork(id: Int, title: String? = nil, authorName: String? = nil, authorId: Int? = nil)
    case searchResult(word: String)
    case spotlight(SpotlightItem)
    case mangaFeed
    case jobs
    case login
    case oobe
    case webView(url: String)
    case imageSearch(imagePath: String?)
    case novel(url: String?)
}

/// Notification-based pure-Swift navigation bus for shell-level routing and appearance/account refreshes.
enum PixAPNavigationBus {
    static let routeRequested = Notification.Name("pixap.nav.routeRequested")
    static let routeUserInfoKey = "route"
    static let refreshShellAppearance = Notification.Name("pixap.nav.refreshShellAppearance")

    static func navigate(_ route: AppRoute) {
        postOnMain(routeRequested, userInfo: [routeUserInfoKey: route])
    }

    static func postRefreshShellAppearance() {
        postOnMain(refreshShellAppearance)
    }

    static func postAccountChanged() {
        postOnMain(.pixapAccountDidChange)
    }

    private static func postOnMain(_ name: Notification.Name, userInfo: [AnyHashable: Any]? = nil) {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: name, object: nil, userInfo: userInfo)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: name, object: nil, userInfo: userInfo)
            }
        }
    }
}

/// Single source of truth for loading accounts and resolving/persisting their local avatar files.
// 用户决策：已登录账号头像按 userId 独立持久化缓存（不随图片缓存被清理），支持个人主页反向同步最新头像及弱网/离线兜底展示。
enum AccountAvatarLoader {
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var latestFallbackPathByKey: [String: String] = [:]

    private static func sanitizedUserId(_ userId: String) -> String {
        let allowed = userId.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
        return allowed.isEmpty ? "unknown" : allowed
    }

    private static func shortStableHash(_ raw: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in raw.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }

    private static func cacheKey(directory: URL, userId: String) -> String {
        "\(directory.path)|\(sanitizedUserId(userId))"
    }

    private static func cachedFallbackPath(directory: URL, userId: String) -> String? {
        let key = cacheKey(directory: directory, userId: userId)
        return cacheLock.withLock { latestFallbackPathByKey[key] }
    }

    private static func rememberFallbackPath(_ path: String?, directory: URL, userId: String) {
        let key = cacheKey(directory: directory, userId: userId)
        cacheLock.withLock {
            if let path, !path.isEmpty {
                latestFallbackPathByKey[key] = path
            } else {
                latestFallbackPathByKey.removeValue(forKey: key)
            }
        }
    }

    private static func avatarsDirectory(for runtime: PixAPRuntime) -> URL {
        let dir = runtime.locations.accountAvatarsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func persistentAvatarURL(userId: String, imageURL: String, directory: URL) -> URL {
        let uid = sanitizedUserId(userId)
        let digest = shortStableHash(imageURL)
        return directory.appendingPathComponent("avatar_\(uid)_\(digest).img")
    }

    private static func latestExistingPersistentAvatarPath(forUserId userId: String, directory: URL) -> String? {
        let uid = sanitizedUserId(userId)
        let prefix = "avatar_\(uid)_"
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let matching = files
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
            .filter { url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return size > 0
            }
            .sorted { lhs, rhs in
                let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return ld > rd
            }
        let best = matching.first?.path
        rememberFallbackPath(best, directory: directory, userId: userId)
        return best
    }

    @discardableResult
    private static func persistAvatarFile(
        from sourceURL: URL,
        userId: String,
        imageURL: String,
        directory: URL
    ) -> String? {
        guard !userId.isEmpty, !imageURL.isEmpty else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        guard fm.fileExists(atPath: sourceURL.path),
              let attrs = try? fm.attributesOfItem(atPath: sourceURL.path),
              let size = attrs[.size] as? NSNumber,
              size.intValue > 0 else {
            return nil
        }
        let dest = persistentAvatarURL(userId: userId, imageURL: imageURL, directory: directory)
        if sourceURL.standardizedFileURL == dest.standardizedFileURL {
            rememberFallbackPath(dest.path, directory: directory, userId: userId)
            return dest.path
        }
        let temp = directory.appendingPathComponent(".tmp_\(UUID().uuidString).img")
        do {
            try fm.copyItem(at: sourceURL, to: temp)
            if fm.fileExists(atPath: dest.path) {
                _ = try fm.replaceItemAt(dest, withItemAt: temp)
            } else {
                do {
                    try fm.moveItem(at: temp, to: dest)
                } catch {
                    if fm.fileExists(atPath: dest.path) {
                        _ = try fm.replaceItemAt(dest, withItemAt: temp)
                    } else {
                        throw error
                    }
                }
            }
        } catch {
            try? fm.removeItem(at: temp)
            if fm.fileExists(atPath: dest.path) {
                rememberFallbackPath(dest.path, directory: directory, userId: userId)
                return dest.path
            }
            return nil
        }

        // Prune older avatar versions for the same userId so disk stays tidy.
        let uid = sanitizedUserId(userId)
        let prefix = "avatar_\(uid)_"
        if let siblings = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for sibling in siblings where sibling.lastPathComponent.hasPrefix(prefix) && sibling.lastPathComponent != dest.lastPathComponent {
                try? fm.removeItem(at: sibling)
            }
        }
        rememberFallbackPath(dest.path, directory: directory, userId: userId)
        return dest.path
    }

    static func removePersistentAvatar(forUserId userId: String) {
        guard !userId.isEmpty else { return }
        let runtime = PixAPRuntime.shared
        let dir = runtime.locations.accountAvatarsDirectory
        rememberFallbackPath(nil, directory: dir, userId: userId)
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            let prefix = "avatar_\(sanitizedUserId(userId))_"
            if let siblings = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for sibling in siblings where sibling.lastPathComponent.hasPrefix(prefix) {
                    try? fm.removeItem(at: sibling)
                }
            }
        }
    }

    /// Synchronous best-effort cached path lookup (demo asset -> exact persistent avatar ->
    /// imagePipeline disk cache promoted asynchronously -> remembered prior persistent avatar).
    /// Avoids main-thread directory scans and file copies.
    static func cachedAvatarPathSync(for account: AccountRecord) -> String? {
        let runtime = PixAPRuntime.shared
        let img = account.userImage
        if !img.isEmpty, let demoPath = DemoAssetBundle.filePath(for: img) {
            return demoPath
        }
        let fm = FileManager.default
        let dir = runtime.locations.accountAvatarsDirectory
        if !account.userId.isEmpty && !img.isEmpty {
            let exact = persistentAvatarURL(userId: account.userId, imageURL: img, directory: dir)
            if fm.fileExists(atPath: exact.path),
               let size = (try? fm.attributesOfItem(atPath: exact.path)[.size] as? NSNumber)?.intValue,
               size > 0 {
                rememberFallbackPath(exact.path, directory: dir, userId: account.userId)
                return exact.path
            }
            if let cached = runtime.imagePipeline.cachedFileURLIfPresent(for: img) {
                let userId = account.userId
                Task.detached(priority: .utility) { [runtime] in
                    guard runtime === PixAPRuntime.shared else { return }
                    _ = persistAvatarFile(from: cached, userId: userId, imageURL: img, directory: dir)
                }
                return cached.path
            }
        }
        if !account.userId.isEmpty,
           let remembered = cachedFallbackPath(directory: dir, userId: account.userId),
           fm.fileExists(atPath: remembered) {
            return remembered
        }
        return nil
    }

    static func resolveAvatarPath(for account: AccountRecord, allowProfileRefresh: Bool = true) async -> String? {
        let runtime = PixAPRuntime.shared
        return await resolveAvatarPath(for: account, allowProfileRefresh: allowProfileRefresh, runtime: runtime)
    }

    private static func resolveAvatarPath(
        for account: AccountRecord,
        allowProfileRefresh: Bool,
        runtime: PixAPRuntime
    ) async -> String? {
        let img = account.userImage
        if !img.isEmpty, let demoPath = DemoAssetBundle.filePath(for: img) {
            return demoPath
        }
        let dir = runtime.locations.accountAvatarsDirectory
        if !account.userId.isEmpty && !img.isEmpty {
            let exactPath = await Task.detached(priority: .utility) { () -> String? in
                let fm = FileManager.default
                let exact = persistentAvatarURL(userId: account.userId, imageURL: img, directory: dir)
                if fm.fileExists(atPath: exact.path),
                   let size = (try? fm.attributesOfItem(atPath: exact.path)[.size] as? NSNumber)?.intValue,
                   size > 0 {
                    rememberFallbackPath(exact.path, directory: dir, userId: account.userId)
                    return exact.path
                }
                return nil
            }.value
            if let exactPath {
                return exactPath
            }

            if let cached = runtime.imagePipeline.cachedFileURLIfPresent(for: img) {
                return await Task.detached(priority: .utility) { [runtime] in
                    guard runtime === PixAPRuntime.shared else { return cached.path }
                    return persistAvatarFile(from: cached, userId: account.userId, imageURL: img, directory: dir) ?? cached.path
                }.value
            }

            if let downloaded = try? await runtime.imagePipeline.fetchImageFileURL(for: img) {
                guard runtime === PixAPRuntime.shared else { return nil }
                if DemoGalleryCatalog.item(forRemoteURL: img) != nil,
                   !downloaded.path.hasPrefix(runtime.locations.demoGalleryCacheDirectory.path) {
                    return downloaded.path
                }
                return await Task.detached(priority: .utility) { [runtime] in
                    guard runtime === PixAPRuntime.shared else { return downloaded.path }
                    return persistAvatarFile(from: downloaded, userId: account.userId, imageURL: img, directory: dir) ?? downloaded.path
                }.value
            }
        }

        // If the stored OAuth `userImage` URL failed (e.g. stale/404 after avatar change) or was empty,
        // heal it from `/v1/user/detail` for the active account.
        if allowProfileRefresh, !runtime.isDemoMode, let uid = account.userIdInt, uid > 0 {
            if let detail = try? await runtime.api.getUserDetail(userId: uid) {
                guard runtime === PixAPRuntime.shared else { return nil }
                let freshURL = detail.user.profileImageUrls.medium
                if !freshURL.isEmpty {
                    await runtime.auth.updateAccountProfileMetadata(
                        userId: account.userId,
                        userImage: freshURL,
                        name: detail.user.name,
                        account: detail.user.account
                    )
                    if let cached = runtime.imagePipeline.cachedFileURLIfPresent(for: freshURL) {
                        return await Task.detached(priority: .utility) { [runtime] in
                            guard runtime === PixAPRuntime.shared else { return cached.path }
                            return persistAvatarFile(from: cached, userId: account.userId, imageURL: freshURL, directory: dir) ?? cached.path
                        }.value
                    }
                    if let downloaded = try? await runtime.imagePipeline.fetchImageFileURL(for: freshURL) {
                        guard runtime === PixAPRuntime.shared else { return nil }
                        return await Task.detached(priority: .utility) { [runtime] in
                            guard runtime === PixAPRuntime.shared else { return downloaded.path }
                            return persistAvatarFile(from: downloaded, userId: account.userId, imageURL: freshURL, directory: dir) ?? downloaded.path
                        }.value
                    }
                }
            }
        }

        guard runtime === PixAPRuntime.shared else { return nil }
        if !account.userId.isEmpty {
            return await Task.detached(priority: .utility) {
                latestExistingPersistentAvatarPath(forUserId: account.userId, directory: dir)
            }.value
        }
        return nil
    }

    /// Persists an avatar discovered while loading a logged-in account's own profile page and notifies UI if updated.
    static func syncAvatarFromProfile(userId: String, imageURL: String) async {
        guard !userId.isEmpty, !imageURL.isEmpty else { return }
        if DemoAssetBundle.filePath(for: imageURL) != nil { return }
        let runtime = PixAPRuntime.shared
        let dir = runtime.locations.accountAvatarsDirectory
        let alreadyPersisted = await Task.detached(priority: .utility) {
            let exact = persistentAvatarURL(userId: userId, imageURL: imageURL, directory: dir)
            return FileManager.default.fileExists(atPath: exact.path)
        }.value
        if alreadyPersisted { return }

        let sourceURL: URL?
        if let cached = runtime.imagePipeline.cachedFileURLIfPresent(for: imageURL) {
            sourceURL = cached
        } else {
            sourceURL = try? await runtime.imagePipeline.fetchImageFileURL(for: imageURL)
        }
        guard runtime === PixAPRuntime.shared, let sourceURL else { return }
        let persisted = await Task.detached(priority: .utility) { [runtime] () -> Bool in
            guard runtime === PixAPRuntime.shared else { return false }
            return persistAvatarFile(from: sourceURL, userId: userId, imageURL: imageURL, directory: dir) != nil
        }.value
        if persisted && runtime === PixAPRuntime.shared {
            PixAPNavigationBus.postAccountChanged()
        }
    }

    static func loadActiveAccountAndAvatarPath() async -> (account: AccountRecord?, avatarPath: String?) {
        let runtime = PixAPRuntime.shared
        guard let account = await runtime.auth.activeAccount() else {
            return (nil, nil)
        }
        guard runtime === PixAPRuntime.shared else {
            return (nil, nil)
        }
        let avatarLocalPath = await resolveAvatarPath(for: account, allowProfileRefresh: true, runtime: runtime)
        return (account, avatarLocalPath)
    }
}
