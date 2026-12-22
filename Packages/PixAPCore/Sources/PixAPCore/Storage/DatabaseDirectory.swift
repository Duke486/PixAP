import Foundation

/// Resolves exact SQLite database paths matching legacy `sqflite_darwin` (`NSDocumentDirectory`)
/// and the App Group container shared with the `Tinker` Widget Extension.
public struct StorageLocations: Sendable, Equatable {
    public static let appGroupIdentifier = "group.com.duke486.pixez.ipad"

    public let documentsDirectory: URL
    public let demoMode: Bool
    public let appGroupDirectory: URL?
    public let cachesDirectory: URL

    public init(
        documentsDirectory: URL? = nil,
        demoMode: Bool = false,
        appGroupDirectory: URL? = nil,
        cachesDirectory: URL? = nil
    ) {
        self.documentsDirectory = documentsDirectory
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.demoMode = demoMode
        #if targetEnvironment(macCatalyst) || os(macOS)
        self.appGroupDirectory = appGroupDirectory
        #else
        self.appGroupDirectory = appGroupDirectory
            ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier)
        #endif
        self.cachesDirectory = cachesDirectory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    /// Base directory for the 11 standard `sqflite` databases (`<Documents>/` in live mode, `<Documents>/demo/` in demo mode).
    public var databaseDirectory: URL {
        demoMode ? documentsDirectory.appendingPathComponent("demo", isDirectory: true) : documentsDirectory
    }

    public func databasePath(named filename: String) -> String {
        databaseDirectory.appendingPathComponent(filename).path
    }

    /// Exact path for `glanceillustpersist.db` (shared App Group in live mode, isolated demo folder in demo mode).
    public var glanceDatabasePath: String {
        if !demoMode, let group = appGroupDirectory {
            return group
                .appendingPathComponent("DB", isDirectory: true)
                .appendingPathComponent("glanceillustpersist.db")
                .path
        }
        return databaseDirectory.appendingPathComponent("glanceillustpersist.db").path
    }

    public var imageCacheDirectory: URL {
        let folder = demoMode ? "PixAPImageCache_demo" : "PixAPImageCache"
        return cachesDirectory.appendingPathComponent(folder, isDirectory: true)
    }

    /// Dedicated 7-day disk cache directory for remote-hosted DemoMode anime illustrations and avatars
    /// (`assets/demo-gallery/`), physically isolated from real users' `PixAPImageCache`.
    // 用户决策：演示模式图片独立磁盘缓存 7 天，避免打进 IPA 体积，同时与真实用户图片缓存物理隔离。
    public var demoGalleryCacheDirectory: URL {
        cachesDirectory.appendingPathComponent("PixAPDemoGalleryCache", isDirectory: true)
    }

    /// Persistent directory for logged-in account avatars (stored outside `imageCacheDirectory`
    /// so clearing image cache or LRU eviction never wipes More / account switcher avatars).
    // 用户决策：已登录账号头像独立持久化缓存，避免清理图片缓存或弱网时变灰，并供多账号切换器直接展示。
    public var accountAvatarsDirectory: URL {
        databaseDirectory.appendingPathComponent("AccountAvatars", isDirectory: true)
    }

    public var ugoiraCacheDirectory: URL {
        let folder = demoMode ? "PixAPUgoira_demo" : "PixAPUgoira"
        return cachesDirectory.appendingPathComponent(folder, isDirectory: true)
    }
}
