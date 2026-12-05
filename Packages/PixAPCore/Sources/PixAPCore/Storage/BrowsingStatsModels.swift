import Foundation

// MARK: - Browsing Statistics Core Models (100% Local, Per-Account Isolated)

// 用户决策：按 Pixiv 账号隔离统计（登录账号为 "user:<userId>"，未登录游客为 "guest"）。
public enum BrowsingStatsAccountScope {
    public static let guestKey = "guest"

    public static func key(forUserId userId: String?) -> String {
        guard let trimmed = userId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return guestKey
        }
        return "user:\(trimmed)"
    }
}

public enum StatsContentType: Int, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case illust = 0
    case manga = 1
    case ugoira = 2
    case novel = 3

    public var id: Int { rawValue }
}

public enum StatsTimeScope: Int, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case week = 0
    case month = 1
    case year = 2
    case all = 3

    public var id: Int { rawValue }
}

public enum StatsChronotype: String, Codable, Sendable, Equatable {
    case earlyBird
    case daylight
    case twilight
    case nightOwl
}

public struct StatsTagInput: Codable, Equatable, Sendable {
    public var name: String
    public var translatedName: String?

    public init(name: String, translatedName: String? = nil) {
        self.name = name
        self.translatedName = translatedName
    }
}

public struct StatsViewEventRecord: Codable, Equatable, Sendable {
    public var accountKey: String
    public var contentType: StatsContentType
    public var workId: Int
    public var authorId: Int
    public var authorName: String
    public var authorAvatarUrl: String
    public var isR18: Bool
    public var isAI: Bool
    public var pageCount: Int
    public var textLength: Int
    public var viewedAtMs: Int64
    public var localDay: String
    public var localMonth: String
    public var localHour: Int
    public var tags: [StatsTagInput]

    public init(
        accountKey: String,
        contentType: StatsContentType,
        workId: Int,
        authorId: Int,
        authorName: String,
        authorAvatarUrl: String,
        isR18: Bool,
        isAI: Bool,
        pageCount: Int,
        textLength: Int,
        viewedAtMs: Int64,
        localDay: String,
        localMonth: String,
        localHour: Int,
        tags: [StatsTagInput]
    ) {
        self.accountKey = accountKey
        self.contentType = contentType
        self.workId = workId
        self.authorId = authorId
        self.authorName = authorName
        self.authorAvatarUrl = authorAvatarUrl
        self.isR18 = isR18
        self.isAI = isAI
        self.pageCount = pageCount
        self.textLength = textLength
        self.viewedAtMs = viewedAtMs
        self.localDay = localDay
        self.localMonth = localMonth
        self.localHour = localHour
        self.tags = tags
    }
}

public struct StatsUsageSessionRecord: Codable, Equatable, Sendable {
    public var accountKey: String
    public var startedAtMs: Int64
    public var endedAtMs: Int64
    public var durationSec: Int
    public var localDay: String
    public var localMonth: String
    public var localHour: Int

    public init(
        accountKey: String,
        startedAtMs: Int64,
        endedAtMs: Int64,
        durationSec: Int,
        localDay: String,
        localMonth: String,
        localHour: Int
    ) {
        self.accountKey = accountKey
        self.startedAtMs = startedAtMs
        self.endedAtMs = endedAtMs
        self.durationSec = durationSec
        self.localDay = localDay
        self.localMonth = localMonth
        self.localHour = localHour
    }
}

public struct StatsHiddenTagRecord: Codable, Equatable, Sendable, Identifiable {
    public var accountKey: String
    public var tagName: String
    public var createdAtMs: Int64

    public var id: String { "\(accountKey)::\(tagName.lowercased())" }

    public init(accountKey: String, tagName: String, createdAtMs: Int64) {
        self.accountKey = accountKey
        self.tagName = tagName
        self.createdAtMs = createdAtMs
    }
}

public struct BrowsingStatsExportPayload: Codable, Equatable, Sendable {
    public static let formatIdentifier = "pixap_browsing_stats"

    public var backupFormat: String = BrowsingStatsExportPayload.formatIdentifier
    public var schemaVersion: Int = 1
    public var exportedAt: Date = Date()
    public var events: [StatsViewEventRecord]
    public var sessions: [StatsUsageSessionRecord]
    public var hiddenTags: [StatsHiddenTagRecord]

    public init(
        backupFormat: String = BrowsingStatsExportPayload.formatIdentifier,
        schemaVersion: Int = 1,
        exportedAt: Date = Date(),
        events: [StatsViewEventRecord],
        sessions: [StatsUsageSessionRecord],
        hiddenTags: [StatsHiddenTagRecord]
    ) {
        self.backupFormat = backupFormat
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.events = events
        self.sessions = sessions
        self.hiddenTags = hiddenTags
    }
}

// MARK: - Aggregated Dashboard / Replay / Poster Snapshot Models

public struct StatsTrendPoint: Equatable, Sendable, Identifiable {
    public var key: String        // "YYYY-MM-DD" or "YYYY-MM"
    public var label: String      // Short axis label ("Mon", "12", "5月", etc.)
    public var detailLabel: String // Tooltip label ("2026-11-18" / "2026-11")
    public var views: Int
    public var usageMinutes: Double

    public var id: String { key }

    public init(
        key: String,
        label: String,
        detailLabel: String,
        views: Int,
        usageMinutes: Double
    ) {
        self.key = key
        self.label = label
        self.detailLabel = detailLabel
        self.views = views
        self.usageMinutes = usageMinutes
    }
}

public struct StatsHourlyBucket: Equatable, Sendable, Identifiable {
    public var hour: Int          // 0...23
    public var views: Int
    public var usageSeconds: Int
    public var score: Double      // Normalized 0...1 activity intensity

    public var id: Int { hour }

    public init(hour: Int, views: Int, usageSeconds: Int, score: Double) {
        self.hour = hour
        self.views = views
        self.usageSeconds = usageSeconds
        self.score = score
    }
}

public struct StatsContentBreakdown: Equatable, Sendable {
    public var illustCount: Int
    public var mangaCount: Int
    public var ugoiraCount: Int
    public var novelCount: Int
    public var novelWordsRead: Int

    public var total: Int { illustCount + mangaCount + ugoiraCount + novelCount }

    public init(
        illustCount: Int = 0,
        mangaCount: Int = 0,
        ugoiraCount: Int = 0,
        novelCount: Int = 0,
        novelWordsRead: Int = 0
    ) {
        self.illustCount = illustCount
        self.mangaCount = mangaCount
        self.ugoiraCount = ugoiraCount
        self.novelCount = novelCount
        self.novelWordsRead = novelWordsRead
    }
}

public struct StatsAIBreakdown: Equatable, Sendable {
    public var handDrawnCount: Int
    public var aiCount: Int

    public var total: Int { handDrawnCount + aiCount }
    public var handDrawnShare: Double {
        total > 0 ? Double(handDrawnCount) / Double(total) : 0
    }
    public var aiShare: Double {
        total > 0 ? Double(aiCount) / Double(total) : 0
    }

    public init(handDrawnCount: Int = 0, aiCount: Int = 0) {
        self.handDrawnCount = handDrawnCount
        self.aiCount = aiCount
    }
}

public struct StatsTagRank: Equatable, Sendable, Identifiable {
    public var name: String
    public var translatedName: String?
    public var count: Int
    public var share: Double

    public var id: String { name }

    public var displayTitle: String {
        if let tr = translatedName?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
            return tr
        }
        return name
    }

    public var secondarySubtitle: String? {
        guard let tr = translatedName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tr.isEmpty,
              tr.caseInsensitiveCompare(name) != .orderedSame else {
            return nil
        }
        return name
    }

    public init(name: String, translatedName: String?, count: Int, share: Double) {
        self.name = name
        self.translatedName = translatedName
        self.count = count
        self.share = share
    }
}

public struct StatsMonthlyTagShift: Equatable, Sendable, Identifiable {
    public var monthKey: String          // "YYYY-MM"
    public var topTagName: String
    public var topTagTranslatedName: String?
    public var topTagCount: Int
    public var runnerUpTagName: String?
    public var runnerUpTranslatedName: String?
    public var totalTaggedViews: Int

    public var id: String { monthKey }

    public var displayTopTag: String {
        if let tr = topTagTranslatedName?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
            return tr
        }
        return topTagName
    }

    public var displayRunnerUpTag: String? {
        if let tr = runnerUpTranslatedName?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
            return tr
        }
        return runnerUpTagName
    }

    public init(
        monthKey: String,
        topTagName: String,
        topTagTranslatedName: String?,
        topTagCount: Int,
        runnerUpTagName: String?,
        runnerUpTranslatedName: String?,
        totalTaggedViews: Int
    ) {
        self.monthKey = monthKey
        self.topTagName = topTagName
        self.topTagTranslatedName = topTagTranslatedName
        self.topTagCount = topTagCount
        self.runnerUpTagName = runnerUpTagName
        self.runnerUpTranslatedName = runnerUpTranslatedName
        self.totalTaggedViews = totalTaggedViews
    }
}

public struct StatsAuthorRank: Equatable, Sendable, Identifiable {
    public var authorId: Int
    public var authorName: String
    public var avatarUrl: String
    public var viewCount: Int
    public var uniqueWorkCount: Int

    public var id: Int { authorId }

    public init(
        authorId: Int,
        authorName: String,
        avatarUrl: String,
        viewCount: Int,
        uniqueWorkCount: Int
    ) {
        self.authorId = authorId
        self.authorName = authorName
        self.avatarUrl = avatarUrl
        self.viewCount = viewCount
        self.uniqueWorkCount = uniqueWorkCount
    }
}

public struct StatsSnapshot: Equatable, Sendable {
    public var accountKey: String
    public var scope: StatsTimeScope
    public var anchorDate: Date
    public var hideR18: Bool
    public var hasAnyRawDataInAccount: Bool

    public var totalUniqueWorks: Int
    public var totalViews: Int
    public var totalUsageSeconds: Int
    public var activeDays: Int
    public var longestStreakDays: Int
    public var peakDayKey: String?
    public var peakDayViews: Int
    public var uniqueTagsCount: Int
    public var uniqueAuthorsCount: Int

    public var trendPoints: [StatsTrendPoint]
    public var hourlyActivity: [StatsHourlyBucket]
    public var peakWindowStartHour: Int
    public var peakWindowEndHour: Int
    public var chronotype: StatsChronotype

    public var contentBreakdown: StatsContentBreakdown
    public var aiBreakdown: StatsAIBreakdown
    public var topTags: [StatsTagRank]
    public var monthlyTopTags: [StatsMonthlyTagShift]
    public var topAuthors: [StatsAuthorRank]

    public var isEmptyInScope: Bool {
        totalViews == 0 && totalUsageSeconds == 0
    }

    public var averageDailyMinutes: Double {
        guard activeDays > 0 else { return 0 }
        return (Double(totalUsageSeconds) / 60.0) / Double(activeDays)
    }

    public var peakWindowFormatted: String {
        String(format: "%02d:00–%02d:00", peakWindowStartHour, peakWindowEndHour % 24)
    }

    public init(
        accountKey: String,
        scope: StatsTimeScope,
        anchorDate: Date,
        hideR18: Bool,
        hasAnyRawDataInAccount: Bool,
        totalUniqueWorks: Int,
        totalViews: Int,
        totalUsageSeconds: Int,
        activeDays: Int,
        longestStreakDays: Int,
        peakDayKey: String?,
        peakDayViews: Int,
        uniqueTagsCount: Int,
        uniqueAuthorsCount: Int,
        trendPoints: [StatsTrendPoint],
        hourlyActivity: [StatsHourlyBucket],
        peakWindowStartHour: Int,
        peakWindowEndHour: Int,
        chronotype: StatsChronotype,
        contentBreakdown: StatsContentBreakdown,
        aiBreakdown: StatsAIBreakdown,
        topTags: [StatsTagRank],
        monthlyTopTags: [StatsMonthlyTagShift],
        topAuthors: [StatsAuthorRank]
    ) {
        self.accountKey = accountKey
        self.scope = scope
        self.anchorDate = anchorDate
        self.hideR18 = hideR18
        self.hasAnyRawDataInAccount = hasAnyRawDataInAccount
        self.totalUniqueWorks = totalUniqueWorks
        self.totalViews = totalViews
        self.totalUsageSeconds = totalUsageSeconds
        self.activeDays = activeDays
        self.longestStreakDays = longestStreakDays
        self.peakDayKey = peakDayKey
        self.peakDayViews = peakDayViews
        self.uniqueTagsCount = uniqueTagsCount
        self.uniqueAuthorsCount = uniqueAuthorsCount
        self.trendPoints = trendPoints
        self.hourlyActivity = hourlyActivity
        self.peakWindowStartHour = peakWindowStartHour
        self.peakWindowEndHour = peakWindowEndHour
        self.chronotype = chronotype
        self.contentBreakdown = contentBreakdown
        self.aiBreakdown = aiBreakdown
        self.topTags = topTags
        self.monthlyTopTags = monthlyTopTags
        self.topAuthors = topAuthors
    }
}

// MARK: - Tag Noise & Privacy Filter

// 用户决策：自动过滤 users入り 等热度噪音标签，且隐私模式隐藏 R-18 标签，支持用户自定义屏蔽任意标签。
public enum BrowsingStatsNoiseFilter {
    private static let usersBookmarkRegex = try! NSRegularExpression(
        pattern: #"^(?:[0-9０-９]+\s*)?users(?:入り|入|ブックマーク)?$|^\d+\s*bookmarks?$"#,
        options: [.caseInsensitive]
    )

    private static let r18ExactLowercased: Set<String> = [
        "r-18", "r18", "r-18g", "r18g", "nsfw", "r-18小説", "r-18漫画", "r18小说", "r18漫画",
    ]

    public static func isUsersNoiseTag(_ rawName: String) -> Bool {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let ns = trimmed as NSString
        let range = NSRange(location: 0, length: ns.length)
        if usersBookmarkRegex.firstMatch(in: trimmed, range: range) != nil {
            return true
        }
        return false
    }

    public static func isR18Tag(_ rawName: String, translatedName: String? = nil) -> Bool {
        let lower = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if r18ExactLowercased.contains(lower) || lower.hasPrefix("r-18") || lower.hasPrefix("r18") {
            return true
        }
        if let tr = translatedName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !tr.isEmpty {
            if r18ExactLowercased.contains(tr) || tr.hasPrefix("r-18") || tr.hasPrefix("r18") {
                return true
            }
        }
        return false
    }

    public static func shouldExcludeTag(
        name: String,
        translatedName: String?,
        hideR18: Bool,
        hiddenTagsLowercased: Set<String>
    ) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if isUsersNoiseTag(trimmed) { return true }
        if hideR18 && isR18Tag(trimmed, translatedName: translatedName) { return true }
        if hiddenTagsLowercased.contains(trimmed.lowercased()) { return true }
        if let tr = translatedName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !tr.isEmpty,
           hiddenTagsLowercased.contains(tr) {
            return true
        }
        return false
    }
}
