import Foundation

// MARK: - Subscription Lists Domain Models (`PixAPCore`, platform-agnostic)

public extension Notification.Name {
    static let pixapSubscriptionListsDidChange = Notification.Name("com.duke486.pixap.subscriptionListsDidChange")
}

/// Sampling, throttling & visual warning thresholds for Subscription Lists.
public enum SubscriptionListLimits {
    /// Show a subtle triangle notice once a list exceeds this many sources (browsing variety degrades, not network safety).
    public static let softWarningSourceCount = 12
    /// Only used as a runaway sanity ceiling for corrupted backups (never restricts normal user lists).
    public static let maxSourcesPerList = 10_000
    /// Only used as a runaway sanity ceiling for corrupted backups.
    public static let maxListsPerAccount = 10_000
    /// Minimum interval between automatic cover refreshes for an already-populated 4-grid cover.
    public static let coverRefreshCooldownSeconds: TimeInterval = 6 * 3600
    /// Initial first-screen fast-start randomly samples 3–4 sources regardless of total pool size.
    public static let initialWaveMinSources = 3
    public static let initialWaveMaxSources = 4
    /// Global concurrency ceiling inside the feed engine.
    public static let maxConcurrentSourceRequests = 2
    /// Minimum spacing between consecutive source requests (200 ms).
    public static let interRequestThrottleNanoseconds: UInt64 = 200_000_000
    /// Soft cap for the very first screen emission so the viewport locks crisply while the rest mixes below.
    public static let firstScreenMaxItems = 24
    /// Maximum cached cover URLs per list (2x2 grid).
    public static let maxCoverURLs = 4
}

public enum SubscriptionListMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case illust = "illust"
    case novel = "novel"

    public var id: String { rawValue }
}

public struct SubscriptionTagItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Stored canonical raw tag name (Japanese tag name or user's raw custom query).
    public var rawName: String
    /// Optional cached translated/bilingual display label.
    public var displayName: String?

    public var id: String { Self.canonicalKey(rawName) }

    public init(rawName: String, displayName: String? = nil) {
        let trimmedRaw = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDisplay = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rawName = trimmedRaw
        if let trimmedDisplay, !trimmedDisplay.isEmpty, trimmedDisplay.caseInsensitiveCompare(trimmedRaw) != .orderedSame {
            self.displayName = trimmedDisplay
        } else {
            self.displayName = nil
        }
    }

    public static func canonicalKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping
            .lowercased()
    }
}

public struct SubscriptionCreatorItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var userId: Int
    public var name: String
    public var avatarURL: String?

    public var id: Int { userId }

    public init(userId: Int, name: String, avatarURL: String? = nil) {
        self.userId = userId
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmedName.isEmpty ? "ID \(userId)" : trimmedName
        let trimmedAvatar = avatarURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedAvatar, Self.isAllowedRemoteCoverURL(trimmedAvatar) {
            self.avatarURL = trimmedAvatar
        } else {
            self.avatarURL = nil
        }
    }

    public static func isAllowedRemoteCoverURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("assets/demo/") {
            return !trimmed.contains("..") && !trimmed.contains("\\")
        }
        if lower.hasPrefix("demo://") {
            return trimmed.count > "demo://".count && !trimmed.contains("..")
        }
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            guard let comps = URLComponents(string: trimmed),
                  let host = comps.host, !host.isEmpty else {
                return false
            }
            return true
        }
        return false
    }
}

public enum SubscriptionDateRangePreset: String, Codable, CaseIterable, Sendable {
    case all = "all"
    case withinDay = "day"
    case withinWeek = "week"
    case withinMonth = "month"
    case withinHalfYear = "half_year"
    case withinYear = "year"

    public func startDate(relativeTo now: Date = Date()) -> Date? {
        let cal = Calendar(identifier: .gregorian)
        switch self {
        case .all:
            return nil
        case .withinDay:
            return cal.date(byAdding: .day, value: -1, to: now)
        case .withinWeek:
            return cal.date(byAdding: .day, value: -7, to: now)
        case .withinMonth:
            return cal.date(byAdding: .month, value: -1, to: now)
        case .withinHalfYear:
            return cal.date(byAdding: .month, value: -6, to: now)
        case .withinYear:
            return cal.date(byAdding: .year, value: -1, to: now)
        }
    }
}

/// Controls how multiple tags in a subscription list are combined during search and filtering.
public enum SubscriptionTagMatchMode: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    /// Default: match any tag (each tag is queried with AND `mustIncludeKeywords`, then OR-mixed across sources).
    case any
    /// Match all tags (all tags and `mustIncludeKeywords` form a single unified AND query & filter).
    case all
}

/// Per-list filter settings aligned with PixAP search filters plus "must include" keywords.
public struct SubscriptionFilterConfig: Codable, Equatable, Hashable, Sendable {
    /// How multiple tags in the list combine (`any` = OR across tags with AND must-include; `all` = AND across all tags + must-include).
    public var tagMatchMode: SubscriptionTagMatchMode
    /// All listed keywords must appear in the work's title or tags (case-insensitive NFKC match).
    public var mustIncludeKeywords: [String]
    /// Minimum bookmark count threshold (`users入り`, 0 = no limit).
    public var minBookmarks: Int
    /// AI three-state filter: `0` = all (incl. AI), `1` = human only, `2` = AI only.
    public var aiFilterType: Int
    /// Relative publish-date window.
    public var dateRange: SubscriptionDateRangePreset
    /// Search target passed to Pixiv tag search (`partial_match_for_tags` / `exact_match_for_tags` / `title_and_caption`).
    public var searchTarget: String

    public init(
        tagMatchMode: SubscriptionTagMatchMode = .any,
        mustIncludeKeywords: [String] = [],
        minBookmarks: Int = 0,
        aiFilterType: Int = 0,
        dateRange: SubscriptionDateRangePreset = .all,
        searchTarget: String = "partial_match_for_tags"
    ) {
        self.tagMatchMode = tagMatchMode
        self.mustIncludeKeywords = Self.sanitizedKeywords(mustIncludeKeywords)
        self.minBookmarks = max(0, minBookmarks)
        self.aiFilterType = (0...2).contains(aiFilterType) ? aiFilterType : 0
        self.dateRange = dateRange
        let allowedTargets: Set<String> = ["partial_match_for_tags", "exact_match_for_tags", "title_and_caption"]
        self.searchTarget = allowedTargets.contains(searchTarget) ? searchTarget : "partial_match_for_tags"
    }

    private enum CodingKeys: String, CodingKey {
        case tagMatchMode
        case mustIncludeKeywords
        case minBookmarks
        case aiFilterType
        case dateRange
        case searchTarget
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let tagMatchMode = try c.decodeIfPresent(SubscriptionTagMatchMode.self, forKey: .tagMatchMode) ?? .any
        let mustIncludeKeywords = try c.decodeIfPresent([String].self, forKey: .mustIncludeKeywords) ?? []
        let minBookmarks = try c.decodeIfPresent(Int.self, forKey: .minBookmarks) ?? 0
        let aiFilterType = try c.decodeIfPresent(Int.self, forKey: .aiFilterType) ?? 0
        let dateRange = try c.decodeIfPresent(SubscriptionDateRangePreset.self, forKey: .dateRange) ?? .all
        let searchTarget = try c.decodeIfPresent(String.self, forKey: .searchTarget) ?? "partial_match_for_tags"
        self.init(
            tagMatchMode: tagMatchMode,
            mustIncludeKeywords: mustIncludeKeywords,
            minBookmarks: minBookmarks,
            aiFilterType: aiFilterType,
            dateRange: dateRange,
            searchTarget: searchTarget
        )
    }

    public var isDefault: Bool {
        tagMatchMode == .any
            && mustIncludeKeywords.isEmpty
            && minBookmarks == 0
            && aiFilterType == 0
            && dateRange == .all
            && searchTarget == "partial_match_for_tags"
    }

    public static func sanitizedKeywords(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = SubscriptionTagItem.canonicalKey(trimmed)
            if seen.insert(key).inserted {
                out.append(trimmed)
            }
        }
        return out
    }
}

public enum SubscriptionCoverDisplay: Equatable, Sendable {
    case quad([String])
    case single(String)
    case emptyKaomoji(String)
}

/// Structured, collision-free signature of a subscription list's source & filter semantics.
public struct SubscriptionListContentSignature: Codable, Equatable, Hashable, Sendable {
    public let listId: UUID
    public let mode: SubscriptionListMode
    public let tagIds: [String]
    public let creatorIds: [Int]
    public let blockedKeywords: [String]
    public let filter: SubscriptionFilterConfig

    public init(list: SubscriptionList) {
        self.listId = list.id
        self.mode = list.mode
        self.tagIds = list.tags.map(\.id)
        self.creatorIds = list.creators.map(\.userId)
        self.blockedKeywords = list.blockedKeywords
        self.filter = list.filter
    }
}

public struct SubscriptionList: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var mode: SubscriptionListMode
    public var tags: [SubscriptionTagItem]
    public var creators: [SubscriptionCreatorItem]
    public var blockedKeywords: [String]
    public var filter: SubscriptionFilterConfig
    /// Up to 4 canonical remote cover URLs (`https://` / `http://` / `demo://`), never local sandbox file paths.
    public var coverURLs: [String]
    public var coverUpdatedAtMs: Int64
    /// macOS-only sidebar pinning state (persisted across launches & backups).
    public var isPinnedToMacSidebar: Bool
    public var sortOrder: Int
    public var isDefaultSeed: Bool
    public var createdAtMs: Int64
    public var updatedAtMs: Int64

    public init(
        id: UUID = UUID(),
        name: String,
        mode: SubscriptionListMode = .illust,
        tags: [SubscriptionTagItem] = [],
        creators: [SubscriptionCreatorItem] = [],
        blockedKeywords: [String] = [],
        filter: SubscriptionFilterConfig = SubscriptionFilterConfig(),
        coverURLs: [String] = [],
        coverUpdatedAtMs: Int64 = 0,
        isPinnedToMacSidebar: Bool = false,
        sortOrder: Int = 0,
        isDefaultSeed: Bool = false,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.mode = mode
        self.tags = Self.deduplicatedTags(tags)
        self.creators = Self.deduplicatedCreators(creators)
        self.blockedKeywords = SubscriptionFilterConfig.sanitizedKeywords(blockedKeywords)
        self.filter = filter
        self.coverURLs = Self.sanitizedCoverURLs(coverURLs)
        self.coverUpdatedAtMs = coverUpdatedAtMs
        self.isPinnedToMacSidebar = isPinnedToMacSidebar
        self.sortOrder = sortOrder
        self.isDefaultSeed = isDefaultSeed
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }

    public var sourceCount: Int { tags.count + creators.count }
    public var isEmptySources: Bool { tags.isEmpty && creators.isEmpty }
    public var isOverSoftWarningLimit: Bool { sourceCount > SubscriptionListLimits.softWarningSourceCount }
    public var isAtHardLimit: Bool { sourceCount >= SubscriptionListLimits.maxSourcesPerList }
    public var contentSignature: SubscriptionListContentSignature { SubscriptionListContentSignature(list: self) }

    public static let emptyKaomojis: [String] = [
        "(・ω・)",
        "(´・ω・`)",
        "(=・ω・=)",
        "(｡･ω･｡)",
        "( ˘ω˘ )",
    ]

    public var emptyKaomoji: String {
        let bytes = id.uuid
        let hash = Int(bytes.0) ^ Int(bytes.1) ^ Int(bytes.15)
        return Self.emptyKaomojis[abs(hash) % Self.emptyKaomojis.count]
    }

    /// Square cover rule:
    /// - >= 4 valid covers -> 2x2 quad collage
    /// - 1...3 valid covers -> single cover image
    /// - 0 covers (or empty list) -> cute kaomoji
    public var coverDisplay: SubscriptionCoverDisplay {
        guard !isEmptySources else { return .emptyKaomoji(emptyKaomoji) }
        let valid = Self.sanitizedCoverURLs(coverURLs)
        if valid.count >= 4 {
            return .quad(Array(valid.prefix(4)))
        }
        if let first = valid.first {
            return .single(first)
        }
        return .emptyKaomoji(emptyKaomoji)
    }

    public static func deduplicatedTags(_ items: [SubscriptionTagItem]) -> [SubscriptionTagItem] {
        var seen = Set<String>()
        var result: [SubscriptionTagItem] = []
        for item in items where !item.rawName.isEmpty {
            let key = item.id
            if seen.insert(key).inserted {
                result.append(item)
            }
        }
        return result
    }

    public static func deduplicatedCreators(_ items: [SubscriptionCreatorItem]) -> [SubscriptionCreatorItem] {
        var seen = Set<Int>()
        var result: [SubscriptionCreatorItem] = []
        for item in items where item.userId > 0 {
            if seen.insert(item.userId).inserted {
                result.append(item)
            }
        }
        return result
    }

    public static func sanitizedCoverURLs(_ urls: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in urls {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, SubscriptionCreatorItem.isAllowedRemoteCoverURL(trimmed) else { continue }
            if seen.insert(trimmed).inserted {
                out.append(trimmed)
                if out.count >= SubscriptionListLimits.maxCoverURLs {
                    break
                }
            }
        }
        return out
    }
}

public enum SubscriptionListStoreError: Error, LocalizedError, Equatable, Sendable {
    case listNotFound
    case listLimitReached(max: Int)
    case sourceLimitReached(max: Int)
    case emptyTagName
    case invalidCreatorId
    case corruptedStoredData
    case unsupportedBackupVersion(Int)
    case invalidBackupData(String)

    public var errorDescription: String? {
        switch self {
        case .listNotFound:
            return "Subscription list not found"
        case .listLimitReached(let max):
            return "Maximum \(max) subscription lists reached"
        case .sourceLimitReached(let max):
            return "Maximum \(max) tags and creators per list reached"
        case .emptyTagName:
            return "Tag cannot be empty"
        case .invalidCreatorId:
            return "Invalid creator ID"
        case .corruptedStoredData:
            return "Corrupted subscription list record in database"
        case .unsupportedBackupVersion(let ver):
            return "Unsupported subscription backup schema version \(ver)"
        case .invalidBackupData(let detail):
            return detail
        }
    }

    /// Maps typed store errors to user-facing localized text across all 5 app languages.
    public func localizedMessage(language: AppLanguage) -> String {
        switch self {
        case .listNotFound:
            return PixAPL10n.text("subscription_list_not_found", language: language, fallback: "未找到该订阅清单")
        case .listLimitReached(let max):
            return String(
                format: PixAPL10n.text("subscription_list_limit_error_format", language: language, fallback: "最多创建 %d 个订阅清单"),
                max
            )
        case .sourceLimitReached(let max):
            return String(
                format: PixAPL10n.text("subscription_source_limit_reached", language: language, fallback: "单个清单最多添加 %d 个标签或作者"),
                max
            )
        case .emptyTagName, .invalidCreatorId, .corruptedStoredData, .unsupportedBackupVersion, .invalidBackupData:
            return PixAPL10n.text("failed", language: language, fallback: "操作失败")
        }
    }
}

/// Portable JSON snapshot used by `AppSettingsBackup` full backup export/import.
public struct SubscriptionListsBackupSnapshot: Codable, Equatable, Sendable {
    public static let formatIdentifier = "pixap_subscription_lists_v1"

    public struct AccountLists: Codable, Equatable, Sendable {
        public let accountKey: String
        public let lists: [SubscriptionList]

        public init(accountKey: String, lists: [SubscriptionList]) {
            self.accountKey = accountKey
            self.lists = lists
        }
    }

    public let backupFormat: String
    public let schemaVersion: Int
    public let accounts: [AccountLists]

    public init(
        backupFormat: String = Self.formatIdentifier,
        schemaVersion: Int = 1,
        accounts: [AccountLists]
    ) {
        self.backupFormat = backupFormat
        self.schemaVersion = schemaVersion
        self.accounts = accounts
    }
}
