import Foundation
import os

// MARK: - Comment Blocking (local, comment-only)
//
// 用户决策（2026-12-23 评论屏蔽重做）：
// - 本地 ID 黑名单：屏蔽某位评论者后，其 user ID 存本地，之后该 ID 的评论整条不显示、不留占位。
// - 基础关键词屏蔽：普通关键词（大小写不敏感包含匹配）+ 正则两种规则，可启停/删除。
// - 这是「评论专用」黑名单，与画师屏蔽（banuserid）相互独立：屏蔽评论者不会连带隐藏其作品，
//   取消评论屏蔽也不会影响画师屏蔽。旧版按单条 comment_id 的屏蔽（banComment 表）继续生效，
//   作为第三个命中条件保留，不删除旧数据。
//
// 正则防灾难性回溯的务实取舍（NSRegularExpression/ICU 无原生超时）：
// 1. 规则长度上限（正则 200 字、普通关键词 100 字），超限不允许保存为启用状态。
// 2. 保存时校验：编译失败、含反向引用、含嵌套量词（如 (a+)+）、量词上界过大（>1000）
//    的正则视为无效规则——管理页标示无效，过滤时跳过，绝不让一条坏规则拖垮评论列表。
// 3. 匹配时截断：正则只匹配评论前 2000 字，普通关键词匹配前 20000 字。代价是超长评论
//    尾部命中的关键词可能漏检；Pixiv 评论本身有长度限制，2000 字已覆盖绝大多数正文，
//    这是「不卡死」优先于「尾部必检」的取舍。
// 4. 编译结果缓存（上限 128 条），避免每条评论重复编译。

/// 一条被屏蔽的评论者记录。`userId` 为 Pixiv user ID 的字符串形式，`name` 为屏蔽时的昵称快照，
/// 仅用于管理页展示（对方改名后不自动更新）。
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
}

/// 评论关键词规则的校验结果。`.valid` 之外都应在管理页标示为无效且过滤时跳过。
public enum CommentKeywordRuleValidation: Equatable, Sendable {
    case valid
    case empty
    case tooLong(limit: Int)
    /// 正则编译失败，附 ICU 报错信息（仅供调试展示，不做本地化承诺）。
    case invalidRegex(message: String)
    /// 命中灾难性回溯启发式（反向引用 / 嵌套量词 / 过大量词上界）。
    case riskyRegex

    public var isValid: Bool { self == .valid }
}

/// 新增/修改规则校验失败时抛出，携带校验结果供 UI 展示具体原因。
public struct CommentKeywordRuleError: Error, Equatable, Sendable {
    public let validation: CommentKeywordRuleValidation
    public init(validation: CommentKeywordRuleValidation) {
        self.validation = validation
    }
}

/// 一条评论关键词屏蔽规则：普通关键词或正则，可启停。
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
        self.id = try c.decodeIfPresent(Int.self, forKey: .id)
        self.pattern = try c.decodeIfPresent(String.self, forKey: .pattern) ?? ""
        self.isRegex = try c.decodeIfPresent(Bool.self, forKey: .isRegex) ?? false
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    /// 普通关键词长度上限（字）。
    public static let maxKeywordLength = 100
    /// 正则长度上限（字）。
    public static let maxRegexLength = 200
    /// 正则匹配时截断的评论长度（字）。
    public static let regexMatchTextLimit = 2000
    /// 普通关键词匹配时截断的评论长度（字）。
    public static let keywordMatchTextLimit = 20000
    /// 正则量词 `{n}` / `{n,m}` 允许的最大上界。
    public static let maxQuantifierBound = 1000

    public var validation: CommentKeywordRuleValidation {
        Self.validate(pattern: pattern, isRegex: isRegex)
    }

    public var isValid: Bool { validation.isValid }

    public static func validate(pattern rawPattern: String, isRegex: Bool) -> CommentKeywordRuleValidation {
        let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return .empty }
        let limit = isRegex ? maxRegexLength : maxKeywordLength
        guard pattern.count <= limit else { return .tooLong(limit: limit) }
        guard isRegex else { return .valid }
        if hasRiskyRegexConstruct(pattern) { return .riskyRegex }
        do {
            _ = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            return .valid
        } catch {
            return .invalidRegex(message: error.localizedDescription)
        }
    }

    /// 灾难性回溯启发式检查。宁可误伤极少数高级写法，也不要让评论列表卡死：
    /// - 反向引用 `\1`…`\9`、`\k<name>`；
    /// - 嵌套量词：组内已有 `*`/`+` 量词、组外又被 `*`/`+`/`{` 量化，如 `(a+)+`、`(\w+\s?)*`；
    /// - 量词上界超过 `maxQuantifierBound`，如 `a{0,100000}`。
    static func hasRiskyRegexConstruct(_ pattern: String) -> Bool {
        let chars = Array(pattern)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                if next.isNumber, next != "0" { return true }
                if next == "k" { return true }
                i += 2
                continue
            }
            if ch == "{", let close = chars[i...].firstIndex(of: "}") {
                let inner = String(chars[(i + 1)..<close])
                let parts = inner.split(separator: ",", omittingEmptySubsequences: false)
                if parts.count <= 2,
                   parts.allSatisfy({ $0.isEmpty || $0.allSatisfy(\.isNumber) }),
                   let upper = parts.last.flatMap({ Int($0) }),
                   upper > maxQuantifierBound {
                    return true
                }
                i = close + 1
                continue
            }
            i += 1
        }
        // 嵌套量词：用一条保守的元正则找「含 * 或 + 的组，紧跟量词」，如 (a+)+、(\w+\s?)*。
        // 200 字上限 + 2000 字匹配截断是这条启发式之外的兜底。
        let range = NSRange(location: 0, length: (pattern as NSString).length)
        if let nested = CommentRegexCache.regex(for: #"\([^()]*[*+][^()]*\)\s*(?:[*+]|\{\d)"#),
           nested.firstMatch(in: pattern, range: range) != nil {
            return true
        }
        // 多层组：((a+))+ 这类内层带量词、双层闭合后又被量化的写法。
        if let nested = CommentRegexCache.regex(for: #"[*+][^()]*\)\)\s*(?:[*+]|\{\d)"#),
           nested.firstMatch(in: pattern, range: range) != nil {
            return true
        }
        return false
    }

    /// 该规则是否命中评论正文。停用或无效规则恒为 false（过滤时跳过）。
    public func matches(commentText: String) -> Bool {
        guard isEnabled, !commentText.isEmpty else { return false }
        let pattern = self.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return false }
        if isRegex {
            // 与 validate 等价的快速路径：长度/风险检查 + 编译缓存（编译失败缓存为 nil 跳过），
            // 避免每条评论都重新编译一遍正则做校验。
            guard pattern.count <= Self.maxRegexLength,
                  !Self.hasRiskyRegexConstruct(pattern),
                  let regex = CommentRegexCache.regex(for: pattern) else {
                return false
            }
            let truncated = commentText.count > Self.regexMatchTextLimit
                ? String(commentText.prefix(Self.regexMatchTextLimit))
                : commentText
            let range = NSRange(location: 0, length: (truncated as NSString).length)
            return regex.firstMatch(in: truncated, range: range) != nil
        }
        guard pattern.count <= Self.maxKeywordLength else { return false }
        let truncated = commentText.count > Self.keywordMatchTextLimit
            ? String(commentText.prefix(Self.keywordMatchTextLimit))
            : commentText
        return truncated.range(of: pattern, options: [.caseInsensitive]) != nil
    }
}

private enum CommentRegexCache {
    private static let cache = OSAllocatedUnfairLock<[String: NSRegularExpression?]>(initialState: [:])
    private static let capacity = 128

    static func regex(for pattern: String) -> NSRegularExpression? {
        cache.withLock { map in
            if let existing = map[pattern] {
                return existing
            }
            let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            if map.count >= capacity {
                map.removeAll(keepingCapacity: true)
            }
            map[pattern] = compiled
            return compiled
        }
    }
}

/// 评论屏蔽的不可变快照：数据源过滤时取一次，整页评论共用，避免逐条加锁。
/// 命中任一条件即整条隐藏：评论者 ID 在黑名单、旧版单条 comment_id 屏蔽、任一启用且有效的关键词/正则规则。
public struct CommentBlockSnapshot: Sendable {
    public let blockedUserIds: Set<String>
    public let legacyBlockedCommentIds: Set<String>
    public let keywordRules: [CommentKeywordRuleRecord]

    public init(
        blockedUserIds: Set<String> = [],
        legacyBlockedCommentIds: Set<String> = [],
        keywordRules: [CommentKeywordRuleRecord] = []
    ) {
        self.blockedUserIds = blockedUserIds
        self.legacyBlockedCommentIds = legacyBlockedCommentIds
        // 快照只保留启用规则；无效规则在 matches 里跳过，管理页仍从 store 读全量标示。
        self.keywordRules = keywordRules.filter(\.isEnabled)
    }

    public var isEmpty: Bool {
        blockedUserIds.isEmpty && legacyBlockedCommentIds.isEmpty && keywordRules.isEmpty
    }

    public func isBlocked(commentId: Int, userId: Int, commentText: String) -> Bool {
        if legacyBlockedCommentIds.contains(String(commentId)) { return true }
        if userId > 0, blockedUserIds.contains(String(userId)) { return true }
        guard !keywordRules.isEmpty, !commentText.isEmpty else { return false }
        return keywordRules.contains { $0.matches(commentText: commentText) }
    }

    public func isBlocked(_ comment: PixivComment) -> Bool {
        isBlocked(commentId: comment.id, userId: comment.user.id, commentText: comment.comment)
    }

    /// 过滤一页评论。父评论被屏蔽时整楼（含其回复入口）随父评论一起消失；
    /// 回复被屏蔽时只消失该回复，不留占位。回复引用父评论的场景在现有数据结构里
    /// 没有引用块（回复是独立行），因此不存在「引用残留」需要额外处理。
    public func filtering(_ comments: [PixivComment]) -> [PixivComment] {
        guard !isEmpty else { return comments }
        return comments.filter { !isBlocked($0) }
    }
}
