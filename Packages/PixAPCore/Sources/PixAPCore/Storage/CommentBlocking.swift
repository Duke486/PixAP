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
// 2. 保存时用一个小型结构解析器校验（尊重转义、字符类、\Q…\E、(?x) 模式与
//    Unicode 大小写折叠，不误伤 `[(a+)+]`、`\(\w+\)+` 这类字面写法），拒绝：
//    - 反向引用 `\1`…`\9`、`\k<name>`、`\g<name>`、条件组；
//    - 被重复量化的组内含任何量词或分支，如 `(a+)+`、`((a)+)+`、`(a{1,})+`、
//      `(a|aa)+`、`(foo|bar)+`（分支组被量化一律拒绝，哪怕分支不重叠——
//      评论屏蔽用不到这种写法，宁可误伤也不让列表卡死；原子组 `(?>…)` 与
//      独占量词 `a++` 是确定性的，除外）；
//    - 「可变长片段链」评分超限：同一序列里字符集重叠的可变长片段
//      （量词、长度可变的组、空组/零宽/可选片段隔开的量词都算同一条链，
//      如 `a+(?:)a+(?:)a+`、`(?x)a + a + a +`、`(a|aa)?` 文本重复多次）
//      按各自长度变化范围的 log2 累计，超过阈值拒绝。两个重叠的无界量词
//      （`.*foo.*bar`、`a+a+`）在阈值内允许，三个起拒绝；组内链分向外
//      传播（`(a+a+)a+` 与 `a+a+a+` 同等对待，第三轮复查发现的绕过）；
//    - 「分支歧义」评分超限：首字符重叠的分支组文本重复多次
//      （如 `(?:a|a)` 重复 17 次以上）同样是指数回溯，一并拒绝；
//      链分与定长歧义分之和超限也拒绝（`a+a+` 后接多个 `(a|a)` 的
//      分割数是乘积关系，第三轮复查实测放行版可卡数秒）；
//    - 多段链分割相乘：被必选不重叠片段隔开的链段各自的分割数相乘，
//      如 `a+a+ba+a+c`、`a{0,255}a{0,255}b` 重复多段（第五轮复查发现，
//      单量词分段如 `\w+\s+\w+` 分割数为 1 不受影响）；
//    - 被可变量词量化的原子组重复次数回溯，如 `(?>a)+(?>a)+(?>a)+`
//      与 `a+a+a+` 同级（原子性只封单次迭代）；
//    - 扫描型片段（原子/独占组、断言）排在可回溯组合之后时内部扫描
//      全额相乘，如 `a+(?>(?>a+a+c))`、`a+a+b(?>(?>a+a+c))`
//      （第六轮复查 ICU 实测 13 秒以上；分隔符结束链段不重置乘积）；
//    - 链分与定长歧义分在同一待定链上相乘，如 `a+` 后接 12 个 `(a|a)`
//      （第六轮复查 ICU 实测 20 秒以上，合计超过 16 拒绝；
//      歧义排在已结束链段之后不按此计，段间仍走多段分割口径）；
//    - 分支成本求和：多个昂贵分支的 combinedScore 超过 16，如两个
//      `(a|a)`×16 分支并列（顶层、断言内、原子组内都算，第七轮复查
//      ICU 实测 4.2 秒以上；此前顶层分支的 combinedScore 被丢弃、
//      断言/原子只按折扣计分，分支份数乘积漏检）；
//    - 高分组合之后的长定长串：链/歧义合计超过 12 后接长字面量串，
//      每次回溯都要整串比对，如 `a+a+` 后接 50 个 `a` 再加 `c`
//      （第七轮复查 ICU 实测 5.2 秒；此前只有单个长定长片段计分，
//      逐字拆开的普通字面量串整段漏检。`.*hello.*` 这类串前只有
//      单个量词的正常写法不受影响）；
//    - 量词上下界超过 1000，如 `a{1001,}`、`a{0,100000}`；
//    - 无界量词（`*`/`+`/`{n,}`）总数超过 6 个。
//    编译失败同样视为无效规则——管理页标示无效，过滤时跳过，绝不让一条坏规则拖垮评论列表。
// 3. 匹配时截断：正则只匹配评论前 512 个 Unicode scalar，普通关键词匹配前
//    20000 个 scalar（按 grapheme cluster 截断会被组合标记撑长，
//    512 个字素簇可达 1024 个 scalar，第七轮复查实测耗时翻倍以上）。
//    Pixiv 评论本身约 140 字上限，512 已留足余量；代价是异常超长评论尾部命中可能漏检，
//    这是「不卡死」优先于「尾部必检」的取舍（第二轮复查由 2000 收紧到 512：
//    2000 字全同字符评论上两个重叠无界量词在 Python/Node 代理实测要秒级）。
// 4. 编译结果与校验结果都缓存；快照构建时一次性过滤停用/无效规则并预编译，
//    逐条匹配不再重复校验/编译。
// 残余风险：阈值内允许的两个重叠无界量词，在 512 字全同字符的对抗评论上
// 代理实测约 0.1–0.25 秒/条（真实评论 ≤140 字时约毫秒级）；ICU 实际速度
// 未在真机验证。若未来出现真实卡顿案例再收紧阈值或截断长度。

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

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 备份容错：id 可能是字符串、name 可能缺失，一条坏记录不应让整段导入失败。
        if let intId = try? c.decodeIfPresent(Int.self, forKey: .id) {
            self.id = intId
        } else if let stringId = try? c.decodeIfPresent(String.self, forKey: .id) {
            self.id = stringId.flatMap { Int($0) }
        } else {
            self.id = nil
        }
        if let stringUserId = try? c.decodeIfPresent(String.self, forKey: .userId) {
            self.userId = stringUserId ?? ""
        } else if let intUserId = try? c.decodeIfPresent(Int.self, forKey: .userId) {
            self.userId = intUserId.map { String($0) } ?? ""
        } else {
            self.userId = ""
        }
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
    }
}

/// 评论关键词规则的校验结果。`.valid` 之外都应在管理页标示为无效且过滤时跳过
/// （`.duplicate` 只出现在保存校验时，不代表已存规则无效）。
public enum CommentKeywordRuleValidation: Equatable, Sendable {
    case valid
    case empty
    case tooLong(limit: Int)
    /// 正则编译失败，附 ICU 报错信息（仅供调试展示，不做本地化承诺）。
    case invalidRegex(message: String)
    /// 命中灾难性回溯结构检查（反向引用 / 量化组内量词或分支 / 可变长片段链 /
    /// 分支歧义 / 过大上界等）。
    case riskyRegex
    /// 与已有规则重复（同类型、同 pattern；普通关键词大小写不敏感），保存时拒绝。
    case duplicate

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
        if let intId = try? c.decodeIfPresent(Int.self, forKey: .id) {
            self.id = intId
        } else if let stringId = try? c.decodeIfPresent(String.self, forKey: .id) {
            self.id = stringId.flatMap { Int($0) }
        } else {
            self.id = nil
        }
        self.pattern = (try? c.decodeIfPresent(String.self, forKey: .pattern)) ?? ""
        // is_regex / is_enabled 在旧备份或手改备份里可能是 0/1 整数。
        self.isRegex = Self.decodeFlexibleBool(c, forKey: .isRegex) ?? false
        self.isEnabled = Self.decodeFlexibleBool(c, forKey: .isEnabled) ?? true
    }

    private static func decodeFlexibleBool(
        _ c: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> Bool? {
        if let bool = try? c.decodeIfPresent(Bool.self, forKey: key) {
            return bool
        }
        if let int = try? c.decodeIfPresent(Int.self, forKey: key) {
            return int.map { $0 != 0 }
        }
        return nil
    }

    /// 普通关键词长度上限（字）。
    public static let maxKeywordLength = 100
    /// 正则长度上限（字）。
    public static let maxRegexLength = 200
    /// 正则匹配时截断的评论长度（Unicode scalar 数）。见文件头注释的取舍说明。
    public static let regexMatchTextLimit = 512
    /// 普通关键词匹配时截断的评论长度（Unicode scalar 数）。
    public static let keywordMatchTextLimit = 20000
    /// 正则量词 `{n}` / `{n,m}` 允许的最大上下界。
    public static let maxQuantifierBound = 1000
    /// 一条正则允许的无界量词（`*`/`+`/`{n,}`）总数上限。
    public static let maxUnboundedQuantifiers = 6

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
        // 校验结果缓存：快照构建、设置页每行渲染都会反复校验同一批规则。
        let cacheKey = pattern
        if let cached = CommentRegexCache.validation(for: cacheKey) {
            return cached
        }
        let result: CommentKeywordRuleValidation
        if hasRiskyRegexConstruct(pattern) {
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
        CommentRegexCache.storeValidation(result, for: cacheKey)
        return result
    }

    /// 灾难性回溯结构检查。见文件头注释的拒绝清单；解析器尊重转义与字符类，
    /// 字面量里的括号/量词不会误报。
    static func hasRiskyRegexConstruct(_ pattern: String) -> Bool {
        var analyzer = RegexRiskAnalyzer(pattern: pattern)
        _ = analyzer.parseAlternation()
        return analyzer.risky
    }

    /// 该规则是否命中评论正文。停用或无效规则恒为 false（过滤时跳过）。
    public func matches(commentText: String) -> Bool {
        guard isEnabled, validation.isValid else { return false }
        let pattern = self.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let compiled = isRegex ? CommentRegexCache.regex(for: pattern) : nil
        return Self.matches(
            commentText: commentText,
            trimmedPattern: pattern,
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
            let truncated = Self.truncatedByScalars(commentText, limit: Self.regexMatchTextLimit)
            let range = NSRange(location: 0, length: (truncated as NSString).length)
            return regex.firstMatch(in: truncated, range: range) != nil
        }
        let truncated = Self.truncatedByScalars(commentText, limit: Self.keywordMatchTextLimit)
        return truncated.range(of: pattern, options: [.caseInsensitive]) != nil
    }

    /// 按 Unicode scalar 截断（不是 grapheme cluster）：组合标记、ZWJ 序列
    /// 能把一个字素簇撑到多个 scalar，按字素截断时 512 簇的对抗评论
    /// 实际匹配长度翻倍、回溯耗时随之放大（第七轮复查 ICU 实测）。
    private static func truncatedByScalars(_ text: String, limit: Int) -> String {
        // UTF-16 长度不超过上限时 scalar 数必然也不超，免去逐个计数。
        guard text.utf16.count > limit else { return text }
        var truncated = ""
        truncated.unicodeScalars.append(contentsOf: text.unicodeScalars.prefix(limit))
        return truncated
    }
}

private enum CommentRegexCache {
    private static let regexCache = OSAllocatedUnfairLock<[String: NSRegularExpression?]>(initialState: [:])
    private static let validationCache = OSAllocatedUnfairLock<[String: CommentKeywordRuleValidation]>(initialState: [:])
    private static let capacity = 128
    private static let validationCapacity = 256

    static func regex(for pattern: String) -> NSRegularExpression? {
        regexCache.withLock { map in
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

    static func validation(for pattern: String) -> CommentKeywordRuleValidation? {
        validationCache.withLock { $0[pattern] }
    }

    static func storeValidation(_ validation: CommentKeywordRuleValidation, for pattern: String) {
        validationCache.withLock { map in
            if map.count >= validationCapacity {
                map.removeAll(keepingCapacity: true)
            }
            map[pattern] = validation
        }
    }
}

/// 预编译规则的持有盒。NSRegularExpression 本身线程安全，但不保证 Sendable
/// 标注；用盒子包一层让快照保持 Sendable，且快照存活期间编译结果不被缓存淘汰。
private final class CompiledCommentRulesBox: @unchecked Sendable {
    struct Entry {
        let pattern: String
        let isRegex: Bool
        let compiledRegex: NSRegularExpression?
    }

    let entries: [Entry]

    init(entries: [Entry]) {
        self.entries = entries
    }
}

/// 评论屏蔽的不可变快照：数据源过滤时取一次，整页评论共用，避免逐条加锁。
/// 命中任一条件即整条隐藏：评论者 ID 在黑名单、旧版单条 comment_id 屏蔽、任一启用且有效的关键词/正则规则。
public struct CommentBlockSnapshot: Sendable {
    public let blockedUserIds: Set<String>
    public let legacyBlockedCommentIds: Set<String>
    /// 只含启用且校验通过的规则（停用/无效规则在构建时剔除，管理页仍从 store 读全量标示）。
    public let keywordRules: [CommentKeywordRuleRecord]
    private let compiledBox: CompiledCommentRulesBox

    public init(
        blockedUserIds: Set<String> = [],
        legacyBlockedCommentIds: Set<String> = [],
        keywordRules: [CommentKeywordRuleRecord] = []
    ) {
        self.blockedUserIds = blockedUserIds
        self.legacyBlockedCommentIds = legacyBlockedCommentIds
        let activeRules = keywordRules.filter { $0.isEnabled && $0.isValid }
        self.keywordRules = activeRules
        self.compiledBox = CompiledCommentRulesBox(entries: activeRules.map { rule in
            let trimmed = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            return CompiledCommentRulesBox.Entry(
                pattern: trimmed,
                isRegex: rule.isRegex,
                compiledRegex: rule.isRegex ? CommentRegexCache.regex(for: trimmed) : nil
            )
        })
    }

    public var isEmpty: Bool {
        blockedUserIds.isEmpty && legacyBlockedCommentIds.isEmpty && keywordRules.isEmpty
    }

    public func isBlocked(commentId: Int, userId: Int, commentText: String) -> Bool {
        if legacyBlockedCommentIds.contains(String(commentId)) { return true }
        if userId > 0, blockedUserIds.contains(String(userId)) { return true }
        guard !compiledBox.entries.isEmpty, !commentText.isEmpty else { return false }
        return compiledBox.entries.contains { entry in
            CommentKeywordRuleRecord.matches(
                commentText: commentText,
                trimmedPattern: entry.pattern,
                isRegex: entry.isRegex,
                compiledRegex: entry.compiledRegex
            )
        }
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

// MARK: - Regex Risk Analyzer
//
// 小型结构解析器，只回答「这条正则有没有指数级/高次多项式回溯结构」，不做完整
// 语法校验（语法合法性由 NSRegularExpression 编译兜底）。解析对畸形输入保持宽容
// 且必然前进，绝不死循环。字符集签名是近似的：拿不准时按「重叠」处理，宁可拒绝。
//
// 评分模型（第二轮复查重写、第三轮复查补组内传播并重校阈值，
// Python/Node 复刻实测校准）：
// - 每个片段有 min/max 匹配长度；长度可变的片段按 log2(变化范围+1) 计分
//   （无界量词按范围 255 计 8 分），组片段的权重取「长度范围分 / 组内链分 /
//   组内歧义分」三者最大——组内已有的分割组合与外层相邻片段是乘积关系，
//   只按组的外在长度范围计分会被 `(a+a+)(a+a+)` 这类写法绕过。同一序列里
//   字符集重叠的可变长片段组成「链」：空组、零宽断言、可选片段、(?x) 空格
//   都不能把链打断，只有字符集不重叠的必选片段能打断。链分 > 16 拒绝
//   （两个无界量词恰好 16 分放行，三个拒绝；`(a|aa)?` 重复 11 次起拒绝）。
// - 首字符重叠的分支组按 log2(分支数) 计「歧义分」；定长歧义在序列内累计
//   > 16 拒绝（`(a|a)` 重复 17 次起拒绝），可变长片段的歧义已含在其权重里
//   不重复计。链分与定长歧义分之和 > 20 也拒绝。零宽断言（lookahead/behind）
//   内部链分超出单个无界量词的部分计入歧义分——断言的分割会在外层失败时
//   被逐个重试，与外层组合是乘积关系；单个 `.*` 型断言（`(?=.*spam)`）不计，
//   多关键词断言组合不受影响。
// - 原子组与独占量词是确定性的，不计分；但其内部结构仍按同样规则检查。
//   例外：它们（及长定长片段、零宽断言的扫描）排在已有分割组合之后时，
//   每次外层回溯都要整段重扫，扫描长度按 log 计入歧义分（第四轮复查
//   fuzz 发现 `(a+a+)a++`、`a+a+(?=.*spam)` 型放行版可卡数秒）。
// - 片段带 combinedScore（链分+定长歧义分）：组作为外层片段时权重取
//   combinedScore 而非链/歧义两者最大——组内两类分割是乘积关系，
//   `((a|a)×8 (a|a)?×8)` 单组放行版第四轮实测 >12 秒（Python 代理）。
//   可选片段（unitMin=0 且 combined<4）权重按 log2(2^flex+2^combined-1)
//   计空分支这条额外路径，如 `(a|a)?` 是 3 条路不是 2 条。
// - 链段分割相乘（第五轮复查）：必选不重叠片段隔开的链段，分隔符固定
//   每段总长，段分割分 = 链分 - 段内最大 flex 权重（`a+` 段 0、`a+a+`
//   段 8、`a{0,15}a{0,15}` 段 4），总分 = 最高段链分 + 其余段分割分。
//   `a+a+ba+a+ca+a+$` 曾放行，ICU 实测 512 字对抗文本 >60 秒。
// - 原子组被可变量词量化时重复次数回溯，按普通可变长片段计分
//   （`(?>a)+` 三连与 `a+a+a+` 同级）；无量词/精确量词/独占量词
//   仍是确定性的。
// - 扫描成本保留（第六轮复查）：确定性片段（原子/独占组）与断言的
//   内部 combinedScore 不清零、并保留进所在序列的 combinedScore，
//   否则分支/可选包裹能把一次校准上限的扫描乘上多份
//   （`(?:(?=(a|a)×16b)|(?=(a|a)×16b))` ICU 实测 4 秒）。
//   排在待定链/歧义/已结束链段分割之后时按内部 combinedScore 全额
//   计入歧义分（旧版只计 flex 权重或因链段结束重置为零，
//   `a+(?>(?>a+a+c))`、`a+a+b(?>(?>a+a+c))` 均曾放行且 ICU
//   实测 13 秒以上）；排在最前时只计超出 16 的部分。
//   零长组（包裹断言的 `(?:(?=…))`）同样全额计 combinedScore，
//   旧版因 unitMax==0 整段跳过。
// - 待定链分与定长歧义分之和超过 16 拒绝（第六轮复查）：
//   `a+` 后接 12 个 `(a|a)` 合计 20 曾放行，ICU 512 字实测
//   20 秒以上；歧义在链段结束之后出现时待定链为空、不触发此条，
//   多段分割仍按段总分 + 歧义 > 20 的口径。
// - 分支 combinedScore 超过 16 直接拒绝（第七轮复查）：分支失败时
//   逐个重试，总成本是各分支之和，combinedScore 的 log2(分支数)
//   已含份数；但顶层分支的 combinedScore 此前被丢弃、断言/原子/
//   独占组内只按折扣（-8/-16）计分，两个 `(a|a)`×16 分支并列
//   在三种位置都曾放行，ICU 实测 4.2–4.6 秒。包裹成定长/可变长
//   组时本就按 combinedScore 全额计分被拒，此条只是补齐其余位置。
//   代价：`.*spam.*|.*ads.*` 这类两个昂贵分支的写法被拒，
//   改写成 `(spam|ads)` 即可。
// - 长定长串计分（第七轮复查）：链/歧义/已结束链段合计超过 12 后，
//   连续定长片段（字面量、字符类、小定长组逐个拆开也算同一串，
//   零宽片段不打断）与前面字母表重叠的前缀长度按
//   log2(长度)-3（歧义为主时 -2）计入歧义分。此前只有单个长定长
//   原子（`a{50}`、`\Q…\E`、定长组）计分，`a+a+` 后接 50 个
//   普通 `a` 曾放行，ICU 实测 5.2 秒。串前合计不超过 12 时不计，
//   `.*hello.*`、`.*foo.*bar` 等正常写法不受影响（实测毫秒级）。
// - 确定性扫描的精确量词重复按 log2(次数) 增加扫描成本
//   （第七轮复查）：原子组内含断言时不消费文本，`{100}` 会把
//   内部扫描实打实跑 100 遍。
// - (?x) 模式按 ICU 实测语义解析（第五轮复查）：忽略 Pattern_White_Space
//   （含 NEL/U+2028/U+2029，不含 NBSP），类内空白/注释、量词花括号内
//   空白、组前缀 token 间空白、懒惰/独占后缀隔空白、\p {L} 均合法。
//   量词花括号内数字可被空白/注释拆开（`a{2 55}` 即 `a{255}`，
//   第六轮复查 ICU 实测，曾整段误读为字面量）。
//   类内 \h/\H/\v/\V 是空白类别、\b 是字面 b；八进制是 \0 后跟
//   1–3 位（\0123='S'）；\s 是 White_Space 属性（含 VT/NEL，纠正
//   第四轮按文档的相反结论）。以上均曾可绕过。
// - 解析按 Unicode scalar 切分（与 ICU 码点语义一致），不用 grapheme
//   cluster：肤色/VS 修饰符会把量词 `+` 吸进字素簇藏起来。字面量中
//   完整折叠会展开的字符（ß→ss、ﬀ→ff 等 104 个）签名按 other 保守
//   处理——ICU 字面量用完整折叠匹配，`ß+s+s+` 与 `s+s+s+` 同级；
//   字符类内是简单折叠，仍精确处理。

private enum RegexSignature: Hashable {
    case any
    case digit
    case word
    case space
    case notDigit
    case notWord
    case notSpace
    case other
    case literal(Character)
    case charClass(Set<Character>, ranges: [ClosedRange<UInt32>], negated: Bool)

    func overlaps(_ other: RegexSignature) -> Bool {
        if self == .any || self == .other || other == .any || other == .other {
            return true
        }
        if case .literal(let a) = self, case .literal(let b) = other {
            return RegexRiskAnalyzer.folded(a) == RegexRiskAnalyzer.folded(b)
        }
        if case .literal(let ch) = self {
            return other.matchesLiteral(ch)
        }
        if case .literal(let ch) = other {
            return matchesLiteral(ch)
        }
        if case .charClass = self, case .charClass = other {
            guard case .charClass(let set, let ranges, let negated) = self,
                  case .charClass(let otherSet, let otherRanges, let otherNegated) = other else {
                return true
            }
            if negated || otherNegated { return true }
            if !set.isDisjoint(with: otherSet) { return true }
            if set.contains(where: { other.matchesLiteral($0) }) { return true }
            if otherSet.contains(where: { matchesLiteral($0) }) { return true }
            for range in ranges {
                for otherRange in otherRanges where range.lowerBound <= otherRange.upperBound
                    && otherRange.lowerBound <= range.upperBound {
                    return true
                }
            }
            // 折叠伙伴可能藏在范围内部（如 [\u0178-\u0180] 含 ſ、与 [p-t] 的 s 折叠重叠），
            // 数值区间不相交不等于字符集不重叠：展开较小的范围逐字核对；
            // 两边都很大时只核对已知的折叠特殊字符是否落在范围内。
            let pairs: [(ranges: [ClosedRange<UInt32>], other: RegexSignature)] = [
                (ranges, other), (otherRanges, self),
            ]
            for pair in pairs {
                for range in pair.ranges {
                    if range.upperBound - range.lowerBound <= 4096 {
                        for value in range.lowerBound...range.upperBound {
                            guard let scalar = Unicode.Scalar(value) else { continue }
                            if pair.other.matchesLiteral(Character(scalar)) {
                                return true
                            }
                        }
                    } else {
                        // 宽范围只展开与「有大小写伙伴的字符区间」的交集：
                        // 折叠伙伴必然在这些区间里（如切罗基 Ꭰ/ꭰ 相距
                        // 0x97D0，藏在两个不相交宽范围里），展开量有界。
                        for interval in RegexRiskAnalyzer.casedIntervals {
                            let low = max(range.lowerBound, interval.0)
                            let high = min(range.upperBound, interval.1)
                            guard low <= high else { continue }
                            for value in low...high {
                                guard let scalar = Unicode.Scalar(value) else { continue }
                                if pair.other.matchesLiteral(Character(scalar)) {
                                    return true
                                }
                            }
                        }
                    }
                }
            }
            return false
        }
        if case .charClass(let set, let ranges, let negated) = self {
            return Self.charClassOverlapsCategory(
                set: set, ranges: ranges, negated: negated, category: other
            )
        }
        if case .charClass(let set, let ranges, let negated) = other {
            return Self.charClassOverlapsCategory(
                set: set, ranges: ranges, negated: negated, category: self
            )
        }
        if self == other { return true }
        let disjointPairs: [Set<RegexSignature>] = [
            [.digit, .space], [.word, .space],
            [.digit, .notDigit], [.digit, .notWord],
            [.word, .notWord], [.space, .notSpace],
        ]
        return !disjointPairs.contains([self, other])
    }

    /// ICU 类别签名对应的字符集，必须精确而非近似：补集签名（\W/\S/\D）
    /// 走子集判定，集合估大估小都会漏判（第四轮复查：whitespacesAndNewlines
    /// 含 VT/NEL 而 ICU \s 不含；\w 的 Alphabetic 含 Nl/圈字/200C/200D）。
    /// \d = Nd；\w = Alphabetic + Mark + Nd + Pc + U+200C/U+200D
    /// （letters = L*+M*，再补 Alphabetic 中非 L/M 的区间）；
    /// \s = White_Space 属性（whitespaces = Zs + tab，再补 LF/VT/FF/CR/NEL/Zl/Zp；
    /// 第五轮复查用 ICU 实测纠正第四轮按文档的定义：VT/NEL 属于 \s）。
    private static let digitSet = CharacterSet.decimalDigits
    private static let wordSet: CharacterSet = {
        var set = CharacterSet.letters
            .union(.decimalDigits)
            .union(CharacterSet(charactersIn: "_\u{203F}\u{2040}\u{2054}\u{FE33}\u{FE34}\u{FE4D}\u{FE4E}\u{FE4F}\u{FF3F}"))
        // Alphabetic 中不属于 L*/M*/Nd/Pc 的部分（Nl、圈字/方字、200C/200D 等）。
        let extra: [(UInt32, UInt32)] = [
            (0x16EE, 0x16F0), (0x200C, 0x200D), (0x2160, 0x2182), (0x2185, 0x2188),
            (0x24B6, 0x24E9), (0x3007, 0x3007), (0x3021, 0x3029), (0x3038, 0x303A),
            (0xA6E6, 0xA6EF), (0x10140, 0x10174), (0x10341, 0x10341), (0x1034A, 0x1034A),
            (0x103D1, 0x103D5), (0x12400, 0x1246E), (0x16FF4, 0x16FF6),
            (0x1F130, 0x1F149), (0x1F150, 0x1F169), (0x1F170, 0x1F189),
        ]
        for (low, high) in extra {
            if let lowScalar = Unicode.Scalar(low), let highScalar = Unicode.Scalar(high) {
                set.insert(charactersIn: lowScalar...highScalar)
            }
        }
        return set
    }()
    private static let spaceSet = CharacterSet.whitespaces
        .union(CharacterSet(charactersIn: "\n\u{0B}\u{0C}\r\u{0085}\u{2028}\u{2029}"))

    private static func charClassOverlapsCategory(
        set: Set<Character>,
        ranges: [ClosedRange<UInt32>],
        negated: Bool,
        category: RegexSignature
    ) -> Bool {
        if negated { return true }
        if set.contains(where: { category.matchesLiteral($0) }) { return true }
        // 范围与类别签名：类别成员可能藏在范围内部（如 [\u0600-\u06FF] 含阿拉伯-印度数字），
        // 只看端点/探针会漏判。用 CharacterSet 做区间交集/子集判定，不受范围宽度影响。
        let categorySet: CharacterSet
        let isComplement: Bool
        switch category {
        case .digit: categorySet = digitSet; isComplement = false
        case .notDigit: categorySet = digitSet; isComplement = true
        case .word: categorySet = wordSet; isComplement = false
        case .notWord: categorySet = wordSet; isComplement = true
        case .space: categorySet = spaceSet; isComplement = false
        case .notSpace: categorySet = spaceSet; isComplement = true
        default: return true
        }
        for range in ranges {
            guard let low = Unicode.Scalar(range.lowerBound),
                  let high = Unicode.Scalar(range.upperBound) else {
                return true
            }
            let rangeSet = CharacterSet(charactersIn: low...high)
            if isComplement {
                // 范围里只要有一个字符不在类别内，就与补集签名重叠。
                if !categorySet.isSuperset(of: rangeSet) { return true }
            } else if rangeSet.intersection(categorySet) != CharacterSet() {
                return true
            }
        }
        return false
    }

    /// 该签名是否可能匹配字面字符 `ch`（大小写不敏感近似，含 Unicode 折叠）。
    func matchesLiteral(_ ch: Character) -> Bool {
        switch self {
        case .any, .other:
            return true
        case .digit:
            return RegexRiskAnalyzer.isDigit(ch)
        case .word:
            return RegexRiskAnalyzer.isWord(ch)
        case .space:
            return RegexRiskAnalyzer.isSpace(ch)
        case .notDigit:
            return !RegexRiskAnalyzer.isDigit(ch)
        case .notWord:
            return !RegexRiskAnalyzer.isWord(ch)
        case .notSpace:
            return !RegexRiskAnalyzer.isSpace(ch)
        case .literal(let other):
            return RegexRiskAnalyzer.folded(ch) == RegexRiskAnalyzer.folded(other)
        case .charClass(let set, let ranges, let negated):
            var contained = set.contains(RegexRiskAnalyzer.folded(ch))
            if !contained {
                // 大小写不敏感下与 ch 等价的字符都可能落在范围内：
                // 本身、折叠形、大小写形，以及折叠特殊伙伴（如 s 的 ſ、β 的 ϐ）。
                var candidates: [Character] = [ch, RegexRiskAnalyzer.folded(ch)]
                let upper = String(ch).uppercased()
                if upper.count == 1, let first = upper.first { candidates.append(first) }
                let lower = String(ch).lowercased()
                if lower.count == 1, let first = lower.first { candidates.append(first) }
                candidates += RegexRiskAnalyzer.foldGroupMembers[RegexRiskAnalyzer.folded(ch)] ?? []
                contained = candidates.contains { candidate in
                    guard let value = candidate.unicodeScalars.first?.value else { return false }
                    return ranges.contains { $0.contains(value) }
                }
            }
            return contained != negated
        }
    }
}

private struct RegexFragmentInfo {
    var minLength = 0
    /// nil 表示无界。
    var maxLength: Int? = 0
    var firstSignatures: Set<RegexSignature> = []
    var alphabetSignatures: Set<RegexSignature> = []
    var hasQuantifier = false
    var hasAlternation = false
    var ambiguousScore = 0.0
    /// 片段内部可变长链的最高分；组作为外层片段时权重至少取此值（见评分模型注释）。
    var chainScore = 0.0
    /// 链分 + 定长歧义分。组内两类分割组合是乘积关系，组作为外层片段时
    /// 权重取此值，不能只取两者最大（第四轮复查发现的绕过）。
    var combinedScore = 0.0
}

private struct RegexAtomInfo {
    var info = RegexFragmentInfo()
    var isGroup = false
    var groupHasQuantifier = false
    var groupHasAlternation = false
    var isAtomicGroup = false
    var zeroWidth = false
    var deterministic = false
}

private struct RegexRiskAnalyzer {
    private let chars: [Character]
    private var index = 0
    private var unboundedQuantifiers = 0
    private var xMode = false
    private(set) var risky = false

    /// 可变长片段链 / 分支歧义的拒绝阈值。见上方评分模型注释。
    private static let maxChainScore = 16.0
    private static let maxCombinedScore = 20.0

    init(pattern: String) {
        // 按 Unicode scalar 切分，与 ICU 码点语义一致：grapheme cluster
        // 会把量词吸进字素簇（如 👍🏽+ 中 + 与肤色修饰符同簇），藏起量词。
        self.chars = pattern.unicodeScalars.map { Character($0) }
    }

    private var peek: Character? {
        index < chars.count ? chars[index] : nil
    }

    private func peekAt(_ offset: Int) -> Character? {
        let position = index + offset
        return position < chars.count ? chars[position] : nil
    }

    // MARK: Character classification (ICU semantics approximation)

    /// 简单折叠等价类中成员数 ≥3 的组（键为折叠形，值为全部成员）。
    /// 两成员组靠 upper/lower 候选即可互相到达；三成员组（如 Ǆ/ǅ/ǆ、
    /// Å/å/Å、s/S/ſ）必须整组列出，否则范围判定会漏（第四轮复查）。
    static let foldGroupMembers: [Character: [Character]] = [
        "\u{6b}": ["\u{4b}", "\u{6b}", "\u{212a}"],
        "\u{73}": ["\u{53}", "\u{73}", "\u{17f}"],
        "\u{3bc}": ["\u{b5}", "\u{39c}", "\u{3bc}"],
        "\u{e5}": ["\u{c5}", "\u{e5}", "\u{212b}"],
        "\u{1c6}": ["\u{1c4}", "\u{1c5}", "\u{1c6}"],
        "\u{1c9}": ["\u{1c7}", "\u{1c8}", "\u{1c9}"],
        "\u{1cc}": ["\u{1ca}", "\u{1cb}", "\u{1cc}"],
        "\u{1f3}": ["\u{1f1}", "\u{1f2}", "\u{1f3}"],
        "\u{3b9}": ["\u{345}", "\u{399}", "\u{3b9}", "\u{1fbe}"],
        "\u{3b2}": ["\u{392}", "\u{3b2}", "\u{3d0}"],
        "\u{3b5}": ["\u{395}", "\u{3b5}", "\u{3f5}"],
        "\u{3b8}": ["\u{398}", "\u{3b8}", "\u{3d1}", "\u{3f4}"],
        "\u{3ba}": ["\u{39a}", "\u{3ba}", "\u{3f0}"],
        "\u{3c0}": ["\u{3a0}", "\u{3c0}", "\u{3d6}"],
        "\u{3c1}": ["\u{3a1}", "\u{3c1}", "\u{3f1}"],
        "\u{3c3}": ["\u{3a3}", "\u{3c2}", "\u{3c3}"],
        "\u{3c6}": ["\u{3a6}", "\u{3c6}", "\u{3d5}"],
        "\u{3c9}": ["\u{3a9}", "\u{3c9}", "\u{2126}"],
        "\u{432}": ["\u{412}", "\u{432}", "\u{1c80}"],
        "\u{434}": ["\u{414}", "\u{434}", "\u{1c81}"],
        "\u{43e}": ["\u{41e}", "\u{43e}", "\u{1c82}"],
        "\u{441}": ["\u{421}", "\u{441}", "\u{1c83}"],
        "\u{442}": ["\u{422}", "\u{442}", "\u{1c84}", "\u{1c85}"],
        "\u{44a}": ["\u{42a}", "\u{44a}", "\u{1c86}"],
        "\u{463}": ["\u{462}", "\u{463}", "\u{1c87}"],
        "\u{a64b}": ["\u{1c88}", "\u{a64a}", "\u{a64b}"],
        "\u{1e61}": ["\u{1e60}", "\u{1e61}", "\u{1e9b}"],
    ]
    static let casedIntervals: [(UInt32, UInt32)] = [
        (0x41, 0x5a), (0x61, 0x7a), (0xb5, 0xb5), (0xc0, 0xd6), (0xd8, 0xf6), (0xf8, 0x12f),
        (0x132, 0x137), (0x139, 0x148), (0x14a, 0x18c), (0x18e, 0x19a), (0x19c, 0x1a9), (0x1ac, 0x1b9),
        (0x1bc, 0x1bd), (0x1bf, 0x1bf), (0x1c4, 0x1ef), (0x1f1, 0x220), (0x222, 0x233), (0x23a, 0x254),
        (0x256, 0x257), (0x259, 0x259), (0x25b, 0x25c), (0x260, 0x261), (0x263, 0x263), (0x265, 0x266),
        (0x268, 0x26c), (0x26f, 0x26f), (0x271, 0x272), (0x275, 0x275), (0x27d, 0x27d), (0x280, 0x280),
        (0x282, 0x283), (0x287, 0x28c), (0x292, 0x292), (0x29d, 0x29e), (0x345, 0x345), (0x370, 0x373),
        (0x376, 0x377), (0x37b, 0x37d), (0x37f, 0x37f), (0x386, 0x386), (0x388, 0x38a), (0x38c, 0x38c),
        (0x38e, 0x38f), (0x391, 0x3a1), (0x3a3, 0x3af), (0x3b1, 0x3d1), (0x3d5, 0x3f5), (0x3f7, 0x3fb),
        (0x3fd, 0x481), (0x48a, 0x52f), (0x531, 0x556), (0x561, 0x586), (0x10a0, 0x10c5), (0x10c7, 0x10c7),
        (0x10cd, 0x10cd), (0x10d0, 0x10fa), (0x10fd, 0x10ff), (0x13a0, 0x13f5), (0x13f8, 0x13fd), (0x1c80, 0x1c88),
        (0x1c90, 0x1cba), (0x1cbd, 0x1cbf), (0x1d79, 0x1d79), (0x1d7d, 0x1d7d), (0x1d8e, 0x1d8e), (0x1e00, 0x1e95),
        (0x1e9b, 0x1e9b), (0x1e9e, 0x1e9e), (0x1ea0, 0x1f15), (0x1f18, 0x1f1d), (0x1f20, 0x1f45), (0x1f48, 0x1f4d),
        (0x1f51, 0x1f51), (0x1f53, 0x1f53), (0x1f55, 0x1f55), (0x1f57, 0x1f57), (0x1f59, 0x1f59), (0x1f5b, 0x1f5b),
        (0x1f5d, 0x1f5d), (0x1f5f, 0x1f7d), (0x1f80, 0x1fb1), (0x1fb3, 0x1fb3), (0x1fb8, 0x1fbc), (0x1fbe, 0x1fbe),
        (0x1fc3, 0x1fc3), (0x1fc8, 0x1fcc), (0x1fd0, 0x1fd1), (0x1fd8, 0x1fdb), (0x1fe0, 0x1fe1), (0x1fe5, 0x1fe5),
        (0x1fe8, 0x1fec), (0x1ff3, 0x1ff3), (0x1ff8, 0x1ffc), (0x2126, 0x2126), (0x212a, 0x212b), (0x2132, 0x2132),
        (0x214e, 0x214e), (0x2160, 0x217f), (0x2183, 0x2184), (0x24b6, 0x24e9), (0x2c00, 0x2c70), (0x2c72, 0x2c73),
        (0x2c75, 0x2c76), (0x2c7e, 0x2ce3), (0x2ceb, 0x2cee), (0x2cf2, 0x2cf3), (0x2d00, 0x2d25), (0x2d27, 0x2d27),
        (0x2d2d, 0x2d2d), (0xa640, 0xa66d), (0xa680, 0xa69b), (0xa722, 0xa72f), (0xa732, 0xa76f), (0xa779, 0xa787),
        (0xa78b, 0xa78d), (0xa790, 0xa794), (0xa796, 0xa7ae), (0xa7b0, 0xa7ca), (0xa7d0, 0xa7d1), (0xa7d6, 0xa7d9),
        (0xa7f5, 0xa7f6), (0xab53, 0xab53), (0xab70, 0xabbf), (0xff21, 0xff3a), (0xff41, 0xff5a), (0x10400, 0x1044f),
        (0x104b0, 0x104d3), (0x104d8, 0x104fb), (0x10570, 0x1057a), (0x1057c, 0x1058a), (0x1058c, 0x10592), (0x10594, 0x10595),
        (0x10597, 0x105a1), (0x105a3, 0x105b1), (0x105b3, 0x105b9), (0x105bb, 0x105bc), (0x10c80, 0x10cb2), (0x10cc0, 0x10cf2),
        (0x118a0, 0x118df), (0x16e40, 0x16e7f), (0x1e900, 0x1e943),
    ]
    private static let fullFoldExpansionIntervals: [(UInt32, UInt32)] = [
        (0xdf, 0xdf), (0x130, 0x130), (0x149, 0x149), (0x1f0, 0x1f0), (0x390, 0x390), (0x3b0, 0x3b0),
        (0x587, 0x587), (0x1e96, 0x1e9a), (0x1e9e, 0x1e9e), (0x1f50, 0x1f50), (0x1f52, 0x1f52), (0x1f54, 0x1f54),
        (0x1f56, 0x1f56), (0x1f80, 0x1faf), (0x1fb2, 0x1fb4), (0x1fb6, 0x1fb7), (0x1fbc, 0x1fbc), (0x1fc2, 0x1fc4),
        (0x1fc6, 0x1fc7), (0x1fcc, 0x1fcc), (0x1fd2, 0x1fd3), (0x1fd6, 0x1fd7), (0x1fe2, 0x1fe4), (0x1fe6, 0x1fe7),
        (0x1ff2, 0x1ff4), (0x1ff6, 0x1ff7), (0x1ffc, 0x1ffc), (0xfb00, 0xfb06), (0xfb13, 0xfb17),
    ]

    /// Unicode 简单大小写折叠近似：lowercased 之外补折叠特殊映射，
    /// 否则 `ſ+s+`、`ϐ+β+β+` 这类写法会被误判为字符集不重叠。
    static func folded(_ ch: Character) -> Character {
        switch ch {
        case "ſ": return "s"
        case "ς": return "σ"
        case "µ": return "μ"
        case "K": return "k"
        case "\u{0345}", "ι": return "ι"
        case "ϐ": return "β"
        case "ϵ": return "ε"
        case "ϑ": return "θ"
        case "ϰ": return "κ"
        case "ϖ": return "π"
        case "ϱ": return "ρ"
        case "ϕ": return "φ"
        case "ᲀ": return "в"
        case "ᲁ": return "д"
        case "ᲂ": return "о"
        case "ᲃ": return "с"
        case "ᲄ", "ᲅ": return "т"
        case "ᲆ": return "ъ"
        case "ᲇ": return "ѣ"
        case "ᲈ": return "ꙋ"
        case "ẛ": return "ṡ"
        default:
            let lowered = String(ch).lowercased()
            guard lowered.count == 1, let result = lowered.first else { return ch }
            switch result {
            case "ſ": return "s"
            case "ς": return "σ"
            case "µ": return "μ"
            default: return result
            }
        }
    }

    private static func generalCategory(_ ch: Character) -> Unicode.GeneralCategory? {
        ch.unicodeScalars.first?.properties.generalCategory
    }

    /// ICU `\d` = `\p{Nd}`（不是所有数字类字符）。
    static func isDigit(_ ch: Character) -> Bool {
        generalCategory(ch) == .decimalNumber
    }

    /// ICU `\w` = `[\p{Alphabetic}\p{Mark}\p{Nd}\p{Pc}\u{200C}\u{200D}]`。
    /// Alphabetic 含 Nl、圈字等非 L* 字符，只按 L*/M* 判定会漏（第四轮复查）。
    static func isWord(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        if scalar.value == 0x200C || scalar.value == 0x200D { return true }
        if scalar.properties.isAlphabetic { return true }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark,
             .decimalNumber, .connectorPunctuation:
            return true
        default:
            return false
        }
    }

    /// ICU `\s` = White_Space 属性（含 VT U+000B 与 NEL U+0085；第五轮复查
    /// 用 ICU 实测纠正第四轮按文档得出的相反结论，`VT+\s+\s+` 曾可绕过）。
    static func isSpace(_ ch: Character) -> Bool {
        if ch == "\t" || ch == "\n" || ch == "\u{0B}" || ch == "\u{0C}"
            || ch == "\r" || ch == "\u{0085}" {
            return true
        }
        switch generalCategory(ch) {
        case .spaceSeparator, .lineSeparator, .paragraphSeparator:
            return true
        default:
            return false
        }
    }

    // MARK: Sequence / alternation parsing

    mutating func parseAlternation() -> RegexFragmentInfo {
        var merged = parseSequence()
        var branchCount = 1
        // 分支首签名/歧义分先快照，merged 会被后续分支污染。
        var branches: [(
            first: Set<RegexSignature>, ambiguous: Double, combined: Double,
            minLength: Int, maxLength: Int?
        )] = [(
            merged.firstSignatures, merged.ambiguousScore, merged.combinedScore,
            merged.minLength, merged.maxLength
        )]
        while !risky, peek == "|" {
            index += 1
            branchCount += 1
            let branch = parseSequence()
            branches.append((
                branch.firstSignatures, branch.ambiguousScore, branch.combinedScore,
                branch.minLength, branch.maxLength
            ))
            merged.hasQuantifier = merged.hasQuantifier || branch.hasQuantifier
            merged.hasAlternation = merged.hasAlternation || branch.hasAlternation
            merged.chainScore = max(merged.chainScore, branch.chainScore)
            merged.firstSignatures.formUnion(branch.firstSignatures)
            merged.alphabetSignatures.formUnion(branch.alphabetSignatures)
            merged.minLength = min(merged.minLength, branch.minLength)
            if let mergedMax = merged.maxLength, let branchMax = branch.maxLength {
                merged.maxLength = max(mergedMax, branchMax)
            } else {
                merged.maxLength = nil
            }
        }
        if branchCount > 1 {
            merged.hasAlternation = true
            merged.ambiguousScore = branches.map { $0.ambiguous }.max() ?? 0
            merged.combinedScore = branches.map { $0.combined }.max() ?? 0
            // 分支歧义只在首字符重叠且长度范围也重叠时计：(a|aa) 两分支
            // 长度不同，路数已含在可变长权重里；(a|a) 同长才是真歧义。
            var branchesOverlap = false
            for i in branches.indices {
                for j in branches.indices where j > i {
                    let lengthOverlap = max(branches[i].minLength, branches[j].minLength)
                        <= min(branches[i].maxLength ?? Int.max, branches[j].maxLength ?? Int.max)
                    if lengthOverlap,
                       Self.signaturesOverlap(branches[i].first, branches[j].first) {
                        branchesOverlap = true
                    }
                }
            }
            if branchesOverlap {
                merged.ambiguousScore += log2(Double(branchCount))
                merged.combinedScore += log2(Double(branchCount))
            }
            // 分支总成本是各分支之和（失败逐个重试），combinedScore
            // 已含 log2(分支数) 的份数。包裹成组时外层按 combinedScore
            // 全额计分、本就会拒；但顶层分支的 combinedScore 被丢弃，
            // 断言/原子/独占组内只按折扣计分，两个 `(a|a)`×16 分支
            // 并列曾在三种位置都放行（第七轮复查 ICU 实测 4.2 秒以上）。
            if merged.combinedScore > Self.maxChainScore {
                risky = true
            }
        }
        return merged
    }

    private static func signaturesOverlap(
        _ lhs: Set<RegexSignature>,
        _ rhs: Set<RegexSignature>
    ) -> Bool {
        lhs.contains { sig in rhs.contains { sig.overlaps($0) } }
    }

    /// (?x) 模式忽略的空白是 Pattern_White_Space（空格、\t、\n、VT、FF、\r、
    /// NEL、U+2028、U+2029），不是所有 Unicode 空格（NBSP、表意空格不忽略）；
    /// # 注释只在行终止符（\n、\r、NEL、U+2028、U+2029）处结束。
    /// 第五轮复查 ICU 实测确认。
    private func skipExtendedModeSpace(from start: Int) -> Int {
        guard xMode else { return start }
        var pos = start
        while pos < chars.count {
            let ch = chars[pos]
            if ch == " " || ch == "\t" || ch == "\n" || ch == "\u{0B}"
                || ch == "\u{0C}" || ch == "\r" || ch == "\u{0085}"
                || ch == "\u{2028}" || ch == "\u{2029}" {
                pos += 1
            } else if ch == "#" {
                while pos < chars.count {
                    let inner = chars[pos]
                    if inner == "\n" || inner == "\r" || inner == "\u{0085}"
                        || inner == "\u{2028}" || inner == "\u{2029}" {
                        break
                    }
                    pos += 1
                }
            } else {
                break
            }
        }
        return pos
    }

    private mutating func skipExtendedModeSpace() {
        index = skipExtendedModeSpace(from: index)
    }

    private mutating func parseSequence() -> RegexFragmentInfo {
        var info = RegexFragmentInfo()
        var collectingFirst = true
        var ambiguousSum = 0.0
        var maxChainScore = 0.0
        // 当前可变长片段链：只有字符集不重叠的必选片段能打断它。
        var pending: [(
            alphabet: Set<RegexSignature>, first: Set<RegexSignature>,
            score: Double, flexWeight: Double
        )] = []
        // 已被必选不重叠片段隔开的链段（链分 + 段内最大 flex 权重）。
        // 分隔符固定每段总长，段的分割数是 chain-maxFlex，多段分割相乘
        // （第五轮复查：`a+a+ba+a+ca+a+$` 曾放行，ICU 实测 >60 秒）。
        var segments: [(chain: Double, maxFlex: Double)] = []
        // 扫描型片段（确定性组/断言）的内部 combinedScore 保留值：
        // 序列 combinedScore 至少取此值，分支/可选包裹时扫描成本
        // 才能被乘上份数（第六轮复查）。
        var maxScanCombined = 0.0
        // 连续定长串（字面量/字符类/小定长组）与前面字母表重叠的
        // 前缀长度及其已计分：高分组合之后每次回溯都要整串比对，
        // 逐字拆开不能绕过单个长定长原子的计分（第七轮复查）。
        var runPrefixLength = 0
        var runCharge = 0.0
        var runPrecedingScore = 0.0
        var runAmbiguousAtStart = 0.0
        var previousAlphabet: Set<RegexSignature> = []

        while true {
            // 已判定 risky 后不必继续解析：校验只回答 risky 与否，
            // 提前退出也避免病态模式在编辑器实时校验里白耗时间。
            if risky { break }
            skipExtendedModeSpace()
            guard let ch = peek, ch != "|", ch != ")" else { break }
            let (atom, inner) = parseAtom()
            if let inner, !atom.isAtomicGroup {
                info.hasQuantifier = info.hasQuantifier || inner.hasQuantifier
                info.hasAlternation = info.hasAlternation || inner.hasAlternation
            }
            skipExtendedModeSpace()
            var possessive = false
            var quantifierIsExact = true
            var quantifierExactCount = 1
            var unitMin = atom.info.minLength
            var unitMax = atom.info.maxLength
            if let quantifier = parseQuantifier() {
                possessive = quantifier.possessive
                quantifierIsExact = quantifier.max != nil && quantifier.min == quantifier.max
                quantifierExactCount = quantifierIsExact ? quantifier.min : 1
                if !possessive, !atom.isAtomicGroup {
                    info.hasQuantifier = true
                }
                let repeatable = quantifier.max == nil || (quantifier.max ?? 0) > 1
                if quantifier.max == nil {
                    unboundedQuantifiers += 1
                    if unboundedQuantifiers > CommentKeywordRuleRecord.maxUnboundedQuantifiers {
                        risky = true
                    }
                }
                if atom.isGroup, repeatable, !atom.isAtomicGroup, !possessive,
                   atom.groupHasQuantifier || atom.groupHasAlternation {
                    risky = true
                }
                unitMin = min(atom.info.minLength * quantifier.min, 100_000)
                if atom.info.maxLength == 0 || quantifier.max == 0 {
                    unitMax = 0
                } else if quantifier.max == nil || atom.info.maxLength == nil {
                    unitMax = nil
                } else {
                    unitMax = min((atom.info.maxLength ?? 0) * (quantifier.max ?? 0), 100_000)
                }
            }

            info.minLength = min(info.minLength + unitMin, 100_000)
            if let currentMax = info.maxLength {
                info.maxLength = unitMax.map { min(currentMax + $0, 100_000) }
            }
            info.alphabetSignatures.formUnion(atom.info.alphabetSignatures)
            if collectingFirst {
                info.firstSignatures.formUnion(atom.info.firstSignatures)
                if unitMin > 0 {
                    collectingFirst = false
                }
            }

            // 原子组单次迭代是确定性的，但可变量词的重复次数会回溯
            // （`(?>a)+(?>a)+(?>a)+` 与 `a+a+a+` 同级，第五轮复查 ICU 实测超时）；
            // 只有无量词/精确量词/独占量词时才按确定性片段处理。
            let deterministic = possessive || (atom.deterministic && quantifierIsExact)
            let flexible = !deterministic
                && unitMax != unitMin
                && (unitMax == nil || (unitMax ?? 0) > 0)
            // 本片段之前的分割组合分：排在其后的扫描型片段（断言、独占/原子
            // 可变长、长定长）每次外层回溯都要整段重扫，成本与之相乘。
            // 已结束链段的分割分也要算：分隔符固定段总长后仍有
            // chain-maxFlex 种分法，每种都会重新进入后面的扫描
            // （第六轮复查：`a+a+b(?>(?>a+a+c))` 曾因链段结束把
            // precedingScore 重置为零而放行，ICU 实测 13 秒）。
            let closedPartition = segments.reduce(0) { $0 + max(0, $1.chain - $1.maxFlex) }
            let precedingScore = pending.reduce(0) { $0 + $1.score } + ambiguousSum + closedPartition
            let innerCombined = inner?.combinedScore ?? 0
            // 精确量词重复确定性扫描：原子组内含断言时不消费文本，
            // {100} 会把内部扫描实打实跑 100 遍，按 log2(次数) 增加
            // 扫描成本（第七轮复查）。
            var scanCombined = innerCombined
            if deterministic, quantifierIsExact, quantifierExactCount > 1, innerCombined > 0 {
                scanCombined = innerCombined + log2(Double(quantifierExactCount))
            }
            if deterministic || atom.zeroWidth {
                maxScanCombined = max(maxScanCombined, scanCombined)
            }
            if deterministic {
                // 扫描成本取内部 combinedScore 与外在长度权重较大者：
                // 只计 flex 权重会漏掉内部歧义/链分（第六轮复查：
                // `a+(?>(a|a)×16b)` 曾只计 2.09 分，ICU 实测超时）。
                // 排在最前时只计超出校准上限 16 的部分，单个原子扫描
                // 本身在校准内放行，份数乘积靠 combinedScore 保留传播。
                let scanCharge = unitMax != unitMin
                    ? Self.flexibleWeight(minLength: unitMin, maxLength: unitMax)
                    : (unitMin > 4 ? log2(Double(unitMin)) - 2 : 0)
                ambiguousSum += precedingScore > 0
                    ? max(scanCharge, scanCombined)
                    : max(0, scanCombined - Self.maxChainScore)
                info.ambiguousScore = ambiguousSum
                if ambiguousSum > Self.maxChainScore {
                    risky = true
                }
            } else {
                // 可变长片段的内部组合分已含在其链权重里（见下方 score），
                // 这里只累计定长片段的 combinedScore，避免重复计分。
                if atom.zeroWidth {
                    // 断言排在分割组合之后时内部扫描全额计入；排在最前时
                    // 只计超出单个无界量词的部分（`(?=.*spam)` 型免费，
                    // 多关键词断言组合不受影响）。
                    ambiguousSum += precedingScore > 0
                        ? atom.info.combinedScore
                        : max(0, atom.info.combinedScore - 8)
                    if precedingScore > 0, let inner, inner.minLength > 4 {
                        ambiguousSum += log2(Double(inner.minLength)) - 2
                    }
                } else if !flexible {
                    // 零长组（包裹断言的 `(?:(?=…))`、量化零长组）也全额计：
                    // 旧版 unitMax==0 时整段跳过，包裹一层即可绕过断言计分
                    // （第六轮复查）。
                    ambiguousSum += atom.info.combinedScore
                    if precedingScore > 0, unitMin > 4 {
                        ambiguousSum += log2(Double(unitMin)) - 2
                    }
                }
                info.ambiguousScore = ambiguousSum
                if ambiguousSum > Self.maxChainScore {
                    risky = true
                }
            }

            // 长定长串计分（第七轮复查）：高分组合（链/歧义/已结束
            // 链段合计超过 12）之后，连续定长片段与前面字母表重叠的
            // 前缀每次回溯都要整串比对。单个长定长原子（a{50}、
            // \Q…\E、定长组）此前已计分，逐字拆开的普通字面量串
            // 曾整段漏检（`a+a+` 后接 50 个 a，ICU 实测 5.2 秒）。
            // 歧义为主时路径数乘比对长度更贵，偏移取 2 而非 3
            // （`(a|a)`×16 后接 5 个 a 实测 2.5 秒）。
            // combinedScore > 0 的定长原子（如歧义组）不是字面比对，
            // 重置串状态，串的 preceding 以它之后的位置为准。
            if flexible || (unitMin > 0 && unitMax == unitMin && atom.info.combinedScore > 0) {
                runPrefixLength = 0
                runCharge = 0
            } else if unitMin > 0, unitMax == unitMin {
                if runPrefixLength == 0 {
                    runPrecedingScore = precedingScore
                    runAmbiguousAtStart = ambiguousSum
                    runCharge = 0
                }
                if previousAlphabet.isEmpty
                    || Self.signaturesOverlap(atom.info.alphabetSignatures, previousAlphabet) {
                    runPrefixLength += unitMin
                    if runPrecedingScore > 12 {
                        let offset = runAmbiguousAtStart > 12 ? 2.0 : 3.0
                        let target = max(0, log2(Double(runPrefixLength)) - offset)
                        if target > runCharge {
                            ambiguousSum += target - runCharge
                            runCharge = target
                            info.ambiguousScore = ambiguousSum
                            if ambiguousSum > Self.maxChainScore {
                                risky = true
                            }
                        }
                    }
                } else {
                    // 与前面字母表不重叠的原子结束重叠前缀，
                    // 以当前位置为新串起点（它自身可能与后续同字重叠）。
                    runPrefixLength = unitMin
                    runCharge = 0
                    runPrecedingScore = precedingScore
                    runAmbiguousAtStart = ambiguousSum
                }
            }
            previousAlphabet.formUnion(atom.info.alphabetSignatures)

            if flexible {
                // 权重取 combinedScore（链+歧义乘积），不是两者最大。
                // 可选片段另有「空」这条路：combined 较小时按路数相加计
                // （(a|a)? 是 3 条路）；combined 大时空路可忽略，避免
                // (a+a+) 这类校准点被 16.006 误杀。
                let flexWeight = Self.flexibleWeight(minLength: unitMin, maxLength: unitMax)
                let unitScore: Double
                if unitMin == 0, atom.info.combinedScore < 4 {
                    unitScore = log2(pow(2.0, flexWeight) + pow(2.0, atom.info.combinedScore) - 1)
                } else {
                    unitScore = max(flexWeight, atom.info.combinedScore)
                }
                let unit = (
                    alphabet: atom.info.alphabetSignatures,
                    first: atom.info.firstSignatures,
                    score: unitScore,
                    flexWeight: flexWeight
                )
                if pending.isEmpty {
                    pending = [unit]
                } else if pending.contains(where: { existing in
                    Self.signaturesOverlap(existing.alphabet, unit.first)
                        || Self.signaturesOverlap(unit.alphabet, existing.first)
                }) {
                    pending.append(unit)
                } else if unitMin > 0 {
                    // 字符集不重叠的必选可变长片段：边界由字符类别决定，
                    // 当前链段结束、新段开始（段间分割相乘，见 segments 注释）。
                    segments.append((
                        chain: pending.reduce(0) { $0 + $1.score },
                        maxFlex: pending.map { $0.flexWeight }.max() ?? 0
                    ))
                    pending = [unit]
                } else {
                    // 不重叠但可选：不能打断链（它可以匹配空）。
                    pending.append(unit)
                }
                maxChainScore = max(maxChainScore, pending.reduce(0) { $0 + $1.score })
                if maxChainScore > Self.maxChainScore {
                    risky = true
                }
            } else if unitMin > 0, !pending.isEmpty {
                // 必选定长/确定性片段：字符集与链不重叠时结束当前链段。
                if pending.allSatisfy({ !Self.signaturesOverlap($0.alphabet, atom.info.alphabetSignatures) }) {
                    segments.append((
                        chain: pending.reduce(0) { $0 + $1.score },
                        maxFlex: pending.map { $0.flexWeight }.max() ?? 0
                    ))
                    pending = []
                }
            }
            // 零宽 / 可选定长片段：链保留。

            if Self.segmentTotal(segments: segments, pending: pending) + ambiguousSum
                > Self.maxCombinedScore {
                risky = true
            }
            // 待定链与定长歧义在同一位置相乘（`a+` 后接多个 `(a|a)`）：
            // 合计超过 16 时 ICU 实测已远超校准（第六轮复查，合计 20
            // 时 512 字 20 秒以上）。歧义排在已结束链段之后时 pending
            // 为空、不触发，多段口径仍由上一条 segmentTotal 把关。
            if pending.reduce(0, { $0 + $1.score }) + ambiguousSum > Self.maxChainScore {
                risky = true
            }
        }
        info.chainScore = maxChainScore
        info.combinedScore = max(
            Self.segmentTotal(segments: segments, pending: pending) + ambiguousSum,
            maxScanCombined
        )
        return info
    }

    /// 多段链的总分：最高段链分 + 其余每段的分割分（chain-maxFlex）。
    /// 单个 `a+` 段分割分为 0（总长被分隔符固定后只有一种分法），
    /// `a+a+` 段为 8，`a{0,15}a{0,15}` 段为 4；`\w+\s+\w+` 这类
    /// 单量词分段不受影响，`a+a+ba+a+c` 为 16+8=24 拒绝。
    private static func segmentTotal(
        segments: [(chain: Double, maxFlex: Double)],
        pending: [(
            alphabet: Set<RegexSignature>, first: Set<RegexSignature>,
            score: Double, flexWeight: Double
        )]
    ) -> Double {
        var all = segments
        if !pending.isEmpty {
            all.append((
                chain: pending.reduce(0) { $0 + $1.score },
                maxFlex: pending.map { $0.flexWeight }.max() ?? 0
            ))
        }
        guard let maxChain = all.map({ $0.chain }).max() else { return 0 }
        var total = maxChain
        var skippedMax = false
        for segment in all {
            if !skippedMax, segment.chain == maxChain {
                skippedMax = true
                continue
            }
            total += max(0, segment.chain - segment.maxFlex)
        }
        return total
    }

    private static func flexibleWeight(minLength: Int, maxLength: Int?) -> Double {
        let range: Int
        if let maxLength {
            // min > max 的畸形量词（如 a{5,2}）编译期会被 ICU 拒绝，
            // 这里钳到 0 防 log2 负数产生 NaN 污染评分。
            range = max(0, min(maxLength - minLength, 1000))
        } else {
            range = 255
        }
        return log2(Double(range + 1))
    }

    /// 返回 (min, max, possessive)，max 为 nil 表示无界；不是合法量词时返回 nil 且不消费输入。
    private mutating func parseQuantifier() -> (min: Int, max: Int?, possessive: Bool)? {
        guard let ch = peek else { return nil }
        let result: (min: Int, max: Int?)
        switch ch {
        case "*":
            index += 1
            result = (0, nil)
        case "+":
            index += 1
            result = (1, nil)
        case "?":
            index += 1
            result = (0, 1)
        case "{":
            // (?x) 模式下花括号内空白/注释也被忽略（`a{0, 255}` 合法，
            // 第五轮复查 ICU 实测），解析时一并跳过；失败时不消费输入。
            var cursor = skipExtendedModeSpace(from: index + 1)
            var minText = ""
            // (?x) 模式下数字本身也可被空白/注释拆开（`a{2 55}` 即
            // `a{255}`，第六轮复查 ICU 实测），逐位跳过。
            while cursor < chars.count, chars[cursor].isASCII, chars[cursor].isNumber {
                minText.append(chars[cursor])
                cursor = skipExtendedModeSpace(from: cursor + 1)
            }
            cursor = skipExtendedModeSpace(from: cursor)
            guard !minText.isEmpty, cursor < chars.count else { return nil }
            var max: Int?
            if chars[cursor] == "}" {
                max = Int(minText) ?? Int.max
                cursor += 1
            } else if chars[cursor] == "," {
                cursor = skipExtendedModeSpace(from: cursor + 1)
                var maxText = ""
                while cursor < chars.count, chars[cursor].isASCII, chars[cursor].isNumber {
                    maxText.append(chars[cursor])
                    cursor = skipExtendedModeSpace(from: cursor + 1)
                }
                cursor = skipExtendedModeSpace(from: cursor)
                guard cursor < chars.count, chars[cursor] == "}" else { return nil }
                cursor += 1
                if maxText.isEmpty {
                    max = nil
                } else {
                    // 数字溢出 Int 时 Int() 返回 nil，必然超过上界。
                    max = Int(maxText) ?? Int.max
                }
            } else {
                return nil
            }
            let min = Int(minText) ?? Int.max
            if min > CommentKeywordRuleRecord.maxQuantifierBound
                || (max ?? 0) > CommentKeywordRuleRecord.maxQuantifierBound {
                risky = true
            }
            index = cursor
            // 钳制上下界：(aa){99999999999999999999} 这类输入的界会溢出 Int，
            // 不钳制的话后面 minLength * quantifier.min 直接 trap 崩溃
            // （编辑器实时校验就会触发，第三轮复查发现）。
            result = (Swift.min(min, 100_000), max.map { Swift.min($0, 100_000) })
        default:
            return nil
        }
        var possessive = false
        // (?x) 模式下懒惰/独占后缀可与量词隔空白（`a+ ?` / `a+ +`）。
        skipExtendedModeSpace()
        if peek == "?" {
            index += 1
        } else if peek == "+" {
            index += 1
            possessive = true
        }
        return (result.min, result.max, possessive)
    }

    // MARK: Atoms

    /// 字面字符原子。完整折叠会展开的字符（ß→ss、ﬀ→ff 等）按 other
    /// 保守处理：ICU 字面量用完整折叠匹配，`ß+` 能匹配 s 串。
    private func literalAtom(_ ch: Character) -> RegexAtomInfo {
        if let value = ch.unicodeScalars.first?.value,
           Self.fullFoldExpansionIntervals.contains(where: { $0.0 <= value && value <= $0.1 }) {
            return singleAtom(.other)
        }
        return singleAtom(.literal(ch))
    }

    private func singleAtom(_ signature: RegexSignature) -> RegexAtomInfo {
        var atom = RegexAtomInfo()
        atom.info.minLength = 1
        atom.info.maxLength = 1
        atom.info.firstSignatures = [signature]
        atom.info.alphabetSignatures = [signature]
        return atom
    }

    private func zeroWidthAtom() -> RegexAtomInfo {
        var atom = RegexAtomInfo()
        atom.zeroWidth = true
        atom.info.minLength = 0
        atom.info.maxLength = 0
        return atom
    }

    private mutating func parseAtom() -> (atom: RegexAtomInfo, inner: RegexFragmentInfo?) {
        let ch = chars[index]
        index += 1
        switch ch {
        case "(":
            return parseGroup()
        case "[":
            return (singleAtom(parseCharacterClass()), nil)
        case "\\":
            return (parseEscape(), nil)
        case ".":
            return (singleAtom(.any), nil)
        case "^", "$":
            return (zeroWidthAtom(), nil)
        default:
            return (literalAtom(ch), nil)
        }
    }

    private mutating func parseGroup() -> (atom: RegexAtomInfo, inner: RegexFragmentInfo?) {
        var atom = RegexAtomInfo()
        atom.isGroup = true
        let savedXMode = xMode
        var scopedXMode: Bool?
        // (?x) 模式下组前缀各 token 之间也可有空白/注释
        // （`(?x)( ?:a+)`、`(?x)(?< name >a+)`、`(?x)(? - i : a+)` 均合法，
        // 第五轮复查 ICU 实测）；非 x 模式下 skip 为空操作，行为不变。
        skipExtendedModeSpace()
        if peek == "?" {
            let pos = skipExtendedModeSpace(from: index + 1)
            let ch: Character = pos < chars.count ? chars[pos] : "\0"
            switch ch {
            case ">":
                atom.isAtomicGroup = true
                atom.deterministic = true
                index = skipExtendedModeSpace(from: pos + 1)
            case ":":
                index = skipExtendedModeSpace(from: pos + 1)
            case "=", "!":
                atom.zeroWidth = true
                index = skipExtendedModeSpace(from: pos + 1)
            case "<":
                let nameStart = skipExtendedModeSpace(from: pos + 1)
                let next: Character? = nameStart < chars.count ? chars[nameStart] : nil
                if next == "=" || next == "!" {
                    atom.zeroWidth = true
                    index = skipExtendedModeSpace(from: nameStart + 1)
                } else if let end = scanNamedGroup(from: nameStart, terminator: ">") {
                    index = skipExtendedModeSpace(from: end)
                } else {
                    index += 1
                }
            case "#":
                // 注释组 (?#...)：整段跳过。
                index = pos + 1
                while let inner = peek, inner != ")" { index += 1 }
                if peek == ")" { index += 1 }
                return (zeroWidthAtom(), nil)
            case "(":
                // 条件组必然依赖捕获状态，按反向引用同等拒绝。
                risky = true
                index = pos
            case "P":
                let nextPos = skipExtendedModeSpace(from: pos + 1)
                let next: Character? = nextPos < chars.count ? chars[nextPos] : nil
                if next == "=" {
                    risky = true
                    index = skipExtendedModeSpace(from: nextPos + 1)
                } else if next == "<",
                          let end = scanNamedGroup(
                              from: skipExtendedModeSpace(from: nextPos + 1),
                              terminator: ">"
                          ) {
                    index = skipExtendedModeSpace(from: end)
                } else {
                    index += 1
                }
            case "'":
                if let end = scanNamedGroup(
                    from: skipExtendedModeSpace(from: pos + 1),
                    terminator: "'"
                ) {
                    index = skipExtendedModeSpace(from: end)
                } else {
                    index += 1
                }
            default:
                if let flag = scanFlagGroup(from: pos) {
                    index = skipExtendedModeSpace(from: flag.end)
                    if flag.isStandalone {
                        // (?x) / (?-x) 等独立标志组：影响本组剩余部分。
                        if let xSetting = flag.xSetting {
                            xMode = xSetting
                        }
                        return (zeroWidthAtom(), nil)
                    }
                    scopedXMode = flag.xSetting
                } else {
                    index += 1
                }
            }
        }
        if let scopedXMode {
            xMode = scopedXMode
        }
        let inner = parseAlternation()
        xMode = savedXMode
        if peek == ")" { index += 1 }
        atom.groupHasQuantifier = inner.hasQuantifier
        atom.groupHasAlternation = inner.hasAlternation
        if atom.zeroWidth {
            atom.info.minLength = 0
            atom.info.maxLength = 0
            atom.info.firstSignatures = inner.firstSignatures
            atom.info.alphabetSignatures = inner.alphabetSignatures
            atom.info.ambiguousScore = inner.ambiguousScore
            atom.info.chainScore = inner.chainScore
            atom.info.combinedScore = inner.combinedScore
        } else {
            // 原子组内部 combinedScore 保留不清零（第六轮复查）：原子性
            // 只封回溯、不封扫描成本，分支/可选/量化包裹时内部扫描
            // 会被乘上份数，靠 combinedScore 向外传播才能计分。
            // 单个原子组排在最前仍由确定性计分的校准上限放行。
            atom.info = inner
        }
        return (atom, inner)
    }

    /// 扫描命名组的名字部分（from 指向名字首字符），返回终止符之后下标；
    /// 不是合法名字返回 nil。(?x) 模式下名字周围空白已由调用方跳过，
    /// 名字内部空白也跳过（ICU 若拒绝则整条规则无效，保守无害）。
    private func scanNamedGroup(from start: Int, terminator: Character) -> Int? {
        guard start < chars.count,
              chars[start].isLetter || chars[start] == "_" else {
            return nil
        }
        var cursor = start
        while cursor < chars.count {
            cursor = skipExtendedModeSpace(from: cursor)
            guard cursor < chars.count else { return nil }
            let ch = chars[cursor]
            if ch == terminator { return cursor + 1 }
            guard ch.isLetter || ch.isNumber || ch == "_" else { return nil }
            cursor += 1
        }
        return nil
    }

    /// `(?i)` / `(?x:...)` / `(?-x)` 等标志组。xSetting 表示该组对 x 模式的设置。
    private func scanFlagGroup(
        from start: Int
    ) -> (end: Int, isStandalone: Bool, xSetting: Bool?)? {
        var cursor = start
        var seenDash = false
        var seenAny = false
        var xSetting: Bool?
        while cursor < chars.count {
            cursor = skipExtendedModeSpace(from: cursor)
            guard cursor < chars.count else { return nil }
            let ch = chars[cursor]
            guard ch.isLetter || ch == "-" else { break }
            seenAny = true
            if ch == "-" {
                seenDash = true
            } else if ch == "x" {
                xSetting = !seenDash
            }
            cursor += 1
        }
        guard seenAny, cursor < chars.count else { return nil }
        if chars[cursor] == ")" {
            return (cursor + 1, true, xSetting)
        }
        if chars[cursor] == ":" {
            return (cursor + 1, false, xSetting)
        }
        return nil
    }

    // MARK: Escapes

    private mutating func skipBraced() {
        while let ch = peek, ch != "}" { index += 1 }
        if peek == "}" { index += 1 }
    }

    /// 消费 `{...}` 并返回花括号内文本（peek 必须是 `{`）。
    private mutating func readBraced() -> String {
        index += 1
        var body = ""
        while let ch = peek, ch != "}" {
            body.append(ch)
            index += 1
        }
        if peek == "}" { index += 1 }
        return body
    }

    private func character(fromCode code: UInt32) -> Character? {
        guard let scalar = Unicode.Scalar(code) else { return nil }
        return Character(scalar)
    }

    /// 简单转义解码为字面字符：`\a \e \f \n \r \t`、`\xHH`、`\x{...}`、
    /// `\uHHHH`、`\u{...}`、`\U........`、`\cX`、八进制 `\0`…。
    /// 不是简单转义或解码失败返回 nil（调用方按 .other 保守处理）。
    private mutating func decodeEscapeCharacter(_ escaped: Character) -> Character? {
        switch escaped {
        case "a": return "\u{07}"
        case "e": return "\u{1B}"
        case "f": return "\u{0C}"
        case "n": return "\n"
        case "r": return "\r"
        case "t": return "\t"
        case "x":
            if peek == "{" {
                let body = readBraced()
                guard let code = UInt32(body, radix: 16) else { return nil }
                return character(fromCode: code)
            }
            // ICU \xhh 恰好两位。畸形时不消费输入：调用方按 other 计，
            // 后面的 {n,m} 还能被当量词解析（\u{2,} 型不漏检）。
            guard let first = peek, first.isHexDigit,
                  let second = peekAt(1), second.isHexDigit,
                  let code = UInt32(String([first, second]), radix: 16) else { return nil }
            index += 2
            return character(fromCode: code)
        case "u":
            // ICU \uhhhh 恰好四位，不支持 \u{...}。畸形时不消费，理由同上。
            var body = ""
            for offset in 0..<4 {
                guard let ch = peekAt(offset), ch.isHexDigit else { return nil }
                body.append(ch)
            }
            guard let code = UInt32(body, radix: 16) else { return nil }
            index += 4
            return character(fromCode: code)
        case "U":
            var body = ""
            for offset in 0..<8 {
                guard let ch = peekAt(offset), ch.isHexDigit else { return nil }
                body.append(ch)
            }
            guard let code = UInt32(body, radix: 16) else { return nil }
            index += 8
            return character(fromCode: code)
        case "c":
            guard let next = peek else { return nil }
            index += 1
            guard let value = next.unicodeScalars.first?.value, value < 128 else { return nil }
            let upper = String(next).uppercased()
            guard let upperValue = upper.unicodeScalars.first?.value else { return nil }
            return character(fromCode: upperValue ^ 64)
        case "0":
            // ICU \0ooo：前导 0 后跟 1–3 位八进制数字，最大 0377
            // （\0123 是 'S' 不是换行+'3'，第五轮复查 ICU 实测）。
            var digits = ""
            while let ch = peek, digits.count < 3, ("0"..."7").contains(ch) {
                digits.append(ch)
                index += 1
            }
            let value = digits.isEmpty ? 0 : (UInt32(digits, radix: 8) ?? 0)
            guard value <= 0xFF else { return nil }
            return character(fromCode: value)
        default:
            return nil
        }
    }

    private mutating func parseEscape() -> RegexAtomInfo {
        guard let escaped = peek else {
            return singleAtom(.literal("\\"))
        }
        index += 1
        switch escaped {
        case "1", "2", "3", "4", "5", "6", "7", "8", "9":
            risky = true
            return singleAtom(.other)
        case "k":
            risky = true
            skipExtendedModeSpace()
            if peek == "<" {
                while let ch = peek, ch != ">" { index += 1 }
                if peek == ">" { index += 1 }
            } else if peek == "'" {
                index += 1
                while let ch = peek, ch != "'" { index += 1 }
                if peek == "'" { index += 1 }
            }
            return singleAtom(.other)
        case "g":
            if let next = peek, next == "<" || next == "{" || next == "'" {
                risky = true
                return singleAtom(.other)
            }
            return singleAtom(.literal("g"))
        case "d":
            return singleAtom(.digit)
        case "w":
            return singleAtom(.word)
        case "s":
            return singleAtom(.space)
        case "D":
            return singleAtom(.notDigit)
        case "W":
            return singleAtom(.notWord)
        case "S":
            return singleAtom(.notSpace)
        case "b", "B":
            // \b{g} 等 Unicode 边界类型：整段消费，否则 {g} 会被误解析成字面量打断链。
            skipExtendedModeSpace()
            if peek == "{" { skipBraced() }
            return zeroWidthAtom()
        case "A", "z", "G", "Z":
            return zeroWidthAtom()
        case "p", "P":
            // (?x) 模式下 \p {L} 合法（第五轮复查 ICU 实测）。
            skipExtendedModeSpace()
            if peek == "{" {
                skipBraced()
            } else if peek != nil {
                index += 1
            }
            return singleAtom(.other)
        case "h", "H", "v", "V":
            // 水平/垂直空白类，签名拿不准按 other 保守处理。
            return singleAtom(.other)
        case "R":
            var atom = singleAtom(.other)
            atom.info.maxLength = 2
            return atom
        case "X":
            var atom = singleAtom(.other)
            atom.info.maxLength = 8
            return atom
        case "N":
            // \N{UNICODE NAME}。无花括号的 \N 在 ICU 编译失败，
            // 按字面字符处理保守无害（规则会被判无效）。
            let savedIndex = index
            skipExtendedModeSpace()
            if peek == "{" {
                skipBraced()
                return singleAtom(.other)
            }
            index = savedIndex
            return literalAtom("N")
        case "Q":
            // \Q…\E 字面引用：整段是字面量，量词只作用于整段之后的位置。
            var literalChars: [Character] = []
            while index < chars.count {
                if chars[index] == "\\", peekAt(1) == "E" {
                    index += 2
                    break
                }
                literalChars.append(chars[index])
                index += 1
            }
            var atom = RegexAtomInfo()
            atom.info.minLength = literalChars.count
            atom.info.maxLength = literalChars.count
            if let first = literalChars.first {
                // \Q 段含完整折叠展开字符时整段按 other（字面量完整折叠）。
                let hasExpansion = literalChars.contains { ch in
                    guard let value = ch.unicodeScalars.first?.value else { return false }
                    return Self.fullFoldExpansionIntervals.contains { $0.0 <= value && value <= $0.1 }
                }
                if hasExpansion {
                    atom.info.firstSignatures = [.other]
                    atom.info.alphabetSignatures = [.other]
                } else {
                    atom.info.firstSignatures = [.literal(first)]
                    atom.info.alphabetSignatures = Set(literalChars.map { RegexSignature.literal($0) })
                }
            }
            return atom
        case "E":
            // \Q…\E 内的 \E 已在 Q 分支整段消费；游离 \E 在 ICU 多半报错，
            // 若按字面 E 处理则 `\E+\E+\E+` 是三量词链——保守按字面计。
            return singleAtom(.literal("E"))
        default:
            if let decoded = decodeEscapeCharacter(escaped) {
                return literalAtom(decoded)
            }
            if escaped == "x" || escaped == "u" || escaped == "U" || escaped == "c" {
                return singleAtom(.other)
            }
            return literalAtom(escaped)
        }
    }

    // MARK: Character class

    /// 消费嵌套字符类 `[...]`（peek 是 `[`），含 POSIX 类 `[[:alpha:]]`。
    /// (?x) 模式下类内空白/注释同样忽略，注释里的 `]` 不结束字符类。
    private mutating func consumeNestedCharacterClass() {
        var depth = 0
        while true {
            skipExtendedModeSpace()
            guard let ch = peek else { break }
            index += 1
            if ch == "\\" {
                if peek == "Q" {
                    index += 1
                    while index < chars.count {
                        if chars[index] == "\\", peekAt(1) == "E" {
                            index += 2
                            break
                        }
                        index += 1
                    }
                } else if peek != nil {
                    index += 1
                }
            } else if ch == "[" {
                depth += 1
            } else if ch == "]" {
                depth -= 1
                if depth == 0 { break }
            }
        }
    }

    /// 读取字符类范围的右端点单个字符；端点是类别转义等非单字符时返回 nil。
    private mutating func readClassCharacter() -> Character? {
        skipExtendedModeSpace()
        guard let ch = peek else { return nil }
        index += 1
        if ch == "\\" {
            guard let escaped = peek else { return "\\" }
            index += 1
            // ICU 字符类内 \b 是字面 b（不是退格，第五轮复查 ICU 实测）；
            // \h/\H/\v/\V 是空白类别，端点拿不准按 other。
            if escaped == "b" { return "b" }
            if ("1"..."9").contains(escaped) { return nil }
            if escaped == "h" || escaped == "H" || escaped == "v" || escaped == "V" {
                return nil
            }
            if escaped == "p" || escaped == "P" {
                skipExtendedModeSpace()
                if peek == "{" {
                    skipBraced()
                } else if peek != nil {
                    index += 1
                }
                return nil
            }
            if escaped == "Q" {
                while index < chars.count {
                    if chars[index] == "\\", peekAt(1) == "E" {
                        index += 2
                        break
                    }
                    index += 1
                }
                return nil
            }
            if escaped == "N" {
                let savedIndex = index
                skipExtendedModeSpace()
                if peek == "{" {
                    skipBraced()
                    return nil
                }
                index = savedIndex
            }
            if let decoded = decodeEscapeCharacter(escaped) {
                return decoded
            }
            if "dwsDWS".contains(escaped) {
                return nil
            }
            return escaped
        }
        return ch
    }

    /// 若当前字符类是集合表达式（嵌套集/交集/减法/POSIX 属性），返回其
    /// 结束位置（类外第一个下标）；普通字符类返回 nil。index 在 `[` 之后。
    /// (?x) 模式下类内空白/注释忽略（`[ : digit : ]`、`[a - z]`、
    /// 注释藏 `]` 均按 ICU 实测语义扫描，第五轮复查）。
    private func scanSetExpressionEnd() -> Int? {
        let start = index
        var isPOSIXProperty = false
        let posixStart = skipExtendedModeSpace(from: start)
        if posixStart < chars.count, chars[posixStart] == ":" {
            var cursor = posixStart + 1
            while cursor < chars.count {
                cursor = skipExtendedModeSpace(from: cursor)
                guard cursor < chars.count else { break }
                if chars[cursor] == ":" {
                    let afterColon = skipExtendedModeSpace(from: cursor + 1)
                    if afterColon < chars.count, chars[afterColon] == "]" {
                        isPOSIXProperty = true
                    }
                    break
                }
                if chars[cursor] == "]" { break }
                cursor += 1
            }
        }
        var depth = 1
        var isFirst = true
        var isSetOperation = false
        var cursor = start
        while cursor < chars.count {
            cursor = skipExtendedModeSpace(from: cursor)
            guard cursor < chars.count else { break }
            let ch = chars[cursor]
            if ch == "\\" {
                if cursor + 1 < chars.count, chars[cursor + 1] == "Q" {
                    cursor += 2
                    while cursor < chars.count {
                        if chars[cursor] == "\\", cursor + 1 < chars.count,
                           chars[cursor + 1] == "E" {
                            cursor += 2
                            break
                        }
                        cursor += 1
                    }
                } else {
                    cursor += 2
                }
                isFirst = false
                continue
            }
            if ch == "^", isFirst, depth == 1 {
                cursor += 1
                continue
            }
            if ch == "[" {
                depth += 1
                if depth > 1 { isSetOperation = true }
                isFirst = true
                cursor += 1
                continue
            }
            if ch == "]", !isFirst {
                depth -= 1
                cursor += 1
                if depth == 0 {
                    return (isSetOperation || isPOSIXProperty) ? cursor : nil
                }
                isFirst = false
                continue
            }
            if depth == 1, ch == "&" || ch == "-" {
                let next = skipExtendedModeSpace(from: cursor + 1)
                if next < chars.count, chars[next] == ch {
                    isSetOperation = true
                }
            }
            isFirst = false
            cursor += 1
        }
        return (isSetOperation || isPOSIXProperty) ? chars.count : nil
    }

    private mutating func parseCharacterClass() -> RegexSignature {
        // 先扫描整个集合表达式：嵌套集 [[a][b]]、交集 &&、减法 --、
        // POSIX 属性 [:digit:] 的消费边界与普通字符类不同，逐字解析会
        // 把尾随 ] 误当字面量打断链（第四轮复查 [[a-z]--[b]]+a+a+）。
        // 命中任一就整段消费、签名 other 保守处理。
        if let setExpressionEnd = scanSetExpressionEnd() {
            index = setExpressionEnd
            return .other
        }
        // (?x) 模式下类内空白/注释忽略，否定 ^ 可与 [ 隔空白。
        skipExtendedModeSpace()
        var negated = false
        if peek == "^" {
            negated = true
            index += 1
        }
        var set = Set<Character>()
        var ranges: [ClosedRange<UInt32>] = []
        var isOther = false
        var otherKinds: [RegexSignature] = []
        var isFirst = true
        var lastLiteral: Character?
        while true {
            skipExtendedModeSpace()
            guard let ch = peek else { break }
            if ch == "]", !isFirst {
                index += 1
                break
            }
            isFirst = false
            if ch == "[" {
                // 嵌套类 / POSIX 类：签名拿不准按 other，但必须整段消费，
                // 否则尾随的 ] 会被误解析成字面量打断可变长链。
                isOther = true
                otherKinds.append(.other)
                consumeNestedCharacterClass()
                lastLiteral = nil
                continue
            }
            if ch == "&" {
                let next = skipExtendedModeSpace(from: index + 1)
                if next < chars.count, chars[next] == "&" {
                    isOther = true
                    otherKinds.append(.other)
                    index = next + 1
                    lastLiteral = nil
                    continue
                }
            }
            if ch == "-", let last = lastLiteral {
                // 范围右端点可与 - 隔 (?x) 空白（[a - z]）；- 后是 ] 时是字面 -。
                let next = skipExtendedModeSpace(from: index + 1)
                if next < chars.count, chars[next] != "]" {
                    index += 1
                    if let high = readClassCharacter(),
                       let lowValue = last.unicodeScalars.first?.value,
                       let highValue = high.unicodeScalars.first?.value,
                       highValue >= lowValue {
                        ranges.append(lowValue...highValue)
                    } else {
                        isOther = true
                        otherKinds.append(.other)
                    }
                    lastLiteral = nil
                    continue
                }
            }
            index += 1
            if ch == "\\" {
                guard let escaped = peek else {
                    set.insert(Self.folded("\\"))
                    lastLiteral = "\\"
                    continue
                }
                index += 1
                switch escaped {
                case "d", "w", "s", "D", "W", "S":
                    // 类内类别转义匹配范围超出 ASCII 集合（如 [\w] 匹配 é），
                    // 不能只展开 ASCII；整类只有一个类别时保留精确签名。
                    isOther = true
                    otherKinds.append(Self.categorySignature(for: escaped))
                    lastLiteral = nil
                case "h", "H", "v", "V":
                    // 类内水平/垂直空白类别（第五轮复查：曾被误签名字面 h/v，
                    // [\h]+\s+\s+ 可绕过）。
                    isOther = true
                    otherKinds.append(.other)
                    lastLiteral = nil
                case "p", "P":
                    isOther = true
                    otherKinds.append(.other)
                    skipExtendedModeSpace()
                    if peek == "{" {
                        skipBraced()
                    } else if peek != nil {
                        index += 1
                    }
                    lastLiteral = nil
                case "Q":
                    isOther = true
                    otherKinds.append(.other)
                    while index < chars.count {
                        if chars[index] == "\\", peekAt(1) == "E" {
                            index += 2
                            break
                        }
                        index += 1
                    }
                    lastLiteral = nil
                case "b":
                    // ICU 类内 \b 是字面 b，不是退格（第五轮复查 ICU 实测）。
                    set.insert(Self.folded("b"))
                    lastLiteral = "b"
                case "1", "2", "3", "4", "5", "6", "7", "8", "9":
                    // 类内 \1…\9 不是八进制，按 other 保守处理。
                    isOther = true
                    otherKinds.append(.other)
                    lastLiteral = nil
                case "N":
                    let savedIndex = index
                    skipExtendedModeSpace()
                    if peek == "{" {
                        isOther = true
                        otherKinds.append(.other)
                        skipBraced()
                        lastLiteral = nil
                    } else {
                        index = savedIndex
                        set.insert(Self.folded("N"))
                        lastLiteral = "N"
                    }
                default:
                    if let decoded = decodeEscapeCharacter(escaped) {
                        set.insert(Self.folded(decoded))
                        lastLiteral = decoded
                    } else if escaped == "x" || escaped == "u"
                        || escaped == "U" || escaped == "c" {
                        isOther = true
                        otherKinds.append(.other)
                        lastLiteral = nil
                    } else {
                        set.insert(Self.folded(escaped))
                        lastLiteral = escaped
                    }
                }
                continue
            }
            set.insert(Self.folded(ch))
            lastLiteral = ch
        }
        if isOther {
            // 整类恰好是一个类别转义（如 [\d]、[^\d]）时保留精确签名，
            // 避免 [\d]+[\s]+[\d]+ 这类正常写法被 other 误伤。
            if otherKinds.count == 1, let kind = otherKinds.first, kind != .other,
               set.isEmpty, ranges.isEmpty {
                return negated ? Self.complementSignature(kind) : kind
            }
            return .other
        }
        return .charClass(set, ranges: ranges, negated: negated)
    }

    private static func categorySignature(for escaped: Character) -> RegexSignature {
        switch escaped {
        case "d": return .digit
        case "w": return .word
        case "s": return .space
        case "D": return .notDigit
        case "W": return .notWord
        default: return .notSpace
        }
    }

    private static func complementSignature(_ signature: RegexSignature) -> RegexSignature {
        switch signature {
        case .digit: return .notDigit
        case .notDigit: return .digit
        case .word: return .notWord
        case .notWord: return .word
        case .space: return .notSpace
        case .notSpace: return .space
        default: return .other
        }
    }
}
