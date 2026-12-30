import Foundation

/// Resolves exact SQLite database paths matching legacy `sqflite_darwin` (`NSDocumentDirectory`)
/// and the App Group container shared with the `Tinker` Widget Extension.
public struct StorageLocations: Sendable, Equatable {
    public static let defaultAppGroupIdentifier = "group.com.duke486.pixez.ipad"
    public static let widgetExtensionVerifiedInstallSigKey = "widget_extension_verified_install_sig"
    private static let maxProvisioningProfileBytes = 2 * 1024 * 1024

    internal struct BundleAppGroupCandidates: Equatable, Sendable {
        let altAppGroups: [String]
        let profileAppGroups: [String]

        var all: [String] { altAppGroups + profileAppGroups }
        var isEmpty: Bool { altAppGroups.isEmpty && profileAppGroups.isEmpty }
    }

    /// Dynamically resolves the verified shared App Group identifier accessible to the running process,
    /// returning `nil` when code signing strips App Group access or offers no safe shared group.
    public static let resolvedSharedAppGroupIdentifier: String? = resolveRuntimeSharedAppGroupIdentifier()

    /// Active App Group identifier (falls back to `defaultAppGroupIdentifier` as a nominal string when unavailable).
    public static var appGroupIdentifier: String {
        resolvedSharedAppGroupIdentifier ?? defaultAppGroupIdentifier
    }

    /// Deterministic installation-generation fingerprint computed identically by both the Main App
    /// and `TinkerExtension.appex` from the host `.app` bundle metadata (`CFBundleShortVersionString`,
    /// `CFBundleVersion`, and `Info.plist` / executable mtime) so reinstalling with different entitlements
    /// automatically invalidates historical widget verification markers.
    public static let currentAppInstallSignature: String = computeCurrentAppInstallSignature()

    /// Whether the current installation's code signature grants access to the shared App Group container
    /// required by iOS for cross-process WidgetKit data sharing.
    public static var isWidgetAppGroupAvailable: Bool {
        #if targetEnvironment(macCatalyst) || os(macOS)
        return false
        #else
        return resolvedSharedAppGroupIdentifier != nil
        #endif
    }

    /// Whether the Widget Extension has verified access to the same shared App Group container
    /// for the *current* app installation generation.
    public static var isWidgetExtensionGroupVerified: Bool {
        #if targetEnvironment(macCatalyst) || os(macOS)
        return false
        #else
        guard let groupId = resolvedSharedAppGroupIdentifier else { return false }
        let stored = UserDefaults(suiteName: groupId)?.string(forKey: widgetExtensionVerifiedInstallSigKey)
        return stored == currentAppInstallSignature
        #endif
    }

    private static func resolveHostAppBundleURL() -> URL {
        let mainURL = Bundle.main.bundleURL
        if mainURL.pathExtension == "appex" {
            let parentApp = mainURL.deletingLastPathComponent().deletingLastPathComponent()
            if parentApp.pathExtension == "app" {
                return parentApp
            }
        }
        return mainURL
    }

    private static func computeCurrentAppInstallSignature() -> String {
        let hostURL = resolveHostAppBundleURL()
        let containerID = hostURL.deletingLastPathComponent().lastPathComponent
        let info = Bundle(url: hostURL)?.infoDictionary
        let shortVer = (info?["CFBundleShortVersionString"] as? String) ?? "0"
        let buildVer = (info?["CFBundleVersion"] as? String) ?? "0"
        let infoPlistURL = hostURL.appendingPathComponent("Info.plist")
        let mtimeMicros: Int64
        if let attrs = try? FileManager.default.attributesOfItem(atPath: infoPlistURL.path),
           let modDate = attrs[.modificationDate] as? Date {
            mtimeMicros = Int64(modDate.timeIntervalSince1970 * 1_000_000)
        } else {
            mtimeMicros = 0
        }
        return "\(containerID)#\(shortVer)#\(buildVer)#\(mtimeMicros)"
    }

    private static func resolveRuntimeSharedAppGroupIdentifier() -> String? {
        #if targetEnvironment(macCatalyst) || os(macOS)
        return nil
        #else
        let mainBundleURL = Bundle.main.bundleURL
        let appBundleURL: URL?
        let extBundleURL: URL?
        if mainBundleURL.pathExtension == "appex" {
            extBundleURL = mainBundleURL
            let candidateHost = mainBundleURL.deletingLastPathComponent().deletingLastPathComponent()
            appBundleURL = candidateHost.pathExtension == "app" ? candidateHost : nil
        } else {
            appBundleURL = mainBundleURL
            let candidateExt = mainBundleURL
                .appendingPathComponent("PlugIns", isDirectory: true)
                .appendingPathComponent("TinkerExtension.appex", isDirectory: true)
            extBundleURL = FileManager.default.fileExists(atPath: candidateExt.path) ? candidateExt : nil
        }

        let appCandidates = appBundleURL.map(readBundleAppGroupCandidates(at:))
            ?? BundleAppGroupCandidates(altAppGroups: [], profileAppGroups: [])
        let extCandidates = extBundleURL.map(readBundleAppGroupCandidates(at:))
            ?? BundleAppGroupCandidates(altAppGroups: [], profileAppGroups: [])

        return selectSharedAppGroupIdentifier(
            appCandidates: appCandidates,
            extensionCandidates: extCandidates
        ) { candidate in
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil
        }
        #endif
    }

    private static func readBundleAppGroupCandidates(at bundleURL: URL) -> BundleAppGroupCandidates {
        let altGroups = (Bundle(url: bundleURL)?.infoDictionary?["ALTAppGroups"] as? [String]) ?? []
        var profileGroups: [String] = []
        let provisionURL = bundleURL.appendingPathComponent("embedded.mobileprovision")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: provisionURL.path),
           let size = (attrs[.size] as? NSNumber)?.intValue,
           size > 0, size <= maxProvisioningProfileBytes,
           let data = try? Data(contentsOf: provisionURL) {
            profileGroups = extractAppGroupsFromProvisioningProfileData(data)
        }
        return BundleAppGroupCandidates(altAppGroups: altGroups, profileAppGroups: profileGroups)
    }

    /// Pure deterministic selector shared by both Main App and Widget Extension so differing array orders
    /// in `ALTAppGroups` or `embedded.mobileprovision` always converge on the exact same App Group
    /// and never leak widget data into an unrelated App Group or a single-sided group.
    internal static func selectSharedAppGroupIdentifier(
        appCandidates: BundleAppGroupCandidates,
        extensionCandidates: BundleAppGroupCandidates,
        isAccessible: (String) -> Bool
    ) -> String? {
        func normalize(_ list: [String]) -> [String] {
            var seen = Set<String>()
            var out: [String] = []
            for raw in list.prefix(32) {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("group."),
                      trimmed.count > 6,
                      trimmed.count <= 255,
                      !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
                      seen.insert(trimmed).inserted else {
                    continue
                }
                out.append(trimmed)
            }
            return out
        }

        // Strict canonical ownership check (zero broad substring matching):
        // 1) Exact official group ID: `group.com.duke486.pixez.ipad`
        // 2) Official team-suffixed re-sign variant: `group.com.duke486.pixez.ipad.<TEAM_OR_SUFFIX>`
        // 3) Official team-prefixed re-sign variant: `group.<SINGLE_SEGMENT>.com.duke486.pixez.ipad`
        let canonicalCore = "com.duke486.pixez.ipad"
        func isValidIdentifierSegment(_ s: Substring) -> Bool {
            !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
        func isTrustedPixAPGroup(_ id: String) -> Bool {
            if id == defaultAppGroupIdentifier { return true }
            let suffixPrefix = defaultAppGroupIdentifier + "."
            if id.hasPrefix(suffixPrefix) {
                let suffix = id.dropFirst(suffixPrefix.count)
                return isValidIdentifierSegment(suffix)
            }
            let prefixedStart = "group."
            let prefixedEnd = "." + canonicalCore
            if id.hasPrefix(prefixedStart) && id.hasSuffix(prefixedEnd) {
                let mid = id.dropFirst(prefixedStart.count).dropLast(prefixedEnd.count)
                return isValidIdentifierSegment(mid)
            }
            return false
        }

        func priorityRank(_ id: String) -> Int {
            if id == defaultAppGroupIdentifier { return 0 }
            if id.hasPrefix(defaultAppGroupIdentifier + ".") { return 1 }
            if isTrustedPixAPGroup(id) { return 2 }
            return 3
        }

        let normAppAll = normalize(appCandidates.all)
        let normExtAll = normalize(extensionCandidates.all)
        let normAppAlt = Set(normalize(appCandidates.altAppGroups))
        let normExtAlt = Set(normalize(extensionCandidates.altAppGroups))
        let sharedExplicitAltGroups = normAppAlt.intersection(normExtAlt)

        // When neither side has embedded provisioning / ALTAppGroups metadata (e.g. simulator or stripped local build),
        // only allow the exact official App Group if accessible.
        if normAppAll.isEmpty && normExtAll.isEmpty {
            return isAccessible(defaultAppGroupIdentifier) ? defaultAppGroupIdentifier : nil
        }

        let bothSidesPresent = !normAppAll.isEmpty && !normExtAll.isEmpty
        let trusted: [String]
        if bothSidesPresent {
            let extSet = Set(normExtAll)
            let intersection = normAppAll.filter { extSet.contains($0) }
            // Only permit groups in the intersection that strictly match PixAP's canonical group/re-sign forms
            // OR were explicitly mapped in BOTH bundles' `ALTAppGroups` by a sideload signer.
            trusted = intersection
                .filter { isTrustedPixAPGroup($0) || sharedExplicitAltGroups.contains($0) }
                .sorted { lhs, rhs in
                    let rL = priorityRank(lhs)
                    let rR = priorityRank(rhs)
                    if rL != rR { return rL < rR }
                    return lhs < rhs
                }
        } else {
            // When one side's provisioning/ALTAppGroups metadata is missing, NEVER trust a non-official
            // candidate from the other side; only allow the exact official group ID if listed and accessible.
            let singlePool = !normAppAll.isEmpty ? normAppAll : normExtAll
            trusted = singlePool.contains(defaultAppGroupIdentifier) ? [defaultAppGroupIdentifier] : []
        }

        for candidate in trusted where isAccessible(candidate) {
            return candidate
        }
        return nil
    }

    /// Convenience overload used by tests when passing flat profile candidates.
    internal static func selectSharedAppGroupIdentifier(
        appCandidates: [String],
        extensionCandidates: [String],
        isAccessible: (String) -> Bool
    ) -> String? {
        selectSharedAppGroupIdentifier(
            appCandidates: BundleAppGroupCandidates(altAppGroups: [], profileAppGroups: appCandidates),
            extensionCandidates: BundleAppGroupCandidates(altAppGroups: [], profileAppGroups: extensionCandidates),
            isAccessible: isAccessible
        )
    }

    /// Extracts `Entitlements["com.apple.security.application-groups"]` from raw CMS `embedded.mobileprovision` bytes,
    /// scanning across any non-entitlement XML fragments up to `maxProvisioningProfileBytes`.
    internal static func extractAppGroupsFromProvisioningProfileData(_ data: Data) -> [String] {
        guard !data.isEmpty, data.count <= maxProvisioningProfileBytes else { return [] }
        let startMarker = Data("<?xml".utf8)
        let endMarker = Data("</plist>".utf8)
        var searchStart = data.startIndex
        while searchStart < data.endIndex,
              let startRange = data.range(of: startMarker, in: searchStart..<data.endIndex),
              let endRange = data.range(of: endMarker, in: startRange.lowerBound..<data.endIndex) {
            let plistData = data.subdata(in: startRange.lowerBound..<endRange.upperBound)
            if let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
               let entitlements = plist["Entitlements"] as? [String: Any],
               let groups = entitlements["com.apple.security.application-groups"] as? [String] {
                return Array(groups.prefix(32))
            }
            searchStart = endRange.upperBound
        }
        return []
    }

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
            ?? StorageLocations.resolvedSharedAppGroupIdentifier.flatMap {
                FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
            }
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
