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
        self.appGroupDirectory = appGroupDirectory
            ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier)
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

    public var ugoiraCacheDirectory: URL {
        cachesDirectory.appendingPathComponent("PixAPUgoira", isDirectory: true)
    }
}
