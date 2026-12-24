import AppKit
import Foundation
import PixAPCore
import SwiftUI

// MARK: - Novel Reader Themes (Paper / Sepia / Pure OLED Black #000000)

// 用户决策：阅读器主题固定三档（浅色纸张 / 暖黄护眼 / 纯黑夜间 #000000），与设置页双向同步。
enum MacNovelTheme: String, CaseIterable, Identifiable, Sendable {
    case paper
    case sepia
    case night

    var id: String { rawValue }

    init(settingValue: String, systemColorScheme: ColorScheme) {
        switch settingValue {
        case "paper":
            self = .paper
        case "sepia":
            self = .sepia
        case "night":
            self = .night
        default:
            self = systemColorScheme == .dark ? .night : .paper
        }
    }

    var backgroundColor: Color {
        switch self {
        case .paper: return Color(red: 0.985, green: 0.985, blue: 0.975)
        case .sepia: return Color(red: 0.960, green: 0.922, blue: 0.835)
        case .night: return Color.black
        }
    }

    var chromeSurfaceColor: Color {
        switch self {
        case .paper: return Color(red: 0.955, green: 0.955, blue: 0.945)
        case .sepia: return Color(red: 0.930, green: 0.885, blue: 0.785)
        case .night: return Color(white: 0.05)
        }
    }

    var cardSurfaceColor: Color {
        switch self {
        case .paper: return Color.black.opacity(0.04)
        case .sepia: return Color(red: 0.35, green: 0.25, blue: 0.12).opacity(0.07)
        case .night: return Color.white.opacity(0.06)
        }
    }

    var primaryTextColor: Color {
        switch self {
        case .paper: return Color(red: 0.11, green: 0.12, blue: 0.14)
        case .sepia: return Color(red: 0.24, green: 0.18, blue: 0.11)
        case .night: return Color(white: 0.88)
        }
    }

    var secondaryTextColor: Color {
        switch self {
        case .paper: return Color(red: 0.40, green: 0.42, blue: 0.46)
        case .sepia: return Color(red: 0.45, green: 0.36, blue: 0.24)
        case .night: return Color(white: 0.56)
        }
    }

    var translatedTextColor: Color {
        switch self {
        case .paper: return Color(red: 0.16, green: 0.20, blue: 0.28)
        case .sepia: return Color(red: 0.29, green: 0.22, blue: 0.14)
        case .night: return Color(red: 0.82, green: 0.87, blue: 0.95)
        }
    }

    var dividerColor: Color {
        switch self {
        case .paper: return Color.black.opacity(0.10)
        case .sepia: return Color(red: 0.35, green: 0.25, blue: 0.12).opacity(0.16)
        case .night: return Color.white.opacity(0.14)
        }
    }

    var preferredColorScheme: ColorScheme {
        self == .night ? .dark : .light
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .paper: return PixAPL10n.text("novel_theme_paper", language: language, fallback: "浅色纸张")
        case .sepia: return PixAPL10n.text("novel_theme_sepia", language: language, fallback: "暖黄护眼")
        case .night: return PixAPL10n.text("novel_theme_night", language: language, fallback: "纯黑夜间")
        }
    }
}

// MARK: - Desktop Reading Layout (Single / Two-Column / Side-by-Side Bilingual)

// 用户决策：桌面端小说阅读支持单栏、双栏（书页双栏排布）、双语对照三档布局。
enum MacNovelDesktopLayout: String, CaseIterable, Identifiable, Sendable {
    case single
    case twoColumn
    case bilingual

    private static let defaultsKey = "pixap.mac.novel_desktop_layout"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .single: return "rectangle"
        case .twoColumn: return "book.pages"
        case .bilingual: return "rectangle.split.2x1"
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .single:
            return PixAPL10n.text("novel_layout_single", language: language, fallback: "单栏")
        case .twoColumn:
            return PixAPL10n.text("novel_layout_two_column", language: language, fallback: "双栏")
        case .bilingual:
            return PixAPL10n.text("novel_layout_side_by_side_bilingual", language: language, fallback: "双语对照")
        }
    }

    @MainActor
    static func load(settings: AppSettingsStore) -> MacNovelDesktopLayout {
        if let raw = UserDefaults.standard.string(forKey: defaultsKey),
           let parsed = MacNovelDesktopLayout(rawValue: raw) {
            return parsed
        }
        return settings.novelBilingualMode ? .bilingual : .single
    }

    @MainActor
    static func save(_ layout: MacNovelDesktopLayout, settings: AppSettingsStore) {
        UserDefaults.standard.set(layout.rawValue, forKey: defaultsKey)
        settings.novelBilingualMode = (layout == .bilingual)
    }
}

// MARK: - Novel Font Resolver

enum MacNovelFontResolver {
    static func font(family: String, size: Double, bold: Bool) -> Font {
        let clampedSize = CGFloat(min(max(size, 12), 32))
        let weight: Font.Weight = bold ? .bold : .regular

        switch family {
        case "serif":
            return .system(size: clampedSize, weight: weight, design: .serif)
        case "rounded":
            return .system(size: clampedSize, weight: weight, design: .rounded)
        case "kaiti":
            let candidates = bold
                ? ["STKaitiSC-Bold", "Kaiti SC Bold", "STSongti-SC-Bold", "Songti SC Bold", "STKaiti", "Kaiti SC"]
                : ["STKaiti", "Kaiti SC", "BiauKai", "Songti SC"]
            for candidate in candidates {
                if NSFont(name: candidate, size: clampedSize) != nil {
                    return .custom(candidate, size: clampedSize).weight(weight)
                }
            }
            return .system(size: clampedSize, weight: weight, design: .serif)
        default:
            return .system(size: clampedSize, weight: weight, design: .default)
        }
    }

    static func headingFont(family: String, size: Double) -> Font {
        let clampedSize = CGFloat(min(max(size, 12), 32)) + 4
        switch family {
        case "serif", "kaiti":
            return .system(size: clampedSize, weight: .bold, design: .serif)
        case "rounded":
            return .system(size: clampedSize, weight: .bold, design: .rounded)
        default:
            return .system(size: clampedSize, weight: .bold, design: .default)
        }
    }

    static func horizontalPadding(for preset: String) -> CGFloat {
        switch preset {
        case "narrow": return 20
        case "wide": return 56
        default: return 36
        }
    }
}

// MARK: - Parsed Desktop Reader Blocks

enum MacNovelInlineRun: Equatable, Sendable {
    case text(String)
    case ruby(base: String, reading: String)
    case link(title: String, url: String)
    case pageJump(pageNumber: Int)
}

enum MacNovelReaderBlock: Identifiable, Equatable, Sendable {
    case chapter(id: Int, title: String, pageIndex: Int, segmentIndex: Int)
    case pageBreak(id: Int, pageNumber: Int)
    /// Grouped literary scene block preserving every original paragraph line break (`lines`)
    /// while giving translation & Story Bible cohesive ~380–580 char dialogue/narrative context.
    case paragraph(id: Int, lines: [[MacNovelInlineRun]], plainText: String, pageIndex: Int)
    case pixivImage(id: Int, illustId: Int, pageIndex: Int, previewURL: String?)
    case uploadedImage(id: Int, imageId: String, url: String)

    var id: Int {
        switch self {
        case let .chapter(id, _, _, _): return id
        case let .pageBreak(id, _): return id
        case let .paragraph(id, _, _, _): return id
        case let .pixivImage(id, _, _, _): return id
        case let .uploadedImage(id, _, _): return id
        }
    }

    var pageHint: Int {
        switch self {
        case let .chapter(_, _, pageIndex, _): return pageIndex + 1
        case let .pageBreak(_, pageNumber): return pageNumber
        case let .paragraph(_, _, _, pageIndex): return pageIndex + 1
        case .pixivImage, .uploadedImage: return 1
        }
    }

    var excerptText: String {
        switch self {
        case let .chapter(_, title, _, _): return title
        case let .paragraph(_, _, plainText, _):
            return String(plainText.prefix(72))
        case let .pageBreak(_, pageNumber): return "Page \(pageNumber)"
        case let .pixivImage(_, illustId, _, _): return "Artwork #\(illustId)"
        case .uploadedImage: return "[Image]"
        }
    }
}

struct MacNovelChapterItem: Identifiable, Equatable, Sendable {
    let id: Int
    let blockId: Int
    let title: String
    let pageIndex: Int
}

struct MacNovelParsedDocument: Equatable, Sendable {
    let blocks: [MacNovelReaderBlock]
    let chapters: [MacNovelChapterItem]
    let totalPages: Int

    var translatableParagraphs: [(id: Int, text: String)] {
        blocks.compactMap { block in
            if case let .paragraph(id, _, plainText, _) = block {
                let trimmed = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : (id: id, text: trimmed)
            }
            return nil
        }
    }

    var chapterTitlePairs: [(id: Int, title: String)] {
        chapters.map { (id: $0.blockId, title: $0.title) }
    }
}

enum MacNovelBlockParser {
    /// Target size for grouping contiguous prose/dialogue lines into a single coherent translation unit.
    /// Splits preferentially on blank lines once `softSplitChars` is reached, and never exceeds `hardCapChars`.
    private static let softSplitChars = 240
    private static let hardCapChars = 560
    private static let maxLinesPerGroup = 10

    static func buildDocument(from segments: [NovelParsedSegment]) -> MacNovelParsedDocument {
        var blocks: [MacNovelReaderBlock] = []
        var chapters: [MacNovelChapterItem] = []
        var nextBlockId = 1
        var currentPageIndex = 0
        var pendingLineRuns: [MacNovelInlineRun] = []

        var groupedLines: [[MacNovelInlineRun]] = []
        var groupedPlainLines: [String] = []
        var groupedCharCount = 0

        func flushGroup() {
            guard !groupedLines.isEmpty else { return }
            let combinedPlain = groupedPlainLines.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !combinedPlain.isEmpty {
                blocks.append(
                    .paragraph(
                        id: nextBlockId,
                        lines: groupedLines,
                        plainText: combinedPlain,
                        pageIndex: currentPageIndex
                    )
                )
                nextBlockId += 1
            }
            groupedLines.removeAll(keepingCapacity: true)
            groupedPlainLines.removeAll(keepingCapacity: true)
            groupedCharCount = 0
        }

        func flushLine(isBlankSeparator: Bool) {
            if !pendingLineRuns.isEmpty {
                let plain = buildPlainText(from: pendingLineRuns).trimmingCharacters(in: .whitespacesAndNewlines)
                if !plain.isEmpty {
                    let projected = groupedCharCount + plain.count + (groupedPlainLines.isEmpty ? 0 : 1)
                    if !groupedLines.isEmpty && (projected > hardCapChars || groupedLines.count >= maxLinesPerGroup) {
                        flushGroup()
                    }
                    groupedLines.append(pendingLineRuns)
                    groupedPlainLines.append(plain)
                    groupedCharCount += plain.count + (groupedPlainLines.count > 1 ? 1 : 0)
                }
                pendingLineRuns.removeAll(keepingCapacity: true)
            }
            if isBlankSeparator && groupedCharCount >= softSplitChars {
                flushGroup()
            }
        }

        for (segIdx, segment) in segments.enumerated() {
            switch segment {
            case let .text(raw):
                let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
                for (lineOffset, subLine) in lines.enumerated() {
                    let text = String(subLine)
                    if lineOffset > 0 {
                        let isBlank = pendingLineRuns.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        flushLine(isBlankSeparator: isBlank)
                    }
                    if !text.isEmpty {
                        pendingLineRuns.append(.text(text))
                    }
                }
            case let .ruby(base, reading):
                pendingLineRuns.append(.ruby(base: base, reading: reading))
            case let .link(title, url):
                pendingLineRuns.append(.link(title: title, url: url))
            case let .pageJump(pageNumber):
                pendingLineRuns.append(.pageJump(pageNumber: pageNumber))
            case let .chapter(title):
                flushLine(isBlankSeparator: true)
                flushGroup()
                let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanTitle.isEmpty {
                    let blockId = nextBlockId
                    nextBlockId += 1
                    blocks.append(.chapter(id: blockId, title: cleanTitle, pageIndex: currentPageIndex, segmentIndex: segIdx))
                    chapters.append(MacNovelChapterItem(id: chapters.count, blockId: blockId, title: cleanTitle, pageIndex: currentPageIndex))
                }
            case .newPage:
                flushLine(isBlankSeparator: true)
                flushGroup()
                currentPageIndex += 1
                blocks.append(.pageBreak(id: nextBlockId, pageNumber: currentPageIndex + 1))
                nextBlockId += 1
            case let .pixivImage(illustId, pageIndex, previewURL):
                flushLine(isBlankSeparator: true)
                flushGroup()
                blocks.append(.pixivImage(id: nextBlockId, illustId: illustId, pageIndex: pageIndex, previewURL: previewURL))
                nextBlockId += 1
            case let .uploadedImage(imageId, url):
                flushLine(isBlankSeparator: true)
                flushGroup()
                blocks.append(.uploadedImage(id: nextBlockId, imageId: imageId, url: url))
                nextBlockId += 1
            }
        }
        flushLine(isBlankSeparator: true)
        flushGroup()

        return MacNovelParsedDocument(
            blocks: blocks,
            chapters: chapters,
            totalPages: max(1, currentPageIndex + 1)
        )
    }

    private static func buildPlainText(from runs: [MacNovelInlineRun]) -> String {
        var out = ""
        for run in runs {
            switch run {
            case let .text(s): out.append(s)
            case let .ruby(base, _): out.append(base)
            case let .link(title, _): out.append(title)
            case let .pageJump(page): out.append("P\(page)")
            }
        }
        return out
    }
}

// MARK: - Progress Persistence Helper (Account & DemoMode Scoped)

@MainActor
enum MacNovelProgressHelper {
    private static let maxStoredRatios = 120

    private static func scopedProgressKey(runtime: PixAPRuntime) -> String {
        let scope = runtime.auth.activeScopeSnapshot
        return "pixap.novel_progress_ratio.\(scope.isDemoMode ? "demo" : "live").\(scope.userId ?? "guest")"
    }

    static func loadProgressRatio(novelId: Int, runtime: PixAPRuntime) -> Double? {
        guard novelId > 0 else { return nil }
        let key = scopedProgressKey(runtime: runtime)
        if let dict = UserDefaults.standard.dictionary(forKey: key) as? [String: Double],
           let val = dict["\(novelId)"], val.isFinite, val > 0 {
            return min(max(val, 0.01), 1.0)
        }
        let legacyKey = "pixap.novel_progress_ratio.\(novelId)"
        let legacyVal = UserDefaults.standard.double(forKey: legacyKey)
        if legacyVal.isFinite && legacyVal > 0 {
            return min(max(legacyVal, 0.01), 1.0)
        }
        return nil
    }

    static func loadSavedBlockOffset(novelId: Int, runtime: PixAPRuntime) -> Double? {
        guard novelId > 0 else { return nil }
        guard let record = try? runtime.novelViewerStore.offset(forNovelId: novelId),
              record.offset.isFinite, record.offset > 0 else {
            return nil
        }
        return record.offset
    }

    static func saveProgress(
        novelId: Int,
        ratio: Double,
        blockId: Int,
        runtime: PixAPRuntime
    ) {
        guard novelId > 0, ratio.isFinite else { return }
        let clamped = min(max(ratio, 0.01), 1.0)

        let key = scopedProgressKey(runtime: runtime)
        var dict = (UserDefaults.standard.dictionary(forKey: key) as? [String: Double]) ?? [:]
        dict["\(novelId)"] = clamped
        if dict.count > maxStoredRatios {
            dict = Dictionary(uniqueKeysWithValues: dict.prefix(maxStoredRatios).map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(dict, forKey: key)

        if !runtime.settings.isDemoMode {
            UserDefaults.standard.set(clamped, forKey: "pixap.novel_progress_ratio.\(novelId)")
        }

        let offsetToPersist = blockId > 0 ? Double(blockId) : (clamped * 1000.0)
        try? runtime.novelViewerStore.saveOffset(offsetToPersist, forNovelId: novelId)
    }

    static func removeProgress(novelId: Int, runtime: PixAPRuntime) {
        guard novelId > 0 else { return }
        let key = scopedProgressKey(runtime: runtime)
        if var dict = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] {
            dict.removeValue(forKey: "\(novelId)")
            UserDefaults.standard.set(dict, forKey: key)
        }
        if !runtime.settings.isDemoMode {
            UserDefaults.standard.removeObject(forKey: "pixap.novel_progress_ratio.\(novelId)")
        }
    }
}
