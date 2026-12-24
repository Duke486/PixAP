import CoreGraphics
import CoreML
import CoreText
import CoreVideo
import Foundation
import ImageIO
import Vision

// MARK: - Holiday Festival Catalog & Calendar

/// Supported seasonal festivals for PixAP's optional Holiday Atmosphere mode.
/// All date calculations run 100% locally via Gregorian + Chinese lunar calendars (zero network).
public enum HolidayFestival: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case springFestival = "spring_festival"
    case christmas = "christmas"
    case halloween = "halloween"
    case valentines = "valentines"
    case qixi = "qixi"
    case midAutumn = "mid_autumn"
    case aprilFools = "april_fools"
    case childrensDay = "childrens_day"
    case newYear = "new_year"

    public var id: String { rawValue }

    /// Full localized festival name shown in Settings -> Other -> Holiday Atmosphere.
    public func displayTitle(language: AppLanguage) -> String {
        switch (self, language) {
        case (.springFestival, .zhCN): return "春节"
        case (.springFestival, .zhTW): return "春節"
        case (.springFestival, .enUS): return "Spring Festival"
        case (.springFestival, .ja): return "春節"
        case (.springFestival, .ko): return "설날"

        case (.christmas, .zhCN): return "圣诞节"
        case (.christmas, .zhTW): return "聖誕節"
        case (.christmas, .enUS): return "Christmas"
        case (.christmas, .ja): return "クリスマス"
        case (.christmas, .ko): return "크리스마스"

        case (.halloween, .zhCN): return "万圣节"
        case (.halloween, .zhTW): return "萬聖節"
        case (.halloween, .enUS): return "Halloween"
        case (.halloween, .ja): return "ハロウィン"
        case (.halloween, .ko): return "할로윈"

        case (.valentines, .zhCN): return "情人节"
        case (.valentines, .zhTW): return "情人節"
        case (.valentines, .enUS): return "Valentine's Day"
        case (.valentines, .ja): return "バレンタイン"
        case (.valentines, .ko): return "밸런타인데이"

        case (.qixi, .zhCN): return "七夕节"
        case (.qixi, .zhTW): return "七夕節"
        case (.qixi, .enUS): return "Qixi Festival"
        case (.qixi, .ja): return "七夕"
        case (.qixi, .ko): return "칠석"

        case (.midAutumn, .zhCN): return "中秋节"
        case (.midAutumn, .zhTW): return "中秋節"
        case (.midAutumn, .enUS): return "Mid-Autumn"
        case (.midAutumn, .ja): return "中秋の名月"
        case (.midAutumn, .ko): return "추석"

        case (.aprilFools, .zhCN): return "愚人节"
        case (.aprilFools, .zhTW): return "愚人節"
        case (.aprilFools, .enUS): return "April Fools"
        case (.aprilFools, .ja): return "エイプリルフール"
        case (.aprilFools, .ko): return "만우절"

        case (.childrensDay, .zhCN): return "儿童节"
        case (.childrensDay, .zhTW): return "兒童節"
        case (.childrensDay, .enUS): return "Children's Day"
        case (.childrensDay, .ja): return "こどもの日"
        case (.childrensDay, .ko): return "어린이날"

        case (.newYear, .zhCN): return "元旦跨年"
        case (.newYear, .zhTW): return "元旦跨年"
        case (.newYear, .enUS): return "New Year"
        case (.newYear, .ja): return "お正月"
        case (.newYear, .ko): return "새해"
        }
    }

    /// Ultra-compact prompt label with a trailing question mark placed next to the Home
    /// `Recommend / Latest` switcher so narrow iPhone layouts never squeeze the switcher.
    public func shortPromptTitle(language: AppLanguage) -> String {
        switch (self, language) {
        case (.springFestival, .zhCN): return "春节？"
        case (.springFestival, .zhTW): return "春節？"
        case (.springFestival, .enUS): return "Spring?"
        case (.springFestival, .ja): return "春節？"
        case (.springFestival, .ko): return "설날?"

        case (.christmas, .zhCN): return "圣诞？"
        case (.christmas, .zhTW): return "聖誕？"
        case (.christmas, .enUS): return "Santa?"
        case (.christmas, .ja): return "Xmas?"
        case (.christmas, .ko): return "성탄?"

        case (.halloween, .zhCN): return "万圣？"
        case (.halloween, .zhTW): return "萬聖？"
        case (.halloween, .enUS): return "Spooky?"
        case (.halloween, .ja): return "魔女？"
        case (.halloween, .ko): return "할로윈?"

        case (.valentines, .zhCN): return "情人？"
        case (.valentines, .zhTW): return "情人？"
        case (.valentines, .enUS): return "Love?"
        case (.valentines, .ja): return "恋？"
        case (.valentines, .ko): return "발렌?"

        case (.qixi, .zhCN): return "七夕？"
        case (.qixi, .zhTW): return "七夕？"
        case (.qixi, .enUS): return "Qixi?"
        case (.qixi, .ja): return "七夕？"
        case (.qixi, .ko): return "칠석?"

        case (.midAutumn, .zhCN): return "中秋？"
        case (.midAutumn, .zhTW): return "中秋？"
        case (.midAutumn, .enUS): return "Moon?"
        case (.midAutumn, .ja): return "月見？"
        case (.midAutumn, .ko): return "추석?"

        case (.aprilFools, .zhCN): return "愚人？"
        case (.aprilFools, .zhTW): return "愚人？"
        case (.aprilFools, .enUS): return "Fools?"
        case (.aprilFools, .ja): return "嘘？"
        case (.aprilFools, .ko): return "만우?"

        case (.childrensDay, .zhCN): return "六一？"
        case (.childrensDay, .zhTW): return "兒童？"
        case (.childrensDay, .enUS): return "Kids?"
        case (.childrensDay, .ja): return "子供？"
        case (.childrensDay, .ko): return "어린이?"

        case (.newYear, .zhCN): return "跨年？"
        case (.newYear, .zhTW): return "跨年？"
        case (.newYear, .enUS): return "New Year?"
        case (.newYear, .ja): return "新年？"
        case (.newYear, .ko): return "새해?"
        }
    }

    /// Temporary runtime accent color ARGB override (never mutates user's persisted theme color).
    public var themeSeedColorARGB: Int {
        switch self {
        case .springFestival: return 0xFFD92D20
        case .christmas:      return 0xFFC81E3A
        case .halloween:      return 0xFFEA580C
        case .valentines:     return 0xFFEC4899
        case .qixi:           return 0xFF8B5CF6
        case .midAutumn:      return 0xFFD97706
        case .aprilFools:     return 0xFF10B981
        case .childrensDay:   return 0xFF0EA5E9
        case .newYear:        return 0xFFE11D48
        }
    }

    /// Particle tint ARGB for gentle seasonal atmosphere particles on artwork cards.
    public var particleTintARGB: Int {
        switch self {
        case .christmas:      return 0xFFFFFFFF
        case .springFestival: return 0xFFFDE047
        case .halloween:      return 0xFFFB923C
        case .valentines:     return 0xFFF9A8D4
        case .qixi:           return 0xFFC4B5FD
        case .midAutumn:      return 0xFFFEF08A
        case .aprilFools:     return 0xFF6EE7B7
        case .childrensDay:   return 0xFF7DD3FC
        case .newYear:        return 0xFFFDE047
        }
    }
}

/// User preference in Settings -> Other -> Holiday Atmosphere.
public enum HolidayAtmospherePreference: Equatable, Hashable, Sendable {
    case auto
    case disabled
    case forced(HolidayFestival)

    public var rawValue: String {
        switch self {
        case .auto: return "auto"
        case .disabled: return "disabled"
        case .forced(let festival): return festival.rawValue
        }
    }

    public init(rawValue: String) {
        switch rawValue {
        case "auto": self = .auto
        case "disabled": self = .disabled
        default:
            if let festival = HolidayFestival(rawValue: rawValue) {
                self = .forced(festival)
            } else {
                self = .auto
            }
        }
    }

    public static var allOptions: [HolidayAtmospherePreference] {
        [.auto, .disabled] + HolidayFestival.allCases.map { .forced($0) }
    }

    public func displayTitle(language: AppLanguage) -> String {
        switch self {
        case .auto:
            switch language {
            case .zhCN: return "自动"
            case .zhTW: return "自動"
            case .enUS: return "Auto"
            case .ja: return "自動"
            case .ko: return "자동"
            }
        case .disabled:
            switch language {
            case .zhCN: return "禁用"
            case .zhTW: return "停用"
            case .enUS: return "Disabled"
            case .ja: return "無効"
            case .ko: return "비활성화"
            }
        case .forced(let festival):
            return festival.displayTitle(language: language)
        }
    }
}

/// Local Gregorian + Chinese Lunar calendar resolver (zero network calls).
public enum HolidayCalendar {
    public struct ActiveWindow: Equatable, Sendable {
        public let festival: HolidayFestival
        public let cycleKey: String

        public init(festival: HolidayFestival, cycleKey: String) {
            self.festival = festival
            self.cycleKey = cycleKey
        }
    }

    /// Perpetual Gregorian + Chinese Lunar calendar resolver (1900–2100+, zero network calls).
    /// Every festival activates for **strictly 3 days**: `[festivalDay - 1, festivalDay, festivalDay + 1]`.
    /// Using real calendar day offsets handles 29-day vs 30-day lunar 腊月 (小月/大月), leap years,
    /// leap lunar months (ignored), and year boundaries (`Dec 31 -> Jan 2`) automatically.
    public static func activeWindow(on date: Date = Date(), timeZone: TimeZone = .current) -> ActiveWindow? {
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = timeZone
        var lunar = Calendar(identifier: .chinese)
        lunar.timeZone = timeZone

        // Anchor at local noon so DST transitions never shift calendar dates when adding ±1 day.
        let baseComps = greg.dateComponents([.year, .month, .day], from: date)
        guard let noonToday = greg.date(from: DateComponents(
            timeZone: timeZone,
            year: baseComps.year,
            month: baseComps.month,
            day: baseComps.day,
            hour: 12
        )) else {
            return nil
        }

        // Exact festival day (`delta == 0`) always takes precedence over a ±1 day neighbor if
        // a Gregorian and Lunar festival happen to sit adjacent in a given year (e.g. Feb 14 vs CNY).
        for delta in [0, 1, -1] {
            guard let candidateDay = greg.date(byAdding: .day, value: delta, to: noonToday) else { continue }
            if let festival = exactFestival(on: candidateDay, gregorian: greg, lunar: lunar) {
                let anchorYear = greg.component(.year, from: candidateDay)
                return ActiveWindow(festival: festival, cycleKey: "\(anchorYear)-\(festival.rawValue)")
            }
        }
        return nil
    }

    private static func exactFestival(
        on noonDate: Date,
        gregorian: Calendar,
        lunar: Calendar
    ) -> HolidayFestival? {
        let g = gregorian.dateComponents([.month, .day], from: noonDate)
        let l = lunar.dateComponents([.month, .day, .isLeapMonth], from: noonDate)

        // Exact Chinese Lunar holidays (strictly excluding intercalary leap months `isLeapMonth == true`).
        if l.isLeapMonth != true, let lm = l.month, let ld = l.day {
            if lm == 1 && ld == 1 { return .springFestival } // 正月初一 (±1d covers 除夕 even in 29-day 腊月小月 + 初二)
            if lm == 7 && ld == 7 { return .qixi }           // 七月初七 (初六/初七/初八)
            if lm == 8 && ld == 15 { return .midAutumn }     // 八月十五 (十四/十五/十六)
        }

        // Exact Gregorian holidays.
        if let gm = g.month, let gd = g.day {
            if gm == 1 && gd == 1 { return .newYear }        // 12/31, 1/1, 1/2
            if gm == 2 && gd == 14 { return .valentines }    // 2/13, 2/14, 2/15
            if gm == 4 && gd == 1 { return .aprilFools }     // 3/31, 4/1, 4/2
            if gm == 6 && gd == 1 { return .childrensDay }   // 5/31, 6/1, 6/2
            if gm == 10 && gd == 31 { return .halloween }    // 10/30, 10/31, 11/1
            if gm == 12 && gd == 25 { return .christmas }    // 12/24, 12/25, 12/26
        }
        return nil
    }
}

// MARK: - Bundled High-Craft Transparent PNG Sticker Assets

/// High-craft cel-shaded transparent PNG sticker assets bundled in `PixAPCore/Resources/HolidayStickers/`.
public enum HolidayStickerAsset: String, CaseIterable, Hashable, Sendable {
    case santaHat = "santa_hat"
    case santaBeard = "santa_beard"
    case candyCane = "candy_cane"
    case giftBox = "gift_box"
    case fuDiamond = "fu_diamond"
    case redLantern = "red_lantern"
    case redEnvelope = "red_envelope"
    case sparkler = "sparkler"
    case pumpkin = "pumpkin"
    case witchHat = "witch_hat"
    case clownFace = "clown_face"
    case redRose = "red_rose"
    case bunnyEars = "bunny_ears"
    case pixelShades = "pixel_shades"
    case lollipop = "lollipop"
    case crown = "crown"
    case caishenHat = "caishen_hat"
    case valentineChoco = "valentine_choco"
    case qixiHairpin = "qixi_hairpin"
    case qixiKnot = "qixi_knot"
    case mooncake = "mooncake"
    case partyHat = "party_hat"
    case newyearBadge = "newyear_badge"

    private static let cgCache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.countLimit = 32
        return c
    }()

    public func loadCGImage() -> CGImage? {
        let key = rawValue as NSString
        if let hit = Self.cgCache.object(forKey: key) {
            return hit
        }
        guard let url = Bundle.module.url(forResource: rawValue, withExtension: "png", subdirectory: "HolidayStickers"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        Self.cgCache.setObject(cg, forKey: key)
        return cg
    }
}

// MARK: - Crisp Outlined Festive Bookmark Icons (O(W*H) Chamfer-RGB + SF Symbol Hybrid)

/// Renders Apple-grade festive bookmark icons matched to Apple's native `heart` / `heart.fill` optical size:
/// - Bookmarked: auto-fitted full-color `AppleColorEmoji` glyph (`🧧`, `🎄`, `🎃`, `🌹`, `🌟`, `🌙`, `🤡`, `🍭`, `🎉`)
///   measured via `CTLineGetImageBounds` so SBIX bitmaps never clip on iOS 26.
/// - Unbookmarked: uses crisp native Apple SF Symbols (`star`, `moon`, `face.smiling`, `party.popper`) where
///   available, and an ultra-fast `O(W·H)` 2-pass Chamfer distance + multi-channel RGB Sobel thin outline (`~1pt`)
///   for emoji silhouettes (`🧧`, `🎄`, `🎃`, `🌹`, `🍭`).
public enum HolidayBookmarkIconFactory {
    private static let cache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.countLimit = 128
        return c
    }()

    public static func emoji(for festival: HolidayFestival) -> String {
        switch festival {
        case .springFestival: return "🧧"
        case .christmas:      return "🎄"
        case .halloween:      return "🎃"
        case .valentines:     return "🌹"
        case .qixi:           return "🌟"
        case .midAutumn:      return "🌙"
        case .aprilFools:     return "🤡"
        case .childrensDay:   return "🍭"
        case .newYear:        return "🎉"
        }
    }

    /// Native Apple SF Symbol name for unbookmarked outline state where Apple ships an exact crisp match.
    public static func unbookmarkedSystemSymbol(for festival: HolidayFestival) -> String? {
        switch festival {
        case .qixi:       return "star"
        case .midAutumn:  return "moon"
        case .aprilFools: return "face.smiling"
        case .newYear:    return "party.popper"
        default:          return nil
        }
    }

    public static func makeCGImage(
        festival: HolidayFestival,
        bookmarked: Bool,
        darkMode: Bool,
        pointSize: CGFloat = 20.0,
        scale: CGFloat = 3.0
    ) -> CGImage? {
        let s = max(2.0, min(3.0, scale.rounded()))
        let pt = max(14.0, min(28.0, pointSize.rounded()))
        let key = "v4|\(festival.rawValue)|\(bookmarked ? 1 : 0)|\(darkMode ? 1 : 0)|\(Int(pt))|\(Int(s))" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }

        let px = Int((pt * s).rounded())
        guard let colorCG = renderEmojiFitted(emoji(for: festival), px: px) else {
            return nil
        }

        let result: CGImage?
        if bookmarked {
            result = colorCG
        } else {
            result = makeFastCrispMono(from: colorCG, darkMode: darkMode, scale: s)
        }

        if let result {
            cache.setObject(result, forKey: key)
        }
        return result
    }

    private static func renderEmojiFitted(_ emoji: String, px: Int) -> CGImage? {
        // Render at high resolution first, then trim actual transparent SBIX tile padding so every
        // holiday icon matches Apple's native heart optical weight (~92% of target box).
        let hi = max(px * 2, 128)
        var scratch = [UInt8](repeating: 0, count: hi * hi * 4)
        guard let hiCtx = CGContext(
            data: &scratch,
            width: hi,
            height: hi,
            bitsPerComponent: 8,
            bytesPerRow: hi * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        let baseFont = CTFontCreateWithName("AppleColorEmoji" as CFString, CGFloat(hi) * 0.72, nil)
        let attr = NSAttributedString(
            string: emoji,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): baseFont]
        )
        let line = CTLineCreateWithAttributedString(attr)
        let bounds = CTLineGetImageBounds(line, hiCtx)
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        let initScale = min(1.0, (CGFloat(hi) * 0.84) / max(bounds.width, bounds.height))
        let tx = (CGFloat(hi) - bounds.width * initScale) * 0.5 - bounds.origin.x * initScale
        let ty = (CGFloat(hi) - bounds.height * initScale) * 0.5 - bounds.origin.y * initScale
        hiCtx.saveGState()
        hiCtx.translateBy(x: tx, y: ty)
        hiCtx.scaleBy(x: initScale, y: initScale)
        hiCtx.textPosition = .zero
        CTLineDraw(line, hiCtx)
        hiCtx.restoreGState()

        var minX = hi, maxX = -1, minY = hi, maxY = -1
        for y in 0..<hi {
            let row = y * hi * 4
            for x in 0..<hi {
                if scratch[row + x * 4 + 3] > 16 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX > minX, maxY > minY,
              let hiCG = hiCtx.makeImage(),
              let trimmed = hiCG.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) else {
            return nil
        }

        guard let outCtx = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: px * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        outCtx.interpolationQuality = .high
        let tw = CGFloat(trimmed.width)
        let th = CGFloat(trimmed.height)
        let targetMax = CGFloat(px) * 0.92
        let drawScale = targetMax / max(1, max(tw, th))
        let dw = tw * drawScale
        let dh = th * drawScale
        outCtx.draw(trimmed, in: CGRect(x: (CGFloat(px) - dw) * 0.5, y: (CGFloat(px) - dh) * 0.5, width: dw, height: dh))
        return outCtx.makeImage()
    }

    /// O(W·H) 2-pass Chamfer distance transform + RGB multi-channel Sobel outline (~0.95pt crisp stroke).
    private static func makeFastCrispMono(from colorCG: CGImage, darkMode: Bool, scale: CGFloat) -> CGImage? {
        let w = colorCG.width
        let h = colorCG.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        guard let readCtx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        readCtx.draw(colorCG, in: CGRect(x: 0, y: 0, width: w, height: h))

        var alpha = [Float](repeating: 0, count: w * h)
        var rCh = [Float](repeating: 0, count: w * h)
        var gCh = [Float](repeating: 0, count: w * h)
        var bCh = [Float](repeating: 0, count: w * h)
        var dist = [Float](repeating: 999, count: w * h)

        for i in 0..<(w * h) {
            let a = Float(rgba[i * 4 + 3]) / 255.0
            alpha[i] = a
            if a > 0.12 {
                rCh[i] = min(1, Float(rgba[i * 4]) / 255.0 / a)
                gCh[i] = min(1, Float(rgba[i * 4 + 1]) / 255.0 / a)
                bCh[i] = min(1, Float(rgba[i * 4 + 2]) / 255.0 / a)
            } else {
                dist[i] = 0
            }
        }

        // Forward + backward Chamfer distance transform from exterior (`O(W·H)`)
        for y in 0..<h {
            for x in 0..<w {
                let idx = y * w + x
                var d = dist[idx]
                if d == 0 { continue }
                if x > 0 { d = min(d, dist[idx - 1] + 1.0) }
                if y > 0 { d = min(d, dist[idx - w] + 1.0) }
                if x > 0 && y > 0 { d = min(d, dist[idx - w - 1] + 1.414) }
                if x + 1 < w && y > 0 { d = min(d, dist[idx - w + 1] + 1.414) }
                dist[idx] = d
            }
        }
        for y in stride(from: h - 1, through: 0, by: -1) {
            for x in stride(from: w - 1, through: 0, by: -1) {
                let idx = y * w + x
                var d = dist[idx]
                if d == 0 { continue }
                if x + 1 < w { d = min(d, dist[idx + 1] + 1.0) }
                if y + 1 < h { d = min(d, dist[idx + w] + 1.0) }
                if x + 1 < w && y + 1 < h { d = min(d, dist[idx + w + 1] + 1.414) }
                if x > 0 && y + 1 < h { d = min(d, dist[idx + w - 1] + 1.414) }
                dist[idx] = d
            }
        }

        let strokeWidthPx = Float(max(1.3, scale * 0.95))
        let inkR: Float = darkMode ? 0.85 : 0.36
        let inkG: Float = darkMode ? 0.87 : 0.38
        let inkB: Float = darkMode ? 0.91 : 0.42
        var out = [UInt8](repeating: 0, count: w * h * 4)

        for y in 0..<h {
            for x in 0..<w {
                let idx = y * w + x
                let a0 = alpha[idx]
                guard a0 > 0.04 else { continue }
                let d = dist[idx]
                let outerEdge: Float
                if d <= strokeWidthPx {
                    outerEdge = min(1, a0 * 1.25)
                } else if d < strokeWidthPx + 0.9 {
                    outerEdge = (1.0 - (d - strokeWidthPx) / 0.9) * min(1, a0 * 1.25)
                } else {
                    outerEdge = 0
                }

                var innerEdge: Float = 0
                if d > strokeWidthPx + 0.4 && x > 1 && x < w - 2 && y > 1 && y < h - 2 {
                    func grad(_ ch: [Float]) -> Float {
                        let gx = -ch[(y - 1) * w + (x - 1)] + ch[(y - 1) * w + (x + 1)]
                            - 2 * ch[y * w + (x - 1)] + 2 * ch[y * w + (x + 1)]
                            - ch[(y + 1) * w + (x - 1)] + ch[(y + 1) * w + (x + 1)]
                        let gy = -ch[(y - 1) * w + (x - 1)] - 2 * ch[(y - 1) * w + x] - ch[(y - 1) * w + (x + 1)]
                            + ch[(y + 1) * w + (x - 1)] + 2 * ch[(y + 1) * w + x] + ch[(y + 1) * w + (x + 1)]
                        return sqrt(gx * gx + gy * gy)
                    }
                    let maxMag = max(grad(rCh), max(grad(gCh), grad(bCh)))
                    innerEdge = max(0, min(0.85, (maxMag - 0.85) * 0.65))
                }

                let finalA = min(1, max(outerEdge, innerEdge))
                out[idx * 4 + 0] = UInt8(round(inkR * finalA * 255))
                out[idx * 4 + 1] = UInt8(round(inkG * finalA * 255))
                out[idx * 4 + 2] = UInt8(round(inkB * finalA * 255))
                out[idx * 4 + 3] = UInt8(round(finalA * 255))
            }
        }

        guard let outCtx = CGContext(
            data: &out,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        return outCtx.makeImage()
    }
}

// MARK: - 7-Class Sanitized CoreML Anchor Contract (`PixAPFestiveDetector`)

/// Sanitized 7-class index matching `PixAPFestiveDetector.mlpackage` (`metadata.json` contract).
public enum HolidayPartKind: Int, Codable, CaseIterable, Hashable, Sendable {
    case head = 0
    case face = 1
    case eye = 2
    case hand = 3
    case upperPart = 4
    case fatPart = 5
    case cutePart = 6

    public var wireName: String {
        switch self {
        case .head: return "head"
        case .face: return "face"
        case .eye: return "eye"
        case .hand: return "hand"
        case .upperPart: return "upper_part"
        case .fatPart: return "fat_part"
        case .cutePart: return "cute_part"
        }
    }

    public var defaultConfidenceThreshold: Float {
        switch self {
        case .head: return 0.38
        case .face: return 0.38
        case .eye: return 0.35
        case .hand: return 0.42
        case .upperPart: return 0.45
        case .fatPart: return 0.40
        case .cutePart: return 0.40
        }
    }
}

/// Top-Left normalized `[0, 1]` bounding box predicted by `PixAPFestiveDetector` or Vision crown estimator.
public struct HolidayAnchorBox: Equatable, Sendable {
    public let kind: HolidayPartKind
    public let confidence: Float
    public let rect: CGRect

    public init(kind: HolidayPartKind, confidence: Float, rect: CGRect) {
        self.kind = kind
        self.confidence = confidence
        self.rect = rect
    }
}

/// Geometrically linked character head cluster derived from `head ⊃ face ⊃ eye`.
public struct HolidayHeadCluster: Equatable, Sendable {
    public let headRect: CGRect
    public let faceRect: CGRect?
    public let leftEyeCenter: CGPoint?
    public let rightEyeCenter: CGPoint?
    public let rollRadians: CGFloat
    public let derivedMouthPoint: CGPoint?

    public init(
        headRect: CGRect,
        faceRect: CGRect?,
        leftEyeCenter: CGPoint?,
        rightEyeCenter: CGPoint?,
        rollRadians: CGFloat,
        derivedMouthPoint: CGPoint?
    ) {
        self.headRect = headRect
        self.faceRect = faceRect
        self.leftEyeCenter = leftEyeCenter
        self.rightEyeCenter = rightEyeCenter
        self.rollRadians = rollRadians
        self.derivedMouthPoint = derivedMouthPoint
    }
}

/// Festival-agnostic cached anchor summary for a single artwork card (`illustId`).
public struct HolidayCardAnchors: Equatable, Sendable {
    /// Bumped to v5 for face-roll + torso-vector pelvis + zero-clutter verified anchors.
    public static let schemaVersion = 5

    public let detections: [HolidayAnchorBox]
    /// `true` when produced by the dedicated 7-class CoreML model; `false` for local Vision estimation
    /// so cards automatically upgrade once `PixAPFestiveDetector` is bundled.
    public let isFromCoreMLModel: Bool

    public init(
        detections: [HolidayAnchorBox],
        isFromCoreMLModel: Bool = false
    ) {
        self.detections = detections
        self.isFromCoreMLModel = isFromCoreMLModel
    }

    public var isEmpty: Bool { detections.isEmpty }

    public func encodeCompactJSON() -> Data? {
        struct Wire: Codable {
            let v: Int
            let m: Int
            let dets: [[Double]]
        }
        let rows: [[Double]] = detections.map { d in
            [
                Double(d.kind.rawValue),
                (Double(d.confidence) * 1000).rounded() / 1000,
                (Double(d.rect.minX) * 10000).rounded() / 10000,
                (Double(d.rect.minY) * 10000).rounded() / 10000,
                (Double(d.rect.maxX) * 10000).rounded() / 10000,
                (Double(d.rect.maxY) * 10000).rounded() / 10000,
            ]
        }
        return try? JSONEncoder().encode(
            Wire(v: Self.schemaVersion, m: isFromCoreMLModel ? 1 : 0, dets: rows)
        )
    }

    public static func decodeCompactJSON(_ data: Data) -> HolidayCardAnchors? {
        struct Wire: Codable {
            let v: Int
            let m: Int?
            let dets: [[Double]]
        }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data),
              wire.v == Self.schemaVersion else {
            return nil
        }
        let boxes: [HolidayAnchorBox] = wire.dets.compactMap { row in
            guard row.count == 6,
                  let kind = HolidayPartKind(rawValue: Int(row[0].rounded())) else { return nil }
            let x1 = max(0, min(1, row[2]))
            let y1 = max(0, min(1, row[3]))
            let x2 = max(x1, min(1, row[4]))
            let y2 = max(y1, min(1, row[5]))
            guard x2 - x1 > 0.004, y2 - y1 > 0.004 else { return nil }
            return HolidayAnchorBox(
                kind: kind,
                confidence: Float(row[1]),
                rect: CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
            )
        }
        return HolidayCardAnchors(
            detections: boxes,
            isFromCoreMLModel: (wire.m ?? 0) != 0
        )
    }
}

/// Visual sticker placement planned for an artwork card in normalized `[0, 1]` coordinates.
public struct HolidayStickerPlacement: Equatable, Sendable {
    public enum Style: Equatable, Sendable {
        case asset(HolidayStickerAsset)
    }

    public let style: Style
    /// Anchor point in Top-Left normalized `[0, 1]` image space.
    public let normalizedCenter: CGPoint
    /// Width relative to card media width (`0.08...0.52`).
    public let normalizedWidth: CGFloat
    /// Clockwise rotation in radians around `(anchorXFraction, anchorYFraction)`.
    public let rotationRadians: CGFloat
    /// Horizontal pivot fraction within the sticker (`0.5` = center; `0.63` = Santa hat fur brim center).
    public let anchorXFraction: CGFloat
    /// Vertical pivot fraction within the sticker (`0.5` = center; `0.74` = lower fur cuff / ear base for headwear).
    public let anchorYFraction: CGFloat

    public init(
        style: Style,
        normalizedCenter: CGPoint,
        normalizedWidth: CGFloat,
        rotationRadians: CGFloat = 0,
        anchorXFraction: CGFloat = 0.5,
        anchorYFraction: CGFloat = 0.5
    ) {
        self.style = style
        self.normalizedCenter = normalizedCenter
        self.normalizedWidth = normalizedWidth
        self.rotationRadians = rotationRadians
        self.anchorXFraction = anchorXFraction
        self.anchorYFraction = anchorYFraction
    }
}

// MARK: - CoreML Post-Processing & Geometric Derivation

public enum HolidayDetectorPostProcessor {
    public static let inputSide: CGFloat = 416.0
    public static let anchorCount: Int = 3549
    public static let classCount: Int = 7

    public struct LetterboxTransform: Equatable, Sendable {
        public let scale: CGFloat
        public let padX: CGFloat
        public let padY: CGFloat
        public let sourceWidth: CGFloat
        public let sourceHeight: CGFloat

        public init(sourceWidth: CGFloat, sourceHeight: CGFloat, inputSide: CGFloat = HolidayDetectorPostProcessor.inputSide) {
            let sw = max(1, sourceWidth)
            let sh = max(1, sourceHeight)
            let s = min(inputSide / sw, inputSide / sh)
            let scaledW = sw * s
            let scaledH = sh * s
            self.scale = s
            self.padX = (inputSide - scaledW) * 0.5
            self.padY = (inputSide - scaledH) * 0.5
            self.sourceWidth = sw
            self.sourceHeight = sh
        }

        public func unletterboxNormalized(x1: CGFloat, y1: CGFloat, x2: CGFloat, y2: CGFloat) -> CGRect? {
            let nx1 = max(0, min(1, (x1 - padX) / (sourceWidth * scale)))
            let ny1 = max(0, min(1, (y1 - padY) / (sourceHeight * scale)))
            let nx2 = max(0, min(1, (x2 - padX) / (sourceWidth * scale)))
            let ny2 = max(0, min(1, (y2 - padY) / (sourceHeight * scale)))
            let w = nx2 - nx1
            let h = ny2 - ny1
            guard w > 0.008, h > 0.008 else { return nil }
            return CGRect(x: nx1, y: ny1, width: w, height: h)
        }
    }

    public static func decode(
        boxesXYXY: [Float],
        scores: [Float],
        anchorCount: Int = HolidayDetectorPostProcessor.anchorCount,
        letterbox: LetterboxTransform,
        nmsIoUThreshold: Float = 0.50,
        maxDetectionsPerClass: Int = 6
    ) -> [HolidayAnchorBox] {
        guard boxesXYXY.count >= anchorCount * 4,
              scores.count >= anchorCount * classCount else {
            return []
        }

        var perClass: [[HolidayAnchorBox]] = Array(repeating: [], count: classCount)
        for i in 0..<anchorCount {
            let scoreBase = i * classCount
            var cachedNormRect: CGRect?
            var didUnletterbox = false
            for c in 0..<classCount {
                let s = scores[scoreBase + c]
                guard let kind = HolidayPartKind(rawValue: c),
                      s >= kind.defaultConfidenceThreshold else {
                    continue
                }
                if !didUnletterbox {
                    didUnletterbox = true
                    let boxBase = i * 4
                    cachedNormRect = letterbox.unletterboxNormalized(
                        x1: CGFloat(boxesXYXY[boxBase]),
                        y1: CGFloat(boxesXYXY[boxBase + 1]),
                        x2: CGFloat(boxesXYXY[boxBase + 2]),
                        y2: CGFloat(boxesXYXY[boxBase + 3])
                    )
                }
                guard let normRect = cachedNormRect else { break }
                perClass[c].append(HolidayAnchorBox(kind: kind, confidence: s, rect: normRect))
            }
        }

        var finalBoxes: [HolidayAnchorBox] = []
        for c in 0..<classCount {
            let kept = runNMS(perClass[c], iouThreshold: nmsIoUThreshold, maxKeep: maxDetectionsPerClass)
            finalBoxes.append(contentsOf: kept)
        }
        return finalBoxes
    }

    public static func runNMS(_ boxes: [HolidayAnchorBox], iouThreshold: Float, maxKeep: Int) -> [HolidayAnchorBox] {
        guard !boxes.isEmpty else { return [] }
        let sorted = boxes.sorted { $0.confidence > $1.confidence }
        var kept: [HolidayAnchorBox] = []
        kept.reserveCapacity(min(sorted.count, maxKeep))
        for candidate in sorted {
            if kept.count >= maxKeep { break }
            let overlaps = kept.contains { iou($0.rect, candidate.rect) > CGFloat(iouThreshold) }
            if !overlaps {
                kept.append(candidate)
            }
        }
        return kept
    }

    public static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let interArea = inter.width * inter.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        guard unionArea > 1e-6 else { return 0 }
        return interArea / unionArea
    }

    /// Links `head ⊃ face ⊃ eye` to compute true pixel-space head roll radians & derived lower-face anchor.
    /// `imageAspect` (`width / height`) corrects normalized `[0, 1]` anisotropy on tall/wide artworks.
    /// Guardrails:
    /// 1. Standalone `head` with NO overlapping `face` and `confidence < 0.60` is rejected (eliminates landscape/food FPs).
    /// 2. `eye` boxes bind strictly inside a `+12%`-expanded `face` box; derived `rollRadians` is clamped to `±33°` (`±0.58 rad`).
    public static func buildHeadClusters(
        from detections: [HolidayAnchorBox],
        imageAspect: CGFloat = 1.0
    ) -> [HolidayHeadCluster] {
        let safeAspect = max(0.25, min(4.0, imageAspect))
        let heads = detections.filter { $0.kind == .head }.sorted { $0.rect.width * $0.rect.height > $1.rect.width * $1.rect.height }
        let faces = detections.filter { $0.kind == .face }
        let eyes = detections.filter { $0.kind == .eye }

        var clusters: [HolidayHeadCluster] = []
        let primaryHeads: [(rect: CGRect, confidence: Float)]
        if !heads.isEmpty {
            primaryHeads = heads.map { ($0.rect, $0.confidence) }
        } else {
            primaryHeads = faces.map { f in
                let syntheticHead = CGRect(
                    x: max(0, f.rect.minX - f.rect.width * 0.25),
                    y: max(0, f.rect.minY - f.rect.height * 0.45),
                    width: min(1, f.rect.width * 1.5),
                    height: min(1, f.rect.height * 1.55)
                )
                return (syntheticHead, f.confidence)
            }
        }

        for candidate in primaryHeads {
            if clusters.count >= 4 { break }
            let hRect = candidate.rect
            let expandedHead = hRect.insetBy(dx: -hRect.width * 0.12, dy: -hRect.height * 0.12)
            let matchedFace = faces
                .filter { expandedHead.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
                .max { $0.confidence < $1.confidence }?
                .rect

            // Guardrail 1: reject isolated low-confidence `head` without an accompanying `face`.
            if matchedFace == nil && candidate.confidence < 0.60 {
                continue
            }

            var leftEye: CGPoint?
            var rightEye: CGPoint?
            var roll: CGFloat = 0
            // Guardrail 2: bind `eye` strictly within `+12%`-expanded `face`, clamp `rollRadians` to `±33°` (`±0.58 rad`).
            if let fRect = matchedFace {
                let eyeHost = fRect.insetBy(dx: -fRect.width * 0.12, dy: -fRect.height * 0.12)
                let matchedEyes = eyes
                    .filter { eyeHost.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
                    .sorted { $0.confidence > $1.confidence }
                    .prefix(2)
                    .sorted { $0.rect.midX < $1.rect.midX }

                if matchedEyes.count == 2 {
                    let p1 = CGPoint(x: matchedEyes[0].rect.midX, y: matchedEyes[0].rect.midY)
                    let p2 = CGPoint(x: matchedEyes[1].rect.midX, y: matchedEyes[1].rect.midY)
                    leftEye = p1
                    rightEye = p2
                    let dxPx = (p2.x - p1.x) * safeAspect
                    let dyPx = p2.y - p1.y
                    let faceWPx = fRect.width * safeAspect
                    let eyeDistPx = hypot(dxPx, dyPx)
                    // Require a true horizontally separated eye pair in isotropic pixel space before tilting.
                    if eyeDistPx >= faceWPx * 0.18 && abs(dxPx) >= faceWPx * 0.14 {
                        roll = max(-0.58, min(0.58, atan2(dyPx, dxPx)))
                    }
                }
            }

            let mouthPoint: CGPoint?
            if let fRect = matchedFace {
                let minMouthX = fRect.minX + fRect.width * 0.22
                let maxMouthX = fRect.maxX - fRect.width * 0.22
                if let p1 = leftEye, let p2 = rightEye,
                   hypot((p2.x - p1.x) * safeAspect, p2.y - p1.y) >= fRect.width * safeAspect * 0.18 {
                    let eyeMid = CGPoint(x: (p1.x + p2.x) * 0.5, y: (p1.y + p2.y) * 0.5)
                    let drop = fRect.height * 0.34
                    let dxNorm = (-sin(roll) * drop) / safeAspect
                    let dyNorm = cos(roll) * drop
                    mouthPoint = CGPoint(
                        x: max(minMouthX, min(maxMouthX, eyeMid.x + dxNorm)),
                        y: max(fRect.minY + fRect.height * 0.58, min(fRect.maxY - fRect.height * 0.06, eyeMid.y + dyNorm))
                    )
                } else {
                    mouthPoint = CGPoint(x: fRect.midX, y: min(0.96, fRect.minY + fRect.height * 0.74))
                }
            } else {
                mouthPoint = nil
            }

            clusters.append(
                HolidayHeadCluster(
                    headRect: hRect,
                    faceRect: matchedFace,
                    leftEyeCenter: leftEye,
                    rightEyeCenter: rightEye,
                    rollRadians: roll,
                    derivedMouthPoint: mouthPoint
                )
            )
        }
        return clusters
    }
}

// MARK: - Cross-Platform Card Anchor Engine (CoreML Primary + Verified Vision Face/Pose Fallback)

/// Cross-platform (iOS + macOS) card analyzer combining:
/// 1. Dedicated 7-class CoreML `PixAPFestiveDetector` (primary when bundled);
/// 2. 0 MB Apple Vision `VNDetectFaceRectanglesRequest` + `VNDetectHumanBodyPoseRequest` fallback
///    with cancellable concurrency slots so fast scrolling never retains off-screen `CGImage`s.
public actor HolidayCardVisionEngine {
    public static let shared = HolidayCardVisionEngine()

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var activeCount = 0
    private let maxConcurrent = 2
    private var waiters: [Waiter] = []

    public func analyze(
        cgImage: CGImage,
        illustId: Int,
        isDemo: Bool
    ) async -> HolidayCardAnchors? {
        guard !Task.isCancelled else { return nil }

        // Check persistent anchor cache FIRST so warm launches return instantly without waking CoreML.
        let cachedAnchors = await HolidayAnchorCacheStore.shared.load(illustId: illustId, isDemo: isDemo)
        if let cachedAnchors, cachedAnchors.isFromCoreMLModel {
            return cachedAnchors
        }

        let coreMLReady = await HolidayCoreMLDetector.shared.isModelAvailable
        if let cachedAnchors, !coreMLReady {
            return cachedAnchors
        }

        guard await acquireSlot() else { return nil }
        defer { releaseSlot() }
        guard !Task.isCancelled else { return nil }

        if coreMLReady, let mlDets = await HolidayCoreMLDetector.shared.detect(in: cgImage) {
            guard !Task.isCancelled else { return nil }
            let fresh = HolidayCardAnchors(detections: mlDets, isFromCoreMLModel: true)
            await HolidayAnchorCacheStore.shared.save(fresh, illustId: illustId, isDemo: isDemo)
            return fresh
        }
        guard !Task.isCancelled else { return nil }

        let visionWorker = Task.detached(priority: .utility) { () -> [HolidayAnchorBox] in
            guard !Task.isCancelled else { return [] }
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            let faceReq = VNDetectFaceRectanglesRequest()
            let poseReq = VNDetectHumanBodyPoseRequest()
            try? handler.perform([faceReq, poseReq])
            guard !Task.isCancelled else { return [] }
            return Self.extractVerifiedLocalAnchors(
                faceObservations: faceReq.results ?? [],
                poseObservations: poseReq.results ?? []
            )
        }
        let visionEstimated = await withTaskCancellationHandler {
            await visionWorker.value
        } onCancel: {
            visionWorker.cancel()
        }
        guard !Task.isCancelled else { return nil }

        let fresh = HolidayCardAnchors(detections: visionEstimated, isFromCoreMLModel: false)
        await HolidayAnchorCacheStore.shared.save(fresh, illustId: illustId, isDemo: isDemo)
        return fresh
    }

    /// Extracts strictly verified `head`, `face`, `eye`, `hand`, and torso-aligned pelvis (`cute_part`) anchors
    /// ONLY from high-confidence Apple Vision FaceRectangles + HumanBodyPose skeleton detections.
    private nonisolated static func extractVerifiedLocalAnchors(
        faceObservations: [VNFaceObservation],
        poseObservations: [VNHumanBodyPoseObservation]
    ) -> [HolidayAnchorBox] {
        var boxes: [HolidayAnchorBox] = []
        var existingHeadRects: [CGRect] = []

        func toTopLeft(_ pt: CGPoint) -> CGPoint {
            CGPoint(x: max(0, min(1, pt.x)), y: max(0, min(1, 1.0 - pt.y)))
        }

        // 1. High-confidence Vision FaceRectangles (Revision 3) including `face.roll` tilt estimation.
        let validFaces = faceObservations
            .filter { obs in
                guard obs.confidence >= 0.72 else { return false }
                let bb = obs.boundingBox
                guard bb.width >= 0.055, bb.width <= 0.62,
                      bb.height >= 0.055, bb.height <= 0.62 else { return false }
                let aspect = bb.width / max(0.001, bb.height)
                return aspect >= 0.55 && aspect <= 1.75
            }
            .sorted { ($0.boundingBox.width * $0.boundingBox.height) > ($1.boundingBox.width * $1.boundingBox.height) }

        for face in validFaces.prefix(3) {
            let bb = face.boundingBox
            let faceRect = CGRect(x: bb.minX, y: 1.0 - bb.maxY, width: bb.width, height: bb.height)
            let headRect = CGRect(
                x: max(0, faceRect.minX - faceRect.width * 0.24),
                y: max(0, faceRect.minY - faceRect.height * 0.44),
                width: min(1, faceRect.width * 1.48),
                height: min(1, faceRect.height * 1.50)
            )
            boxes.append(HolidayAnchorBox(kind: .head, confidence: face.confidence, rect: headRect))
            boxes.append(HolidayAnchorBox(kind: .face, confidence: face.confidence, rect: faceRect))
            existingHeadRects.append(headRect)

            if let rollVal = face.roll?.doubleValue {
                let cwRoll = max(-0.65, min(0.65, -CGFloat(rollVal)))
                let eyeCenter = CGPoint(x: faceRect.midX, y: faceRect.minY + faceRect.height * 0.42)
                let halfSpan = faceRect.width * 0.22
                let dx = cos(cwRoll) * halfSpan
                let dy = sin(cwRoll) * halfSpan
                let ew = max(0.02, faceRect.width * 0.16)
                let p1 = CGPoint(x: eyeCenter.x - dx, y: eyeCenter.y - dy)
                let p2 = CGPoint(x: eyeCenter.x + dx, y: eyeCenter.y + dy)
                boxes.append(HolidayAnchorBox(kind: .eye, confidence: 0.45, rect: CGRect(x: p1.x - ew * 0.5, y: p1.y - ew * 0.5, width: ew, height: ew)))
                boxes.append(HolidayAnchorBox(kind: .eye, confidence: 0.45, rect: CGRect(x: p2.x - ew * 0.5, y: p2.y - ew * 0.5, width: ew, height: ew)))
            }
        }

        // 2. High-confidence Vision HumanBodyPose (19-point skeleton):
        for pose in poseObservations.prefix(3) {
            let nose = try? pose.recognizedPoint(.nose)
            let le = try? pose.recognizedPoint(.leftEye)
            let re = try? pose.recognizedPoint(.rightEye)
            let lEar = try? pose.recognizedPoint(.leftEar)
            let rEar = try? pose.recognizedPoint(.rightEar)
            let neck = try? pose.recognizedPoint(.neck)
            let lShoulder = try? pose.recognizedPoint(.leftShoulder)
            let rShoulder = try? pose.recognizedPoint(.rightShoulder)
            let lWrist = try? pose.recognizedPoint(.leftWrist)
            let rWrist = try? pose.recognizedPoint(.rightWrist)
            let lHip = try? pose.recognizedPoint(.leftHip)
            let rHip = try? pose.recognizedPoint(.rightHip)
            let root = try? pose.recognizedPoint(.root)

            let lePt = (le?.confidence ?? 0) >= 0.35 ? toTopLeft(le!.location) : nil
            let rePt = (re?.confidence ?? 0) >= 0.35 ? toTopLeft(re!.location) : nil
            let nosePt = (nose?.confidence ?? 0) >= 0.40 ? toTopLeft(nose!.location) : nil
            let neckPt = (neck?.confidence ?? 0) >= 0.32 ? toTopLeft(neck!.location) : nil

            let hasEyes = (lePt != nil && rePt != nil)
            let hasNoseAndNeck = (nosePt != nil && neckPt != nil)
            if hasEyes || hasNoseAndNeck {
                let eyeCenter: CGPoint
                let faceScale: CGFloat
                if let p1 = lePt, let p2 = rePt {
                    eyeCenter = CGPoint(x: (p1.x + p2.x) * 0.5, y: (p1.y + p2.y) * 0.5)
                    let eyeDist = hypot(p2.x - p1.x, p2.y - p1.y)
                    let shoulderSpan: CGFloat? = {
                        guard let ls = lShoulder, ls.confidence >= 0.30,
                              let rs = rShoulder, rs.confidence >= 0.30 else { return nil }
                        return hypot(toTopLeft(rs.location).x - toTopLeft(ls.location).x, toTopLeft(rs.location).y - toTopLeft(ls.location).y)
                    }()
                    let earSpan: CGFloat? = {
                        guard let e1 = lEar, e1.confidence >= 0.30,
                              let e2 = rEar, e2.confidence >= 0.30 else { return nil }
                        return hypot(toTopLeft(e2.location).x - toTopLeft(e1.location).x, toTopLeft(e2.location).y - toTopLeft(e1.location).y)
                    }()
                    let fromEyes = eyeDist * 2.5
                    let fromEars = earSpan.map { $0 * 1.15 } ?? fromEyes
                    let fromShoulders = shoulderSpan.map { $0 * 0.62 } ?? fromEyes
                    faceScale = max(0.075, min(0.38, max(fromEyes, min(fromEars, fromShoulders * 1.35))))
                } else {
                    let n = nosePt!
                    let nk = neckPt!
                    eyeCenter = CGPoint(x: n.x, y: max(0.04, n.y - abs(nk.y - n.y) * 0.22))
                    let noseToNeck = hypot(nk.x - n.x, nk.y - n.y)
                    faceScale = max(0.075, min(0.36, noseToNeck * 1.18))
                }

                if let p1 = lePt, let p2 = rePt {
                    let ew = max(0.02, faceScale * 0.20)
                    let eyeConf = max(0.60, min(le!.confidence, re!.confidence))
                    boxes.append(HolidayAnchorBox(kind: .eye, confidence: eyeConf, rect: CGRect(x: p1.x - ew * 0.5, y: p1.y - ew * 0.5, width: ew, height: ew)))
                    boxes.append(HolidayAnchorBox(kind: .eye, confidence: eyeConf, rect: CGRect(x: p2.x - ew * 0.5, y: p2.y - ew * 0.5, width: ew, height: ew)))
                }

                let faceRect = CGRect(
                    x: max(0.01, min(0.99 - faceScale, eyeCenter.x - faceScale * 0.5)),
                    y: max(0.01, min(0.99 - faceScale, eyeCenter.y - faceScale * 0.40)),
                    width: faceScale,
                    height: faceScale * 1.04
                )
                let headW = min(0.54, faceScale * 1.48)
                let headH = min(0.54, faceScale * 1.52)
                let headRect = CGRect(
                    x: max(0.01, min(0.99 - headW, eyeCenter.x - headW * 0.5)),
                    y: max(0.01, min(0.95 - headH, faceRect.minY - faceScale * 0.44)),
                    width: headW,
                    height: headH
                )

                let duplicatesExisting = existingHeadRects.contains { existing in
                    HolidayDetectorPostProcessor.iou(existing, headRect) > 0.25
                        || existing.contains(eyeCenter)
                }
                if !duplicatesExisting {
                    boxes.append(HolidayAnchorBox(kind: .head, confidence: 0.78, rect: headRect))
                    boxes.append(HolidayAnchorBox(kind: .face, confidence: 0.76, rect: faceRect))
                    existingHeadRects.append(headRect)
                }
            }

            // High-confidence wrists -> hand anchors
            for wrist in [lWrist, rWrist].compactMap({ $0 }) where wrist.confidence >= 0.58 {
                let p = toTopLeft(wrist.location)
                let hw: CGFloat = 0.11
                boxes.append(HolidayAnchorBox(
                    kind: .hand,
                    confidence: wrist.confidence,
                    rect: CGRect(x: max(0, p.x - hw * 0.5), y: max(0, p.y - hw * 0.5), width: hw, height: hw)
                ))
            }

            // High-confidence pelvis (`leftHip` + `rightHip` + `root`) offset along true torso axis (`root - neck`)
            // so standing, reclining, sideways, and inverted poses all land accurately.
            if let lh = lHip, lh.confidence >= 0.52,
               let rh = rHip, rh.confidence >= 0.52,
               let rt = root, rt.confidence >= 0.52 {
                let pL = toTopLeft(lh.location)
                let pR = toTopLeft(rh.location)
                let pRoot = toTopLeft(rt.location)
                let hipSpan = hypot(pR.x - pL.x, pR.y - pL.y)
                if hipSpan >= 0.06 && hipSpan <= 0.48 {
                    let midX = (pL.x + pR.x + pRoot.x) / 3.0
                    let midY = (pL.y + pR.y + pRoot.y) / 3.0
                    var axisX: CGFloat = 0
                    var axisY: CGFloat = 1
                    if let nk = neckPt {
                        let vx = midX - nk.x
                        let vy = midY - nk.y
                        let len = hypot(vx, vy)
                        if len > 0.04 {
                            axisX = vx / len
                            axisY = vy / len
                        }
                    }
                    let offset = hipSpan * 0.22
                    let cx = max(0.06, min(0.94, midX + axisX * offset))
                    let cy = max(0.06, min(0.94, midY + axisY * offset))
                    let bw = max(0.14, min(0.32, hipSpan * 1.15))
                    boxes.append(HolidayAnchorBox(
                        kind: .cutePart,
                        confidence: min(lh.confidence, min(rh.confidence, rt.confidence)),
                        rect: CGRect(x: max(0.02, cx - bw * 0.5), y: max(0.02, cy - bw * 0.5), width: bw, height: bw)
                    ))
                }
            }
        }

        return boxes
    }

    private func acquireSlot() async -> Bool {
        if Task.isCancelled { return false }
        if activeCount < maxConcurrent {
            activeCount += 1
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                if Task.isCancelled {
                    cont.resume(returning: false)
                } else {
                    waiters.append(Waiter(id: id, continuation: cont))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let removed = waiters.remove(at: idx)
            removed.continuation.resume(returning: false)
        }
    }

    private func releaseSlot() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume(returning: true)
            return
        }
        activeCount = max(0, activeCount - 1)
    }
}

// MARK: - Strict-Priority Sticker Planner (Zero Clutter, 100% Opaque Props, Multi-Character)

public enum HolidayStickerPlanner {
    /// Plans crisp, 100% opaque festive overlays strictly anchored to verified character regions:
    /// - Tier 1 (Highest Priority, Live Mode only; strictly disabled in DemoMode): `cute_part` > `fat_part`
    ///   (Vision fallback is gated strictly to `isR18Artwork == true`; CoreML applies R-18 / non-R18 thresholds).
    /// - Tier 2 (Co-equal Priority, up to 3 characters): verified `head` / `face` / `eye` headwear & close-up mouth props.
    /// - Tier 3: high-confidence CoreML `hand` props for Children's Day & New Year only.
    /// - Unmatched cards (food, objects, landscapes, tiny sprites): ZERO stickers (only clean seasonal particles).
    public static func plan(
        festival: HolidayFestival,
        anchors: HolidayCardAnchors,
        illustId: Int,
        isR18Artwork: Bool,
        isDemoMode: Bool,
        imageAspect: CGFloat = 1.0
    ) -> [HolidayStickerPlacement] {
        let safeAspect = max(0.25, min(4.0, imageAspect))
        var placements: [HolidayStickerPlacement] = []
        let headClusters = HolidayDetectorPostProcessor.buildHeadClusters(
            from: anchors.detections,
            imageAspect: safeAspect
        )
        let hands = anchors.detections.filter { $0.kind == .hand }.sorted { $0.confidence > $1.confidence }

        // Tier 1A (Lower Body: `cute_part` > `fat_part`, Live Mode only, strictly disabled in DemoMode).
        // Suppress candidates that heavily overlap a higher-confidence `upper_part` so upper/lower classes stay distinct.
        var placedBodyRects: [CGRect] = []
        let highConfUppers = anchors.detections
            .filter { $0.kind == .upperPart && $0.confidence >= 0.55 }
            .sorted { $0.confidence > $1.confidence }

        if !isDemoMode && (anchors.isFromCoreMLModel || isR18Artwork) {
            var lowerAccents: [HolidayAnchorBox] = []
            let priorityOrder: [HolidayPartKind] = [.cutePart, .fatPart]
            for kind in priorityOrder {
                let minConf: Float
                if isR18Artwork {
                    minConf = (kind == .cutePart) ? 0.36 : 0.42
                } else {
                    minConf = (kind == .cutePart) ? 0.48 : 0.84
                }
                let candidates = anchors.detections
                    .filter { $0.kind == kind && $0.confidence >= minConf }
                    .sorted { $0.confidence > $1.confidence }
                for cand in candidates {
                    // Reject upper-body bleed where a stronger `upper_part` detection already owns that exact box.
                    let ownedByUpper = highConfUppers.contains { upper in
                        HolidayDetectorPostProcessor.iou(upper.rect, cand.rect) > 0.25
                            && upper.confidence > cand.confidence * 0.90
                    }
                    if ownedByUpper { continue }
                    let collides = lowerAccents.contains { HolidayDetectorPostProcessor.iou($0.rect, cand.rect) > 0.25 }
                    if !collides {
                        lowerAccents.append(cand)
                        placedBodyRects.append(cand.rect)
                    }
                    if lowerAccents.count >= 2 { break }
                }
                if lowerAccents.count >= 2 { break }
            }

            for accent in lowerAccents {
                let boxW = max(0.22, min(0.44, max(accent.rect.width, accent.rect.height) * 1.25))
                let asset: HolidayStickerAsset
                var rot: CGFloat = 0
                switch festival {
                case .springFestival:
                    asset = .fuDiamond
                    rot = .pi // 100% opaque inverted crimson-gold 「福」 ("福到了")
                case .christmas:    asset = .giftBox
                case .halloween:    asset = .pumpkin
                case .valentines:   asset = .valentineChoco
                case .qixi:         asset = .qixiKnot
                case .midAutumn:    asset = .mooncake
                case .aprilFools:   asset = .clownFace
                case .childrensDay: asset = .lollipop
                case .newYear:      asset = .newyearBadge
                }
                placements.append(HolidayStickerPlacement(
                    style: .asset(asset),
                    normalizedCenter: CGPoint(x: accent.rect.midX, y: accent.rect.midY),
                    normalizedWidth: boxW,
                    rotationRadians: rot,
                    anchorXFraction: 0.5,
                    anchorYFraction: 0.5
                ))
            }

            // Tier 1B (Upper Body: `upper_part`, strictly gated to Live R-18 CoreML so clothed portraits stay clean).
            if isR18Artwork && anchors.isFromCoreMLModel {
                let upperCandidates = anchors.detections
                    .filter { $0.kind == .upperPart && $0.confidence >= 0.45 }
                    .sorted { $0.confidence > $1.confidence }
                var upperCount = 0
                for cand in upperCandidates {
                    if upperCount >= 2 { break }
                    let collides = placedBodyRects.contains { HolidayDetectorPostProcessor.iou($0, cand.rect) > 0.25 }
                    if collides { continue }
                    placedBodyRects.append(cand.rect)
                    upperCount += 1

                    let boxW = max(0.18, min(0.38, max(cand.rect.width, cand.rect.height) * 1.05))
                    let asset: HolidayStickerAsset
                    switch festival {
                    case .springFestival: asset = .redEnvelope
                    case .christmas:      asset = .giftBox
                    case .halloween:      asset = .clownFace
                    case .valentines:     asset = .valentineChoco
                    case .qixi:           asset = .redLantern
                    case .midAutumn:      asset = .redLantern
                    case .aprilFools:     asset = .clownFace
                    case .childrensDay:   asset = .giftBox
                    case .newYear:        asset = .newyearBadge
                    }
                    placements.append(HolidayStickerPlacement(
                        style: .asset(asset),
                        normalizedCenter: CGPoint(x: cand.rect.midX, y: cand.rect.midY),
                        normalizedWidth: boxW,
                        rotationRadians: 0,
                        anchorXFraction: 0.5,
                        anchorYFraction: 0.5
                    ))
                }
            }
        }

        // Tier 2 (CO-EQUAL PRIORITY): Verified character heads & faces (up to 3 characters).
        // Lock headwear onto the true pixel-space skull axis derived from `faceRect` (ignoring asymmetric hair flow).
        let qualifyingHeads = headClusters.filter {
            $0.headRect.width >= 0.135 && $0.headRect.midX >= 0.12 && $0.headRect.midX <= 0.88
        }
        for (charIdx, cluster) in qualifyingHeads.prefix(3).enumerated() {
            let h = cluster.headRect
            let roll = cluster.rollRadians
            let crownAnchor: CGPoint
            let skullWidth: CGFloat
            if let f = cluster.faceRect {
                // Sit the hat brim across the upper forehead/hairline band between `h.minY` and `f.minY`.
                let brimY = max(
                    h.minY + h.height * 0.08,
                    min(f.minY - f.height * 0.02, h.minY + max(0, f.minY - h.minY) * 0.54)
                )
                let liftY = max(f.height * 0.28, f.midY - brimY)
                crownAnchor = CGPoint(
                    x: max(0.10, min(0.90, f.midX + (sin(roll) * liftY) / safeAspect)),
                    y: max(0.05, min(0.84, f.midY - cos(roll) * liftY))
                )
                skullWidth = min(h.width * 0.96, max(f.width * 1.38, h.width * 0.66))
            } else {
                crownAnchor = CGPoint(
                    x: max(0.10, min(0.90, h.midX + (sin(roll) * h.height * 0.20) / safeAspect)),
                    y: max(0.05, min(0.84, h.minY + h.height * 0.16))
                )
                skullWidth = h.width * 0.84
            }
            let hatWidth = max(0.16, min(0.48, skullWidth * 1.06))

            let safeMouthPoint: CGPoint? = {
                guard let mouth = cluster.derivedMouthPoint, let f = cluster.faceRect else { return nil }
                if let p1 = cluster.leftEyeCenter, let p2 = cluster.rightEyeCenter {
                    let eyeMidY = (p1.y + p2.y) * 0.5
                    guard (mouth.y - eyeMidY) >= f.height * 0.24 else { return nil }
                }
                return mouth
            }()

            switch festival {
            case .christmas:
                // Leveled `santa_hat.png` white fur brim spans 66.8% of PNG width centered at `x = 0.634`.
                let santaHatW = max(0.19, min(0.56, skullWidth / 0.67))
                placements.append(HolidayStickerPlacement(
                    style: .asset(.santaHat),
                    normalizedCenter: crownAnchor,
                    normalizedWidth: santaHatW,
                    rotationRadians: roll,
                    anchorXFraction: 0.63,
                    anchorYFraction: 0.74
                ))
                // Close-up portrait only (`face.width >= 0.15`) so tiny faces stay crisp & unobstructed.
                if charIdx == 0, let mouth = safeMouthPoint, let f = cluster.faceRect, f.width >= 0.15 {
                    if (illustId % 2) == 0 {
                        placements.append(HolidayStickerPlacement(
                            style: .asset(.santaBeard),
                            normalizedCenter: mouth,
                            normalizedWidth: max(0.11, min(0.24, f.width * 0.68)),
                            rotationRadians: roll,
                            anchorXFraction: 0.5,
                            anchorYFraction: 0.22
                        ))
                    } else {
                        let caneW = max(0.08, min(0.15, f.width * 0.42))
                        placements.append(HolidayStickerPlacement(
                            style: .asset(.candyCane),
                            normalizedCenter: CGPoint(
                                x: min(0.92, mouth.x + cos(roll) * f.width * 0.14),
                                y: min(0.92, mouth.y + sin(roll) * f.width * safeAspect * 0.14 + f.height * 0.05)
                            ),
                            normalizedWidth: caneW,
                            rotationRadians: roll + 0.30,
                            anchorXFraction: 0.5,
                            anchorYFraction: 0.22
                        ))
                    }
                }

            case .springFestival:
                // Traditional God of Wealth official winged hat (财神帽) centered squarely on the skull crown.
                let caishenW = max(0.24, min(0.64, skullWidth * 1.62))
                placements.append(HolidayStickerPlacement(
                    style: .asset(.caishenHat),
                    normalizedCenter: crownAnchor,
                    normalizedWidth: caishenW,
                    rotationRadians: roll,
                    anchorXFraction: 0.5,
                    anchorYFraction: 0.88
                ))

            case .halloween:
                placements.append(HolidayStickerPlacement(
                    style: .asset(.witchHat),
                    normalizedCenter: crownAnchor,
                    normalizedWidth: min(0.50, hatWidth * 1.05),
                    rotationRadians: roll,
                    anchorXFraction: 0.5,
                    anchorYFraction: 0.80
                ))

            case .aprilFools:
                if let p1 = cluster.leftEyeCenter, let p2 = cluster.rightEyeCenter {
                    let eyeDistW = hypot(p2.x - p1.x, (p2.y - p1.y) / safeAspect)
                    if eyeDistW >= 0.032 && eyeDistW <= 0.28 {
                        placements.append(HolidayStickerPlacement(
                            style: .asset(.pixelShades),
                            normalizedCenter: CGPoint(x: (p1.x + p2.x) * 0.5, y: (p1.y + p2.y) * 0.5),
                            normalizedWidth: max(0.12, min(0.34, eyeDistW * 2.15)),
                            rotationRadians: roll,
                            anchorXFraction: 0.5,
                            anchorYFraction: 0.5
                        ))
                    }
                }

            case .midAutumn:
                placements.append(HolidayStickerPlacement(
                    style: .asset(.bunnyEars),
                    normalizedCenter: CGPoint(
                        x: crownAnchor.x,
                        y: max(0.05, min(0.84, crownAnchor.y - h.height * 0.04))
                    ),
                    normalizedWidth: max(0.16, min(0.44, skullWidth * 0.96)),
                    rotationRadians: roll,
                    anchorXFraction: 0.5,
                    anchorYFraction: 0.88
                ))

            case .valentines:
                placements.append(HolidayStickerPlacement(
                    style: .asset(.redRose),
                    normalizedCenter: CGPoint(
                        x: min(0.92, crownAnchor.x + skullWidth * 0.36),
                        y: max(0.08, min(0.86, crownAnchor.y + h.height * 0.04))
                    ),
                    normalizedWidth: max(0.10, min(0.18, skullWidth * 0.42)),
                    rotationRadians: roll + 0.16,
                    anchorXFraction: 0.5,
                    anchorYFraction: 0.5
                ))

            case .qixi:
                // Ornate Qixi plum-blossom jade hairpin tucked gracefully at the upper-right temple.
                placements.append(HolidayStickerPlacement(
                    style: .asset(.qixiHairpin),
                    normalizedCenter: CGPoint(
                        x: min(0.92, crownAnchor.x + skullWidth * 0.38),
                        y: max(0.07, min(0.85, crownAnchor.y + h.height * 0.02))
                    ),
                    normalizedWidth: max(0.14, min(0.28, skullWidth * 0.62)),
                    rotationRadians: roll + 0.08,
                    anchorXFraction: 0.55,
                    anchorYFraction: 0.42
                ))

            case .childrensDay:
                placements.append(HolidayStickerPlacement(
                    style: .asset(.crown),
                    normalizedCenter: crownAnchor,
                    normalizedWidth: max(0.14, min(0.32, skullWidth * 0.72)),
                    rotationRadians: roll,
                    anchorXFraction: 0.5,
                    anchorYFraction: 0.82
                ))

            case .newYear:
                // Royal-blue & gold New Year cone party hat (distinct from Children's Day crown).
                placements.append(HolidayStickerPlacement(
                    style: .asset(.partyHat),
                    normalizedCenter: crownAnchor,
                    normalizedWidth: max(0.16, min(0.42, skullWidth * 0.84)),
                    rotationRadians: roll,
                    anchorXFraction: 0.5,
                    anchorYFraction: 0.88
                ))
            }
        }

        // Tier 3: High-confidence CoreML hand props ONLY for Children's Day (lollipop) & New Year (sparkler),
        // strictly requiring a qualifying head AND hand box well clear of all head/face regions (zero random clutter!).
        if anchors.isFromCoreMLModel,
           (festival == .childrensDay || festival == .newYear),
           let primaryHead = qualifyingHeads.first,
           placements.count < 2,
           let hand = hands.first(where: { cand in
               cand.confidence >= 0.72 && !qualifyingHeads.contains(where: {
                   HolidayDetectorPostProcessor.iou($0.headRect, cand.rect) > 0.05
               })
           }) {
            let maxHandW = min(0.17, max(0.09, primaryHead.headRect.width * 0.54))
            let handAsset: HolidayStickerAsset = (festival == .childrensDay) ? .lollipop : .sparkler
            placements.append(HolidayStickerPlacement(
                style: .asset(handAsset),
                normalizedCenter: CGPoint(x: hand.rect.midX, y: hand.rect.midY),
                normalizedWidth: max(0.09, min(maxHandW, max(hand.rect.width, hand.rect.height) * 0.90)),
                rotationRadians: -0.14,
                anchorXFraction: 0.5,
                anchorYFraction: 0.5
            ))
        }

        return placements
    }
}

// MARK: - Lightweight Per-Illust Coordinate Cache & CoreML Detector

public actor HolidayAnchorCacheStore {
    public static let shared = HolidayAnchorCacheStore()

    private var memoryCache: [String: HolidayCardAnchors] = [:]
    private var insertionOrder: [String] = []
    private let maxMemoryEntries = 1024
    private let maxDiskEntriesPerMode = 512
    private var writesSincePrune = 0

    private func cacheDirectory(isDemo: Bool) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = base.appendingPathComponent("PixAPHolidayAnchorsV7/\(isDemo ? "demo" : "live")", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func cacheKey(illustId: Int, isDemo: Bool) -> String {
        "\(isDemo ? "d" : "l")_\(illustId)"
    }

    public func load(illustId: Int, isDemo: Bool) -> HolidayCardAnchors? {
        let key = cacheKey(illustId: illustId, isDemo: isDemo)
        if let hit = memoryCache[key] {
            return hit
        }
        let fileURL = cacheDirectory(isDemo: isDemo).appendingPathComponent("\(illustId).json")
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = HolidayCardAnchors.decodeCompactJSON(data) else {
            return nil
        }
        storeInMemory(decoded, forKey: key)
        return decoded
    }

    public func save(_ anchors: HolidayCardAnchors, illustId: Int, isDemo: Bool) {
        let key = cacheKey(illustId: illustId, isDemo: isDemo)
        storeInMemory(anchors, forKey: key)
        guard let data = anchors.encodeCompactJSON() else { return }
        let dir = cacheDirectory(isDemo: isDemo)
        let fileURL = dir.appendingPathComponent("\(illustId).json")
        try? data.write(to: fileURL, options: [.atomic])
        writesSincePrune += 1
        if writesSincePrune >= 64 {
            writesSincePrune = 0
            pruneDiskCacheIfNeeded(in: dir)
        }
    }

    public func clearAll() {
        memoryCache.removeAll()
        insertionOrder.removeAll()
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        for old in [
            "PixAPHolidayAnchors", "PixAPHolidayAnchorsV2", "PixAPHolidayAnchorsV3",
            "PixAPHolidayAnchorsV4", "PixAPHolidayAnchorsV5", "PixAPHolidayAnchorsV6", "PixAPHolidayAnchorsV7",
            "PixAPFestiveDetectorCompiled_v1.mlmodelc", "PixAPFestiveDetectorCache",
        ] {
            try? FileManager.default.removeItem(at: base.appendingPathComponent(old, isDirectory: true))
        }
    }

    private func pruneDiskCacheIfNeeded(in dir: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), files.count > maxDiskEntriesPerMode else { return }
        let sorted = files.sorted { lhs, rhs in
            let d1 = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let d2 = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d1 < d2
        }
        for obsolete in sorted.prefix(files.count - maxDiskEntriesPerMode) {
            try? fm.removeItem(at: obsolete)
        }
    }

    private func storeInMemory(_ value: HolidayCardAnchors, forKey key: String) {
        if memoryCache[key] == nil {
            insertionOrder.append(key)
        }
        memoryCache[key] = value
        while insertionOrder.count > maxMemoryEntries {
            let evicted = insertionOrder.removeFirst()
            memoryCache.removeValue(forKey: evicted)
        }
    }
}

/// Thread-safe CoreML runner for the built-in 7–10 MB `PixAPFestiveDetector` model.
public actor HolidayCoreMLDetector {
    public static let shared = HolidayCoreMLDetector()

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var compiledModel: MLModel?
    private var loadTask: Task<MLModel?, Never>?
    private var activeCount = 0
    private let maxConcurrent = 2
    private var waiters: [Waiter] = []

    public func reloadModel() {
        loadTask?.cancel()
        loadTask = nil
        compiledModel = nil
    }

    public var isModelAvailable: Bool {
        get async {
            await loadModelIfNeeded() != nil
        }
    }

    public func detect(in cgImage: CGImage) async -> [HolidayAnchorBox]? {
        guard !Task.isCancelled else { return nil }
        guard let model = await loadModelIfNeeded() else { return nil }

        guard await acquireSlot() else { return nil }
        defer { releaseSlot() }
        guard !Task.isCancelled else { return nil }

        let side = Int(HolidayDetectorPostProcessor.inputSide)
        let letterbox = HolidayDetectorPostProcessor.LetterboxTransform(
            sourceWidth: CGFloat(cgImage.width),
            sourceHeight: CGFloat(cgImage.height),
            inputSide: CGFloat(side)
        )
        guard let pixelBuffer = Self.makeLetterboxPixelBuffer(
            from: cgImage,
            side: side,
            letterbox: letterbox
        ) else {
            return nil
        }

        do {
            let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pixelBuffer)])
            let output = try await model.prediction(from: input)
            guard !Task.isCancelled else { return nil }
            guard let boxesArr = output.featureValue(for: "boxes")?.multiArrayValue,
                  let scoresArr = output.featureValue(for: "scores")?.multiArrayValue else {
                return nil
            }
            let boxAnchors = Self.anchorRowCount(of: boxesArr, expectedCols: 4)
            let scoreAnchors = Self.anchorRowCount(of: scoresArr, expectedCols: HolidayDetectorPostProcessor.classCount)
            let anchorCount = min(boxAnchors, scoreAnchors)
            guard anchorCount > 0 else { return [] }
            guard let boxesFloats = Self.extractMatrixFloats(from: boxesArr, rows: anchorCount, cols: 4),
                  let scoresFloats = Self.extractMatrixFloats(from: scoresArr, rows: anchorCount, cols: HolidayDetectorPostProcessor.classCount) else {
                return nil
            }
            return HolidayDetectorPostProcessor.decode(
                boxesXYXY: boxesFloats,
                scores: scoresFloats,
                anchorCount: anchorCount,
                letterbox: letterbox
            )
        } catch {
            return nil
        }
    }

    private func loadModelIfNeeded() async -> MLModel? {
        if let compiledModel { return compiledModel }
        if let existing = loadTask {
            return await existing.value
        }
        let task = Task.detached(priority: .utility) { () -> MLModel? in
            await Self.resolveAndLoadModel()
        }
        loadTask = task
        let loaded = await task.value
        if let loaded {
            compiledModel = loaded
        } else {
            // Allow future retry if a transient failure occurred rather than permanently latching failure.
            loadTask = nil
        }
        return loaded
    }

    private nonisolated static func resolveAndLoadModel() async -> MLModel? {
        let candidates = candidateModelURLs()
        let config = MLModelConfiguration()
        config.computeUnits = .all

        for url in candidates {
            if url.pathExtension == "mlmodelc",
               let model = try? await MLModel.load(contentsOf: url, configuration: config) {
                return model
            }
            if url.pathExtension == "mlpackage" {
                if let model = await loadOrCompilePackage(at: url, configuration: config) {
                    return model
                }
            }
        }
        return nil
    }

    /// Compiles `.mlpackage` asynchronously into a fingerprinted cache folder, recovering automatically if
    /// iOS evicts or corrupts partial files inside `Library/Caches` and cleaning up temporary artifacts.
    private nonisolated static func loadOrCompilePackage(
        at packageURL: URL,
        configuration: MLModelConfiguration
    ) async -> MLModel? {
        let fm = FileManager.default
        let cacheBase = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let cacheRoot = cacheBase.appendingPathComponent("PixAPFestiveDetectorCache", isDirectory: true)
        try? fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)

        let fingerprint = packageFingerprint(for: packageURL)
        let cachedCompiled = cacheRoot.appendingPathComponent("model_\(fingerprint).mlmodelc", isDirectory: true)

        // 1. Fast path: load existing cached `.mlmodelc`. If corrupted/evicted, remove and recompile once.
        if fm.fileExists(atPath: cachedCompiled.path) {
            if let model = try? await MLModel.load(contentsOf: cachedCompiled, configuration: configuration) {
                return model
            }
            try? fm.removeItem(at: cachedCompiled)
        }

        // 2. Compile asynchronously off the cooperative actor executor.
        guard let tempCompiled = try? await MLModel.compileModel(at: packageURL) else {
            return nil
        }

        // Prune stale fingerprinted versions in cacheRoot before persisting the fresh build.
        if let siblings = try? fm.contentsOfDirectory(at: cacheRoot, includingPropertiesForKeys: nil) {
            for sibling in siblings where sibling.lastPathComponent != cachedCompiled.lastPathComponent {
                try? fm.removeItem(at: sibling)
            }
        }

        var loadURL = tempCompiled
        var shouldCleanupTemp = true
        do {
            if fm.fileExists(atPath: cachedCompiled.path) {
                try fm.removeItem(at: cachedCompiled)
            }
            try fm.moveItem(at: tempCompiled, to: cachedCompiled)
            loadURL = cachedCompiled
            shouldCleanupTemp = false
        } catch {
            // Fall back to loading directly from tempCompiled and delete it immediately after load.
        }

        let model = try? await MLModel.load(contentsOf: loadURL, configuration: configuration)
        if shouldCleanupTemp {
            try? fm.removeItem(at: tempCompiled)
        } else if model == nil {
            try? fm.removeItem(at: cachedCompiled)
        }
        return model
    }

    private nonisolated static func packageFingerprint(for packageURL: URL) -> String {
        let fm = FileManager.default
        let weightURL = packageURL.appendingPathComponent("Data/com.apple.CoreML/weights/weight.bin")
        let modelURL = packageURL.appendingPathComponent("Data/com.apple.CoreML/model.mlmodel")
        let weightAttr = try? fm.attributesOfItem(atPath: weightURL.path)
        let modelAttr = try? fm.attributesOfItem(atPath: modelURL.path)
        let wSize = (weightAttr?[.size] as? NSNumber)?.int64Value ?? 0
        let mSize = (modelAttr?[.size] as? NSNumber)?.int64Value ?? 0
        let wMtime = Int64(((weightAttr?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0).rounded())
        let raw = "\(packageURL.standardizedFileURL.path)|\(wSize)|\(mSize)|\(wMtime)"
        // Stable 64-bit FNV-1a hex digest (deterministic across launches, unlike Swift's randomized Hasher).
        var hash: UInt64 = 14695981039346656037
        for byte in raw.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "%016llx", hash)
    }

    private static func candidateModelURLs() -> [URL] {
        var urls: [URL] = []
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let dir = appSupport.appendingPathComponent("Models", isDirectory: true)
            urls.append(dir.appendingPathComponent("PixAPFestiveDetector.mlmodelc"))
            urls.append(dir.appendingPathComponent("PixAPFestiveDetector.mlpackage"))
        }
        if let mainCompiled = Bundle.main.url(forResource: "PixAPFestiveDetector", withExtension: "mlmodelc") {
            urls.append(mainCompiled)
        }
        if let mainPkg = Bundle.main.url(forResource: "PixAPFestiveDetector", withExtension: "mlpackage") {
            urls.append(mainPkg)
        }
        if let modCompiled = Bundle.module.url(forResource: "PixAPFestiveDetector", withExtension: "mlmodelc") {
            urls.append(modCompiled)
        }
        if let modPkg = Bundle.module.url(forResource: "PixAPFestiveDetector", withExtension: "mlpackage") {
            urls.append(modPkg)
        }
        return urls
    }

    private func acquireSlot() async -> Bool {
        if Task.isCancelled { return false }
        if activeCount < maxConcurrent {
            activeCount += 1
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                if Task.isCancelled {
                    cont.resume(returning: false)
                } else {
                    waiters.append(Waiter(id: id, continuation: cont))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let removed = waiters.remove(at: idx)
            removed.continuation.resume(returning: false)
        }
    }

    private func releaseSlot() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume(returning: true)
            return
        }
        activeCount = max(0, activeCount - 1)
    }

    private static func makeLetterboxPixelBuffer(
        from cgImage: CGImage,
        side: Int,
        letterbox: HolidayDetectorPostProcessor.LetterboxTransform
    ) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:],
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            side,
            side,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess, let buffer = pixelBuffer else {
            return nil
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: baseAddress,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        let gray = CGFloat(114.0 / 255.0)
        ctx.setFillColor(red: gray, green: gray, blue: gray, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.interpolationQuality = .medium
        let drawW = letterbox.sourceWidth * letterbox.scale
        let drawH = letterbox.sourceHeight * letterbox.scale
        ctx.draw(cgImage, in: CGRect(x: letterbox.padX, y: letterbox.padY, width: drawW, height: drawH))
        return buffer
    }

    private static func anchorRowCount(of array: MLMultiArray, expectedCols: Int) -> Int {
        let dims = array.shape.map(\.intValue)
        if dims.count == 3, dims[0] >= 1, dims[2] == expectedCols {
            return dims[1]
        }
        if dims.count == 2, dims[1] == expectedCols {
            return dims[0]
        }
        return 0
    }

    /// Reads `[1, rows, cols]` or `[rows, cols]` `MLMultiArray` via `withUnsafeBytes` (properly locking
    /// IOSurface-backed ANE FP16 buffers) with strict shape, stride, and byte-length bounds validation.
    private static func extractMatrixFloats(from array: MLMultiArray, rows: Int, cols: Int) -> [Float]? {
        guard rows > 0, cols > 0 else { return nil }
        let dims = array.shape.map(\.intValue)
        let strides = array.strides.map(\.intValue)
        let rowStride: Int
        let colStride: Int
        if dims.count == 3, strides.count == 3, dims[0] >= 1, dims[1] >= rows, dims[2] >= cols {
            rowStride = strides[1]
            colStride = strides[2]
        } else if dims.count == 2, strides.count == 2, dims[0] >= rows, dims[1] >= cols {
            rowStride = strides[0]
            colStride = strides[1]
        } else {
            return nil
        }
        guard rowStride > 0, colStride > 0 else { return nil }
        let (rowTerm, ov1) = (rows - 1).multipliedReportingOverflow(by: rowStride)
        let (colTerm, ov2) = (cols - 1).multipliedReportingOverflow(by: colStride)
        let (lastIndex, ov3) = rowTerm.addingReportingOverflow(colTerm)
        let (requiredElements, ov4) = lastIndex.addingReportingOverflow(1)
        guard !ov1, !ov2, !ov3, !ov4, requiredElements > 0 else { return nil }

        var out = [Float](repeating: 0, count: rows * cols)
        let ok: Bool = array.withUnsafeBytes { raw in
            switch array.dataType {
            case .float32:
                guard requiredElements <= raw.count / MemoryLayout<Float>.stride else { return false }
                let buf = raw.bindMemory(to: Float.self)
                for r in 0..<rows {
                    let srcRow = r * rowStride
                    let dstRow = r * cols
                    for c in 0..<cols {
                        out[dstRow + c] = buf[srcRow + c * colStride]
                    }
                }
                return true
            case .float16:
                #if arch(arm64)
                guard requiredElements <= raw.count / MemoryLayout<Float16>.stride else { return false }
                let buf = raw.bindMemory(to: Float16.self)
                for r in 0..<rows {
                    let srcRow = r * rowStride
                    let dstRow = r * cols
                    for c in 0..<cols {
                        out[dstRow + c] = Float(buf[srcRow + c * colStride])
                    }
                }
                #else
                guard requiredElements <= raw.count / MemoryLayout<UInt16>.stride else { return false }
                let buf = raw.bindMemory(to: UInt16.self)
                for r in 0..<rows {
                    let srcRow = r * rowStride
                    let dstRow = r * cols
                    for c in 0..<cols {
                        out[dstRow + c] = float16BitsToFloat(buf[srcRow + c * colStride])
                    }
                }
                #endif
                return true
            case .double:
                guard requiredElements <= raw.count / MemoryLayout<Double>.stride else { return false }
                let buf = raw.bindMemory(to: Double.self)
                for r in 0..<rows {
                    let srcRow = r * rowStride
                    let dstRow = r * cols
                    for c in 0..<cols {
                        out[dstRow + c] = Float(buf[srcRow + c * colStride])
                    }
                }
                return true
            default:
                return false
            }
        }
        return ok ? out : nil
    }

    #if !arch(arm64)
    private static func float16BitsToFloat(_ bits: UInt16) -> Float {
        let sign = UInt32(bits & 0x8000) << 16
        let exp = Int((bits >> 10) & 0x1F)
        let frac = UInt32(bits & 0x03FF)
        if exp == 0 {
            if frac == 0 {
                return Float(bitPattern: sign)
            }
            var m = frac
            var e: UInt32 = 127 - 14
            while (m & 0x0400) == 0 {
                m <<= 1
                e -= 1
            }
            m &= 0x03FF
            return Float(bitPattern: sign | (e << 23) | (m << 13))
        } else if exp == 31 {
            return Float(bitPattern: sign | 0x7F80_0000 | (frac << 13))
        } else {
            let e = UInt32(exp - 15 + 127)
            return Float(bitPattern: sign | (e << 23) | (frac << 13))
        }
    }
    #endif
}
