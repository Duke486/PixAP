import Foundation

// MARK: - Pixivision Promo Boilerplate Filtering & Layout Classification

extension PixivisionClient {
    enum ArticleLayoutDecision {
        case editorial
        case collection([PixivisionCollectionEntry])
        case worksGallery(trailingCards: [PixivisionCollectionEntry])
    }

    private static let promoCompactKeywords = [
        // Signup headings / buttons (CJK, matched after stripping whitespace)
        "立刻注册pixiv", "立即注册pixiv", "快来注册pixiv", "快注册pixiv",
        "馬上註冊pixiv", "快來註冊pixiv", "快註冊pixiv", "免費註冊pixiv",
        "pixivに無料登録", "pixivに登録", "無料で登録",
        "무료로pixiv", "pixiv계정을만들고", "pixiv계정만들기", "pixiv에가입하면",
        // Signup boilerplate paragraphs (CJK)
        "pixiv上已有一亿多件", "pixiv上已经发布了超过一亿件", "pixiv上已經發布了超過一億件",
        "1億作品以上も投稿されているpixiv", "1억개이상의매력적인작품",
        // "Explore / Go to pixiv" footer paragraphs (CJK)
        "别忘了亲自上pixiv", "別忘了親自上pixiv",
        "pixiv上还有更多有趣的标签", "pixiv上還有更多有趣的標籤",
        "ぜひpixivを引き続きお楽しみください", "今回ご紹介したイラスト以外にも素敵な作品がたくさん投稿されています",
        "pixiv를계속즐겨보세요", "오늘소개한일러스트외에도멋진작품이가득합니다",
    ]

    private static let promoEnglishKeywords = [
        "sign up for pixiv",
        "sign up for a pixiv account",
        "registering with pixiv is free",
        "over 100 million user-submitted illustrations",
        "explore pixiv to discover even more",
        "illustrations await you on pixiv",
    ]

    private static let promoFreeRegistrationWithPixivHints = [
        "注册免费", "註冊帳號完全免費", "登録は無料です", "가입은무료입니다",
    ]

    private static let knownPromoBannerImagePaths = [
        "/imgaz/upload/20250131/798978602.png",
    ]

    /// Detects whether a Pixivision spotlight title represents a roundup/collection article across all 5 locales,
    /// avoiding false positives such as Japanese `まとめ髪` (updo hairstyle) or generic English fashion `collection`.
    public static func isCollectionSpotlightTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        let exactHints = [
            "合集", "合辑", "合輯", "汇总", "彙總",
            "热门特辑", "熱門特輯",
            "【まとめ】", "特集まとめ", "記事まとめ", "まとめ記事", "まとめ特集", "人気記事",
            "【모음】", "특집 모음", "인기 기사",
        ]
        if exactHints.contains(where: { trimmed.contains($0) }) {
            return true
        }
        let lowerHints = [
            "roundup",
            "most popular articles",
            "[featured articles]",
            "spotlight collection",
            "article collection",
        ]
        return lowerHints.contains { lower.contains($0) }
    }

    static func classifyArticleLayout(
        parsedBlocks: [PixivisionInterviewBlock],
        works: [PixivisionWork],
        buildCollectionEntries: ([PixivisionInterviewBlock]) -> [PixivisionCollectionEntry]
    ) -> ArticleLayoutDecision {
        let editorialBlockTypes: Set<String> = [
            "profile", "question", "answer", "quote", "callout", "credit",
            "image", "movie", "button", "paragraph",
        ]
        let hasRichEditorialBlocks = parsedBlocks.contains { editorialBlockTypes.contains($0.type) }
        let hasCaptionedIllust = parsedBlocks.contains {
            $0.type == "pixiv_illust"
                && !($0.caption?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        let hasWorksInBlocks = parsedBlocks.contains { $0.type == "pixiv_illust" }
        let hasCardsInBlocks = parsedBlocks.contains { $0.type == "article_card" }

        var trailingRelatedCards: [PixivisionCollectionEntry] = []
        let isPureWorksWithOptionalTrailingCards: Bool = {
            guard !hasRichEditorialBlocks,
                  !hasCaptionedIllust,
                  let lastWorkIdx = parsedBlocks.lastIndex(where: { $0.type == "pixiv_illust" }) else {
                return false
            }
            let prefixAllWorks = parsedBlocks[...lastWorkIdx].allSatisfy { $0.type == "pixiv_illust" }
            guard prefixAllWorks else { return false }
            let suffix = parsedBlocks[(lastWorkIdx + 1)...]
            if suffix.isEmpty {
                return true
            }
            let suffixAllowed = suffix.allSatisfy {
                $0.type == "article_card" || $0.type == "heading" || $0.type == "subheading"
            }
            let suffixHasCard = suffix.contains { $0.type == "article_card" }
            if suffixAllowed && suffixHasCard {
                trailingRelatedCards = buildCollectionEntries(Array(suffix))
                return true
            }
            return false
        }()

        let shouldUseEditorialFlow = !parsedBlocks.isEmpty && (
            hasRichEditorialBlocks
            || hasCaptionedIllust
            || (hasWorksInBlocks && !isPureWorksWithOptionalTrailingCards)
        )
        if shouldUseEditorialFlow {
            return .editorial
        }
        if works.isEmpty && hasCardsInBlocks {
            return .collection(buildCollectionEntries(parsedBlocks))
        }
        return .worksGallery(trailingCards: trailingRelatedCards)
    }

    static func containsSignupPromoAnchor(in node: HTMLNode) -> Bool {
        node.allByTag("a").contains { a in
            guard let href = a.attr("href")?.trimmingCharacters(in: .whitespacesAndNewlines), !href.isEmpty else {
                return false
            }
            return isSignupPromoURL(resolvePixivisionURL(href))
        }
    }

    /// Detects structural Pixiv signup boilerplate clusters (`heading` -> signup `image` -> optional blurb `paragraph` -> signup `button`)
    /// so even future localized rewordings of Pixivision's signup banner never downgrade an artwork spotlight into a single-column article.
    static func detectSignupPromoClusterIndices(
        in children: [HTMLNode],
        skippedIntroIDs: Set<ObjectIdentifier>
    ) -> Set<Int> {
        var ignored = Set<Int>()
        let isSignupImage: (HTMLNode) -> Bool = { node in
            let cls = node.classAttribute
            guard cls.contains("__image") || node.firstByClass("fab__image-block__image") != nil else { return false }
            if containsSignupPromoAnchor(in: node) { return true }
            if let img = node.firstByClass("fab__image-block__image")?.firstByTag("img") ?? node.firstByTag("img"),
               let src = imageSource(from: img),
               isPromoBannerImageURL(resolvePixivisionURL(src)) {
                return true
            }
            return false
        }
        let isSignupButton: (HTMLNode) -> Bool = { node in
            let cls = node.classAttribute
            guard cls.contains("__button") || node.firstByClass("fab__button") != nil else { return false }
            return containsSignupPromoAnchor(in: node)
        }
        let isHeading: (HTMLNode) -> Bool = { node in
            let cls = node.classAttribute
            return cls.contains("heading") || cls.contains("subheading")
        }
        let isParagraph: (HTMLNode) -> Bool = { node in
            let cls = node.classAttribute
            if cls.contains("question") || cls.contains("answer") || cls.contains("quote")
                || cls.contains("__image") || cls.contains("__link") || cls.contains("__button") {
                return false
            }
            return cls.contains("paragraph") || node.tag == "p" || node.firstByClass("fab__paragraph") != nil
        }

        for idx in children.indices {
            guard !skippedIntroIDs.contains(ObjectIdentifier(children[idx])) else { continue }
            let node = children[idx]
            if isSignupImage(node) {
                ignored.insert(idx)
                if idx > 0, !skippedIntroIDs.contains(ObjectIdentifier(children[idx - 1])), isHeading(children[idx - 1]) {
                    ignored.insert(idx - 1)
                }
                if idx + 1 < children.count,
                   !skippedIntroIDs.contains(ObjectIdentifier(children[idx + 1])),
                   isParagraph(children[idx + 1]),
                   idx + 2 < children.count,
                   isSignupButton(children[idx + 2]) {
                    ignored.insert(idx + 1)
                    ignored.insert(idx + 2)
                }
            } else if isSignupButton(node) {
                ignored.insert(idx)
                if idx > 0, !skippedIntroIDs.contains(ObjectIdentifier(children[idx - 1])), isHeading(children[idx - 1]) {
                    ignored.insert(idx - 1)
                }
            }
        }
        return ignored
    }

    static func isSignupPromoURL(_ rawUrl: String) -> Bool {
        let lower = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return false }
        if lower.contains("article_parts__signup")
            || lower.contains("accounts.pixiv.net/signup")
            || lower.contains("accounts.pixiv.net/register") {
            return true
        }
        if let comps = URLComponents(string: lower),
           comps.host == "accounts.pixiv.net" {
            let path = comps.path
            if path.hasPrefix("/signup") || path.hasPrefix("/register") {
                return true
            }
        }
        return false
    }

    static func isBarePixivHomepageURL(_ rawUrl: String) -> Bool {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        let base = trimmed.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? trimmed
        let normalized = base.hasSuffix("/") ? String(base.dropLast()) : base
        let bareRoots: Set<String> = [
            "https://www.pixiv.net",
            "https://pixiv.net",
            "http://www.pixiv.net",
            "http://pixiv.net",
        ]
        if bareRoots.contains(normalized) { return true }
        for root in bareRoots {
            guard normalized.hasPrefix(root + "/") else { continue }
            let suffix = String(normalized.dropFirst(root.count + 1))
            if ["en", "ja", "zh", "zh-cn", "zh-tw", "ko"].contains(suffix) {
                return true
            }
        }
        return false
    }

    static func isPromoBannerImageURL(_ rawUrl: String) -> Bool {
        let lower = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return knownPromoBannerImagePaths.contains { lower.contains($0) }
    }

    static func isPromoText(_ text: String) -> Bool {
        let lower = text.lowercased()
        if promoEnglishKeywords.contains(where: { lower.contains($0) }) {
            return true
        }
        let compact = lower.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        if promoCompactKeywords.contains(where: { compact.contains($0) }) {
            return true
        }
        if compact.contains("pixiv") && promoFreeRegistrationWithPixivHints.contains(where: { compact.contains($0) }) {
            return true
        }
        return false
    }

    static func extractCleanParagraphs(from node: HTMLNode) -> [String] {
        let inner: HTMLNode
        if node.hasClass("_medium-editor-text") || node.hasClass("fab__paragraph")
            || node.hasClass("answer-text") || node.hasClass("fab__quote__body") {
            inner = node
        } else {
            inner = node.firstByClass("answer-text")
                ?? node.firstByClass("fab__quote__body")
                ?? node.firstByClass("fab__paragraph")
                ?? node.firstByClass("_medium-editor-text")
                ?? node
        }

        let blockTags: Set<String> = ["p", "div", "blockquote", "li"]
        let hasBlockChild = inner.elementChildren.contains { blockTags.contains($0.tag) }
        var out: [String] = []
        if hasBlockChild {
            var inlineBuffer = ""
            func flushInlineBuffer() {
                let text = inlineBuffer
                    .replacingOccurrences(of: "\u{00A0}", with: " ")
                    .components(separatedBy: "\n")
                    .map {
                        $0.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                inlineBuffer = ""
                if !text.isEmpty && !isPromoText(text) {
                    out.append(text)
                }
            }
            for child in inner.children {
                if !child.isText && blockTags.contains(child.tag) {
                    flushInlineBuffer()
                    let text = child.multilineText
                    if !text.isEmpty && !isPromoText(text) {
                        out.append(text)
                    }
                } else {
                    inlineBuffer.append(child.textContent)
                }
            }
            flushInlineBuffer()
        } else {
            let raw = inner.multilineText
            if !raw.isEmpty && !isPromoText(raw) {
                out.append(raw)
            }
        }
        return out
    }
}
