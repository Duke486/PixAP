import Foundation

/// Unified disposition returned by local smart-filter scorers before optional AI escalation.
public enum ContentFilterDisposition: String, Equatable, Sendable {
    case allow
    case blockLocal
    case needsAI
}

/// Result of scoring a Pixiv work or comment for spam / ad / traffic-diversion signals.
public struct JunkContentEvaluation: Equatable, Sendable {
    public let score: Int
    public let disposition: ContentFilterDisposition
    public let reasons: [String]

    public init(score: Int, disposition: ContentFilterDisposition, reasons: [String]) {
        self.score = score
        self.disposition = disposition
        self.reasons = reasons
    }
}

/// Local multi-signal confidence scorer (`0...100`) for Pixiv ads, traffic-diversion,
/// AI-site promotional novels/illusts, black-market automated storefronts, private-channel
/// resource scams, and SEO tag stuffing across zh-Hans, zh-Hant, ja, en, and ko.
///
/// - Normal local mode (`aiEngineEnabled == false` or remote AI unavailable): blocks at `score >= 60`.
/// - AI-assisted mode (`aiEngineEnabled == true` and remote AI available): raises local direct-kill
///   threshold to `score >= 78`, exempts followed / high-bookmark clean items, and escalates
///   remaining items to the batched AI filter engine.
public enum JunkContentScorer {
    public static let localOnlyBlockThreshold = 60
    public static let aiAssistedDirectKillThreshold = 78

    // MARK: - Legitimate Creator & Platform Domains (Exempt from Non-Whitelist URL Penalty)

    private static let creatorWhitelistDomains: Set<String> = [
        "pixiv.net", "fanbox.cc", "pixiv.me", "booth.pm", "skeb.jp", "fantia.jp",
        "dlsite.com", "dlsite.jp", "patreon.com", "x.com", "twitter.com",
        "afdian.com", "afdian.net", "lofter.com", "weibo.com", "bilibili.com", "b23.tv",
        "syosetu.com", "kakuyomu.jp", "archiveofourown.org", "poipiku.com", "privatter.net",
        "fusetter.com", "marshmallow-qa.com", "wavebox.me", "odaibako.net",
        "youtube.com", "youtu.be", "twitch.tv", "nicovideo.jp", "instagram.com",
        "bsky.app", "misskey.io", "pawoo.net", "baraag.net", "tumblr.com",
        "deviantart.com", "artstation.com", "github.com", "ko-fi.com", "gumroad.com",
        "subscribestar.com", "subscribestar.adult", "ci-en.net", "melonbooks.co.jp",
        "toranoana.jp", "cmoa.jp", "amazon.co.jp", "amazon.com",
        "lit.link", "profcard.info", "potofu.me", "carrd.co", "linktr.ee",
        "note.com", "foriio.com", "vgen.co", "etsy.com", "soundcloud.com", "spotify.com",
        "steampowered.com", "store.steampowered.com", "bilibili.tv", "plurk.com", "facebook.com",
    ]

    private static let highRiskShortenerDomains: Set<String> = [
        "bit.ly", "tinyurl.com", "t.co", "x.gd", "cutt.ly", "rb.gy", "is.gd", "v.gd",
        "rebrand.ly", "shorturl.at", "ow.ly", "buff.ly", "t.me", "telegram.me",
        "wa.me", "lin.ee", "line.me", "dwz.cn", "suo.im", "url.cn", "u.to",
    ]

    // MARK: - Base64-Encoded Multilingual Phrase Tables (Zero Plaintext Sensitive Terms in Repo)

    private static let hardStorefrontB64 =
        "6Ieq5Yqp5LiL5Y2VCjI0aOiHquWKqQoyNOWwj+aXtuiHquWKqQoyNOWwj+aXtuiHquWKqAroh6rliqjlj5HotKcK6Ieq5Yqp5Y+R6LSnCuS4i+WNleWPkei0pwroh6rliqnkuIvljZXlj5HotKcK6Ieq5Yqp6LSt5LmwCuiHquWKqeaPkOi0pwroh6rliqnllYbln44K5Y+R5Y2h572RCuWPkeWNoeW5s+WPsAroh6rliqnlj5HljaEK5YWo6Ieq5Yqo5Y+R6LSnCuS4i+WNleenkuWPkQrnp5Llj5HnvZHnm5gK5ouN5LiL6Ieq5Yqo5Y+RCuiHquWKqeeci+eJhwroh6rliqnotK0KMjRo6Ieq5YqoCuWFqOWkqeiHquWKqQrmiavnoIHkuIvljZUK6Ieq5Yqp5YWF5YC8Cue9keebmOenkuWPkQrkuIvljZXljbPlj5EK6Ieq5Yqp5o+Q5Y+WCuiHquWKqeS4i+WWrgroh6rli5XnmbzosqgKMjTlsI/mmYLoh6rliqkK55m85Y2h57ayCuS4i+WWrueZvOiyqAroh6rliqnos7zosrcK5YWo6YOo5Y+v5LiL6L29CuWPr+S4i+i9veS/neWtmArkuIvovb3kv53lrZgK5pSv5oyB5LiL6L295L+d5a2YCuWFqOmDqOaUr+aMgeS4i+i9vQrlnYflj6/kuIvovb3kv53lrZgK5peg6ZmQ5LiL6L295L+d5a2YCumrmOmAn+S4i+i9veS/neWtmArkuI3pmZDpgJ/kuIvovb3kv53lrZgK5omT5YyF5LiL6L295L+d5a2YCuWFqOmDqOWPr+S4i+i8iQrlj6/kuIvovInkv53lrZgK5LiL6LyJ5L+d5a2YCjI05pmC6ZaT6Ieq5YuVCuiHquWLleiyqeWjsuOCteOCpOODiAroh6rli5XnmbrpgIEK5Y2z5pmC44OA44Km44Oz44Ot44O844OJCueEoeWItumZkOODgOOCpuODs+ODreODvOODiQoyNC83IGF1dG8gZGVsaXZlcnkKaW5zdGFudCBhdXRvIGRlbGl2ZXJ5CmF1dG8gZGVsaXZlcnkgc2hvcApidXkgbWVnYSBwYWNrCjI07Iuc6rCEIOyekOuPmQrsnpDrj5kg67Cc7IahCuymieyLnCDri6TsmrTroZzrk5wK66y07KCc7ZWcIOuLpOyatOuhnOuTnA=="
    private static let explicitBlackMarketB64 =
        "5pqX572RCuaal+e2sgrph4znvZEK6KOh57ayCuaal+e9kei1hOa6kArmmpfnvZHop4bpopEK56iA57y66LWE5rqQCue7neeJiOi1hOa6kArlhoXpg6jotYTmupAK57ud5a+G6LWE5rqQCuWFqOe9keeLrOWutui1hOa6kArni6zlrrbotYTmupAK56aB5pKt6LWE5rqQCui/neemgei1hOa6kArnqIDnvLros4fmupAK57WV54mI6LOH5rqQCuWFp+mDqOizh+a6kArntZXlr4bos4fmupAK542o5a626LOH5rqQCuecn+WunuinhumikQrnnJ/lrp7lgbfmi40K5YG35ouN6KeG6aKRCuazhOWvhuinhumikQrmtYHlh7rop4bpopEK5ZCD55Oc6KeG6aKRCum7keaWmeinhumikQrmnoHlk4HotYTmupAK5p6B5ZOB6KeG6aKRCuaegeWTgeWQiOmbhgrnsr7pgInop4bpopEK56eB5a+G6KeG6aKRCuemj+WIqeinhumikQrnu53lr4bop4bpopEK5peg56CB6KeG6aKRCumrmOa4heinhumikQrlrozmlbTop4bpopEK6Ieq5ouN6KeG6aKRCueyvuWTgeinhumikQrmiJDkurrop4bpopEK5Y2I5aSc6KeG6aKRCualteWTgeizh+a6kArmpbXlk4HoppbpoLsK56eB5a+G6KaW6aC7CueEoeeivOimlumguwrmtYHlh7roppbpoLsK5YG35ouN6KaW6aC7CuS4ieasoeWFg+inhumikQrkuInmrKHlhYPotYTmupAK5LiJ5qyh5YWD5ZCI6ZuGCuS4ieasoeWFg+aegeWTgQrkuInmrKHlhYPnpo/liKkK6ZOc55+/CueCvOmTnArovonnn78K5Y+z5aWzCuS9keWlswrmn5rlpbMK572X5Li9Cua0m+S4vQrnvZfojokK6JCd5Li9Cue6pueCrgrlkIzln47nuqbngq4K5ZCM5Z+O56m66ZmNCuS4iumXqOacjeWKoQroo7jogYoK6I+g6I+c5bmz5Y+wCue6v+S4iui1jOWcugrnhKHkv67mraPli5XnlLsK6KOP5YuV55S7Cua1geWHuuWLleeUuwrnm5fmkq7li5XnlLsK5YCL5Lq65pKu5b2x5YuV55S7CuODj+ODoeaSruOCiuWLleeUuwrjgqjjg63li5XnlLvjgrXjgqTjg4gK54Sh5paZ44Ko44Ot5YuV55S7CmxlYWtlZCB2aWRlbwpsZWFrZWQgdmlkZW9zCm1lZ2EgcGFjawp2aXAgbWVnYQp0ZWxlZ3JhbSBzaG9wCndhdGNoIGZ1bGwgdmlkZW8KZnVsbCB2aWRlbyBkb3dubG9hZApyZWFsIGxlYWtlZArrrLTro4wg7JW864+ZCuycoOy2nCDsmIHsg4EK66qw7Lm0IOyYgeyDgQrqta3sgrAg7JW864+ZCuyEseyduCDsmIHsg4EK7YWU66CI6re4656oIOuwqQrslbzrj5kg7IKs7J207Yq4"
    private static let videoResourceCuesB64 =
        "5Zyo57q/55yLCuWcqOe6v+ingueciwrlnKjnur/mkq3mlL4K6auY5riF5Zyo57q/CuWFjei0ueWcqOe6vwrnm7Tpk77lnKjnur8K54K55pKtCuWcqOe3mueciwrlnKjnt5rop4DnnIsK5Zyo57ea5pKt5pS+CuWFjeiyu+WcqOe3mgrop4bpopEK6KaW6aC7Cui1hOa6kAros4fmupAK5ZCI6ZuGCuWFqOmbhgrlm77ljIUK5ZyW5YyFCuS4i+i9vQrkuIvovIkK572R55uYCue2suebpArmj5Dlj5bnoIEK5o+Q5Y+W56K8CuaegeWTgQrmpbXlk4EK5YWN6LS555yLCuWFjeiyu+eciwrmr4/ml6Xmm7TmlrAK5oyB57ut5pu05pawCua1t+mHj+i1hOa6kArmtbfph4/op4bpopEK5YWo5aWXCuaXoOWIoOWHjwrnhKHliKrmuJsK55yL54mHCuWLleeUuwrkv53lrZjlj6/og70K6auY55S76LOq54mICueEoeaWmeimluiBtAp3YXRjaCBvbmxpbmUKZG93bmxvYWQgbm93CmZyZWUgdmlkZW8KZnVsbCBwYWNrCuyLpOyLnOqwhCDsi5zssq0K64uk7Iuc67O06riwCuuLpOyatOuhnOuTnArrrLTro4wg7Iuc7LKt"
    private static let cooccurringCategoryCuesB64 =
        "5LiJ5qyh5YWDCuaegeWTgQrmpbXlk4EK5bCP5a2mCuWIneS4rQrpq5jkuK0K5Lit5a2mCuWwj+WtpueUnwrliJ3kuK3nlJ8K6auY5Lit55SfCuS4reWtpueUnwrmoKHmnI0K5a2m55Sf5aa5CuWrqeWmuQrlubzlpbMK5bm856ulCuW5vOm9vwrokJ3ojokK5pyq5oiQ5bm0CuWwj+WtuOeUnwrlnIvkuK3nlJ8="
    private static let promoCTAPhrasesB64 =
        "5Y+v5Lul6K+V6K+VCuaOqOiNkOS4gOS4iwrmjLrkuI3plJkK6Z2e5bi45aW955SoCuWFjei0ueivleeUqArlhY3otLnkvZPpqowK6YKA6K+356CBCuebtOi+vuWFpeWPowrlhaXlj6PlnKgK5peg6ZmQ5Yi2YWkK56C06ZmQCmFp6IGK5aSpCmFp5YaZ5L2cCmFp5bCP6K+0CmFp55Sf5Zu+CmFp57uY5Zu+CmFp5Y676KGjCuS4gOmUruWOu+ihowphaeaNouiEuArml6DpmZDliLblr7nor50K5YWN6LS5YWkK5aW955SoYWkK6K+V6K+V6L+Z5LiqCueCueWHu+mTvuaOpQrngrnmraTov5vlhaUK5aSN5Yi26ZO+5o6lCua1j+iniOWZqOaJk+W8gArlpI3liLbmtY/op4jlmagK5aSN5Yi25Yiw5rWP6KeI5ZmoCuaJk+W8gOa1j+iniOWZqArov5vnq5kK5a6Y572R5Zyw5Z2ACuacgOaWsOWcsOWdgArlpIfnlKjlnLDlnYAK6Ziy6LWw5LiiCumYsuWkseiBlArmsLjkuYXlnLDlnYAK5Zue5a625Zyw5Z2ACuWPkeW4g+mhtQrlnLDlnYDlj5HluIMK55u06L6+6ZO+5o6lCui3s+i9rOmTvuaOpQrkuIrovablnLDlnYAK56aP5Yip5a+86IiqCuWFjeiyu+ippueUqArlhY3osrvpq5TpqZcK6YKA6KuL56K8CuebtOmBlOWFpeWPowrnhKHpmZDliLZhaQrkuIDpjbXljrvooaMK6KSH6KO95Yiw54CP6Ka95ZmoCuWCmeeUqOWcsOWdgArjgYrjgZnjgZnjgoHjgrXjgqTjg4gK54Sh5paZ44Gn5L2/44GI44KLCueEoeaWmeS9k+mokwrmi5vlvoXjgrPjg7zjg4kK44Oq44Oz44Kv44Gv44GT44Gh44KJCueEoeaWmeWLleeUuwrntprjgY3jga/jgZPjgaHjgokK44OX44Ot44OV44Gu44Oq44Oz44KvCuODl+ODreODleOBi+OCiQrpq5jnlLvos6rniYjjga/jgZPjgaHjgokK44Kq44Oz44Op44Kk44Oz44Kr44K444OOCuWJr+alrQrlh7rkvJrjgYTns7sKdHJ5IHRoaXMKY2hlY2sgb3V0IHRoaXMgYWkKZnJlZSBhaQp1bmNlbnNvcmVkIGFpCnVuZHJlc3MgYWkKY2xvdGhvZmYKbnNmdyBhaQphaSBnaXJsZnJpZW5kCmFpIGNoYXQKZnJlZSBuaXRybwpjcnlwdG8gZ2l2ZWF3YXkKY2xhaW0gZnJlZQpjbGljayBsaW5rCm9wZW4gaW4gYnJvd3NlcgrrrLTro4wgYWkK7LSI64yAIOy9lOuTnArrrLTro4wg7LK07ZeYCuunge2BrCDtgbTrpq0K66y066OMIOuPmeyYgeyDgQrruIzrnbzsmrDsoIDsl5DshJwg7Je06riw"
    private static let privateChannelPhrasesB64 =
        "5Yqg5b6uCuWKoHYKduS/oQrlvq7kv6Hlj7cK5b6u5L+h576kCuaJo+aJowpx576kCnFx576kCui/m+e+pArpgLLnvqQK55S15oqlCumbu+WgsQrnlLXmiqXnvqQKdGfnvqQK5ouJ576kCuengeS/oemihgrnp4Hkv6Hlj5EK56eB6IGK6aKGCumjnuacuue+pArnurjpo57mnLoKbGluZei/veWKoApsaW5l55m76YyyCmRtIG1lIG9uIHRlbGVncmFtCmpvaW4gdGVsZWdyYW0Kam9pbiBteSB0ZWxlZ3JhbQp3aGF0c2FwcArthZTroIjqt7jrnqgg66y47J2YCuy5tO2GoSDrrLjsnZg="
    private static let resourceScamPhrasesB64 =
        "55m+5bqm572R55uYCuWkuOWFi+e9keebmArok53lpY/kupEK6Zi/6YeM572R55uYCui/hembt+e9keebmArnvZHnm5jpk77mjqUK572R55uY6LWE5rqQCuaPkOWPlueggQrmj5Dlj5bnorwK5a6M5pW054mI6KeBCuWFqOmbhuingQrpq5jmuIXml6Dkv64K6auY5riF54Sh5L+uCjEwMGcK5Zu+5YyFCuWcluWMhQrotYTmupDmiZPljIUK6LOH5rqQ5omT5YyFCuemj+WIqei1hOa6kArnpo/liKnos4fmupAK5omr56CB55yLCuaOg+eivOeciwrlkIjpm4botYTmupAK5YWo5aWX6LWE5rqQCuaXoOWIoOWHjwrnhKHliKrmuJsK5qKv5a2QCuacuuWcuuiKgueCuQrmqZ/loLTnr4Dpu54K5Yqg6YCf5Zmo6IqC54K5CnZwbuaOqOiNkArliLfljZUK6L+U5YipCuiPoOiPnArljZrlvakK5qOL54mMCuWFreWQiOW9qQrlnKjnur/nnIsK5Zyo57q/6KeC55yLCuS4i+i9veS/neWtmArmmpfnvZEK56iA57y66LWE5rqQCue7neeJiOi1hOa6kA=="
    private static let toolSpamTagsB64 =
        "YWnogYrlpKkKYWnlhpnkvZwKYWnlsI/or7QKYWnnlJ/lm74KYWnljrvooaMK5LiA6ZSu5Y676KGjCmFp5o2i6IS4CuaXoOmZkOWItgrnoLTpmZAK5YWN6LS5Cuemj+WIqQrotYTmupAK5ZCI6ZuGCuWbvuWMhQrnvZHnm5gK5qKv5a2QCuacuuWcugrliqDpgJ/lmagK5Y2a5b2pCuiPoOiPnArmmpfnvZEK5Zyo57q/55yLCuinhumikQrkuInmrKHlhYMK6Ieq5Yqp5LiL5Y2VCuiHquWKqOWPkei0pwrlj5HljaEK5p6B5ZOBCua1geWHugrlkIPnk5wKYWnjg4Hjg6Pjg4Pjg4gK54Sh5paZCuWJr+alrQrlh7rkvJrjgYQK44Ko44Ot5YuV55S7CueEoeS/ruatowrjgqrjg7Pjg6njgqTjg7Pjgqvjgrjjg44K5a6j5LydCnVuZHJlc3MKY2xvdGhvZmYKYWljaGF0CmZyZWVhaQpnaXZlYXdheQpjYXNpbm8KY3J5cHRvCmxlYWtlZArslbzrj5kK7Jyg7LacCuustOujjA=="

    private static let hardStorefrontPhrases: [String] = decodeBase64Lines(hardStorefrontB64)
    private static let explicitBlackMarketPhrases: [String] = decodeBase64Lines(explicitBlackMarketB64)
    private static let videoResourceCues: [String] = decodeBase64Lines(videoResourceCuesB64)
    private static let cooccurringCategoryCues: [String] = decodeBase64Lines(cooccurringCategoryCuesB64)
    private static let promoCTAPhrases: [String] = decodeBase64Lines(promoCTAPhrasesB64)
    private static let privateChannelPhrases: [String] = decodeBase64Lines(privateChannelPhrasesB64)
    private static let resourceScamPhrases: [String] = decodeBase64Lines(resourceScamPhrasesB64)
    private static let toolSpamTags: Set<String> = Set(decodeBase64Lines(toolSpamTagsB64))

    // MARK: - Compiled Regexes (Multi-Label Subdomains, `.cn` & Cheap TLDs, Bracket/Dot Obfuscation)

    private static let commonTLDs =
        "com|cn|net|org|cc|vip|xyz|top|me|ai|app|site|fun|club|icu|live|pro|shop|online|link|click|gg|io|tv|to|gd|ly|pw|la|co|ws|bz|info|biz|win|work|buzz|cfd|sbs|cyou|store|ink|run|lol|ltd|pub|tw|hk|uk|su|ru|one|asia|moe|ac|vc|sh|fm|gs|ms|nu|kz|cx|sx|im|surf|monster|quest|bond|lat|pics|cam|casa|rest|bar|uno|bio|wiki|tech|space|world|today|life|fit|wtf|zone|boats|homes|autos|skin|beauty|hair|makeup|press|stream|cloud|digital|network|dev|page"

    /// English-word TLDs that can collide with normal prose when preceded by a missing space or CJK punctuation.
    private static let wordLikeTLDSet: Set<String> = [
        "top", "me", "ai", "app", "site", "fun", "club", "live", "pro", "shop",
        "online", "link", "click", "to", "win", "work", "buzz", "store", "ink",
        "run", "lol", "pub", "one", "moe", "im", "surf", "monster", "quest",
        "bond", "rest", "bar", "life", "fit", "zone", "space", "world", "today",
        "skin", "beauty", "hair", "makeup", "press", "stream", "cloud", "page",
    ]

    /// Common file extensions excluded from generic `bareDomainWithPathRegex`.
    private static let nonDomainFileExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "svg", "ico",
        "mp4", "mp3", "wav", "flac", "mov", "avi", "mkv", "webm",
        "zip", "rar", "7z", "tar", "gz", "pdf", "txt", "csv", "md",
        "html", "htm", "php", "js", "css", "json", "xml", "yaml", "yml",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "exe", "apk", "ipa", "dmg",
        "psd", "clip", "sai", "swift", "py", "ts", "go", "rs", "java", "cpp",
    ]

    /// Matches any bare `<host>.<tld>/<path...>` (including exotic new gTLDs such as `runi.surf/newsmall?invite=OTHUOH`).
    private static let bareDomainWithPathRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9@./])((?:[a-z0-9](?:[a-z0-9\-]{0,28}[a-z0-9])?\.)+([a-z]{2,10}))(/[a-z0-9_\-./~%+?=&;#]{2,140})"#,
        options: [.caseInsensitive]
    )

    /// Matches referral/invite query parameters on external links (e.g. `?invite=OTHUOH`, `&ref=abc123`).
    private static let referralInviteQueryRegex = try! NSRegularExpression(
        pattern: #"(?:\?|&)(?:invite|inv|ref|referral|aff|promo|code|invite_code|inviter|from_uid)=[a-z0-9_\-]{3,32}"#,
        options: [.caseInsensitive]
    )

    private static let bracketObfuscationRegex = try! NSRegularExpression(
        pattern: #"\[\.\]|\(\.\)|【\.】|\{\.\}|\(dot\)|\(点\)"#,
        options: [.caseInsensitive]
    )

    private static let benignChapterTokenRegex = try! NSRegularExpression(
        pattern: #"^(?:ch|ep|p|v|part|vol|no)\d+$"#,
        options: [.caseInsensitive]
    )

    private static let urlRegex = try! NSRegularExpression(
        pattern: #"(?:h[tx]{2}ps?://|www\.)([a-z0-9](?:[a-z0-9\-]{0,30}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9\-]{0,30}[a-z0-9])?)+)(?::\d+)?(?:/[^\s<>"']*)?"#,
        options: [.caseInsensitive]
    )

    /// Matches bare multi-label domains including short subdomains such as `a.b6v.cn`, `m.x99.cc`, `go.abc.xyz`.
    private static let bareDomainRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9@./])((?:[a-z0-9](?:[a-z0-9\-]{0,28}[a-z0-9])?\.)+(?:\#(commonTLDs)))(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    /// Matches obfuscated multi-label domains such as `a.b6v[.]cn`, `a . b6v . cn`, `foo点com`, `bar。cn`, `x【.】cc`.
    /// Uses horizontal whitespace only and explicitly avoids matching normal English sentence punctuation (`art. me`).
    private static let obfuscatedDomainRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])((?:[a-z0-9][a-z0-9\-]{0,24}(?:[ \t]+\.[ \t]*|[ \t]*(?:．|。|点|點|\[\.\]|\(\.\)|【\.】|\{\.\}|\(dot\)|\(点\))[ \t]*|\.))+(?:\#(commonTLDs)))(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let explicitObfuscatedDotRegex = try! NSRegularExpression(
        pattern: #"[ \t]+\.[ \t]*|．|。|点|點|\[\.\]|\(\.\)|【\.】|\{\.\}|\(dot\)|\(点\)"#,
        options: [.caseInsensitive]
    )

    /// Normal novel series auxiliary / bonus / epilogue chapter title cues (naturally short, never spam placeholders).
    private static let auxiliaryChapterCues: [String] = [
        "插画", "插图", "插畫", "插圖", "桌布", "壁纸", "壁紙", "封面", "人设", "人設", "设定", "設定",
        "结语", "結語", "后记", "後記", "尾声", "尾聲", "完结", "完結", "感言", "番外", "外传", "外傳",
        "通知", "公告", "请假", "請假", "停更", "休载", "休載", "目录", "目錄", "序言", "序章", "楔子",
        "致谢", "致謝", "作者的话", "作者的話", "彩蛋", "赠图", "贈圖", "贺图", "賀圖", "角色介绍", "角色介紹",
        "イラスト", "壁紙", "表紙", "設定", "あとがき", "お礼", "お知らせ", "告知", "番外編", "番外", "目次",
        "プロローグ", "エピローグ", "キャラ紹介", "休載",
        "epilogue", "afterword", "postscript", "prologue", "interlude", "omake",
        "illustration", "wallpaper", "cover", "author's note", "author note", "character sheet", "notice"
    ]

    private static let contactIDRegex = try! NSRegularExpression(
        pattern: #"(?:(?<![a-z0-9])(?:qq|v信|vx|wx)|q群|微信号?|电报)[\s:：\-_]*[a-z0-9_@\-]{5,24}|(?<![a-z0-9])(?:tg|line)(?:[\s]*[:：@][\s]*[a-z0-9_@\-]{4,24}|[\s\-_]+(?=[a-z0-9_@\-]*\d)[a-z0-9_@\-]{5,24})"#,
        options: [.caseInsensitive]
    )

    private static let tagSeparatorSet = CharacterSet(charactersIn: "/／|｜、,，;；")

    // MARK: - Public Entry Points

    public static func evaluate(
        illust: PixivIllust,
        aiEngineEnabled: Bool = false,
        canUseRemoteAI: Bool = false
    ) -> JunkContentEvaluation {
        evaluateWork(
            title: illust.title,
            caption: illust.caption,
            tags: illust.tags.map(\.name),
            authorName: illust.user.name,
            textLength: nil,
            totalBookmarks: illust.totalBookmarks,
            isFollowed: illust.user.isFollowed == true,
            aiEngineEnabled: aiEngineEnabled,
            canUseRemoteAI: canUseRemoteAI
        )
    }

    public static func evaluate(
        novel: PixivNovel,
        aiEngineEnabled: Bool = false,
        canUseRemoteAI: Bool = false
    ) -> JunkContentEvaluation {
        let hasSeries = (novel.series.id ?? 0) > 0
        return evaluateWork(
            title: novel.title,
            caption: novel.caption,
            tags: novel.tags.map(\.name),
            authorName: novel.user.name,
            textLength: novel.textLength,
            totalBookmarks: novel.totalBookmarks,
            isFollowed: novel.user.isFollowed == true,
            hasSeries: hasSeries,
            seriesTitle: hasSeries ? novel.series.title : nil,
            aiEngineEnabled: aiEngineEnabled,
            canUseRemoteAI: canUseRemoteAI
        )
    }

    public static func evaluateWork(
        title: String,
        caption: String,
        tags: [String],
        authorName: String = "",
        textLength: Int?,
        totalBookmarks: Int,
        isFollowed: Bool,
        hasSeries: Bool = false,
        seriesTitle: String? = nil,
        aiEngineEnabled: Bool = false,
        canUseRemoteAI: Bool = false
    ) -> JunkContentEvaluation {
        // User explicitly follows this creator -> never auto-kill or spend AI tokens.
        if isFollowed {
            return JunkContentEvaluation(score: 0, disposition: .allow, reasons: ["followed_exempt"])
        }

        let plainCaption = NovelCaptionPlainText.stripHTML(caption)
        let joinedTags = tags.joined(separator: " ")
        let rawAllSurfaces = [title, plainCaption, joinedTags, authorName].joined(separator: "\n")
        let combined = normalize(rawAllSurfaces)
        let compactCombined = stripInterstitialPunctuation(combined)

        var score = 0
        var reasons: [String] = []

        // 1) URL & domain analysis across title, caption, tags, and author name
        let urlSignals = analyzeURLs(in: rawAllSurfaces)
        let hasExternalLink = urlSignals.hasNonWhitelistDomain
            || urlSignals.hasShortener
            || urlSignals.hasObfuscatedDomain
            || urlSignals.hasSuspiciousShortRandomDomain

        // 2) Phrase analysis (both standard normalized text and punctuation-stripped compact channel)
        let storefrontHits = countPhraseHits(in: combined, compact: compactCombined, phrases: hardStorefrontPhrases)
        let blackMarketHits = countPhraseHits(in: combined, compact: compactCombined, phrases: explicitBlackMarketPhrases)
        let videoResourceHits = countPhraseHits(in: combined, compact: compactCombined, phrases: videoResourceCues)
        let categoryHits = countPhraseHits(in: combined, compact: compactCombined, phrases: cooccurringCategoryCues)
        let promoHits = countPhraseHits(in: combined, compact: compactCombined, phrases: promoCTAPhrases)
        let privateHits = countPhraseHits(in: combined, compact: compactCombined, phrases: privateChannelPhrases)
        let scamHits = countPhraseHits(in: combined, compact: compactCombined, phrases: resourceScamPhrases)
        let hasContactHandle = matches(contactIDRegex, in: combined)

        // 2a) Unmistakable automated black-market storefront / delivery phrases (instant direct-kill)
        if storefrontHits > 0 {
            score += 82
            reasons.append("hard_storefront_automation")
        }

        // 2b) Explicit black-market / illicit video trafficking cues
        if blackMarketHits >= 2 {
            score += 84
            reasons.append("multi_black_market_cues")
        } else if blackMarketHits == 1 {
            if hasExternalLink || videoResourceHits > 0 || promoHits > 0 || privateHits > 0 || scamHits > 0 || categoryHits > 0 {
                score += 80
                reasons.append("black_market_with_trafficking_context")
            } else {
                score += 46
                reasons.append("single_black_market_cue")
            }
        }

        // 2c) External URL / obfuscated domain / short random domain combinations
        let hasAnyCommercialCue = promoHits > 0 || privateHits > 0 || scamHits > 0 || videoResourceHits > 0
        let scoredExternalPromoCombo: Bool
        if hasExternalLink && hasAnyCommercialCue {
            score += 70
            scoredExternalPromoCombo = true
            reasons.append("external_link_with_promo")
            if urlSignals.hasShortener || urlSignals.hasObfuscatedDomain || urlSignals.hasSuspiciousShortRandomDomain {
                score += 14
                reasons.append("high_risk_domain_shape")
            }
        } else {
            scoredExternalPromoCombo = false
            if urlSignals.hasSuspiciousShortRandomDomain {
                score += 52
                reasons.append("short_random_alnum_domain")
            } else if urlSignals.hasObfuscatedDomain {
                score += 45
                reasons.append("obfuscated_domain")
            } else if urlSignals.hasShortener {
                score += 35
                reasons.append("shortener_url")
            } else if urlSignals.hasNonWhitelistDomain {
                score += 22
                reasons.append("non_whitelist_url")
            }
        }

        // 2d) Private channel / resource scam / promo combinations
        if privateHits > 0 && (scamHits > 0 || promoHits > 0 || videoResourceHits > 0 || hasContactHandle) {
            score += scoredExternalPromoCombo ? 14 : 68
            reasons.append("private_channel_scam")
            if hasContactHandle {
                score += 14
                reasons.append("explicit_contact_handle")
            }
        } else if !scoredExternalPromoCombo {
            if scamHits >= 2 {
                score += 62
                reasons.append("multi_scam_phrases")
            } else if promoHits >= 2 {
                score += 48
                reasons.append("multi_promo_phrases")
            } else if promoHits == 1 || scamHits == 1 || privateHits == 1 {
                score += 24
                reasons.append("single_promo_or_scam_cue")
            }
        } else if (promoHits + scamHits + videoResourceHits) >= 3 {
            score += 12
            reasons.append("dense_promo_phrases")
        }

        // 2e) Co-occurring category spam boost (ZERO penalty on legitimate anime/school-life works!)
        if categoryHits > 0 && (hasExternalLink || storefrontHits > 0 || blackMarketHits > 0 || videoResourceHits >= 2) {
            score += categoryHits >= 2 ? 32 : 20
            reasons.append("trafficking_category_cooccurrence")
        } else if videoResourceHits >= 3 && (hasExternalLink || totalBookmarks <= 5) {
            score += 40
            reasons.append("dense_video_resource_cues")
        }

        // 3) Tag stuffing analysis: distinguish real SEO/promo multi-segment tags from benign
        //    multilingual/synonym slash tags (e.g. `#中文/中国语/Chinese/中國語/中国語`).
        let tagAnalysis = analyzeTags(tags)
        let hasCorroboratingSpamContext = hasExternalLink
            || storefrontHits > 0
            || blackMarketHits > 0
            || promoHits > 0
            || scamHits > 0
            || privateHits > 0
            || videoResourceHits >= 2
        if tagAnalysis.spamStuffedMultiSegmentCount >= 2 {
            score += 68
            reasons.append("multi_stuffed_tags")
        } else if tagAnalysis.spamStuffedMultiSegmentCount == 1 {
            score += (tagAnalysis.benignMultiSegmentCount >= 1 || tagAnalysis.maxSpamSegments >= 5) ? 62 : 50
            reasons.append("stuffed_multi_segment_tag")
        } else if tagAnalysis.benignMultiSegmentCount >= 2 && hasCorroboratingSpamContext {
            score += 48
            reasons.append("cooccurring_multi_stuffed_tags")
        } else if tagAnalysis.benignMultiSegmentCount == 1 && hasCorroboratingSpamContext {
            score += 32
            reasons.append("cooccurring_stuffed_tag")
        } else if tagAnalysis.suspiciousTripleSegmentWithPromo {
            score += 28
            reasons.append("promo_triple_segment_tag")
        }

        if tagAnalysis.toolTagHits >= 2 && tags.count >= 8 {
            score += 28
            reasons.append("tool_tag_flood")
        } else if tagAnalysis.toolTagHits >= 1 && (hasExternalLink || promoHits > 0 || blackMarketHits > 0) {
            score += 18
            reasons.append("tool_tag_boost")
        }

        let isNovelSeries = hasSeries || !(seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let isAuxiliaryChapter = isBenignAuxiliaryChapterTitle(title)
        if urlSignals.hasReferralInviteURL {
            score += 68
            reasons.append("external_referral_url")
        }
        let hasHardSpamSignal = storefrontHits > 0
            || blackMarketHits > 0
            || urlSignals.hasSuspiciousShortRandomDomain
            || urlSignals.hasObfuscatedDomain
            || urlSignals.hasReferralInviteURL
            || tagAnalysis.spamStuffedMultiSegmentCount > 0

        // 4) Short novel ad stub boost (covers 50..650 char SEO/storefront spam novels).
        // Never penalize legitimate novel series auxiliary/bonus/epilogue chapters for being short.
        if let textLength, textLength > 0, textLength <= 650,
           !(isNovelSeries && !hasHardSpamSignal),
           (hasExternalLink || storefrontHits > 0 || blackMarketHits > 0 || promoHits > 0
            || privateHits > 0 || scamHits > 0 || tagAnalysis.spamStuffedMultiSegmentCount > 0) {
            score += textLength <= 350 ? 26 : 16
            reasons.append("short_novel_promo")
        }

        // 4b) Novel series & auxiliary chapter protection (illustration/wallpaper/epilogue/afterword chapters)
        if isNovelSeries && !hasHardSpamSignal {
            score -= isAuxiliaryChapter ? 35 : 20
            reasons.append(isAuxiliaryChapter ? "novel_series_auxiliary_chapter" : "novel_series_protection")
        }

        // 5) Low-engagement boost when suspicious signals already exist; high-bookmark protection otherwise
        if score > 0 && totalBookmarks <= 3 && !(isNovelSeries && !hasHardSpamSignal) {
            score += 8
            reasons.append("low_bookmark_boost")
        } else if totalBookmarks >= 150 && storefrontHits == 0 && blackMarketHits == 0 {
            score -= 45
            reasons.append("high_bookmark_protection")
        } else if totalBookmarks >= 40 && storefrontHits == 0 && blackMarketHits == 0 {
            score -= 22
            reasons.append("moderate_bookmark_protection")
        }

        let clamped = max(0, min(100, score))

        // Decide disposition based on whether remote AI engine is active for this item
        if aiEngineEnabled && canUseRemoteAI {
            if clamped >= aiAssistedDirectKillThreshold {
                return JunkContentEvaluation(score: clamped, disposition: .blockLocal, reasons: reasons)
            }
            if isNovelSeries && isAuxiliaryChapter && !hasHardSpamSignal && !hasExternalLink && clamped == 0 {
                return JunkContentEvaluation(score: 0, disposition: .allow, reasons: reasons)
            }
            if totalBookmarks >= 200 && clamped < 20 {
                return JunkContentEvaluation(score: clamped, disposition: .allow, reasons: reasons)
            }
            return JunkContentEvaluation(score: clamped, disposition: .needsAI, reasons: reasons)
        } else {
            let disp: ContentFilterDisposition = clamped >= localOnlyBlockThreshold ? .blockLocal : .allow
            return JunkContentEvaluation(score: clamped, disposition: disp, reasons: reasons)
        }
    }

    public static func evaluateComment(
        text: String,
        aiEngineEnabled: Bool = false,
        canUseRemoteAI: Bool = false
    ) -> JunkContentEvaluation {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return JunkContentEvaluation(score: 0, disposition: .allow, reasons: [])
        }
        let normalized = normalize(trimmed)
        let compact = stripInterstitialPunctuation(normalized)
        var score = 0
        var reasons: [String] = []

        let urlSignals = analyzeURLs(in: trimmed)
        let hasExternalLink = urlSignals.hasNonWhitelistDomain
            || urlSignals.hasShortener
            || urlSignals.hasObfuscatedDomain
            || urlSignals.hasSuspiciousShortRandomDomain
            || urlSignals.hasReferralInviteURL
        let storefrontHits = countPhraseHits(in: normalized, compact: compact, phrases: hardStorefrontPhrases)
        let blackMarketHits = countPhraseHits(in: normalized, compact: compact, phrases: explicitBlackMarketPhrases)
        let videoResourceHits = countPhraseHits(in: normalized, compact: compact, phrases: videoResourceCues)
        let promoHits = countPhraseHits(in: normalized, compact: compact, phrases: promoCTAPhrases)
        let privateHits = countPhraseHits(in: normalized, compact: compact, phrases: privateChannelPhrases)
        let scamHits = countPhraseHits(in: normalized, compact: compact, phrases: resourceScamPhrases)
        let hasContactHandle = matches(contactIDRegex, in: normalized)

        if storefrontHits > 0 {
            score += 84
            reasons.append("comment_storefront")
        }
        if urlSignals.hasReferralInviteURL {
            score += 82
            reasons.append("comment_referral_invite_url")
        }
        if blackMarketHits > 0 && (hasExternalLink || videoResourceHits > 0 || promoHits > 0 || privateHits > 0 || blackMarketHits >= 2) {
            score += 82
            reasons.append("comment_black_market")
        }

        if hasExternalLink && (promoHits > 0 || privateHits > 0 || scamHits > 0 || videoResourceHits > 0) {
            score += 78
            reasons.append("comment_external_promo")
        } else if urlSignals.hasObfuscatedDomain || urlSignals.hasShortener || urlSignals.hasSuspiciousShortRandomDomain {
            score += 58
            reasons.append("comment_suspicious_url")
        } else if urlSignals.hasNonWhitelistDomain {
            score += 32
            reasons.append("comment_external_url")
        }

        if privateHits > 0 && (scamHits > 0 || promoHits > 0 || videoResourceHits > 0 || hasContactHandle) {
            score += 75
            reasons.append("comment_private_scam")
        } else if scamHits >= 2 || (promoHits >= 2 && normalized.count >= 12) {
            score += 64
            reasons.append("comment_multi_promo")
        } else if promoHits == 1 || scamHits == 1 || privateHits == 1 {
            score += 28
            reasons.append("comment_single_promo_cue")
        }

        // Pure repeated-symbol / repeated-digit flood
        let dense = normalized.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        if dense.count >= 8, Set(dense).count == 1 {
            score += 62
            reasons.append("comment_char_flood")
        }

        let clamped = max(0, min(100, score))
        if aiEngineEnabled && canUseRemoteAI {
            if clamped >= aiAssistedDirectKillThreshold {
                return JunkContentEvaluation(score: clamped, disposition: .blockLocal, reasons: reasons)
            }
            if clamped == 0,
               !hasExternalLink,
               !hasContactHandle,
               storefrontHits == 0,
               blackMarketHits == 0,
               videoResourceHits == 0,
               promoHits == 0,
               privateHits == 0,
               scamHits == 0,
               OffensiveCommentFilter.isObviouslyBenignShortComment(trimmed) {
                return JunkContentEvaluation(score: 0, disposition: .allow, reasons: reasons)
            }
            return JunkContentEvaluation(score: clamped, disposition: .needsAI, reasons: reasons)
        } else {
            let disp: ContentFilterDisposition = clamped >= localOnlyBlockThreshold ? .blockLocal : .allow
            return JunkContentEvaluation(score: clamped, disposition: disp, reasons: reasons)
        }
    }

    // MARK: - Helpers

    private struct URLSignals {
        var hasNonWhitelistDomain = false
        var hasShortener = false
        var hasObfuscatedDomain = false
        var hasSuspiciousShortRandomDomain = false
        var hasReferralInviteURL = false
    }

    private static func analyzeURLs(in raw: String) -> URLSignals {
        guard !raw.isEmpty else { return URLSignals() }
        let cleaned = stripZeroWidth(raw)
        var signals = URLSignals()
        let ns = cleaned as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        var seenDomains: Set<String> = []
        for match in urlRegex.matches(in: cleaned, range: fullRange) {
            if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: cleaned) {
                let host = String(cleaned[r]).lowercased()
                seenDomains.insert(host)
                if !isWhitelistedDomain(host),
                   let fullMatchRange = Range(match.range(at: 0), in: cleaned) {
                    let fullURL = String(cleaned[fullMatchRange])
                    if matches(referralInviteQueryRegex, in: fullURL) {
                        signals.hasReferralInviteURL = true
                    }
                }
            }
        }
        for match in bareDomainWithPathRegex.matches(in: cleaned, range: fullRange) {
            guard match.numberOfRanges > 3,
                  let hostRange = Range(match.range(at: 1), in: cleaned),
                  let tldRange = Range(match.range(at: 2), in: cleaned),
                  let pathRange = Range(match.range(at: 3), in: cleaned) else { continue }
            let rawHost = String(cleaned[hostRange])
            let lowerTLD = String(cleaned[tldRange]).lowercased()
            guard !nonDomainFileExtensions.contains(lowerTLD) else { continue }
            let host = rawHost.lowercased()
            seenDomains.insert(host)
            if !isWhitelistedDomain(host) {
                let pathAndQuery = String(cleaned[pathRange])
                if matches(referralInviteQueryRegex, in: pathAndQuery) {
                    signals.hasReferralInviteURL = true
                }
            }
        }
        for match in bareDomainRegex.matches(in: cleaned, range: fullRange) {
            if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: cleaned) {
                let rawDomain = String(cleaned[r])
                let rawLabels = rawDomain.split(separator: ".").map(String.init)
                if let rawTLD = rawLabels.last {
                    let lowerTLD = rawTLD.lowercased()
                    // Reject capitalized sentence-start words after missing-space periods (e.g. `Part1.One`, `ep2.Live`, `V2.Pro`).
                    if wordLikeTLDSet.contains(lowerTLD),
                       let firstScalar = rawTLD.unicodeScalars.first,
                       CharacterSet.uppercaseLetters.contains(firstScalar) {
                        continue
                    }
                }
                seenDomains.insert(rawDomain.lowercased())
            }
        }

        for domain in seenDomains {
            if isWhitelistedDomain(domain) { continue }
            if isHighRiskShortener(domain) {
                signals.hasShortener = true
            } else {
                signals.hasNonWhitelistDomain = true
                if isSuspiciousShortRandomDomain(domain) {
                    signals.hasSuspiciousShortRandomDomain = true
                }
            }
        }

        // Detect obfuscated domains (e.g. `a.b6v[.]cn`, `xxx . com`, `xxx点com`, `a。b6v。cn`)
        // Explicitly ignores normal English sentence punctuation (`art. me`, `Thank you . Me`, `OC。To`, `8点live`).
        for match in obfuscatedDomainRegex.matches(in: cleaned, range: fullRange) {
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: cleaned) else { continue }
            let rawToken = String(cleaned[r])
            let token = rawToken.lowercased()
            let tokenRange = NSRange(location: 0, length: (token as NSString).length)
            let isActuallyObfuscated = explicitObfuscatedDotRegex.firstMatch(in: token, range: tokenRange) != nil
            if isActuallyObfuscated {
                let normalizedRaw = rawToken
                    .replacingOccurrences(of: "点", with: ".")
                    .replacingOccurrences(of: "點", with: ".")
                    .replacingOccurrences(of: "。", with: ".")
                    .replacingOccurrences(of: "．", with: ".")
                    .replacingOccurrences(of: "[.]", with: ".")
                    .replacingOccurrences(of: "(.)", with: ".")
                    .replacingOccurrences(of: "【.】", with: ".")
                    .replacingOccurrences(of: "{.}", with: ".")
                    .replacingOccurrences(of: "(dot)", with: ".")
                    .replacingOccurrences(of: "(点)", with: ".")
                    .replacingOccurrences(of: " ", with: "")
                    .replacingOccurrences(of: "\t", with: "")
                let rawLabels = normalizedRaw.split(separator: ".").map(String.init)
                let normalizedDomain = normalizedRaw.lowercased()
                let hasBracketObfuscation = bracketObfuscationRegex.firstMatch(in: rawToken, range: NSRange(location: 0, length: (rawToken as NSString).length)) != nil
                if let rawTLD = rawLabels.last {
                    let lowerTLD = rawTLD.lowercased()
                    if wordLikeTLDSet.contains(lowerTLD) {
                        // Reject capitalized sentence-start words (`OC。To`, `Ch1。One`, `Thank you . Me`).
                        if let firstScalar = rawTLD.unicodeScalars.first,
                           CharacterSet.uppercaseLetters.contains(firstScalar) {
                            continue
                        }
                        // For 2-label matches with English-word TLDs, require explicit bracket obfuscation (`[.]`/`(.)`),
                        // rejecting CJK time phrases (`8点live`) and spaced sentence periods (`thank you . me`).
                        if rawLabels.count < 3 && !hasBracketObfuscation {
                            continue
                        }
                    }
                }
                // Reject Chinese time-of-day expressions (`8点com` / `12点live`) where the preceding label is pure digits.
                if (rawToken.contains("点") || rawToken.contains("點")),
                   rawLabels.count == 2,
                   rawLabels[0].allSatisfy(\.isNumber) {
                    continue
                }
                if !isWhitelistedDomain(normalizedDomain) {
                    signals.hasObfuscatedDomain = true
                    if isSuspiciousShortRandomDomain(normalizedDomain) {
                        signals.hasSuspiciousShortRandomDomain = true
                    }
                }
            }
        }
        return signals
    }

    private static func isBenignAuxiliaryChapterTitle(_ title: String) -> Bool {
        let normalizedTitle = normalize(title)
        guard !normalizedTitle.isEmpty else { return false }
        return auxiliaryChapterCues.contains { normalizedTitle.contains($0) }
    }

    /// Detects disposable black-market jump domains like `a.b6v.cn`, `m.k9x.cc`, `v1.8a2.xyz`:
    /// short 2–5 char primary label mixing both ASCII letters and digits.
    private static func isSuspiciousShortRandomDomain(_ domain: String) -> Bool {
        let labels = domain.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return false }
        let tld = labels[labels.count - 1]
        if labels.count == 2 && wordLikeTLDSet.contains(tld) {
            return false
        }
        let rootLabel = labels[labels.count - 2]
        guard rootLabel.count >= 2 && rootLabel.count <= 5 else { return false }
        let nsRoot = rootLabel as NSString
        if benignChapterTokenRegex.firstMatch(in: rootLabel, range: NSRange(location: 0, length: nsRoot.length)) != nil {
            return false
        }
        let hasLetter = rootLabel.unicodeScalars.contains { ($0.value >= 97 && $0.value <= 122) }
        let hasDigit = rootLabel.unicodeScalars.contains { ($0.value >= 48 && $0.value <= 57) }
        return hasLetter && hasDigit
    }

    private static func isWhitelistedDomain(_ host: String) -> Bool {
        for allowed in creatorWhitelistDomains {
            if host == allowed || host.hasSuffix("." + allowed) {
                return true
            }
        }
        return false
    }

    private static func isHighRiskShortener(_ host: String) -> Bool {
        for shortener in highRiskShortenerDomains {
            if host == shortener || host.hasSuffix("." + shortener) {
                return true
            }
        }
        return false
    }

    private struct TagAnalysis {
        var spamStuffedMultiSegmentCount = 0
        var benignMultiSegmentCount = 0
        var maxSpamSegments = 0
        var suspiciousTripleSegmentWithPromo = false
        var toolTagHits = 0
    }

    private static let benignLanguageSynonymTokens: Set<String> = [
        "中文", "中国语", "中國語", "中国語", "chinese", "简体", "簡體", "繁体", "繁體",
        "简体中文", "繁體中文", "汉语", "漢語", "国语", "國語", "华语", "華語",
        "日本語", "日本语", "japanese", "jp", "english", "en", "英文", "英语", "英語",
        "한국어", "korean", "kr", "韩文", "韓文", "韩语", "韓語",
    ]

    private static func tagContainsSpamCue(_ normalizedTag: String, segments: [String]) -> Bool {
        let compactTag = stripInterstitialPunctuation(normalizedTag)
        for seg in segments {
            if toolSpamTags.contains(seg) || toolSpamTags.contains(where: { $0.count >= 3 && seg.contains($0) }) {
                return true
            }
        }
        if countPhraseHits(in: normalizedTag, compact: compactTag, phrases: hardStorefrontPhrases) > 0
            || countPhraseHits(in: normalizedTag, compact: compactTag, phrases: explicitBlackMarketPhrases) > 0
            || countPhraseHits(in: normalizedTag, compact: compactTag, phrases: promoCTAPhrases) > 0
            || countPhraseHits(in: normalizedTag, compact: compactTag, phrases: privateChannelPhrases) > 0
            || countPhraseHits(in: normalizedTag, compact: compactTag, phrases: resourceScamPhrases) > 0 {
            return true
        }
        return false
    }

    private static func analyzeTags(_ tags: [String]) -> TagAnalysis {
        var result = TagAnalysis()
        for rawTag in tags {
            let normalized = normalize(rawTag)
            guard !normalized.isEmpty else { continue }
            if toolSpamTags.contains(normalized) {
                result.toolTagHits += 1
            } else if toolSpamTags.contains(where: { $0.count >= 3 && normalized.contains($0) }) {
                result.toolTagHits += 1
            }

            let segments = normalized
                .components(separatedBy: tagSeparatorSet)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if segments.count >= 4 {
                // Multilingual language-synonym tags (e.g. `中文/中国语/Chinese/中國語/中国語`) are always benign.
                let languageMatches = segments.filter { benignLanguageSynonymTokens.contains($0) }.count
                if languageMatches * 2 >= segments.count {
                    continue
                }
                if tagContainsSpamCue(normalized, segments: segments) {
                    result.spamStuffedMultiSegmentCount += 1
                    result.maxSpamSegments = max(result.maxSpamSegments, segments.count)
                } else {
                    result.benignMultiSegmentCount += 1
                }
            } else if segments.count == 3, normalized.count >= 20 {
                let hasPromoSegment = segments.contains { seg in
                    toolSpamTags.contains(seg) || promoCTAPhrases.contains(where: { seg.contains($0) })
                }
                if hasPromoSegment {
                    result.suspiciousTripleSegmentWithPromo = true
                }
            }
        }
        return result
    }

    private static func countPhraseHits(in normalizedText: String, compact: String, phrases: [String]) -> Int {
        guard !normalizedText.isEmpty else { return 0 }
        var hits = 0
        for phrase in phrases {
            if normalizedText.contains(phrase) {
                hits += 1
            } else if phrase.count >= 3 {
                let compactPhrase = stripInterstitialPunctuation(phrase)
                if compactPhrase.count >= 3 && compact.contains(compactPhrase) {
                    hits += 1
                }
            }
        }
        return hits
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        let ns = text as NSString
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func stripZeroWidth(_ text: String) -> String {
        String(text.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD:
                return false
            default:
                return true
            }
        })
    }

    private static func stripInterstitialPunctuation(_ text: String) -> String {
        String(text.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !CharacterSet.punctuationCharacters.contains(scalar)
                && !CharacterSet.symbols.contains(scalar)
        })
    }

    private static func normalize(_ text: String) -> String {
        stripZeroWidth(text)
            .precomposedStringWithCompatibilityMapping
            .lowercased()
    }

    private static func decodeBase64Lines(_ b64: String) -> [String] {
        guard let data = Data(base64Encoded: b64),
              let decoded = String(data: data, encoding: .utf8) else {
            return []
        }
        return decoded
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
