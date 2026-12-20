import PixAPCore
import UIKit

/// Distinct semantic visual identity for every Pixivision (Spotlight) article category.
/// Applied consistently across Home spotlight cards, "更多亮点" list cards, embedded
/// collection cards, and the Spotlight article reader header & editorial accents.
struct SpotlightCategoryStyle {
    enum Kind: String {
        case illustration
        case manga
        case interview
        case column
        case news
        case howToDraw
        case stepByStep
        case textures
        case novel
        case collection
        case cosplay
    }

    let kind: Kind
    let displayLabel: String
    let brandPillText: String
    let accentColor: UIColor
    let symbolName: String

    /// Soft dynamic fill derived from `accentColor` for tinted cards/callouts.
    var softSurfaceColor: UIColor {
        let base = accentColor
        return UIColor { traits in
            base.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.18 : 0.10)
        }
    }

    static func resolve(
        for item: SpotlightItem,
        isCollection: Bool = false,
        hasInterviewQA: Bool = false
    ) -> SpotlightCategoryStyle {
        let mergedTitle = [item.title, item.pureTitle]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return resolve(
            category: item.category,
            subcategoryLabel: item.subcategoryLabel,
            title: mergedTitle,
            isCollection: isCollection,
            hasInterviewQA: hasInterviewQA
        )
    }

    static func resolve(
        category: String?,
        subcategoryLabel: String?,
        title: String? = nil,
        isCollection: Bool = false,
        hasInterviewQA: Bool = false
    ) -> SpotlightCategoryStyle {
        let subRaw = (subcategoryLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let catRaw = (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let titleRaw = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = "\(subRaw) \(catRaw)".lowercased()
        let fullSearch = "\(subRaw) \(catRaw) \(titleRaw)".lowercased()

        func labelOr(_ fallback: String) -> String {
            if !subRaw.isEmpty, subRaw.lowercased() != "spotlight", subRaw.lowercased() != "all" {
                return subRaw
            }
            if !catRaw.isEmpty, !["spotlight", "inspiration", "tutorial", "all"].contains(catRaw.lowercased()) {
                return catRaw
            }
            return fallback
        }

        // 1) Interview / 专访
        if hasInterviewQA
            || combined.contains("专访") || combined.contains("專訪")
            || combined.contains("访谈") || combined.contains("訪談")
            || combined.contains("interview") || combined.contains("インタビュー")
            || combined.contains("인터뷰") || titleRaw.localizedCaseInsensitiveContains("artist's spotlight") {
            let lbl = labelOr("专访")
            return SpotlightCategoryStyle(
                kind: .interview,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 专访",
                accentColor: .systemTeal,
                symbolName: "mic.fill"
            )
        }

        // 2) Column / 专栏
        if combined.contains("专栏") || combined.contains("專欄")
            || combined.contains("column") || combined.contains("コラム")
            || combined.contains("칼럼") {
            let lbl = labelOr("专栏")
            return SpotlightCategoryStyle(
                kind: .column,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 专栏",
                accentColor: .systemOrange,
                symbolName: "text.quote"
            )
        }

        // 3) News / 趣闻 / 百科排行榜
        if combined.contains("趣闻") || combined.contains("趣聞")
            || combined.contains("新闻") || combined.contains("新聞")
            || combined.contains("news") || combined.contains("ニュース")
            || combined.contains("뉴스") || titleRaw.contains("百科全书") {
            let lbl = labelOr("趣闻")
            return SpotlightCategoryStyle(
                kind: .news,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 趣闻",
                accentColor: .systemRed,
                symbolName: "flame.fill"
            )
        }

        // 4) Collection / 合集
        // Note: Pixiv API publishes roundup/collection articles under `subcategory_label = "插画"`,
        // so once classified as `.collection`, always surface the concise "合集" badge instead of `labelOr(...)`.
        if isCollection
            || PixivisionClient.isCollectionSpotlightTitle(titleRaw)
            || combined.contains("合集") || combined.contains("合辑") || combined.contains("合輯")
            || combined.contains("汇总") || combined.contains("彙總")
            || combined.contains("まとめ") || combined.contains("모음")
            || combined.contains("collection") || combined.contains("roundup") {
            let violet = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.64, green: 0.49, blue: 1.0, alpha: 1.0)
                    : UIColor(red: 0.44, green: 0.24, blue: 0.88, alpha: 1.0)
            }
            return SpotlightCategoryStyle(
                kind: .collection,
                displayLabel: "合集",
                brandPillText: "PIXIVISION · 合集",
                accentColor: violet,
                symbolName: "square.stack.fill"
            )
        }

        // 5) Manga / 漫画
        if combined.contains("漫画") || combined.contains("漫畫")
            || combined.contains("manga") || combined.contains("マンガ")
            || combined.contains("만화") || combined.contains("comic") {
            let lbl = labelOr("漫画")
            return SpotlightCategoryStyle(
                kind: .manga,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 漫画",
                accentColor: .systemPink,
                symbolName: "book.pages.fill"
            )
        }

        // 6) Step-by-step / Making / 创作过程
        if combined.contains("创作过程") || combined.contains("創作過程")
            || combined.contains("绘制过程") || combined.contains("繪製過程")
            || combined.contains("making") || combined.contains("メイキング")
            || combined.contains("step-by-step") || combined.contains("step by step")
            || combined.contains("과정") {
            let lbl = labelOr("创作过程")
            return SpotlightCategoryStyle(
                kind: .stepByStep,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 过程",
                accentColor: .systemPurple,
                symbolName: "wand.and.stars"
            )
        }

        // 7) Textures / Materials / 素材 (MUST check before generic `tutorial` macro-category!)
        if combined.contains("素材") || combined.contains("texture")
            || combined.contains("material") || combined.contains("笔刷") || combined.contains("筆刷") {
            let craftAmber = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.85, green: 0.67, blue: 0.42, alpha: 1.0)
                    : UIColor(red: 0.66, green: 0.47, blue: 0.20, alpha: 1.0)
            }
            let lbl = labelOr("素材")
            return SpotlightCategoryStyle(
                kind: .textures,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 素材",
                accentColor: craftAmber,
                symbolName: "square.grid.2x2.fill"
            )
        }

        // 8) How-to-draw / Tutorial / 画法教程
        if combined.contains("画法") || combined.contains("畫法")
            || combined.contains("教程") || combined.contains("讲座") || combined.contains("講座")
            || combined.contains("how to") || combined.contains("how-to")
            || combined.contains("描き方") || combined.contains("그리는")
            || combined.contains("tutorial") {
            let lbl = labelOr("画法教程")
            return SpotlightCategoryStyle(
                kind: .howToDraw,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 教程",
                accentColor: .systemGreen,
                symbolName: "pencil.and.ruler.fill"
            )
        }

        // 9) Novel / 小说
        if combined.contains("小说") || combined.contains("小說")
            || combined.contains("novel") || combined.contains("小説")
            || combined.contains("소설") {
            let lbl = labelOr("小说")
            return SpotlightCategoryStyle(
                kind: .novel,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 小说",
                accentColor: .systemIndigo,
                symbolName: "book.closed.fill"
            )
        }

        // 10) Cosplay / Photo
        if fullSearch.contains("cosplay") || combined.contains("摄影") || combined.contains("攝影") || combined.contains("写真") {
            let lbl = labelOr("Cosplay")
            return SpotlightCategoryStyle(
                kind: .cosplay,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 视觉",
                accentColor: .systemCyan,
                symbolName: "camera.fill"
            )
        }

        // 11) Generic `inspiration` macro-category fallback (when API omits subcategory)
        if catRaw.lowercased() == "inspiration" {
            let lbl = labelOr("灵感")
            return SpotlightCategoryStyle(
                kind: .column,
                displayLabel: lbl,
                brandPillText: "PIXIVISION · 灵感",
                accentColor: .systemOrange,
                symbolName: "lightbulb.fill"
            )
        }

        // 12) Default: Illustration / 插画
        let lbl = labelOr("插画")
        return SpotlightCategoryStyle(
            kind: .illustration,
            displayLabel: lbl,
            brandPillText: "PIXIVISION · 插画",
            accentColor: .systemBlue,
            symbolName: "paintbrush.pointed.fill"
        )
    }
}
