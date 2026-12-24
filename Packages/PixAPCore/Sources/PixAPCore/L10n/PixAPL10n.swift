import Foundation
import os

/// Apple-native 5-language localization resolver backed exclusively by `Resources/Localizable.xcstrings`
/// (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`) with cached `.lproj` bundles and live in-app language switching.
public enum PixAPL10n {
    private static let missingSentinel = "__PIXAP_MISSING_KEY__"

    private struct LookupCacheKey: Hashable {
        let language: AppLanguage
        let key: String
    }

    private static let lookupCache = OSAllocatedUnfairLock<[LookupCacheKey: String]>(initialState: [:])

    private static let bundleCache: [AppLanguage: Bundle] = {
        var cache: [AppLanguage: Bundle] = [:]
        for language in AppLanguage.allCases {
            if let bundle = resolveBundle(for: language) {
                cache[language] = bundle
            }
        }
        return cache
    }()

    private static let rankingModeTitleMaps: [AppLanguage: [String: String]] = {
        var result: [AppLanguage: [String: String]] = [:]
        for language in AppLanguage.allCases {
            let parts = text("mode_list", language: language).split(separator: " ").map(String.init)
            var map: [String: String] = [:]
            map.reserveCapacity(AppSettingsStore.allRankingModeKeys.count)
            for (idx, modeKey) in AppSettingsStore.allRankingModeKeys.enumerated() where parts.indices.contains(idx) {
                map[modeKey] = parts[idx]
            }
            result[language] = map
        }
        return result
    }()

    public static func text(_ key: String, language: AppLanguage, fallback: String? = nil) -> String {
        resolve(key, language: language, fallback: fallback, lookupProvider: lookup)
    }

    static func resolve(
        _ key: String,
        language: AppLanguage,
        fallback: String? = nil,
        lookupProvider: (String, AppLanguage) -> String?
    ) -> String {
        if let value = lookupProvider(key, language) {
            return value
        }
        switch language {
        case .zhTW:
            if let value = lookupProvider(key, .zhCN) { return value }
            if let value = lookupProvider(key, .enUS) { return value }
        case .zhCN:
            if let value = lookupProvider(key, .enUS) { return value }
        case .enUS:
            if let value = lookupProvider(key, .zhCN) { return value }
        case .ja, .ko:
            if let value = lookupProvider(key, .enUS) { return value }
            if let value = lookupProvider(key, .zhCN) { return value }
        }
        return fallback ?? key
    }

    public static func format(_ key: String, language: AppLanguage, _ arguments: CVarArg...) -> String {
        String(format: text(key, language: language), arguments: arguments)
    }

    private static func lookup(_ key: String, in language: AppLanguage) -> String? {
        let cacheKey = LookupCacheKey(language: language, key: key)
        if let cached = lookupCache.withLock({ $0[cacheKey] }) {
            return cached == missingSentinel ? nil : cached
        }
        guard let bundle = localizedBundle(for: language) else { return nil }
        let localized = bundle.localizedString(forKey: key, value: missingSentinel, table: "Localizable")
        let stored = (localized != missingSentinel && !localized.isEmpty) ? localized : missingSentinel
        lookupCache.withLock { $0[cacheKey] = stored }
        return stored == missingSentinel ? nil : stored
    }

    private static func localizedBundle(for language: AppLanguage) -> Bundle? {
        bundleCache[language]
    }

    private static func resolveBundle(for language: AppLanguage) -> Bundle? {
        let code: String
        switch language {
        case .enUS: code = "en"
        case .zhCN: code = "zh-Hans"
        case .zhTW: code = "zh-Hant"
        case .ja: code = "ja"
        case .ko: code = "ko"
        }
        if let path = Bundle.module.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        if language == .enUS {
            if let basePath = Bundle.module.path(forResource: "Base", ofType: "lproj"),
               let baseBundle = Bundle(path: basePath) {
                return baseBundle
            }
            return Bundle.module
        }
        return nil
    }

    // 用户决策：3.0 底部 4+1 主导航为「首页 / 榜单 / 动态 / 我的」+ 尾部独立「搜索」。
    public static func tabLabels(language: AppLanguage) -> [String] {
        [
            text("home", language: language),
            text("tab_ranking", language: language, fallback: "榜单"),
            text("tab_feed", language: language, fallback: "动态"),
            text("search", language: language),
            text("tab_me", language: language, fallback: "我的"),
        ]
    }

    public static func rankingModeTitle(key: String, language: AppLanguage, isDemoMode: Bool = false) -> String {
        // 用户决策：演示模式排行页的 R-18 模糊演示分栏（`day_r18`）禁止命名为 R18，统一展示为「剧透」及对应语种短词。
        if isDemoMode && key == "day_r18" {
            switch language {
            case .zhCN: return "剧透"
            case .zhTW: return "劇透"
            case .enUS: return "Spoiler"
            case .ja: return "ネタバレ"
            case .ko: return "스포일러"
            }
        }
        switch key {
        case "day_r18_ai": return "🆁18 AI"
        case "day_r18": return "🆁18"
        case "week_r18": return text("ranking_mode_week_r18", language: language)
        case "week_r18g": return text("ranking_mode_week_r18g", language: language)
        default: break
        }
        return rankingModeTitleMaps[language]?[key] ?? key
    }
}
