import Foundation

// MARK: - DemoMode Harmless Local Seeding

extension BrowsingStatsStore {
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
                    let isRecentStreak = isCurrentMonth && (maxDay - day) <= 7
                    if !isRecentStreak && (nextRand() % 5 == 0) {
                        continue
                    }

                    let dailyEvents = isRecentStreak ? (5 + (nextRand() % 7)) : (2 + (nextRand() % 6))
                    let hourChoice = nightOwlHours[nextRand() % nightOwlHours.count]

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
                            try Self.insertUsageSession(on: c, seg)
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
                        // Harmless synthetic restricted-flagged landscape events to verify hide toggle without forbidden tag labels.
                        let isRestrictedTest = (workCounter % 37 == 0)

                        let eventId = try Self.insertViewEvent(
                            on: c,
                            accountKey: primaryAccount,
                            contentType: contentType,
                            workId: (workCounter % 72) + 1,
                            authorId: author.id,
                            authorName: author.name,
                            authorAvatarUrl: author.avatar,
                            isR18: isRestrictedTest,
                            isAI: isAI,
                            pageCount: pageCount,
                            textLength: textLength,
                            viewedAtMs: tsMs,
                            localDay: dayKey,
                            localMonth: monthKey,
                            localHour: hour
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
                        if isRestrictedTest {
                            eventTags.append(StatsTagInput(name: "剧透", translatedName: "Spoiler"))
                        }

                        var dedup = Set<String>()
                        for tag in eventTags where dedup.insert(tag.name.lowercased()).inserted {
                            try Self.insertViewTag(
                                on: c,
                                eventId: eventId,
                                accountKey: primaryAccount,
                                tagName: tag.name,
                                translatedName: tag.translatedName,
                                isR18: isRestrictedTest,
                                localDay: dayKey,
                                localMonth: monthKey
                            )
                        }
                    }
                }
            }

            if targetAccountKey == nil {
                let secondAccount = BrowsingStatsAccountScope.key(forUserId: "2")
                let (todayDay, todayMonth, _) = Self.localDateKeys(for: referenceDate, calendar: calendar)
                let morningStart = calendar.date(bySettingHour: 8, minute: 30, second: 0, of: referenceDate) ?? referenceDate
                let morningMs = Int64(morningStart.timeIntervalSince1970 * 1000)
                try Self.insertUsageSession(
                    on: c,
                    StatsUsageSessionRecord(
                        accountKey: secondAccount,
                        startedAtMs: morningMs,
                        endedAtMs: morningMs + 900_000,
                        durationSec: 900,
                        localDay: todayDay,
                        localMonth: todayMonth,
                        localHour: 8
                    )
                )
                let evId2 = try Self.insertViewEvent(
                    on: c,
                    accountKey: secondAccount,
                    contentType: .illust,
                    workId: 5,
                    authorId: 4,
                    authorName: "林间来信",
                    authorAvatarUrl: DemoGalleryCatalog.avatar(forArtistId: 4).primaryURLString,
                    isR18: false,
                    isAI: false,
                    pageCount: 1,
                    textLength: 0,
                    viewedAtMs: morningMs + 60_000,
                    localDay: todayDay,
                    localMonth: todayMonth,
                    localHour: 8
                )
                try Self.insertViewTag(
                    on: c,
                    eventId: evId2,
                    accountKey: secondAccount,
                    tagName: "森林",
                    translatedName: "森林",
                    isR18: false,
                    localDay: todayDay,
                    localMonth: todayMonth
                )
            }
        }
    }
}
