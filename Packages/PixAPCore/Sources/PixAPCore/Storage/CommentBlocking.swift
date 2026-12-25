import Foundation
import os

// MARK: - Comment Blocking (local, comment-only)
//
// 业务契约：
// - 本地评论者 ID 黑名单（独立于画师屏蔽 `banuserid`，屏蔽评论者不会隐藏其作品）；
// - 本地关键词 / 正则规则（支持启停与编辑），命中的评论整条隐藏、不留占位；
// - 旧版单条评论屏蔽（`banComment`）继续作为第三条件生效，不丢弃老用户数据；
// - 正则安全守卫：规则限长 + 严格结构/复杂度分析（拒绝反向引用、嵌套量化、量化分支、
//   `(?x)` 自由空格、超大上界及超额回溯组合）+ 匹配前按 512 Unicode scalar 截断，
//   保证 Apple ICU (`NSRegularExpression`) 匹配耗时始终在毫秒级。

/// A locally blocked commenter entry. `name` is a display snapshot captured at block time.
public struct CommentBlockedUserRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var userId: String
    public var name: String

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case name
    }

    public init(id: Int? = nil, userId: String, name: String) {
        self.id = id
        self.userId = userId
        self.name = name
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let intId = (try? c.decodeIfPresent(Int.self, forKey: .id)) ?? nil {
            self.id = intId
        } else if let stringId = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil {
            self.id = Int(stringId)
        } else {
            self.id = nil
        }
        if let stringUserId = (try? c.decodeIfPresent(String.self, forKey: .userId)) ?? nil {
            self.userId = stringUserId
        } else if let intUserId = (try? c.decodeIfPresent(Int.self, forKey: .userId)) ?? nil {
            self.userId = String(intUserId)
        } else {
            self.userId = ""
        }
        self.name = ((try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil) ?? ""
    }
}

/// Validation result for a comment keyword/regex rule.
/// Any non-`.valid` stored rule is marked invalid in settings and skipped during filtering.
public enum CommentKeywordRuleValidation: Equatable, Sendable {
    case valid
    case empty
    case tooLong(limit: Int)
    case invalidRegex(message: String)
    case riskyRegex
    case duplicate

    public var isValid: Bool { self == .valid }
}

/// Thrown by `MuteStore` when adding/updating/enabling a comment rule fails validation.
public struct CommentKeywordRuleError: Error, Equatable, Sendable {
    public let validation: CommentKeywordRuleValidation
    public init(validation: CommentKeywordRuleValidation) {
        self.validation = validation
    }
}

/// A local keyword or regular-expression comment blocking rule.
public struct CommentKeywordRuleRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var pattern: String
    public var isRegex: Bool
    public var isEnabled: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case pattern
        case isRegex = "is_regex"
        case isEnabled = "is_enabled"
    }

    public init(id: Int? = nil, pattern: String, isRegex: Bool, isEnabled: Bool = true) {
        self.id = id
        self.pattern = pattern
        self.isRegex = isRegex
        self.isEnabled = isEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let intId = (try? c.decodeIfPresent(Int.self, forKey: .id)) ?? nil {
            self.id = intId
        } else if let stringId = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil {
            self.id = Int(stringId)
        } else {
            self.id = nil
        }
        self.pattern = ((try? c.decodeIfPresent(String.self, forKey: .pattern)) ?? nil) ?? ""
        self.isRegex = Self.decodeFlexibleBool(c, forKey: .isRegex) ?? false
        self.isEnabled = Self.decodeFlexibleBool(c, forKey: .isEnabled) ?? true
    }

    private static func decodeFlexibleBool(
        _ c: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> Bool? {
        if let bool = (try? c.decodeIfPresent(Bool.self, forKey: key)) ?? nil { return bool }
        if let int = (try? c.decodeIfPresent(Int.self, forKey: key)) ?? nil { return int != 0 }
        return nil
    }

    public static let maxKeywordLength = 100
    public static let maxRegexLength = 200
    /// Regex matching truncates input by Unicode scalars (not grapheme clusters) so combining marks cannot amplify length.
    public static let regexMatchTextLimit = 512
    public static let keywordMatchTextLimit = 20_000
    public static let maxQuantifierBound = 200
    public static let maxUnboundedQuantifiers = 4

    public var validation: CommentKeywordRuleValidation {
        Self.validate(pattern: pattern, isRegex: isRegex)
    }

    public var isValid: Bool { validation.isValid }

    public static func validate(pattern rawPattern: String, isRegex: Bool) -> CommentKeywordRuleValidation {
        let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return .empty }
        let limit = isRegex ? maxRegexLength : maxKeywordLength
        guard pattern.count <= limit, pattern.unicodeScalars.count <= limit else {
            return .tooLong(limit: limit)
        }
        guard isRegex else { return .valid }

        if let cached = CommentRegexCache.validation(for: pattern) {
            return cached
        }
        let result: CommentKeywordRuleValidation
        if CommentRegexSafetyAnalyzer.isRisky(pattern) {
            result = .riskyRegex
        } else if CommentRegexCache.regex(for: pattern) != nil {
            result = .valid
        } else {
            do {
                _ = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
                result = .valid
            } catch {
                result = .invalidRegex(message: error.localizedDescription)
            }
        }
        CommentRegexCache.storeValidation(result, for: pattern)
        return result
    }

    public func matches(commentText: String) -> Bool {
        guard isEnabled, validation.isValid else { return false }
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let compiled = isRegex ? CommentRegexCache.regex(for: trimmed) : nil
        return Self.matches(
            commentText: commentText,
            trimmedPattern: trimmed,
            isRegex: isRegex,
            compiledRegex: compiled
        )
    }

    static func matches(
        commentText: String,
        trimmedPattern pattern: String,
        isRegex: Bool,
        compiledRegex: NSRegularExpression?
    ) -> Bool {
        guard !commentText.isEmpty, !pattern.isEmpty else { return false }
        if isRegex {
            guard let regex = compiledRegex else { return false }
            let truncated = truncatedByScalars(commentText, limit: regexMatchTextLimit)
            let range = NSRange(location: 0, length: (truncated as NSString).length)
            return regex.firstMatch(in: truncated, range: range) != nil
        }
        let truncated = truncatedByScalars(commentText, limit: keywordMatchTextLimit)
        return truncated.range(of: pattern, options: [.caseInsensitive]) != nil
    }

    private static func truncatedByScalars(_ text: String, limit: Int) -> String {
        guard text.utf16.count > limit else { return text }
        var out = ""
        out.unicodeScalars.append(contentsOf: text.unicodeScalars.prefix(limit))
        return out
    }
}

/// Immutable, pre-compiled snapshot for lock-free batch comment filtering.
public struct CommentBlockSnapshot: Sendable {
    private struct CompiledRule: Sendable {
        let pattern: String
        let isRegex: Bool
        let regex: NSRegularExpression?
    }

    public let blockedUserIds: Set<String>
    public let legacyBlockedCommentIds: Set<String>
    private let compiledRules: [CompiledRule]
    public let filterJunkContent: Bool
    public let filterOffensiveContent: Bool
    public let aiFilterEngineActive: Bool
    public let canUseRemoteAI: Bool

    public var isEmpty: Bool {
        blockedUserIds.isEmpty
            && legacyBlockedCommentIds.isEmpty
            && compiledRules.isEmpty
            && !filterJunkContent
            && !filterOffensiveContent
    }

    public init(
        blockedUserIds: Set<String> = [],
        legacyBlockedCommentIds: Set<String> = [],
        keywordRules: [CommentKeywordRuleRecord] = [],
        filterJunkContent: Bool = false,
        filterOffensiveContent: Bool = false,
        aiFilterEngineActive: Bool = false,
        canUseRemoteAI: Bool = false
    ) {
        self.blockedUserIds = blockedUserIds
        self.legacyBlockedCommentIds = legacyBlockedCommentIds
        self.filterJunkContent = filterJunkContent
        self.filterOffensiveContent = filterOffensiveContent
        self.aiFilterEngineActive = aiFilterEngineActive
        self.canUseRemoteAI = canUseRemoteAI
        self.compiledRules = keywordRules.compactMap { rule in
            guard rule.isEnabled, rule.validation.isValid else { return nil }
            let trimmed = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if rule.isRegex {
                guard let compiled = CommentRegexCache.regex(for: trimmed) else { return nil }
                return CompiledRule(pattern: trimmed, isRegex: true, regex: compiled)
            }
            return CompiledRule(pattern: trimmed, isRegex: false, regex: nil)
        }
    }

    public func isBlocked(commentId: Int, userId: Int, commentText: String) -> Bool {
        if userId > 0, blockedUserIds.contains(String(userId)) { return true }
        if commentId > 0, legacyBlockedCommentIds.contains(String(commentId)) { return true }
        if !commentText.isEmpty {
            for rule in compiledRules {
                if CommentKeywordRuleRecord.matches(
                    commentText: commentText,
                    trimmedPattern: rule.pattern,
                    isRegex: rule.isRegex,
                    compiledRegex: rule.regex
                ) {
                    return true
                }
            }
            let needsLocalReviewCount = !aiFilterEngineActive || !canUseRemoteAI
            var didEvaluateSmartFilter = false
            if filterJunkContent {
                didEvaluateSmartFilter = true
                let eval = JunkContentScorer.evaluateComment(
                    text: commentText,
                    aiEngineEnabled: aiFilterEngineActive,
                    canUseRemoteAI: canUseRemoteAI
                )
                if eval.disposition == .blockLocal {
                    SmartFilterStatsStore.shared.record(reviewed: 1, junkBlocked: 1)
                    SmartFilterStatsStore.shared.recordBlockedComment(
                        id: commentId,
                        text: commentText,
                        category: .junk
                    )
                    return true
                }
            }
            if filterOffensiveContent {
                didEvaluateSmartFilter = true
                let eval = OffensiveCommentFilter.evaluate(
                    commentText: commentText,
                    aiEngineEnabled: aiFilterEngineActive,
                    canUseRemoteAI: canUseRemoteAI
                )
                if eval.disposition == .blockLocal {
                    SmartFilterStatsStore.shared.record(reviewed: 1, offensiveBlocked: 1)
                    SmartFilterStatsStore.shared.recordBlockedComment(
                        id: commentId,
                        text: commentText,
                        category: .offensive
                    )
                    return true
                }
            }
            if didEvaluateSmartFilter && needsLocalReviewCount {
                SmartFilterStatsStore.shared.record(reviewed: 1)
            }
        }
        return false
    }

    public func isBlocked(_ comment: PixivComment) -> Bool {
        isBlocked(commentId: comment.id, userId: comment.user.id, commentText: comment.comment)
    }

    public func filtering(_ comments: [PixivComment]) -> [PixivComment] {
        guard !isEmpty else { return comments }
        return comments.filter { !isBlocked($0) }
    }
}

// MARK: - Bounded Regex Cache

private enum CommentRegexCache {
    private static let regexCache = OSAllocatedUnfairLock<[String: NSRegularExpression?]>(initialState: [:])
    private static let validationCache = OSAllocatedUnfairLock<[String: CommentKeywordRuleValidation]>(initialState: [:])
    private static let regexCapacity = 128
    private static let validationCapacity = 256

    static func regex(for pattern: String) -> NSRegularExpression? {
        regexCache.withLock { map in
            if let existing = map[pattern] { return existing }
            let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            if map.count >= regexCapacity { map.removeAll(keepingCapacity: true) }
            map[pattern] = compiled
            return compiled
        }
    }

    static func validation(for pattern: String) -> CommentKeywordRuleValidation? {
        validationCache.withLock { $0[pattern] }
    }

    static func storeValidation(_ result: CommentKeywordRuleValidation, for pattern: String) {
        validationCache.withLock { map in
            if map.count >= validationCapacity { map.removeAll(keepingCapacity: true) }
            map[pattern] = result
        }
    }
}

// MARK: - Conservative ReDoS Structural Analyzer

/// Conservative Unicode-scalar regex safety analyzer.
///
/// Guarantees millisecond-level worst-case ICU matching on 512-scalar inputs by rejecting:
/// 1. Backreferences (`\1`..`\9`, `\k`, `\g`), conditionals/recursion, and free-spacing `(?x)`.
/// 2. Any repeating quantifier on a group that contains a quantifier, alternation, or lookaround.
/// 3. Quantifier bounds exceeding `maxQuantifierBound` (200) or > `maxUnboundedQuantifiers` (4) total.
/// 4. Backtracking state-space budget exceeding `maxRiskScore` (10) in any sequence, tracked via
///    conservative 5-bit character-domain overlap masks (unknown/non-ASCII defaults to `.all`).
private struct CommentRegexSafetyAnalyzer {
    private struct DomainMask: OptionSet {
        let rawValue: UInt8
        static let digit      = DomainMask(rawValue: 1 << 0)
        static let asciiAlpha = DomainMask(rawValue: 1 << 1)
        static let space      = DomainMask(rawValue: 1 << 2)
        static let asciiPunct = DomainMask(rawValue: 1 << 3)
        static let nonAscii   = DomainMask(rawValue: 1 << 4)
        static let all: DomainMask = [.digit, .asciiAlpha, .space, .asciiPunct, .nonAscii]
        static let word: DomainMask = [.digit, .asciiAlpha, .nonAscii]
    }

    private struct AtomResult {
        var mask: DomainMask = []
        var hasQuantifier = false
        var hasAlternation = false
        var hasLookaround = false
        var isVariableLength = false
        /// Log2 backtracking ambiguity cost introduced inside this atom.
        var riskScore = 0
        /// Conservative union mask of overlapping variable-length tail inside a group.
        var tailChainMask: DomainMask = []
        var tailChainVarCount = 0
        var isZeroWidth = false
    }

    private struct Quantifier {
        let min: Int
        let max: Int? // nil = unbounded
        let isPossessive: Bool

        var isRepeating: Bool { max == nil || (max ?? 0) > 1 }
        var isUnbounded: Bool { max == nil }
        var isVariable: Bool { max == nil || max != min }

        var spanScore: Int {
            if isPossessive { return 0 }
            guard let max else { return 9 }
            let span = max - min + 1
            guard span > 1 else { return 0 }
            return Self.ceilLog2(span)
        }

        static func ceilLog2(_ n: Int) -> Int {
            guard n > 1 else { return 0 }
            var bits = 0
            var v = n - 1
            while v > 0 { bits += 1; v >>= 1 }
            return bits
        }
    }

    private static let maxRiskScore = 10
    private static let maxGroupDepth = 16

    private let scalars: [UnicodeScalar]
    private var pos = 0
    private var depth = 0
    private var totalUnbounded = 0
    private(set) var risky = false

    static func isRisky(_ pattern: String) -> Bool {
        var analyzer = CommentRegexSafetyAnalyzer(scalars: Array(pattern.unicodeScalars))
        let res = analyzer.parseAlternation(topLevel: true)
        if analyzer.risky || res.riskScore > maxRiskScore { return true }
        return false
    }

    private var current: UnicodeScalar? { pos < scalars.count ? scalars[pos] : nil }

    private mutating func advance() { if pos < scalars.count { pos += 1 } }

    private mutating func parseAlternation(topLevel: Bool) -> AtomResult {
        var branches: [AtomResult] = [parseSequence()]
        while !risky, current == "|" {
            advance()
            branches.append(parseSequence())
        }
        if branches.count == 1 { return branches[0] }

        var combined = AtomResult()
        combined.hasAlternation = true
        var maxBranchRisk = 0
        var highCostBranchCount = 0
        for b in branches {
            combined.mask.formUnion(b.mask)
            combined.hasQuantifier = combined.hasQuantifier || b.hasQuantifier
            combined.hasLookaround = combined.hasLookaround || b.hasLookaround
            combined.isVariableLength = combined.isVariableLength || b.isVariableLength
            if b.riskScore > maxBranchRisk { maxBranchRisk = b.riskScore }
            if b.riskScore >= 8 { highCostBranchCount += 1 }
            if b.tailChainVarCount > combined.tailChainVarCount {
                combined.tailChainVarCount = b.tailChainVarCount
                combined.tailChainMask = b.tailChainMask
            } else if b.tailChainVarCount == combined.tailChainVarCount {
                combined.tailChainMask.formUnion(b.tailChainMask)
            }
        }
        // Multiple expensive branches multiply total work when failed; cap aggressively.
        if highCostBranchCount > 2 {
            risky = true
        }
        if topLevel {
            combined.riskScore = maxBranchRisk
        } else {
            let branchOverhead = Quantifier.ceilLog2(branches.count)
            combined.riskScore = maxBranchRisk + branchOverhead
        }
        if combined.riskScore > Self.maxRiskScore { risky = true }
        return combined
    }

    private mutating func parseSequence() -> AtomResult {
        var seq = AtomResult()
        var activeChainMask: DomainMask = []
        var activeChainVarCount = 0
        var activeChainMaxSpan = 0
        var trailingMatchingFixedChars = 0

        func finalizeTrailingFixedRun() {
            if activeChainVarCount >= 2, trailingMatchingFixedChars >= 12 {
                // High-ambiguity chain followed by long matching fixed run (e.g. a+a+aaa...c).
                seq.riskScore += Quantifier.ceilLog2(trailingMatchingFixedChars)
            }
        }

        func flushChain() {
            finalizeTrailingFixedRun()
            activeChainMask = []
            activeChainVarCount = 0
            activeChainMaxSpan = 0
            trailingMatchingFixedChars = 0
        }

        while !risky, let ch = current, ch != "|", ch != ")" {
            var atom = parseAtom()
            if risky { break }

            if let q = parseQuantifier() {
                if risky { break }
                if q.isUnbounded {
                    totalUnbounded += 1
                    if totalUnbounded > CommentKeywordRuleRecord.maxUnboundedQuantifiers {
                        risky = true; break
                    }
                }
                if q.isRepeating && (atom.hasQuantifier || atom.hasAlternation || atom.hasLookaround || atom.riskScore > 0) {
                    risky = true; break
                }
                atom.hasQuantifier = true
                if q.isVariable { atom.isVariableLength = true }
                let spanCost = q.spanScore
                if spanCost > 0 && !atom.isZeroWidth {
                    if activeChainVarCount == 0 {
                        activeChainMask = atom.mask.isEmpty ? .all : atom.mask
                        activeChainVarCount = 1
                        activeChainMaxSpan = spanCost
                        trailingMatchingFixedChars = 0
                    } else if !activeChainMask.intersection(atom.mask.isEmpty ? .all : atom.mask).isEmpty {
                        // Overlapping variable-length atoms in the same chain multiply backtracking states.
                        activeChainMask.formUnion(atom.mask.isEmpty ? .all : atom.mask)
                        activeChainVarCount += 1
                        seq.riskScore += spanCost
                        activeChainMaxSpan = max(activeChainMaxSpan, spanCost)
                        trailingMatchingFixedChars = 0
                    } else {
                        flushChain()
                        activeChainMask = atom.mask.isEmpty ? .all : atom.mask
                        activeChainVarCount = 1
                        activeChainMaxSpan = spanCost
                    }
                } else if q.isPossessive {
                    // Possessive quantifiers do not backtrack themselves, but cannot reset an existing risky chain if overlapping.
                    if activeChainVarCount >= 2, !activeChainMask.intersection(atom.mask.isEmpty ? .all : atom.mask).isEmpty {
                        seq.riskScore += 4
                    } else if activeChainVarCount > 0, activeChainMask.intersection(atom.mask.isEmpty ? .all : atom.mask).isEmpty {
                        flushChain()
                    }
                }
                seq.riskScore += atom.riskScore
            } else {
                // Non-quantified atom (literal, class, group, or zero-width assertion).
                if atom.isZeroWidth {
                    // Zero-width assertions/empty groups do not break an active overlapping chain.
                    seq.riskScore += atom.riskScore
                } else if atom.tailChainVarCount > 0 {
                    // Propagate variable chain inside non-quantified group outward (e.g. `(a+a+)a+`).
                    if activeChainVarCount > 0, !activeChainMask.intersection(atom.tailChainMask).isEmpty {
                        seq.riskScore += atom.riskScore + 9
                        activeChainMask.formUnion(atom.tailChainMask)
                        activeChainVarCount += atom.tailChainVarCount
                        activeChainMaxSpan = max(activeChainMaxSpan, 9)
                    } else {
                        flushChain()
                        seq.riskScore += atom.riskScore
                        activeChainMask = atom.tailChainMask
                        activeChainVarCount = atom.tailChainVarCount
                        activeChainMaxSpan = 9
                    }
                } else {
                    // Fixed non-empty atom or atomic scan: breaks chain only if strictly disjoint and risk-free.
                    if atom.riskScore >= 8, activeChainVarCount > 0 {
                        // Expensive inner scan (e.g. atomic group `(?>(?>a+a+c))`) after a backtracking prefix multiplies work.
                        seq.riskScore += atom.riskScore + activeChainMaxSpan
                    } else {
                        seq.riskScore += atom.riskScore
                    }
                    if activeChainVarCount > 0 {
                        if !atom.mask.isEmpty && activeChainMask.intersection(atom.mask).isEmpty {
                            flushChain()
                        } else {
                            trailingMatchingFixedChars += 1
                        }
                    }
                }
            }

            seq.mask.formUnion(atom.mask)
            seq.hasQuantifier = seq.hasQuantifier || atom.hasQuantifier
            seq.hasAlternation = seq.hasAlternation || atom.hasAlternation
            seq.hasLookaround = seq.hasLookaround || atom.hasLookaround
            seq.isVariableLength = seq.isVariableLength || atom.isVariableLength

            if seq.riskScore > Self.maxRiskScore {
                risky = true; break
            }
        }

        finalizeTrailingFixedRun()
        if seq.riskScore > Self.maxRiskScore { risky = true }
        seq.tailChainMask = activeChainMask
        seq.tailChainVarCount = activeChainVarCount
        seq.isZeroWidth = seq.mask.isEmpty && !seq.hasQuantifier && !seq.hasAlternation
        return seq
    }

    private mutating func parseAtom() -> AtomResult {
        guard let ch = current else { return AtomResult(isZeroWidth: true) }
        switch ch {
        case "\\":
            return parseEscape()
        case "[":
            let mask = parseCharClass()
            return AtomResult(mask: mask)
        case "(":
            return parseGroup()
        case ".":
            advance()
            return AtomResult(mask: .all)
        case "^", "$":
            advance()
            return AtomResult(isZeroWidth: true)
        default:
            advance()
            return AtomResult(mask: Self.maskForLiteral(ch))
        }
    }

    private mutating func parseGroup() -> AtomResult {
        advance() // '('
        depth += 1
        defer { depth -= 1 }
        if depth > Self.maxGroupDepth { risky = true; return AtomResult() }

        var isLookaround = false
        var isAtomic = false
        if current == "?" {
            advance()
            guard let next = current else { return AtomResult(isZeroWidth: true) }
            switch next {
            case ":":
                advance()
            case ">":
                isAtomic = true
                advance()
            case "=", "!":
                isLookaround = true
                advance()
            case "<":
                advance()
                if current == "=" || current == "!" {
                    isLookaround = true
                    advance()
                } else {
                    // Named capture (?<name>...)
                    while let c = current, c != ">" { advance() }
                    if current == ">" { advance() }
                }
            case "#":
                // Comment group (?#...)
                while let c = current, c != ")" { advance() }
                if current == ")" { advance() }
                return AtomResult(isZeroWidth: true)
            case "(":
                // Conditional (?(...)...)
                risky = true
                return AtomResult()
            default:
                // Inline flags (?i), (?m), (?s), (?i:...), or forbidden (?x) / recursion.
                var sawFlag = false
                while let c = current, c != ":" && c != ")" {
                    if c == "x" { risky = true; return AtomResult() }
                    if c == "R" || (c >= "0" && c <= "9") { risky = true; return AtomResult() }
                    if c == "i" || c == "m" || c == "s" || c == "u" || c == "w" || c == "-" {
                        sawFlag = true
                        advance()
                    } else {
                        risky = true; return AtomResult()
                    }
                }
                if current == ")" {
                    advance()
                    return AtomResult(isZeroWidth: true)
                }
                if current == ":" && sawFlag {
                    advance()
                } else {
                    risky = true; return AtomResult()
                }
            }
        }

        var inner = parseAlternation(topLevel: false)
        if current == ")" { advance() }
        if isLookaround {
            inner.hasLookaround = true
            inner.isZeroWidth = true
            // Preserve inner risk (e.g. `a+a+(?=.*spam)` triggers via inner score + outer chain).
            if inner.tailChainVarCount > 0 {
                inner.riskScore = max(inner.riskScore, 9)
            }
        }
        if isAtomic {
            // Atomic group seals internal backtracking once matched, but repeating or chaining it after a risky prefix still multiplies scans.
            if inner.tailChainVarCount >= 2 {
                inner.riskScore = max(inner.riskScore, 9)
            }
        }
        return inner
    }

    private mutating func parseEscape() -> AtomResult {
        advance() // '\'
        guard let ch = current else { return AtomResult(isZeroWidth: true) }
        switch ch {
        case "1"..."9":
            // Backreference
            risky = true
            advance()
            return AtomResult()
        case "k", "g":
            // Named/numbered backreference
            risky = true
            advance()
            return AtomResult()
        case "Q":
            // Quoted literal \Q...\E
            advance()
            var mask: DomainMask = []
            while pos < scalars.count {
                if scalars[pos] == "\\", pos + 1 < scalars.count, scalars[pos + 1] == "E" {
                    pos += 2; break
                }
                mask.formUnion(Self.maskForLiteral(scalars[pos]))
                pos += 1
            }
            return AtomResult(mask: mask, isZeroWidth: mask.isEmpty)
        case "b", "B", "A", "Z", "z", "G":
            advance()
            return AtomResult(isZeroWidth: true)
        case "d":
            advance()
            return AtomResult(mask: .digit)
        case "s", "h", "v":
            advance()
            return AtomResult(mask: .space)
        case "w":
            advance()
            return AtomResult(mask: .word)
        case "D", "S", "W", "H", "V", "N", "R", "X":
            advance()
            return AtomResult(mask: .all)
        case "p", "P":
            advance()
            if current == "{" {
                while let c = current, c != "}" { advance() }
                if current == "}" { advance() }
            }
            return AtomResult(mask: .all)
        case "x":
            advance()
            if current == "{" {
                while let c = current, c != "}" { advance() }
                if current == "}" { advance() }
            } else {
                for _ in 0..<2 where current != nil { advance() }
            }
            return AtomResult(mask: .all)
        case "u":
            advance()
            for _ in 0..<4 where current != nil { advance() }
            return AtomResult(mask: .all)
        case "0":
            advance()
            for _ in 0..<3 where current != nil && current! >= "0" && current! <= "7" { advance() }
            return AtomResult(mask: .all)
        case "n", "r", "t", "f":
            advance()
            return AtomResult(mask: .space)
        default:
            advance()
            return AtomResult(mask: Self.maskForLiteral(ch))
        }
    }

    private mutating func parseCharClass() -> DomainMask {
        advance() // '['
        var negated = false
        if current == "^" { negated = true; advance() }
        var mask: DomainMask = []
        var classDepth = 1
        var first = true

        while pos < scalars.count && classDepth > 0 {
            let ch = scalars[pos]
            if ch == "]" && !first {
                advance()
                classDepth -= 1
                continue
            }
            first = false
            if ch == "\\" {
                let esc = parseEscapeForClass()
                mask.formUnion(esc)
                continue
            }
            if ch == "[" {
                if pos + 1 < scalars.count, scalars[pos + 1] == ":" {
                    // POSIX class [:alpha:] etc.
                    pos += 2
                    while pos + 1 < scalars.count {
                        if scalars[pos] == ":" && scalars[pos + 1] == "]" { pos += 2; break }
                        pos += 1
                    }
                    mask = .all
                    continue
                }
                // Nested ICU character class (e.g. [[a-z]--[b]]): treat conservatively as .all.
                classDepth += 1
                advance()
                mask = .all
                continue
            }
            // Check simple ASCII range `a-z` / `0-9`.
            if pos + 2 < scalars.count, scalars[pos + 1] == "-", scalars[pos + 2] != "]" {
                let start = ch
                let end = scalars[pos + 2]
                pos += 3
                if start >= "0" && end <= "9" {
                    mask.insert(.digit)
                } else if (start >= "a" && end <= "z") || (start >= "A" && end <= "Z") {
                    mask.insert(.asciiAlpha)
                } else {
                    mask = .all
                }
                continue
            }
            mask.formUnion(Self.maskForLiteral(ch))
            advance()
        }
        return negated ? .all : (mask.isEmpty ? .all : mask)
    }

    private mutating func parseEscapeForClass() -> DomainMask {
        advance() // '\'
        guard let ch = current else { return .all }
        switch ch {
        case "d": advance(); return .digit
        case "s", "h", "v", "n", "r", "t", "f": advance(); return .space
        case "w": advance(); return .word
        case "p", "P":
            advance()
            if current == "{" {
                while let c = current, c != "}" { advance() }
                if current == "}" { advance() }
            }
            return .all
        case "x":
            advance()
            if current == "{" {
                while let c = current, c != "}" { advance() }
                if current == "}" { advance() }
            } else {
                for _ in 0..<2 where current != nil { advance() }
            }
            return .all
        case "u":
            advance()
            for _ in 0..<4 where current != nil { advance() }
            return .all
        case "0"..."9":
            advance()
            return .all
        case "Q":
            advance()
            while pos < scalars.count {
                if scalars[pos] == "\\", pos + 1 < scalars.count, scalars[pos + 1] == "E" {
                    pos += 2; break
                }
                pos += 1
            }
            return .all
        default:
            advance()
            return Self.maskForLiteral(ch)
        }
    }

    private mutating func parseQuantifier() -> Quantifier? {
        guard let ch = current else { return nil }
        let minVal: Int
        let maxVal: Int?
        switch ch {
        case "*":
            advance(); minVal = 0; maxVal = nil
        case "+":
            advance(); minVal = 1; maxVal = nil
        case "?":
            advance(); minVal = 0; maxVal = 1
        case "{":
            let saved = pos
            advance()
            guard let first = parseDigits() else { pos = saved; return nil }
            if current == "}" {
                advance()
                if first > CommentKeywordRuleRecord.maxQuantifierBound { risky = true }
                minVal = first; maxVal = first
            } else if current == "," {
                advance()
                if current == "}" {
                    advance()
                    if first > CommentKeywordRuleRecord.maxQuantifierBound { risky = true }
                    minVal = first; maxVal = nil
                } else if let second = parseDigits(), current == "}" {
                    advance()
                    if first > CommentKeywordRuleRecord.maxQuantifierBound || second > CommentKeywordRuleRecord.maxQuantifierBound {
                        risky = true
                    }
                    minVal = first; maxVal = second
                } else {
                    pos = saved; return nil
                }
            } else {
                pos = saved; return nil
            }
        default:
            return nil
        }

        var isPossessive = false
        if current == "?" {
            advance() // lazy modifier (still backtracks!)
        } else if current == "+" {
            isPossessive = true
            advance()
        }
        return Quantifier(min: minVal, max: maxVal, isPossessive: isPossessive)
    }

    private mutating func parseDigits() -> Int? {
        var value = 0
        var sawDigit = false
        var overflowed = false
        while let ch = current, ch >= "0", ch <= "9" {
            sawDigit = true
            let digit = Int(ch.value - 48)
            if value > CommentKeywordRuleRecord.maxQuantifierBound {
                overflowed = true
            } else {
                value = value * 10 + digit
            }
            advance()
        }
        guard sawDigit else { return nil }
        return overflowed ? CommentKeywordRuleRecord.maxQuantifierBound + 1 : value
    }

    private static func maskForLiteral(_ scalar: UnicodeScalar) -> DomainMask {
        let v = scalar.value
        if v >= 48 && v <= 57 { return .digit }
        if (v >= 65 && v <= 90) || (v >= 97 && v <= 122) || v == 95 { return .asciiAlpha }
        if v == 32 || (v >= 9 && v <= 13) { return .space }
        if v < 128 { return .asciiPunct }
        // Non-ASCII scalars may case-fold into ASCII (e.g. ß -> ss, ſ -> s, ﬀ -> ff), so conservatively include asciiAlpha.
        return [.nonAscii, .asciiAlpha]
    }
}
