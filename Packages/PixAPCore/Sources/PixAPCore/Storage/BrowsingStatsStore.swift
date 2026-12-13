import Foundation

// MARK: - Local SQLite Browsing Statistics Store (`browsing_stats.db`)

// 用户决策：纯本地 SQLite 存储统计数据，按 Pixiv 账号隔离，支持 30 分钟浏览防刷、跨整点时长切片、热度噪音词过滤与隐私隐藏 R-18。
public final class BrowsingStatsStore: @unchecked Sendable {
    public static let filename = "browsing_stats.db"
    public static let defaultDedupWindowMs: Int64 = 30 * 60 * 1000 // 30 minutes
    public static let minSessionSeconds = 2
    public static let maxSessionSeconds = 12 * 3600

    private let path: String
    private let connLock = NSLock()
    private var connection: SQLiteConnection?

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    public init(path: String) {
        self.path = path
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock {
            if let connection { return connection }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 2, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS stats_view_events (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    account_key TEXT NOT NULL,
                    content_type INTEGER NOT NULL,
                    work_id INTEGER NOT NULL,
                    author_id INTEGER NOT NULL,
                    author_name TEXT NOT NULL,
                    author_avatar_url TEXT NOT NULL,
                    is_r18 INTEGER NOT NULL DEFAULT 0,
                    is_ai INTEGER NOT NULL DEFAULT 0,
                    page_count INTEGER NOT NULL DEFAULT 1,
                    text_length INTEGER NOT NULL DEFAULT 0,
                    viewed_at_ms INTEGER NOT NULL,
                    local_day TEXT NOT NULL,
                    local_month TEXT NOT NULL,
                    local_hour INTEGER NOT NULL
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_events_acct_time ON stats_view_events(account_key, viewed_at_ms DESC);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_events_dedup ON stats_view_events(account_key, content_type, work_id, viewed_at_ms DESC);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_events_acct_day ON stats_view_events(account_key, local_day);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_events_acct_month ON stats_view_events(account_key, local_month);")

                try db.execute("""
                CREATE TABLE IF NOT EXISTS stats_view_tags (
                    event_id INTEGER NOT NULL,
                    account_key TEXT NOT NULL,
                    tag_name TEXT NOT NULL,
                    translated_name TEXT,
                    is_r18 INTEGER NOT NULL DEFAULT 0,
                    local_day TEXT NOT NULL,
                    local_month TEXT NOT NULL
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_tags_acct_day ON stats_view_tags(account_key, local_day);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_tags_acct_month ON stats_view_tags(account_key, local_month, tag_name);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_tags_event ON stats_view_tags(event_id);")

                try db.execute("""
                CREATE TABLE IF NOT EXISTS stats_usage_sessions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    account_key TEXT NOT NULL,
                    started_at_ms INTEGER NOT NULL,
                    ended_at_ms INTEGER NOT NULL,
                    duration_sec INTEGER NOT NULL,
                    local_day TEXT NOT NULL,
                    local_month TEXT NOT NULL,
                    local_hour INTEGER NOT NULL
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_sessions_acct_day ON stats_usage_sessions(account_key, local_day);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_sessions_acct_month ON stats_usage_sessions(account_key, local_month);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_sessions_acct_span ON stats_usage_sessions(account_key, started_at_ms, ended_at_ms);")

                try db.execute("""
                CREATE TABLE IF NOT EXISTS stats_hidden_tags (
                    account_key TEXT NOT NULL,
                    tag_name TEXT NOT NULL,
                    created_at_ms INTEGER NOT NULL,
                    PRIMARY KEY (account_key, tag_name)
                );
                """)
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2 {
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_events_acct_day ON stats_view_events(account_key, local_day);")
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_tags_acct_day ON stats_view_tags(account_key, local_day);")
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_stats_sessions_acct_span ON stats_usage_sessions(account_key, started_at_ms, ended_at_ms);")
                }
            })
            connection = c
            return c
        }
    }

    public func close() {
        let old: SQLiteConnection? = connLock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }

    // MARK: - Event & Session Recording

    @discardableResult
    public func recordArtworkView(
        accountKey: String,
        illust: PixivIllust,
        viewedAt: Date = Date(),
        calendar: Calendar = .current,
        dedupWindowMs: Int64 = defaultDedupWindowMs
    ) throws -> Bool {
        let contentType: StatsContentType
        if illust.isUgoira {
            contentType = .ugoira
        } else if illust.isManga {
            contentType = .manga
        } else {
            contentType = .illust
        }
        let tags = illust.tags.map { StatsTagInput(name: $0.name, translatedName: $0.translatedName) }
        return try recordView(
            accountKey: accountKey,
            contentType: contentType,
            workId: illust.id,
            authorId: illust.user.id,
            authorName: illust.user.name,
            authorAvatarUrl: illust.user.profileImageUrls.medium,
            isR18: illust.isNsfw,
            isAI: illust.isAI,
            pageCount: max(1, illust.pageCountNormalized()),
            textLength: 0,
            tags: tags,
            viewedAt: viewedAt,
            calendar: calendar,
            dedupWindowMs: dedupWindowMs
        )
    }

    @discardableResult
    public func recordNovelView(
        accountKey: String,
        novel: PixivNovel,
        viewedAt: Date = Date(),
        calendar: Calendar = .current,
        dedupWindowMs: Int64 = defaultDedupWindowMs
    ) throws -> Bool {
        let tags = novel.tags.map { StatsTagInput(name: $0.name, translatedName: $0.translatedName) }
        return try recordView(
            accountKey: accountKey,
            contentType: .novel,
            workId: novel.id,
            authorId: novel.user.id,
            authorName: novel.user.name,
            authorAvatarUrl: novel.user.profileImageUrls.medium,
            isR18: novel.isR18,
            isAI: novel.isAI,
            pageCount: max(1, novel.pageCount),
            textLength: max(0, novel.textLength),
            tags: tags,
            viewedAt: viewedAt,
            calendar: calendar,
            dedupWindowMs: dedupWindowMs
        )
    }

    @discardableResult
    public func recordView(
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
        tags: [StatsTagInput],
        viewedAt: Date = Date(),
        calendar: Calendar = .current,
        dedupWindowMs: Int64 = defaultDedupWindowMs
    ) throws -> Bool {
        guard workId > 0 else { return false }
        let tsMs = Int64(viewedAt.timeIntervalSince1970 * 1000)
        let (dayKey, monthKey, hour) = Self.localDateKeys(for: viewedAt, calendar: calendar)
        let c = try db()

        return try c.transaction {
            if dedupWindowMs > 0 {
                let cutoff = tsMs - dedupWindowMs
                let recent = try c.query(
                    """
                    SELECT id FROM stats_view_events
                    WHERE account_key = ? AND content_type = ? AND work_id = ?
                      AND viewed_at_ms >= ? AND viewed_at_ms <= ?
                    LIMIT 1;
                    """,
                    params: [
                        .text(accountKey),
                        .int(contentType.rawValue),
                        .int(workId),
                        .int(cutoff),
                        .int(tsMs + dedupWindowMs),
                    ]
                )
                if !recent.isEmpty {
                    return false
                }
            }

            let eventId = try c.execute(
                """
                INSERT INTO stats_view_events (
                    account_key, content_type, work_id, author_id, author_name, author_avatar_url,
                    is_r18, is_ai, page_count, text_length, viewed_at_ms, local_day, local_month, local_hour
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .text(accountKey),
                    .int(contentType.rawValue),
                    .int(workId),
                    .int(authorId),
                    .text(authorName),
                    .text(authorAvatarUrl),
                    .bool(isR18),
                    .bool(isAI),
                    .int(max(1, pageCount)),
                    .int(max(0, textLength)),
                    .int(tsMs),
                    .text(dayKey),
                    .text(monthKey),
                    .int(hour),
                ]
            )

            var seenTagKeys = Set<String>()
            for tag in tags {
                let trimmed = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let dedupKey = trimmed.lowercased()
                guard seenTagKeys.insert(dedupKey).inserted else { continue }
                let trimmedTrans = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalTrans: String? = (trimmedTrans?.isEmpty == false) ? trimmedTrans : nil
                try c.execute(
                    """
                    INSERT INTO stats_view_tags (
                        event_id, account_key, tag_name, translated_name, is_r18, local_day, local_month
                    ) VALUES (?, ?, ?, ?, ?, ?, ?);
                    """,
                    params: [
                        .int(eventId),
                        .text(accountKey),
                        .text(trimmed),
                        .optionalText(finalTrans),
                        .bool(isR18),
                        .text(dayKey),
                        .text(monthKey),
                    ]
                )
            }
            return true
        }
    }

    /// Splits a foreground session cleanly across local hour boundaries so 24-hour rhythms
    /// and cross-midnight day totals remain exact.
    public func recordUsageSession(
        accountKey: String,
        startedAt: Date,
        endedAt: Date,
        calendar: Calendar = .current
    ) throws {
        let totalRaw = endedAt.timeIntervalSince(startedAt)
        guard totalRaw >= Double(Self.minSessionSeconds) else { return }
        let clampedEnd = totalRaw > Double(Self.maxSessionSeconds)
            ? startedAt.addingTimeInterval(Double(Self.maxSessionSeconds))
            : endedAt

        let segments = Self.splitSessionByHour(
            accountKey: accountKey,
            startedAt: startedAt,
            endedAt: clampedEnd,
            calendar: calendar
        )
        guard !segments.isEmpty else { return }

        let c = try db()
        try c.transaction {
            for seg in segments {
                try c.execute(
                    """
                    INSERT INTO stats_usage_sessions (
                        account_key, started_at_ms, ended_at_ms, duration_sec, local_day, local_month, local_hour
                    ) VALUES (?, ?, ?, ?, ?, ?, ?);
                    """,
                    params: [
                        .text(seg.accountKey),
                        .int(seg.startedAtMs),
                        .int(seg.endedAtMs),
                        .int(seg.durationSec),
                        .text(seg.localDay),
                        .text(seg.localMonth),
                        .int(seg.localHour),
                    ]
                )
            }
        }
    }

    // MARK: - Hidden Tag Management

    public func hiddenTags(accountKey: String) throws -> [StatsHiddenTagRecord] {
        let rows = try db().query(
            "SELECT account_key, tag_name, created_at_ms FROM stats_hidden_tags WHERE account_key = ? ORDER BY created_at_ms DESC;",
            params: [.text(accountKey)]
        )
        return rows.map {
            StatsHiddenTagRecord(
                accountKey: $0.string("account_key") ?? accountKey,
                tagName: $0.string("tag_name") ?? "",
                createdAtMs: $0.int64("created_at_ms") ?? 0
            )
        }
    }

    public func hideTag(accountKey: String, tagName: String, at date: Date = Date()) throws {
        let trimmed = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let nowMs = Int64(date.timeIntervalSince1970 * 1000)
        try db().execute(
            """
            INSERT OR REPLACE INTO stats_hidden_tags (account_key, tag_name, created_at_ms)
            VALUES (?, ?, ?);
            """,
            params: [.text(accountKey), .text(trimmed), .int(nowMs)]
        )
    }

    public func unhideTag(accountKey: String, tagName: String) throws {
        try db().execute(
            "DELETE FROM stats_hidden_tags WHERE account_key = ? AND LOWER(tag_name) = LOWER(?);",
            params: [.text(accountKey), .text(tagName)]
        )
    }

    // MARK: - Deletion

    public func clearAccount(_ accountKey: String) throws {
        let c = try db()
        try c.transaction {
            try c.execute("DELETE FROM stats_view_tags WHERE account_key = ?;", params: [.text(accountKey)])
            try c.execute("DELETE FROM stats_view_events WHERE account_key = ?;", params: [.text(accountKey)])
            try c.execute("DELETE FROM stats_usage_sessions WHERE account_key = ?;", params: [.text(accountKey)])
            try c.execute("DELETE FROM stats_hidden_tags WHERE account_key = ?;", params: [.text(accountKey)])
        }
    }

    public func clearAll() throws {
        let c = try db()
        try c.transaction {
            try c.execute("DELETE FROM stats_view_tags;")
            try c.execute("DELETE FROM stats_view_events;")
            try c.execute("DELETE FROM stats_usage_sessions;")
            try c.execute("DELETE FROM stats_hidden_tags;")
        }
    }

    public func hasAnyDataAcrossAllAccounts() throws -> Bool {
        let c = try db()
        if try !c.query("SELECT 1 FROM stats_view_events LIMIT 1;").isEmpty { return true }
        if try !c.query("SELECT 1 FROM stats_usage_sessions LIMIT 1;").isEmpty { return true }
        return try !c.query("SELECT 1 FROM stats_hidden_tags LIMIT 1;").isEmpty
    }

    public func hasAnyData(accountKey: String) throws -> Bool {
        let c = try db()
        let hasEvent = try !c.query(
            "SELECT 1 FROM stats_view_events WHERE account_key = ? LIMIT 1;",
            params: [.text(accountKey)]
        ).isEmpty
        if hasEvent { return true }
        return try !c.query(
            "SELECT 1 FROM stats_usage_sessions WHERE account_key = ? LIMIT 1;",
            params: [.text(accountKey)]
        ).isEmpty
    }

    // MARK: - Snapshot Aggregation

    public func buildSnapshot(
        accountKey: String,
        scope: StatsTimeScope,
        anchorDate: Date = Date(),
        hideR18: Bool = true,
        calendar: Calendar = .current
    ) throws -> StatsSnapshot {
        let gregCal = Self.normalizedGregorianCalendar(from: calendar)
        let c = try db()
        let hasAnyRaw = try hasAnyData(accountKey: accountKey)

        let hiddenList = try hiddenTags(accountKey: accountKey)
        let hiddenLower = Set(hiddenList.map { $0.tagName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })

        let (startDay, endDay, trendBuckets) = Self.periodRangeAndBuckets(
            scope: scope,
            anchorDate: anchorDate,
            calendar: gregCal
        )

        // 1. Fetch events in range
        let eventRows: [SQLiteRow]
        if let startDay, let endDay {
            let r18Clause = hideR18 ? "AND is_r18 = 0" : ""
            eventRows = try c.query(
                """
                SELECT id, content_type, work_id, author_id, author_name, author_avatar_url,
                       is_r18, is_ai, page_count, text_length, viewed_at_ms, local_day, local_month, local_hour
                FROM stats_view_events
                WHERE account_key = ? AND local_day >= ? AND local_day <= ? \(r18Clause)
                ORDER BY viewed_at_ms ASC;
                """,
                params: [.text(accountKey), .text(startDay), .text(endDay)]
            )
        } else {
            let r18Clause = hideR18 ? "AND is_r18 = 0" : ""
            eventRows = try c.query(
                """
                SELECT id, content_type, work_id, author_id, author_name, author_avatar_url,
                       is_r18, is_ai, page_count, text_length, viewed_at_ms, local_day, local_month, local_hour
                FROM stats_view_events
                WHERE account_key = ? \(r18Clause)
                ORDER BY viewed_at_ms ASC;
                """,
                params: [.text(accountKey)]
            )
        }

        // 2. Fetch sessions in range
        let sessionRows: [SQLiteRow]
        if let startDay, let endDay {
            sessionRows = try c.query(
                """
                SELECT duration_sec, local_day, local_month, local_hour
                FROM stats_usage_sessions
                WHERE account_key = ? AND local_day >= ? AND local_day <= ?;
                """,
                params: [.text(accountKey), .text(startDay), .text(endDay)]
            )
        } else {
            sessionRows = try c.query(
                """
                SELECT duration_sec, local_day, local_month, local_hour
                FROM stats_usage_sessions
                WHERE account_key = ?;
                """,
                params: [.text(accountKey)]
            )
        }

        // 3. Aggregate events
        var uniqueWorkKeys = Set<String>()
        var viewsByDay: [String: Int] = [:]
        var viewsByMonth: [String: Int] = [:]
        var viewsByHour = Array(repeating: 0, count: 24)
        var activeDaysSet = Set<String>()
        var contentBreakdown = StatsContentBreakdown()
        var handDrawnCount = 0
        var aiCount = 0

        struct AuthorAccum {
            var name: String
            var avatarUrl: String
            var viewCount: Int
            var uniqueWorks: Set<String>
        }
        var authorsMap: [Int: AuthorAccum] = [:]
        var allRecordedMonths = Set<String>()

        for row in eventRows {
            let ctypeRaw = row.int("content_type") ?? 0
            let ctype = StatsContentType(rawValue: ctypeRaw) ?? .illust
            let workId = row.int("work_id") ?? 0
            let authorId = row.int("author_id") ?? 0
            let authorName = row.string("author_name") ?? ""
            let avatarUrl = row.string("author_avatar_url") ?? ""
            let isAI = row.bool("is_ai")
            let textLength = row.int("text_length") ?? 0
            let day = row.string("local_day") ?? ""
            let month = row.string("local_month") ?? ""
            let hour = min(max(0, row.int("local_hour") ?? 0), 23)

            let workKey = "\(ctypeRaw):\(workId)"
            uniqueWorkKeys.insert(workKey)
            if !day.isEmpty {
                viewsByDay[day, default: 0] += 1
                activeDaysSet.insert(day)
            }
            if !month.isEmpty {
                viewsByMonth[month, default: 0] += 1
                allRecordedMonths.insert(month)
            }
            viewsByHour[hour] += 1

            switch ctype {
            case .illust: contentBreakdown.illustCount += 1
            case .manga: contentBreakdown.mangaCount += 1
            case .ugoira: contentBreakdown.ugoiraCount += 1
            case .novel:
                contentBreakdown.novelCount += 1
                contentBreakdown.novelWordsRead += max(0, textLength)
            }

            if isAI {
                aiCount += 1
            } else {
                handDrawnCount += 1
            }

            if authorId > 0 {
                if var existing = authorsMap[authorId] {
                    if !authorName.isEmpty { existing.name = authorName }
                    if !avatarUrl.isEmpty { existing.avatarUrl = avatarUrl }
                    existing.viewCount += 1
                    existing.uniqueWorks.insert(workKey)
                    authorsMap[authorId] = existing
                } else {
                    authorsMap[authorId] = AuthorAccum(
                        name: authorName,
                        avatarUrl: avatarUrl,
                        viewCount: 1,
                        uniqueWorks: [workKey]
                    )
                }
            }
        }

        // 4. Aggregate usage sessions
        var totalUsageSeconds = 0
        var secondsByDay: [String: Int] = [:]
        var secondsByMonth: [String: Int] = [:]
        var secondsByHour = Array(repeating: 0, count: 24)

        for row in sessionRows {
            let sec = max(0, row.int("duration_sec") ?? 0)
            let day = row.string("local_day") ?? ""
            let month = row.string("local_month") ?? ""
            let hour = min(max(0, row.int("local_hour") ?? 0), 23)
            totalUsageSeconds += sec
            if !day.isEmpty {
                secondsByDay[day, default: 0] += sec
                activeDaysSet.insert(day)
            }
            if !month.isEmpty {
                secondsByMonth[month, default: 0] += sec
                allRecordedMonths.insert(month)
            }
            secondsByHour[hour] += sec
        }

        // 5. Build trend points
        let finalTrendPoints: [StatsTrendPoint]
        if scope == .all {
            let sortedMonths = Self.continuousMonthsSequence(
                recordedMonths: allRecordedMonths,
                anchorDate: anchorDate,
                calendar: gregCal,
                maxCount: 24
            )
            finalTrendPoints = sortedMonths.map { monthKey in
                let views = viewsByMonth[monthKey] ?? 0
                let mins = Double(secondsByMonth[monthKey] ?? 0) / 60.0
                return StatsTrendPoint(
                    key: monthKey,
                    label: Self.shortMonthLabel(monthKey),
                    detailLabel: monthKey,
                    views: views,
                    usageMinutes: mins
                )
            }
        } else if scope == .year {
            finalTrendPoints = trendBuckets.map { bucket in
                let views = viewsByMonth[bucket.key] ?? 0
                let mins = Double(secondsByMonth[bucket.key] ?? 0) / 60.0
                return StatsTrendPoint(
                    key: bucket.key,
                    label: bucket.label,
                    detailLabel: bucket.detailLabel,
                    views: views,
                    usageMinutes: mins
                )
            }
        } else {
            finalTrendPoints = trendBuckets.map { bucket in
                let views = viewsByDay[bucket.key] ?? 0
                let mins = Double(secondsByDay[bucket.key] ?? 0) / 60.0
                return StatsTrendPoint(
                    key: bucket.key,
                    label: bucket.label,
                    detailLabel: bucket.detailLabel,
                    views: views,
                    usageMinutes: mins
                )
            }
        }

        // 6. Peak day & longest streak
        let peakDayEntry = viewsByDay.max { a, b in
            if a.value == b.value { return a.key < b.key }
            return a.value < b.value
        }
        let longestStreak = Self.computeLongestStreak(dayKeys: activeDaysSet, calendar: gregCal)

        // 7. 24-hour rhythm & chronotype
        let (hourlyBuckets, peakStart, peakEnd, chronotype) = Self.computeHourlyRhythm(
            viewsByHour: viewsByHour,
            secondsByHour: secondsByHour
        )

        // 8. Top Tags in current scope (SQL-level GROUP BY aggregation before Swift noise/hidden filtering)
        let tagRows: [SQLiteRow]
        let r18TagClause = hideR18 ? "AND is_r18 = 0" : ""
        if let startDay, let endDay {
            tagRows = try c.query(
                """
                SELECT MIN(tag_name) AS tag_name,
                       MAX(CASE WHEN translated_name IS NOT NULL AND translated_name != '' THEN translated_name END) AS translated_name,
                       COUNT(1) AS cnt
                FROM stats_view_tags
                WHERE account_key = ? AND local_day >= ? AND local_day <= ? \(r18TagClause)
                GROUP BY LOWER(tag_name);
                """,
                params: [.text(accountKey), .text(startDay), .text(endDay)]
            )
        } else {
            tagRows = try c.query(
                """
                SELECT MIN(tag_name) AS tag_name,
                       MAX(CASE WHEN translated_name IS NOT NULL AND translated_name != '' THEN translated_name END) AS translated_name,
                       COUNT(1) AS cnt
                FROM stats_view_tags
                WHERE account_key = ? \(r18TagClause)
                GROUP BY LOWER(tag_name);
                """,
                params: [.text(accountKey)]
            )
        }

        struct TagAccum {
            var canonicalName: String
            var translatedName: String?
            var count: Int
        }
        var tagCounts: [String: TagAccum] = [:]

        for row in tagRows {
            let name = row.string("tag_name") ?? ""
            let tr = row.string("translated_name")
            let count = max(0, row.int("cnt") ?? 0)
            guard count > 0 else { continue }
            if BrowsingStatsNoiseFilter.shouldExcludeTag(
                name: name,
                translatedName: tr,
                hideR18: hideR18,
                hiddenTagsLowercased: hiddenLower
            ) {
                continue
            }
            let key = name.lowercased()
            if var existing = tagCounts[key] {
                existing.count += count
                if (existing.translatedName?.isEmpty ?? true), let tr, !tr.isEmpty {
                    existing.translatedName = tr
                }
                tagCounts[key] = existing
            } else {
                tagCounts[key] = TagAccum(canonicalName: name, translatedName: tr, count: count)
            }
        }

        let sortedTags = tagCounts.values.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.canonicalName < rhs.canonicalName
        }
        let maxTagCount = max(1, sortedTags.first?.count ?? 1)
        let topTags = sortedTags.prefix(10).map { item in
            StatsTagRank(
                name: item.canonicalName,
                translatedName: item.translatedName,
                count: item.count,
                share: Double(item.count) / Double(maxTagCount)
            )
        }

        // 9. Monthly Top Tag Evolution
        let monthlyTopTags = try buildMonthlyTopTags(
            connection: c,
            accountKey: accountKey,
            scope: scope,
            anchorDate: anchorDate,
            hideR18: hideR18,
            hiddenTagsLowercased: hiddenLower,
            calendar: gregCal
        )

        // 10. Top Authors
        let topAuthors = authorsMap
            .map { (authorId, acc) in
                StatsAuthorRank(
                    authorId: authorId,
                    authorName: acc.name.isEmpty ? "#\(authorId)" : acc.name,
                    avatarUrl: acc.avatarUrl,
                    viewCount: acc.viewCount,
                    uniqueWorkCount: acc.uniqueWorks.count
                )
            }
            .sorted { lhs, rhs in
                if lhs.viewCount != rhs.viewCount { return lhs.viewCount > rhs.viewCount }
                if lhs.uniqueWorkCount != rhs.uniqueWorkCount { return lhs.uniqueWorkCount > rhs.uniqueWorkCount }
                return lhs.authorId < rhs.authorId
            }
            .prefix(8)

        return StatsSnapshot(
            accountKey: accountKey,
            scope: scope,
            anchorDate: anchorDate,
            hideR18: hideR18,
            hasAnyRawDataInAccount: hasAnyRaw,
            totalUniqueWorks: uniqueWorkKeys.count,
            totalViews: eventRows.count,
            totalUsageSeconds: totalUsageSeconds,
            activeDays: activeDaysSet.count,
            longestStreakDays: longestStreak,
            peakDayKey: peakDayEntry?.key,
            peakDayViews: peakDayEntry?.value ?? 0,
            uniqueTagsCount: tagCounts.count,
            uniqueAuthorsCount: authorsMap.count,
            trendPoints: finalTrendPoints,
            hourlyActivity: hourlyBuckets,
            peakWindowStartHour: peakStart,
            peakWindowEndHour: peakEnd,
            chronotype: chronotype,
            contentBreakdown: contentBreakdown,
            aiBreakdown: StatsAIBreakdown(handDrawnCount: handDrawnCount, aiCount: aiCount),
            topTags: Array(topTags),
            monthlyTopTags: monthlyTopTags,
            topAuthors: Array(topAuthors)
        )
    }

    private func buildMonthlyTopTags(
        connection c: SQLiteConnection,
        accountKey: String,
        scope: StatsTimeScope,
        anchorDate: Date,
        hideR18: Bool,
        hiddenTagsLowercased: Set<String>,
        calendar: Calendar
    ) throws -> [StatsMonthlyTagShift] {
        let gregCal = Self.normalizedGregorianCalendar(from: calendar)
        let r18Clause = hideR18 ? "AND is_r18 = 0" : ""
        let rows: [SQLiteRow]
        switch scope {
        case .year:
            let year = gregCal.component(.year, from: anchorDate)
            let startMonth = String(format: "%04d-01", year)
            let endMonth = String(format: "%04d-12", year)
            rows = try c.query(
                """
                SELECT local_month,
                       MIN(tag_name) AS tag_name,
                       MAX(CASE WHEN translated_name IS NOT NULL AND translated_name != '' THEN translated_name END) AS translated_name,
                       COUNT(1) AS cnt
                FROM stats_view_tags
                WHERE account_key = ? AND local_month >= ? AND local_month <= ? \(r18Clause)
                GROUP BY local_month, LOWER(tag_name);
                """,
                params: [.text(accountKey), .text(startMonth), .text(endMonth)]
            )
        case .all:
            rows = try c.query(
                """
                SELECT local_month,
                       MIN(tag_name) AS tag_name,
                       MAX(CASE WHEN translated_name IS NOT NULL AND translated_name != '' THEN translated_name END) AS translated_name,
                       COUNT(1) AS cnt
                FROM stats_view_tags
                WHERE account_key = ? \(r18Clause)
                GROUP BY local_month, LOWER(tag_name);
                """,
                params: [.text(accountKey)]
            )
        case .month, .week:
            // Show trailing 6 months ending at anchor month so monthly tag shifts are always insightful.
            let anchorStart = gregCal.date(from: gregCal.dateComponents([.year, .month], from: anchorDate)) ?? anchorDate
            let sixMonthsAgo = gregCal.date(byAdding: .month, value: -5, to: anchorStart) ?? anchorStart
            let startMonth = Self.monthKey(for: sixMonthsAgo, calendar: gregCal)
            let endMonth = Self.monthKey(for: anchorStart, calendar: gregCal)
            rows = try c.query(
                """
                SELECT local_month,
                       MIN(tag_name) AS tag_name,
                       MAX(CASE WHEN translated_name IS NOT NULL AND translated_name != '' THEN translated_name END) AS translated_name,
                       COUNT(1) AS cnt
                FROM stats_view_tags
                WHERE account_key = ? AND local_month >= ? AND local_month <= ? \(r18Clause)
                GROUP BY local_month, LOWER(tag_name);
                """,
                params: [.text(accountKey), .text(startMonth), .text(endMonth)]
            )
        }

        struct MonthTagAccum {
            var name: String
            var translatedName: String?
            var count: Int
        }
        var byMonth: [String: [String: MonthTagAccum]] = [:]
        var monthTotals: [String: Int] = [:]

        for row in rows {
            guard let month = row.string("local_month"), !month.isEmpty else { continue }
            let name = row.string("tag_name") ?? ""
            let tr = row.string("translated_name")
            let count = max(0, row.int("cnt") ?? 0)
            guard count > 0 else { continue }
            if BrowsingStatsNoiseFilter.shouldExcludeTag(
                name: name,
                translatedName: tr,
                hideR18: hideR18,
                hiddenTagsLowercased: hiddenTagsLowercased
            ) {
                continue
            }
            monthTotals[month, default: 0] += count
            let key = name.lowercased()
            var dict = byMonth[month] ?? [:]
            if var existing = dict[key] {
                existing.count += count
                if (existing.translatedName?.isEmpty ?? true), let tr, !tr.isEmpty {
                    existing.translatedName = tr
                }
                dict[key] = existing
            } else {
                dict[key] = MonthTagAccum(name: name, translatedName: tr, count: count)
            }
            byMonth[month] = dict
        }

        let sortedMonths = byMonth.keys.sorted()
        let trimmedMonths = sortedMonths.count > 24 ? Array(sortedMonths.suffix(24)) : sortedMonths

        return trimmedMonths.compactMap { monthKey in
            guard let dict = byMonth[monthKey], !dict.isEmpty else { return nil }
            let ranked = dict.values.sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.name < rhs.name
            }
            guard let first = ranked.first else { return nil }
            let second = ranked.count > 1 ? ranked[1] : nil
            return StatsMonthlyTagShift(
                monthKey: monthKey,
                topTagName: first.name,
                topTagTranslatedName: first.translatedName,
                topTagCount: first.count,
                runnerUpTagName: second?.name,
                runnerUpTranslatedName: second?.translatedName,
                totalTaggedViews: monthTotals[monthKey] ?? first.count
            )
        }
    }

    // MARK: - JSON Export / Idempotent Import

    public func exportJSON() throws -> Data {
        let c = try db()
        let eventRows = try c.query("SELECT * FROM stats_view_events ORDER BY viewed_at_ms ASC;")
        let tagRows = try c.query("SELECT event_id, tag_name, translated_name FROM stats_view_tags;")

        var tagsByEventId: [Int64: [StatsTagInput]] = [:]
        for row in tagRows {
            guard let eid = row.int64("event_id"), let name = row.string("tag_name") else { continue }
            tagsByEventId[eid, default: []].append(
                StatsTagInput(name: name, translatedName: row.string("translated_name"))
            )
        }

        let events: [StatsViewEventRecord] = eventRows.compactMap { row in
            guard let eid = row.int64("id"),
                  let accountKey = row.string("account_key"),
                  let ctype = StatsContentType(rawValue: row.int("content_type") ?? 0) else {
                return nil
            }
            return StatsViewEventRecord(
                accountKey: accountKey,
                contentType: ctype,
                workId: row.int("work_id") ?? 0,
                authorId: row.int("author_id") ?? 0,
                authorName: row.string("author_name") ?? "",
                authorAvatarUrl: row.string("author_avatar_url") ?? "",
                isR18: row.bool("is_r18"),
                isAI: row.bool("is_ai"),
                pageCount: row.int("page_count") ?? 1,
                textLength: row.int("text_length") ?? 0,
                viewedAtMs: row.int64("viewed_at_ms") ?? 0,
                localDay: row.string("local_day") ?? "",
                localMonth: row.string("local_month") ?? "",
                localHour: row.int("local_hour") ?? 0,
                tags: tagsByEventId[eid] ?? []
            )
        }

        let sessionRows = try c.query("SELECT * FROM stats_usage_sessions ORDER BY started_at_ms ASC;")
        let sessions: [StatsUsageSessionRecord] = sessionRows.compactMap { row in
            guard let accountKey = row.string("account_key") else { return nil }
            return StatsUsageSessionRecord(
                accountKey: accountKey,
                startedAtMs: row.int64("started_at_ms") ?? 0,
                endedAtMs: row.int64("ended_at_ms") ?? 0,
                durationSec: row.int("duration_sec") ?? 0,
                localDay: row.string("local_day") ?? "",
                localMonth: row.string("local_month") ?? "",
                localHour: row.int("local_hour") ?? 0
            )
        }

        let hiddenRows = try c.query("SELECT account_key, tag_name, created_at_ms FROM stats_hidden_tags;")
        let hiddenTags: [StatsHiddenTagRecord] = hiddenRows.compactMap { row in
            guard let accountKey = row.string("account_key"),
                  let tagName = row.string("tag_name") else { return nil }
            return StatsHiddenTagRecord(
                accountKey: accountKey,
                tagName: tagName,
                createdAtMs: row.int64("created_at_ms") ?? 0
            )
        }

        let payload = BrowsingStatsExportPayload(
            events: events,
            sessions: sessions,
            hiddenTags: hiddenTags
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(payload)
    }

    /// Idempotently merges an exported `BrowsingStatsExportPayload` JSON without duplicating
    /// already-imported events, sessions, or hidden tags.
    public func importJSON(_ data: Data) throws {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let payload = try dec.decode(BrowsingStatsExportPayload.self, from: data)
        guard payload.backupFormat == BrowsingStatsExportPayload.formatIdentifier else {
            throw NSError(
                domain: "PixAPCore.BrowsingStatsStore",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "Invalid browsing statistics backup format"]
            )
        }

        let c = try db()
        try c.transaction {
            for event in payload.events {
                let exists = try c.query(
                    """
                    SELECT id FROM stats_view_events
                    WHERE account_key = ? AND content_type = ? AND work_id = ? AND viewed_at_ms = ?
                    LIMIT 1;
                    """,
                    params: [
                        .text(event.accountKey),
                        .int(event.contentType.rawValue),
                        .int(event.workId),
                        .int(event.viewedAtMs),
                    ]
                )
                guard exists.isEmpty else { continue }

                let eventId = try c.execute(
                    """
                    INSERT INTO stats_view_events (
                        account_key, content_type, work_id, author_id, author_name, author_avatar_url,
                        is_r18, is_ai, page_count, text_length, viewed_at_ms, local_day, local_month, local_hour
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    params: [
                        .text(event.accountKey),
                        .int(event.contentType.rawValue),
                        .int(event.workId),
                        .int(event.authorId),
                        .text(event.authorName),
                        .text(event.authorAvatarUrl),
                        .bool(event.isR18),
                        .bool(event.isAI),
                        .int(max(1, event.pageCount)),
                        .int(max(0, event.textLength)),
                        .int(event.viewedAtMs),
                        .text(event.localDay),
                        .text(event.localMonth),
                        .int(min(max(0, event.localHour), 23)),
                    ]
                )
                for tag in event.tags {
                    let trimmed = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    try c.execute(
                        """
                        INSERT INTO stats_view_tags (
                            event_id, account_key, tag_name, translated_name, is_r18, local_day, local_month
                        ) VALUES (?, ?, ?, ?, ?, ?, ?);
                        """,
                        params: [
                            .int(eventId),
                            .text(event.accountKey),
                            .text(trimmed),
                            .optionalText(tag.translatedName),
                            .bool(event.isR18),
                            .text(event.localDay),
                            .text(event.localMonth),
                        ]
                    )
                }
            }

            for session in payload.sessions {
                let exists = try c.query(
                    """
                    SELECT id FROM stats_usage_sessions
                    WHERE account_key = ? AND started_at_ms = ? AND ended_at_ms = ?
                    LIMIT 1;
                    """,
                    params: [
                        .text(session.accountKey),
                        .int(session.startedAtMs),
                        .int(session.endedAtMs),
                    ]
                )
                guard exists.isEmpty else { continue }
                try c.execute(
                    """
                    INSERT INTO stats_usage_sessions (
                        account_key, started_at_ms, ended_at_ms, duration_sec, local_day, local_month, local_hour
                    ) VALUES (?, ?, ?, ?, ?, ?, ?);
                    """,
                    params: [
                        .text(session.accountKey),
                        .int(session.startedAtMs),
                        .int(session.endedAtMs),
                        .int(max(0, session.durationSec)),
                        .text(session.localDay),
                        .text(session.localMonth),
                        .int(min(max(0, session.localHour), 23)),
                    ]
                )
            }

            for hidden in payload.hiddenTags {
                try c.execute(
                    """
                    INSERT OR IGNORE INTO stats_hidden_tags (account_key, tag_name, created_at_ms)
                    VALUES (?, ?, ?);
                    """,
                    params: [
                        .text(hidden.accountKey),
                        .text(hidden.tagName),
                        .int(hidden.createdAtMs),
                    ]
                )
            }
        }
    }

    // MARK: - DemoMode Harmless Local Seeding

    /// Seeds 12 months of deterministic, 100% harmless local landscape/nature statistics in DemoMode
    /// or the isolated debug mock store so every chart, monthly Tag shift, Replay Story slide,
    /// and Poster layout can be previewed and visually verified safely without touching real data.
    public func seedDemoStatsIfNeeded(
        targetAccountKey: String? = nil,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) {
        let calendar = Self.normalizedGregorianCalendar(from: calendar)
        let primaryAccount = targetAccountKey ?? BrowsingStatsAccountScope.key(forUserId: "1")
        if (try? hasAnyData(accountKey: primaryAccount)) == true {
            return
        }

        let demoAuthors: [(id: Int, name: String, avatar: String, weight: Int)] = [
            (1, "凪咲ハル", DemoGalleryCatalog.avatar(forArtistId: 1).primaryURLString, 6),
            (2, "小鳥遊みお", DemoGalleryCatalog.avatar(forArtistId: 2).primaryURLString, 5),
            (3, "蒼井レン", DemoGalleryCatalog.avatar(forArtistId: 3).primaryURLString, 4),
            (4, "shiori*", DemoGalleryCatalog.avatar(forArtistId: 4).primaryURLString, 4),
            (5, "kuroha_7", DemoGalleryCatalog.avatar(forArtistId: 5).primaryURLString, 3),
            (6, "柚木そら", DemoGalleryCatalog.avatar(forArtistId: 6).primaryURLString, 3),
            (7, "mira.sketch", DemoGalleryCatalog.avatar(forArtistId: 7).primaryURLString, 2),
            (8, "星見カナタ", DemoGalleryCatalog.avatar(forArtistId: 8).primaryURLString, 2),
        ]
        let weightedAuthors: [(id: Int, name: String, avatar: String)] = demoAuthors.flatMap { a in
            Array(repeating: (a.id, a.name, a.avatar), count: a.weight)
        }

        // Seasonal harmless theme progression across 12 months so Monthly Top Tag Shift tells a vivid story.
        let seasonalThemes: [(primary: StatsTagInput, secondary: StatsTagInput)] = [
            (StatsTagInput(name: "冬", translatedName: "winter"), StatsTagInput(name: "星空", translatedName: "starry sky")),
            (StatsTagInput(name: "ファンタジー", translatedName: "fantasy"), StatsTagInput(name: "水彩", translatedName: "watercolor")),
            (StatsTagInput(name: "桜", translatedName: "cherry blossoms"), StatsTagInput(name: "風景", translatedName: "scenery")),
            (StatsTagInput(name: "青空", translatedName: "blue sky"), StatsTagInput(name: "透明感", translatedName: "transparency")),
            (StatsTagInput(name: "オリジナル", translatedName: "original"), StatsTagInput(name: "女の子", translatedName: "girl")),
            (StatsTagInput(name: "紫陽花", translatedName: "hydrangea"), StatsTagInput(name: "浴衣", translatedName: "yukata")),
            (StatsTagInput(name: "海辺", translatedName: "seaside"), StatsTagInput(name: "セーラー服", translatedName: "sailor uniform")),
            (StatsTagInput(name: "入道雲", translatedName: "cumulonimbus"), StatsTagInput(name: "夏休み", translatedName: "summer vacation")),
            (StatsTagInput(name: "夕焼け", translatedName: "sunset"), StatsTagInput(name: "風景", translatedName: "scenery")),
            (StatsTagInput(name: "紅葉", translatedName: "autumn leaves"), StatsTagInput(name: "和風", translatedName: "Japanese style")),
            (StatsTagInput(name: "星空", translatedName: "starry sky"), StatsTagInput(name: "魔女", translatedName: "witch")),
            (StatsTagInput(name: "喫茶店", translatedName: "cafe"), StatsTagInput(name: "猫耳", translatedName: "cat ears")),
        ]

        let supportingTags: [StatsTagInput] = [
            StatsTagInput(name: "オリジナル", translatedName: "original"),
            StatsTagInput(name: "風景", translatedName: "scenery"),
            StatsTagInput(name: "音楽", translatedName: "music"),
            StatsTagInput(name: "女の子", translatedName: "girl"),
            StatsTagInput(name: "夕焼け", translatedName: "sunset"),
            StatsTagInput(name: "水彩", translatedName: "watercolor"),
        ]

        // Night-owl weighted hours (strong peak 21:00–00:59 + gentle afternoon wave 13:00–16:00).
        let nightOwlHours = [22, 22, 23, 23, 23, 0, 0, 21, 21, 20, 19, 15, 14, 13, 12, 18, 1, 9, 8]

        var seed: UInt64 = 0x50495841502026
        func nextRand() -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) & 0x7fff_ffff)
        }

        guard let c = try? db() else { return }
        try? c.transaction {
            var workCounter = 1000
            for monthOffset in stride(from: -11, through: 0, by: 1) {
                guard let monthDate = calendar.date(byAdding: .month, value: monthOffset, to: referenceDate),
                      let monthRange = calendar.range(of: .day, in: .month, for: monthDate) else {
                    continue
                }
                let monthComp = calendar.dateComponents([.year, .month], from: monthDate)
                let year = monthComp.year ?? 2026
                let monthNum = monthComp.month ?? 1
                let theme = seasonalThemes[(monthNum - 1) % seasonalThemes.count]

                let isCurrentMonth = (monthOffset == 0)
                let maxDay = isCurrentMonth
                    ? min(monthRange.upperBound - 1, calendar.component(.day, from: referenceDate))
                    : (monthRange.upperBound - 1)

                for day in 1...max(1, maxDay) {
                    // Keep a lively 8-day streak up through today in the current month.
                    let isRecentStreak = isCurrentMonth && (maxDay - day) <= 7
                    if !isRecentStreak && (nextRand() % 5 == 0) {
                        continue
                    }

                    let dailyEvents = isRecentStreak ? (5 + (nextRand() % 7)) : (2 + (nextRand() % 6))
                    let hourChoice = nightOwlHours[nextRand() % nightOwlHours.count]

                    // Insert a foreground session matching this active day.
                    let sessionMinutes = 14 + (nextRand() % 38)
                    var sessComps = DateComponents(year: year, month: monthNum, day: day, hour: hourChoice, minute: 5 + (nextRand() % 35))
                    if let sessStart = calendar.date(from: sessComps) {
                        let clampedStart = min(sessStart, referenceDate.addingTimeInterval(-120))
                        let clampedEnd = min(clampedStart.addingTimeInterval(Double(sessionMinutes * 60)), referenceDate)
                        let segments = Self.splitSessionByHour(
                            accountKey: primaryAccount,
                            startedAt: clampedStart,
                            endedAt: clampedEnd,
                            calendar: calendar
                        )
                        for seg in segments {
                            try c.execute(
                                """
                                INSERT INTO stats_usage_sessions (
                                    account_key, started_at_ms, ended_at_ms, duration_sec, local_day, local_month, local_hour
                                ) VALUES (?, ?, ?, ?, ?, ?, ?);
                                """,
                                params: [
                                    .text(seg.accountKey),
                                    .int(seg.startedAtMs),
                                    .int(seg.endedAtMs),
                                    .int(seg.durationSec),
                                    .text(seg.localDay),
                                    .text(seg.localMonth),
                                    .int(seg.localHour),
                                ]
                            )
                        }
                    }

                    for idx in 0..<dailyEvents {
                        workCounter += 1
                        let evHour = nightOwlHours[(nextRand() + idx) % nightOwlHours.count]
                        sessComps = DateComponents(year: year, month: monthNum, day: day, hour: evHour, minute: (idx * 7 + nextRand()) % 58)
                        guard let rawDate = calendar.date(from: sessComps) else { continue }
                        let evDate = min(rawDate, referenceDate)
                        let (dayKey, monthKey, hour) = Self.localDateKeys(for: evDate, calendar: calendar)
                        let tsMs = Int64(evDate.timeIntervalSince1970 * 1000)

                        let typeRoll = nextRand() % 100
                        let contentType: StatsContentType
                        let textLength: Int
                        let pageCount: Int
                        if typeRoll < 62 {
                            contentType = .illust
                            textLength = 0
                            pageCount = (nextRand() % 4 == 0) ? 3 : 1
                        } else if typeRoll < 78 {
                            contentType = .manga
                            textLength = 0
                            pageCount = 4 + (nextRand() % 8)
                        } else if typeRoll < 88 {
                            contentType = .ugoira
                            textLength = 0
                            pageCount = 1
                        } else {
                            contentType = .novel
                            textLength = 3_200 + (nextRand() % 11_500)
                            pageCount = 1
                        }

                        let author = weightedAuthors[nextRand() % weightedAuthors.count]
                        let isAI = (nextRand() % 100) < 15
                        // Include a few harmless synthetic R-18-flagged landscape test events to verify hideR18 toggle.
                        let isR18Test = (workCounter % 37 == 0)

                        let eventId = try c.execute(
                            """
                            INSERT INTO stats_view_events (
                                account_key, content_type, work_id, author_id, author_name, author_avatar_url,
                                is_r18, is_ai, page_count, text_length, viewed_at_ms, local_day, local_month, local_hour
                            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                            """,
                            params: [
                                .text(primaryAccount),
                                .int(contentType.rawValue),
                                .int((workCounter % 72) + 1),
                                .int(author.id),
                                .text(author.name),
                                .text(author.avatar),
                                .bool(isR18Test),
                                .bool(isAI),
                                .int(pageCount),
                                .int(textLength),
                                .int(tsMs),
                                .text(dayKey),
                                .text(monthKey),
                                .int(hour),
                            ]
                        )

                        var eventTags: [StatsTagInput] = []
                        if nextRand() % 10 < 6 {
                            eventTags.append(theme.primary)
                        }
                        if nextRand() % 10 < 4 {
                            eventTags.append(theme.secondary)
                        }
                        eventTags.append(supportingTags[nextRand() % supportingTags.count])
                        if workCounter % 5 == 0 {
                            eventTags.append(StatsTagInput(name: "10000users入り", translatedName: nil))
                        }
                        if isR18Test {
                            eventTags.append(StatsTagInput(name: "R-18", translatedName: "R-18"))
                        }

                        var dedup = Set<String>()
                        for tag in eventTags where dedup.insert(tag.name.lowercased()).inserted {
                            try c.execute(
                                """
                                INSERT INTO stats_view_tags (
                                    event_id, account_key, tag_name, translated_name, is_r18, local_day, local_month
                                ) VALUES (?, ?, ?, ?, ?, ?, ?);
                                """,
                                params: [
                                    .int(eventId),
                                    .text(primaryAccount),
                                    .text(tag.name),
                                    .optionalText(tag.translatedName),
                                    .bool(isR18Test),
                                    .text(dayKey),
                                    .text(monthKey),
                                ]
                            )
                        }
                    }
                }
            }

            // Also seed a contrasting lightweight morning dataset for Demo account #2 ("user:2")
            // when seeding the default demo container (proving per-account isolation).
            if targetAccountKey == nil {
            let secondAccount = BrowsingStatsAccountScope.key(forUserId: "2")
            let (todayDay, todayMonth, _) = Self.localDateKeys(for: referenceDate, calendar: calendar)
            let morningStart = calendar.date(bySettingHour: 8, minute: 30, second: 0, of: referenceDate) ?? referenceDate
            let morningMs = Int64(morningStart.timeIntervalSince1970 * 1000)
            try c.execute(
                """
                INSERT INTO stats_usage_sessions (
                    account_key, started_at_ms, ended_at_ms, duration_sec, local_day, local_month, local_hour
                ) VALUES (?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .text(secondAccount),
                    .int(morningMs),
                    .int(morningMs + 900_000),
                    .int(900),
                    .text(todayDay),
                    .text(todayMonth),
                    .int(8),
                ]
            )
            let evId2 = try c.execute(
                """
                INSERT INTO stats_view_events (
                    account_key, content_type, work_id, author_id, author_name, author_avatar_url,
                    is_r18, is_ai, page_count, text_length, viewed_at_ms, local_day, local_month, local_hour
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .text(secondAccount),
                    .int(StatsContentType.illust.rawValue),
                    .int(5),
                    .int(4),
                    .text("林间来信"),
                    .text(DemoGalleryCatalog.avatar(forArtistId: 4).primaryURLString),
                    .bool(false),
                    .bool(false),
                    .int(1),
                    .int(0),
                    .int(morningMs + 60_000),
                    .text(todayDay),
                    .text(todayMonth),
                    .int(8),
                ]
            )
            try c.execute(
                """
                INSERT INTO stats_view_tags (
                    event_id, account_key, tag_name, translated_name, is_r18, local_day, local_month
                ) VALUES (?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .int(evId2),
                    .text(secondAccount),
                    .text("森林"),
                    .text("森林"),
                    .bool(false),
                    .text(todayDay),
                    .text(todayMonth),
                ]
            )
            }
        }
    }

    // MARK: - Date & Math Helpers

    /// Always forces Gregorian calendar (preserving caller's timezone, defaulting to `TimeZone.current`)
    /// so Japanese/Buddhist/non-Gregorian system calendars never corrupt `YYYY-MM-DD` / `YYYY-MM` keys.
    private static func normalizedGregorianCalendar(from calendar: Calendar) -> Calendar {
        if calendar.identifier == .gregorian {
            return calendar
        }
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = calendar.timeZone
        greg.locale = calendar.locale
        greg.firstWeekday = calendar.firstWeekday
        greg.minimumDaysInFirstWeek = calendar.minimumDaysInFirstWeek
        return greg
    }

    public static func localDateKeys(for date: Date, calendar: Calendar = .current) -> (day: String, month: String, hour: Int) {
        let cal = normalizedGregorianCalendar(from: calendar)
        let comps = cal.dateComponents([.year, .month, .day, .hour], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        let h = min(max(0, comps.hour ?? 0), 23)
        let dayKey = String(format: "%04d-%02d-%02d", y, m, d)
        let monthKey = String(format: "%04d-%02d", y, m)
        return (dayKey, monthKey, h)
    }

    public static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let cal = normalizedGregorianCalendar(from: calendar)
        let comps = cal.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", comps.year ?? 2026, comps.month ?? 1)
    }

    public static func splitSessionByHour(
        accountKey: String,
        startedAt: Date,
        endedAt: Date,
        calendar: Calendar = .current
    ) -> [StatsUsageSessionRecord] {
        let cal = normalizedGregorianCalendar(from: calendar)
        guard endedAt > startedAt else { return [] }
        var result: [StatsUsageSessionRecord] = []
        var cursor = startedAt
        var iterations = 0

        while cursor < endedAt && iterations < 1000 {
            iterations += 1
            // Use `nextDate` matching top-of-hour so DST fall-back repeated hours advance monotonically
            // instead of resolving back to the first occurrence and terminating early.
            let nextHour: Date
            if let candidate = cal.nextDate(
                after: cursor,
                matching: DateComponents(minute: 0, second: 0, nanosecond: 0),
                matchingPolicy: .nextTime,
                repeatedTimePolicy: .first,
                direction: .forward
            ), candidate > cursor {
                nextHour = candidate
            } else {
                let nextEpochHour = (floor(cursor.timeIntervalSince1970 / 3600.0) + 1.0) * 3600.0
                nextHour = Date(timeIntervalSince1970: max(nextEpochHour, cursor.timeIntervalSince1970 + 1.0))
            }
            let segEnd = min(nextHour, endedAt)
            let sec = Int(segEnd.timeIntervalSince(cursor).rounded(.down))
            if sec > 0 {
                let (dayKey, monthKey, hour) = localDateKeys(for: cursor, calendar: cal)
                result.append(
                    StatsUsageSessionRecord(
                        accountKey: accountKey,
                        startedAtMs: Int64(cursor.timeIntervalSince1970 * 1000),
                        endedAtMs: Int64(segEnd.timeIntervalSince1970 * 1000),
                        durationSec: sec,
                        localDay: dayKey,
                        localMonth: monthKey,
                        localHour: hour
                    )
                )
            }
            if segEnd <= cursor { break }
            cursor = segEnd
        }
        return result
    }

    private struct TrendBucketSeed {
        let key: String
        let label: String
        let detailLabel: String
    }

    private static func periodRangeAndBuckets(
        scope: StatsTimeScope,
        anchorDate: Date,
        calendar: Calendar
    ) -> (startDay: String?, endDay: String?, buckets: [TrendBucketSeed]) {
        let gregCal = normalizedGregorianCalendar(from: calendar)
        switch scope {
        case .week:
            var cal = gregCal
            cal.firstWeekday = 2 // Monday-first for crisp 7-day trend
            let interval = cal.dateInterval(of: .weekOfYear, for: anchorDate)
                ?? DateInterval(start: anchorDate, duration: 7 * 86400)
            var buckets: [TrendBucketSeed] = []
            for offset in 0..<7 {
                guard let dayDate = cal.date(byAdding: .day, value: offset, to: interval.start) else { continue }
                let (dayKey, _, _) = localDateKeys(for: dayDate, calendar: cal)
                let dNum = cal.component(.day, from: dayDate)
                let mNum = cal.component(.month, from: dayDate)
                buckets.append(TrendBucketSeed(key: dayKey, label: "\(mNum)/\(dNum)", detailLabel: dayKey))
            }
            return (buckets.first?.key, buckets.last?.key, buckets)

        case .month:
            let comps = gregCal.dateComponents([.year, .month], from: anchorDate)
            let y = comps.year ?? 2026
            let m = comps.month ?? 1
            let start = gregCal.date(from: DateComponents(year: y, month: m, day: 1)) ?? anchorDate
            let daysCount = gregCal.range(of: .day, in: .month, for: start)?.count ?? 30
            var buckets: [TrendBucketSeed] = []
            buckets.reserveCapacity(daysCount)
            for d in 1...daysCount {
                let dayKey = String(format: "%04d-%02d-%02d", y, m, d)
                buckets.append(TrendBucketSeed(key: dayKey, label: "\(d)", detailLabel: dayKey))
            }
            return (buckets.first?.key, buckets.last?.key, buckets)

        case .year:
            let y = gregCal.component(.year, from: anchorDate)
            var buckets: [TrendBucketSeed] = []
            buckets.reserveCapacity(12)
            for m in 1...12 {
                let monthKey = String(format: "%04d-%02d", y, m)
                buckets.append(TrendBucketSeed(key: monthKey, label: "\(m)", detailLabel: monthKey))
            }
            let startDay = String(format: "%04d-01-01", y)
            let endDay = String(format: "%04d-12-31", y)
            return (startDay, endDay, buckets)

        case .all:
            return (nil, nil, [])
        }
    }

    private static let maxContinuousMonthsSafetyCap = 240

    private static func continuousMonthsSequence(
        recordedMonths: Set<String>,
        anchorDate: Date,
        calendar: Calendar,
        maxCount: Int
    ) -> [String] {
        let cal = normalizedGregorianCalendar(from: calendar)
        let effectiveMax = min(max(1, maxCount), maxContinuousMonthsSafetyCap)
        guard let minKey = recordedMonths.min(),
              let maxKey = recordedMonths.max(),
              let minDate = parseMonthKey(minKey, calendar: cal),
              let maxDate = parseMonthKey(maxKey, calendar: cal) else {
            return [monthKey(for: anchorDate, calendar: cal)]
        }
        // Clamp start date so corrupt/legacy non-Gregorian year spans (e.g. 0008..2026 or 2026..2569)
        // never trigger tens of thousands of iterations.
        let earliestAllowed = cal.date(byAdding: .month, value: -(effectiveMax - 1), to: maxDate) ?? maxDate
        var cursor = max(minDate, earliestAllowed)
        var months: [String] = []
        months.reserveCapacity(effectiveMax)
        var steps = 0
        while cursor <= maxDate && steps < effectiveMax {
            steps += 1
            months.append(monthKey(for: cursor, calendar: cal))
            guard let next = cal.date(byAdding: .month, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        if months.isEmpty {
            return [monthKey(for: anchorDate, calendar: cal)]
        }
        return months
    }

    private static func parseMonthKey(_ key: String, calendar: Calendar) -> Date? {
        let cal = normalizedGregorianCalendar(from: calendar)
        let parts = key.split(separator: "-")
        guard parts.count == 2, let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m) else { return nil }
        return cal.date(from: DateComponents(year: y, month: m, day: 1))
    }

    private static func parseDayKey(_ key: String, calendar: Calendar) -> Date? {
        let cal = normalizedGregorianCalendar(from: calendar)
        let parts = key.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        return cal.date(from: DateComponents(year: y, month: m, day: d))
    }

    private static func shortMonthLabel(_ monthKey: String) -> String {
        let parts = monthKey.split(separator: "-")
        guard parts.count == 2, let m = Int(parts[1]) else { return monthKey }
        return "\(m)"
    }

    private static func computeLongestStreak(dayKeys: Set<String>, calendar: Calendar) -> Int {
        let cal = normalizedGregorianCalendar(from: calendar)
        guard !dayKeys.isEmpty else { return 0 }
        let dates = dayKeys.compactMap { parseDayKey($0, calendar: cal) }.sorted()
        guard !dates.isEmpty else { return 0 }
        var longest = 1
        var current = 1
        for idx in 1..<dates.count {
            let prev = dates[idx - 1]
            let curr = dates[idx]
            let diff = cal.dateComponents([.day], from: prev, to: curr).day ?? 0
            if diff == 1 {
                current += 1
                longest = max(longest, current)
            } else if diff > 1 {
                current = 1
            }
        }
        return longest
    }

    private static func computeHourlyRhythm(
        viewsByHour: [Int],
        secondsByHour: [Int]
    ) -> (buckets: [StatsHourlyBucket], peakStart: Int, peakEnd: Int, chronotype: StatsChronotype) {
        let maxViews = max(1, viewsByHour.max() ?? 0)
        let maxSecs = max(1, secondsByHour.max() ?? 0)
        let hasViews = (viewsByHour.max() ?? 0) > 0
        let hasSecs = (secondsByHour.max() ?? 0) > 0

        var rawScores = Array(repeating: 0.0, count: 24)
        for h in 0..<24 {
            let vNorm = hasViews ? Double(viewsByHour[h]) / Double(maxViews) : 0
            let sNorm = hasSecs ? Double(secondsByHour[h]) / Double(maxSecs) : 0
            if hasViews && hasSecs {
                rawScores[h] = vNorm * 0.55 + sNorm * 0.45
            } else {
                rawScores[h] = max(vNorm, sNorm)
            }
        }
        let maxScore = max(0.0001, rawScores.max() ?? 0.0001)
        let buckets = (0..<24).map { h in
            StatsHourlyBucket(
                hour: h,
                views: viewsByHour[h],
                usageSeconds: secondsByHour[h],
                score: (hasViews || hasSecs) ? (rawScores[h] / maxScore) : 0
            )
        }

        // Sliding 3-hour circular window to find peak browsing rhythm (handles midnight wrap).
        var bestStart = 21
        var bestSum = -1.0
        for start in 0..<24 {
            let sum = rawScores[start] + rawScores[(start + 1) % 24] + rawScores[(start + 2) % 24]
            if sum > bestSum {
                bestSum = sum
                bestStart = start
            }
        }
        let peakEnd = (bestStart + 3) % 24
        let centerHour = (bestStart + 1) % 24
        let chronotype: StatsChronotype
        switch centerHour {
        case 5...10: chronotype = .earlyBird
        case 11...16: chronotype = .daylight
        case 17...21: chronotype = .twilight
        default: chronotype = .nightOwl
        }

        return (buckets, bestStart, peakEnd, chronotype)
    }
}
