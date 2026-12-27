import CryptoKit
import Foundation
import os
import Security

/// Exact Pixiv OAuth protocol constants (PERMANENT PROTOCOL WHITELIST — required by Pixiv API).
public enum PixivProtocolConstants {
    public static let clientId = "MOBrBDS8blbauoSck0ZfDbtuzpyT"
    public static let clientSecret = "lsACyCD94FhDUtGTXi3QzcFE2uU1hqtDaKeqrdwj"
    public static let hashSalt = "28c1fdd170a5204386cb1313c7077b34f83e4aaf4aa829ce78c231e05b0bae2c"
    public static let redirectURI = "https://app-api.pixiv.net/web/v1/users/auth/pixiv/callback"

    public static let oauthUserAgent = "PixivAndroidApp/5.0.155 (Android 6.0; Pixel C)"
    public static let apiUserAgent = "PixivAndroidApp/5.0.155 (Android 10.0; Pixel C)"
    public static let appOS = "Android"
    public static let oauthAppOSVersion = "Android 6.0"
    public static let apiAppOSVersion = "Android 10.0"
    public static let appVersion = "5.0.166"

    private static let hexChars: [UInt8] = Array("0123456789abcdef".utf8)
    private static let cachedClientTimeHash = OSAllocatedUnfairLock<(epochSecond: Int64, time: String, hash: String)>(
        initialState: (Int64.min, "", "")
    )

    // 用户决策：X-Client-Time 必须强制使用 UTC 时区，防止非标准时区下鉴权签名失效。
    public static func clientTimeAndHash(date: Date = Date()) -> (time: String, hash: String) {
        let epochSecond = Int64(floor(date.timeIntervalSince1970))
        if let hit: (String, String) = cachedClientTimeHash.withLock({ state in
            state.epochSecond == epochSecond ? (state.time, state.hash) : nil
        }) {
            return hit
        }

        var t = time_t(epochSecond)
        var utc = tm()
        gmtime_r(&t, &utc)
        let year = Int(utc.tm_year) + 1900
        let month = Int(utc.tm_mon) + 1
        let day = Int(utc.tm_mday)
        let hour = Int(utc.tm_hour)
        let minute = Int(utc.tm_min)
        let second = Int(utc.tm_sec)
        let zero: UInt8 = 48
        var timeBytes: [UInt8] = [
            zero + UInt8((year / 1000) % 10),
            zero + UInt8((year / 100) % 10),
            zero + UInt8((year / 10) % 10),
            zero + UInt8(year % 10),
            45, // '-'
            zero + UInt8(month / 10),
            zero + UInt8(month % 10),
            45, // '-'
            zero + UInt8(day / 10),
            zero + UInt8(day % 10),
            84, // 'T'
            zero + UInt8(hour / 10),
            zero + UInt8(hour % 10),
            58, // ':'
            zero + UInt8(minute / 10),
            zero + UInt8(minute % 10),
            58, // ':'
            zero + UInt8(second / 10),
            zero + UInt8(second % 10),
            43, 48, 48, 58, 48, 48, // "+00:00"
        ]
        let time = String(decoding: timeBytes, as: UTF8.self)
        timeBytes.append(contentsOf: hashSalt.utf8)
        let digest = Insecure.MD5.hash(data: timeBytes)
        var hashBytes: [UInt8] = []
        hashBytes.reserveCapacity(32)
        for byte in digest {
            hashBytes.append(hexChars[Int(byte >> 4)])
            hashBytes.append(hexChars[Int(byte & 0x0F)])
        }
        let hash = String(decoding: hashBytes, as: UTF8.self)
        cachedClientTimeHash.withLock { state in
            state = (epochSecond, time, hash)
        }
        return (time, hash)
    }

    public static func baseAPIHeaders(acceptLanguage: String) -> [String: String] {
        let (time, hash) = clientTimeAndHash()
        return [
            "X-Client-Time": time,
            "X-Client-Hash": hash,
            "User-Agent": apiUserAgent,
            "Accept-Language": acceptLanguage,
            "App-OS": appOS,
            "App-OS-Version": apiAppOSVersion,
            "App-Version": appVersion,
            "Host": PixivHosts.appApi,
        ]
    }

    public static func baseOAuthHeaders() -> [String: String] {
        let (time, hash) = clientTimeAndHash()
        return [
            "X-Client-Time": time,
            "X-Client-Hash": hash,
            "User-Agent": oauthUserAgent,
            "Accept-Language": "zh-CN",
            "App-OS": appOS,
            "App-OS-Version": oauthAppOSVersion,
            "App-Version": appVersion,
            "Content-Type": "application/x-www-form-urlencoded",
            "Host": PixivHosts.oauth,
        ]
    }
}

public enum PixivPKCE {
    private static let charset = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func generateCodeVerifier(length: Int = 128) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        return String(bytes.map { charset[Int($0) % charset.count] })
    }

    public static func codeChallenge(for verifier: String) -> String {
        let digest = Data(SHA256.hash(data: Data(verifier.utf8)))
        return digest.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public enum AuthError: Error, LocalizedError, Sendable {
    case notLoggedIn
    case missingCodeVerifier
    case invalidCallbackURL
    case oauthFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "Not logged in"
        case .missingCodeVerifier: return "Missing PKCE code_verifier"
        case .invalidCallbackURL: return "Missing authorization code in callback URL"
        case .oauthFailed(let msg): return msg
        }
    }
}

/// Actor managing Pixiv accounts, PKCE OAuth login, refresh-token login, and single-flight
/// concurrent token refresh backed directly by `AccountStore` (`account.db`).
public actor AuthSessionManager {
    public struct ActiveAccountScopeSnapshot: Equatable, Sendable {
        public let isDemoMode: Bool
        public let userId: String?
        public let accountCount: Int
        public let accountStoreReadable: Bool
        public let epoch: UInt64

        public var scopeKey: String {
            let uid = (userId?.isEmpty == false) ? userId! : "guest"
            return "\(isDemoMode ? "demo" : "live"):\(uid)"
        }

        /// Compares effective active session ownership (`accountStoreReadable`, `isDemoMode`, `userId`, `epoch`),
        /// intentionally ignoring background `accountCount` changes when an inactive secondary account is added/deleted.
        public func matchesActiveSession(_ other: ActiveAccountScopeSnapshot) -> Bool {
            accountStoreReadable
                && other.accountStoreReadable
                && isDemoMode == other.isDemoMode
                && userId == other.userId
                && epoch == other.epoch
        }

        /// Stable per-account persistence key (`"user:<id>"` or `"guest"`), returning `nil` when the account
        /// store failed to load so callers fail closed instead of leaking state into the guest bucket.
        public var persistenceAccountKey: String? {
            guard accountStoreReadable else { return nil }
            return BrowsingStatsAccountScope.key(forUserId: userId)
        }
    }

    private let accountStore: AccountStore
    private let settings: AppSettingsStore
    private let network: PixivNetworkEngine

    private var cachedAccounts: [AccountRecord] = []
    private var accountStoreReadable = true
    private var scopeEpoch: UInt64 = 0
    private let scopeLock = NSLock()
    private nonisolated(unsafe) var _activeScopeSnapshot: ActiveAccountScopeSnapshot
    private var activeCodeVerifier: String?
    private var inFlightRefreshes: [String: Task<AccountRecord, Error>] = [:]
    private var lastRefreshDate: Date?

    /// Testability hook allowing unit tests to override the token endpoint call without hitting live Pixiv.
    public var tokenRequestOverride: (@Sendable ([String: String]) async throws -> Data)?

    public init(accountStore: AccountStore, settings: AppSettingsStore, network: PixivNetworkEngine) {
        self.accountStore = accountStore
        self.settings = settings
        self.network = network
        let initialAccounts: [AccountRecord]
        let readable: Bool
        if settings.isDemoMode {
            initialAccounts = Self.demoAccounts()
            readable = true
        } else if let loaded = try? accountStore.allAccounts() {
            initialAccounts = loaded
            readable = true
        } else {
            initialAccounts = []
            readable = false
        }
        self.cachedAccounts = initialAccounts
        self.accountStoreReadable = readable
        let initialUid: String?
        if !initialAccounts.isEmpty {
            let idx = min(max(0, settings.accountSelectIndex), initialAccounts.count - 1)
            initialUid = initialAccounts[idx].userId
        } else {
            initialUid = nil
        }
        let initialScope = ActiveAccountScopeSnapshot(
            isDemoMode: settings.isDemoMode,
            userId: initialUid,
            accountCount: initialAccounts.count,
            accountStoreReadable: readable,
            epoch: 0
        )
        self._activeScopeSnapshot = initialScope
        SmartFilterScopeBridge.updateAccountKey(initialScope.persistenceAccountKey)
        if !settings.isDemoMode {
            if readable {
                GlanceIllustStore.syncSharedActiveOwner(
                    userId: initialUid,
                    glanceDatabasePath: accountStore.glanceDatabasePath,
                    appGroupDefaults: settings.appGroupDefaults
                )
            } else {
                GlanceIllustStore.invalidateSharedActiveOwner(
                    glanceDatabasePath: accountStore.glanceDatabasePath,
                    appGroupDefaults: settings.appGroupDefaults
                )
            }
        }
    }

    /// Lock-protected synchronous snapshot of the currently active account identity and epoch,
    /// avoiding async actor hops or index-clamping races when capturing account ownership for persistence.
    public nonisolated var activeScopeSnapshot: ActiveAccountScopeSnapshot {
        scopeLock.withLock { _activeScopeSnapshot }
    }

    private func publishScopeSnapshot(incrementEpoch: Bool = true, forceEpochIncrement: Bool = false) {
        let nextIsDemo = settings.isDemoMode
        let uid: String?
        if !cachedAccounts.isEmpty {
            let idx = min(max(0, settings.accountSelectIndex), cachedAccounts.count - 1)
            uid = cachedAccounts[idx].userId
        } else {
            uid = nil
        }
        let prev = scopeLock.withLock { _activeScopeSnapshot }
        let identityChanged = nextIsDemo != prev.isDemoMode
            || uid != prev.userId
            || accountStoreReadable != prev.accountStoreReadable
        if incrementEpoch && (forceEpochIncrement || identityChanged) {
            scopeEpoch &+= 1
        }
        let snap = ActiveAccountScopeSnapshot(
            isDemoMode: nextIsDemo,
            userId: uid,
            accountCount: cachedAccounts.count,
            accountStoreReadable: accountStoreReadable,
            epoch: scopeEpoch
        )
        scopeLock.withLock {
            _activeScopeSnapshot = snap
        }
        SmartFilterScopeBridge.updateAccountKey(snap.persistenceAccountKey)
        if !nextIsDemo {
            if accountStoreReadable {
                GlanceIllustStore.syncSharedActiveOwner(
                    userId: uid,
                    glanceDatabasePath: accountStore.glanceDatabasePath,
                    appGroupDefaults: settings.appGroupDefaults
                )
            } else {
                GlanceIllustStore.invalidateSharedActiveOwner(
                    glanceDatabasePath: accountStore.glanceDatabasePath,
                    appGroupDefaults: settings.appGroupDefaults
                )
            }
        }
    }

    /// Automatically retries loading persisted accounts if startup occurred while Keychain
    /// was temporarily unavailable (e.g. pre-first-unlock iOS app prewarming), healing the
    /// session instead of leaving the user stuck logged out until force-quit.
    @discardableResult
    public func recoverAccountsIfUnreadable() -> Bool {
        guard !accountStoreReadable, !settings.isDemoMode else { return accountStoreReadable }
        guard let loaded = try? accountStore.allAccounts() else { return false }
        cachedAccounts = loaded
        accountStoreReadable = true
        if settings.accountSelectIndex >= cachedAccounts.count {
            settings.accountSelectIndex = max(0, cachedAccounts.count - 1)
        }
        publishScopeSnapshot(forceEpochIncrement: true)
        NotificationCenter.default.postOnMain(name: .pixapAccountDidChange)
        return true
    }

    public func allAccounts() -> [AccountRecord] {
        _ = recoverAccountsIfUnreadable()
        return cachedAccounts
    }

    public func activeIndex() -> Int {
        _ = recoverAccountsIfUnreadable()
        guard !cachedAccounts.isEmpty else { return 0 }
        return min(max(0, settings.accountSelectIndex), cachedAccounts.count - 1)
    }

    public func activeAccount() -> AccountRecord? {
        _ = recoverAccountsIfUnreadable()
        guard !cachedAccounts.isEmpty else { return nil }
        return cachedAccounts[activeIndex()]
    }

    public func isLoggedIn() -> Bool {
        activeAccount() != nil
    }

    public func selectAccount(at index: Int) {
        guard cachedAccounts.indices.contains(index) else { return }
        if !settings.isDemoMode && cachedAccounts[index].userId != activeAccount()?.userId {
            // Invalidate shared widget ownership BEFORE switching active index so WidgetKit can never read old records mid-switch.
            GlanceIllustStore.invalidateSharedActiveOwner(
                glanceDatabasePath: accountStore.glanceDatabasePath,
                appGroupDefaults: settings.appGroupDefaults
            )
        }
        settings.accountSelectIndex = index
        publishScopeSnapshot()
        NotificationCenter.default.postOnMain(name: .pixapAccountDidChange)
    }

    public func deleteAccount(id: Int) throws {
        let previousActiveUserId = activeAccount()?.userId
        let removedActiveAccount = cachedAccounts.contains { $0.id == id && $0.userId == previousActiveUserId }
        if !settings.isDemoMode && removedActiveAccount {
            GlanceIllustStore.invalidateSharedActiveOwner(
                glanceDatabasePath: accountStore.glanceDatabasePath,
                appGroupDefaults: settings.appGroupDefaults
            )
        }
        let removedKeys = cachedAccounts
            .filter { $0.id == id }
            .map { Self.refreshIsolationKey(for: $0) }
        for key in removedKeys {
            inFlightRefreshes.removeValue(forKey: key)?.cancel()
        }
        if settings.isDemoMode {
            cachedAccounts.removeAll { $0.id == id }
        } else {
            try accountStore.delete(id: id)
            if let reloaded = try? accountStore.allAccounts() {
                cachedAccounts = reloaded
                accountStoreReadable = true
            } else {
                cachedAccounts.removeAll { $0.id == id }
                if cachedAccounts.isEmpty {
                    // Underlying store is still unreadable (another account's Keychain item failed);
                    // stay fail-closed instead of treating an unknown state as guest.
                    accountStoreReadable = false
                }
            }
        }
        if !removedActiveAccount,
           let previousActiveUserId,
           let preservedIdx = cachedAccounts.firstIndex(where: { $0.userId == previousActiveUserId }) {
            // Preserve the active account's index if an earlier inactive account was deleted above it.
            settings.accountSelectIndex = preservedIdx
        } else if settings.accountSelectIndex >= cachedAccounts.count {
            settings.accountSelectIndex = max(0, cachedAccounts.count - 1)
        }
        publishScopeSnapshot(forceEpochIncrement: removedActiveAccount)
        NotificationCenter.default.postOnMain(name: .pixapAccountDidChange)
    }

    public func logoutAll() throws {
        let hadAccounts = !cachedAccounts.isEmpty || activeScopeSnapshot.userId != nil
        if !settings.isDemoMode && hadAccounts {
            GlanceIllustStore.invalidateSharedActiveOwner(
                glanceDatabasePath: accountStore.glanceDatabasePath,
                appGroupDefaults: settings.appGroupDefaults
            )
        }
        for (_, task) in inFlightRefreshes {
            task.cancel()
        }
        inFlightRefreshes.removeAll()
        if settings.isDemoMode {
            cachedAccounts = []
        } else {
            try accountStore.deleteAll()
            cachedAccounts = []
            accountStoreReadable = true
        }
        settings.accountSelectIndex = 0
        publishScopeSnapshot(forceEpochIncrement: hadAccounts)
        NotificationCenter.default.postOnMain(name: .pixapAccountDidChange)
    }

    // MARK: - PKCE Login & Token Exchange

    public func generateLoginURL(create: Bool = false) -> String {
        let verifier = PixivPKCE.generateCodeVerifier(length: 128)
        activeCodeVerifier = verifier
        let challenge = PixivPKCE.codeChallenge(for: verifier)
        if create {
            return "https://\(PixivHosts.appApi)/web/v1/provisional-accounts/create?code_challenge=\(challenge)&code_challenge_method=S256&client=pixiv-android"
        } else {
            return "https://\(PixivHosts.appApi)/web/v1/login?code_challenge=\(challenge)&code_challenge_method=S256&client=pixiv-android"
        }
    }

    public func completeOAuth(callbackURLString: String) async throws -> AccountRecord {
        guard let components = URLComponents(string: callbackURLString),
              let code = components.queryItems?.first(where: { $0.name == "code" })?.value,
              !code.isEmpty else {
            throw AuthError.invalidCallbackURL
        }
        guard let verifier = activeCodeVerifier, !verifier.isEmpty else {
            throw AuthError.missingCodeVerifier
        }
        activeCodeVerifier = nil
        return try await exchangeAuthorizationCode(code, verifier: verifier)
    }

    public func exchangeAuthorizationCode(_ code: String, verifier: String) async throws -> AccountRecord {
        let params: [String: String] = [
            "code": code,
            "redirect_uri": PixivProtocolConstants.redirectURI,
            "grant_type": "authorization_code",
            "include_policy": "true",
            "client_id": PixivProtocolConstants.clientId,
            "code_verifier": verifier,
            "client_secret": PixivProtocolConstants.clientSecret,
        ]
        let record = try await performTokenExchange(params: params)
        return try saveAuthenticatedAccount(record)
    }

    public func loginWithRefreshToken(_ refreshToken: String) async throws -> AccountRecord {
        let trimmed = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AuthError.oauthFailed("Refresh token is empty")
        }
        let params: [String: String] = [
            "client_id": PixivProtocolConstants.clientId,
            "client_secret": PixivProtocolConstants.clientSecret,
            "grant_type": "refresh_token",
            "refresh_token": trimmed,
            "include_policy": "true",
        ]
        let record = try await performTokenExchange(params: params)
        return try saveAuthenticatedAccount(record)
    }

    /// Single-flight token refresh isolated per `userId`: concurrent callers for the same account
    /// passing the same stale `failedAccessToken` share a single `/auth/token` network call and
    /// only receive the refreshed `AccountRecord` after persistence and `cachedAccounts` update complete.
    public func refreshActiveAccountIfNeeded(failedAccessToken: String?) async throws -> AccountRecord {
        guard let current = activeAccount() else {
            throw AuthError.notLoggedIn
        }
        if settings.isDemoMode {
            return current
        }
        // If another request already refreshed this account's token, immediately return the fresh one!
        if let failedAccessToken, !failedAccessToken.isEmpty, current.accessToken != failedAccessToken {
            return current
        }
        let isolationKey = Self.refreshIsolationKey(for: current)
        // Coalesce concurrent callers for the same userId only — switching accounts never shares another user's refresh task.
        if let existingTask = inFlightRefreshes[isolationKey] {
            return try await existingTask.value
        }

        let task = Task<AccountRecord, Error> { [current] in
            try await self.performAndPersistRefresh(for: current)
        }
        inFlightRefreshes[isolationKey] = task
        defer {
            if inFlightRefreshes[isolationKey] == task {
                inFlightRefreshes.removeValue(forKey: isolationKey)
            }
        }
        return try await task.value
    }

    private func performAndPersistRefresh(for account: AccountRecord) async throws -> AccountRecord {
        let params: [String: String] = [
            "client_id": PixivProtocolConstants.clientId,
            "client_secret": PixivProtocolConstants.clientSecret,
            "grant_type": "refresh_token",
            "refresh_token": account.refreshToken,
            "include_policy": "true",
        ]
        var refreshed = try await self.performTokenExchange(params: params)
        try Task.checkCancellation()
        refreshed.id = account.id
        refreshed.deviceToken = account.deviceToken
        refreshed.password = account.password

        lastRefreshDate = Date()
        if !settings.isDemoMode {
            let stillExists = cachedAccounts.contains { existing in
                if let id = account.id {
                    return existing.id == id && (account.userId.isEmpty || existing.userId == account.userId)
                }
                if !account.userId.isEmpty {
                    return existing.userId == account.userId
                }
                return existing.refreshToken == account.refreshToken
            }
            if stillExists {
                try accountStore.update(refreshed)
                if let reloaded = try? accountStore.allAccounts() {
                    cachedAccounts = reloaded
                    accountStoreReadable = true
                } else if let idx = cachedAccounts.firstIndex(where: { existing in
                    if let id = account.id {
                        return existing.id == id && (account.userId.isEmpty || existing.userId == account.userId)
                    }
                    return !account.userId.isEmpty ? existing.userId == account.userId : existing.refreshToken == account.refreshToken
                }) {
                    cachedAccounts[idx] = refreshed
                }
                publishScopeSnapshot(incrementEpoch: false)
                NotificationCenter.default.postOnMain(name: .pixapAccountDidChange)
            }
        }
        return refreshed
    }

    private static func refreshIsolationKey(for account: AccountRecord) -> String {
        if !account.userId.isEmpty {
            return account.userId
        }
        if let id = account.id {
            return "id:\(id)"
        }
        return "anon"
    }

    /// Synchronizes fresh profile metadata (latest avatar URL, display name, account handle)
    /// into a stored account record (e.g. after viewing own profile or healing a stale login avatar URL).
    // 用户决策：个人主页拉取到最新头像后反向同步至账号记录并刷新「更多」页与账号切换器。
    @discardableResult
    public func updateAccountProfileMetadata(
        userId: String,
        userImage: String?,
        name: String? = nil,
        account: String? = nil
    ) -> Bool {
        guard !userId.isEmpty,
              let idx = cachedAccounts.firstIndex(where: { $0.userId == userId }) else {
            return false
        }
        var updated = cachedAccounts[idx]
        var changed = false
        if let userImage, !userImage.isEmpty, updated.userImage != userImage {
            updated.userImage = userImage
            changed = true
        }
        if let name, !name.isEmpty, updated.name != name {
            updated.name = name
            changed = true
        }
        if let account, !account.isEmpty, updated.account != account {
            updated.account = account
            changed = true
        }
        guard changed else { return false }
        if settings.isDemoMode {
            cachedAccounts[idx] = updated
        } else {
            if let rowId = updated.id {
                try? accountStore.updateProfileMetadata(
                    id: rowId,
                    userImage: updated.userImage,
                    name: updated.name,
                    account: updated.account
                )
            }
            if let reloaded = try? accountStore.allAccounts() {
                cachedAccounts = reloaded
            } else {
                cachedAccounts[idx] = updated
            }
        }
        NotificationCenter.default.postOnMain(name: .pixapAccountDidChange)
        return true
    }

    // MARK: - Helpers

    private func saveAuthenticatedAccount(_ record: AccountRecord) throws -> AccountRecord {
        if settings.isDemoMode {
            var next = record
            next.id = (cachedAccounts.compactMap(\.id).max() ?? 0) + 1
            cachedAccounts.removeAll { $0.userId == record.userId }
            cachedAccounts.append(next)
            settings.accountSelectIndex = cachedAccounts.count - 1
            publishScopeSnapshot()
            NotificationCenter.default.postOnMain(name: .pixapAccountDidChange)
            return next
        }
        if record.userId != activeAccount()?.userId {
            GlanceIllustStore.invalidateSharedActiveOwner(
                glanceDatabasePath: accountStore.glanceDatabasePath,
                appGroupDefaults: settings.appGroupDefaults
            )
        }
        let saved = try accountStore.upsertByUserId(record)
        if let reloaded = try? accountStore.allAccounts() {
            cachedAccounts = reloaded
            accountStoreReadable = true
        } else {
            cachedAccounts.removeAll { $0.userId == saved.userId }
            cachedAccounts.append(saved)
            accountStoreReadable = !saved.userId.isEmpty
        }
        if let idx = cachedAccounts.firstIndex(where: { $0.userId == saved.userId }) {
            settings.accountSelectIndex = idx
        }
        publishScopeSnapshot()
        NotificationCenter.default.postOnMain(name: .pixapAccountDidChange)
        return saved
    }

    private func performTokenExchange(params: [String: String]) async throws -> AccountRecord {
        let data: Data
        if let override = tokenRequestOverride {
            data = try await override(params)
        } else {
            guard let url = URL(string: "https://\(PixivHosts.oauth)/auth/token") else {
                throw PixAPTransportError.invalidURL("oauth/auth/token")
            }
            let bodyString = Self.formURLEncoded(params)
            let req = PixAPHTTPRequest(
                method: "POST",
                url: url,
                headers: PixivProtocolConstants.baseOAuthHeaders(),
                body: Data(bodyString.utf8),
                timeout: 25
            )
            let mode = settings.networkMode
            let policy = await network.policyForPixivHost(PixivHosts.oauth, mode: mode)
            let resp = try await network.send(req, policy: policy)
            guard (200..<300).contains(resp.statusCode) else {
                let msg = Self.formatOAuthFailureMessage(
                    statusCode: resp.statusCode,
                    data: resp.data,
                    serverHeader: resp.header("server"),
                    networkMode: mode
                )
                throw AuthError.oauthFailed(msg)
            }
            data = resp.data
        }
        return try Self.parseAccountRecord(from: data)
    }

    public static func parseAccountRecord(from data: Data) throws -> AccountRecord {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AuthError.oauthFailed("Invalid OAuth JSON response")
        }
        let body = (root["response"] as? [String: Any]) ?? root
        guard let accessToken = body["access_token"] as? String,
              let refreshToken = body["refresh_token"] as? String,
              let user = body["user"] as? [String: Any] else {
            throw AuthError.oauthFailed(extractOAuthError(from: data) ?? "Missing OAuth token fields")
        }
        let userId: String
        if let s = user["id"] as? String {
            userId = s
        } else if let n = user["id"] as? Int {
            userId = String(n)
        } else {
            userId = ""
        }
        let profileUrls = user["profile_image_urls"] as? [String: Any]
        let userImage = (profileUrls?["px_170x170"] as? String)
            ?? (profileUrls?["px_50x50"] as? String)
            ?? ""
        let isPremium = (user["is_premium"] as? Bool == true || (user["is_premium"] as? Int ?? 0) != 0) ? 1 : 0
        let isMailAuth = (user["is_mail_authorized"] as? Bool == true || (user["is_mail_authorized"] as? Int ?? 0) != 0) ? 1 : 0
        let xRestrict = user["x_restrict"] as? Int ?? 0

        return AccountRecord(
            id: nil,
            accessToken: accessToken,
            refreshToken: refreshToken,
            deviceToken: (body["device_token"] as? String) ?? "",
            userId: userId,
            userImage: userImage,
            name: (user["name"] as? String) ?? "",
            password: "no more",
            account: (user["account"] as? String) ?? "",
            mailAddress: (user["mail_address"] as? String) ?? "",
            isPremium: isPremium,
            xRestrict: xRestrict,
            isMailAuthorized: isMailAuth
        )
    }

    private static func looksLikeHTMLErrorPage(_ data: Data) -> Bool {
        guard let preview = String(data: data.prefix(512), encoding: .utf8)?.lowercased() else {
            return false
        }
        return preview.contains("<html") || preview.contains("<!doctype")
    }

    // 用户决策：遇到非 JSON 的 HTTP 403 / 5xx HTML 错误页时，剥离原始 HTML 并在错误提示中附带当前网络模式与响应 Server 信息，便于区分网络环境与服务端异常。
    public static func formatOAuthFailureMessage(
        statusCode: Int,
        data: Data,
        serverHeader: String?,
        networkMode: NetworkMode
    ) -> String {
        if let extracted = extractOAuthError(from: data) {
            return extracted
        }
        if statusCode == 403 || ((502...504).contains(statusCode) && looksLikeHTMLErrorPage(data)) {
            let trimmedServer = serverHeader?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let serverLabel = trimmedServer.isEmpty ? "unknown" : trimmedServer
            let modeLabel = networkMode == .standard ? "standard" : "compat"
            return "OAuth failed (HTTP \(statusCode), mode: \(modeLabel), server: \(serverLabel))"
        }
        return "OAuth failed (HTTP \(statusCode))"
    }

    private static func extractOAuthError(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let errors = obj["errors"] as? [String: Any],
           let sys = errors["system"] as? [String: Any],
           let msg = sys["message"] as? String {
            return msg
        }
        if let err = obj["error"] as? String { return err }
        if let msg = obj["message"] as? String { return msg }
        return nil
    }

    public static func formURLEncoded(_ params: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params.sorted(by: { $0.key < $1.key }).map { k, v in
            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }

    public static func demoAccounts() -> [AccountRecord] {
        [
            AccountRecord(
                id: 1,
                accessToken: "",
                refreshToken: "",
                deviceToken: "",
                userId: "1",
                userImage: DemoGalleryCatalog.avatars[0].primaryURLString,
                name: "凪咲ハル",
                password: "no more",
                account: "nagisaki_haru",
                mailAddress: "haru.nagisaki@pixiv.example",
                isPremium: 0,
                xRestrict: 0,
                isMailAuthorized: 1
            ),
            AccountRecord(
                id: 2,
                accessToken: "",
                refreshToken: "",
                deviceToken: "",
                userId: "2",
                userImage: DemoGalleryCatalog.avatars[1].primaryURLString,
                name: "小鳥遊みお",
                password: "no more",
                account: "takanashi_mio",
                mailAddress: "mio.takanashi@pixiv.example",
                isPremium: 0,
                xRestrict: 0,
                isMailAuthorized: 1
            ),
        ]
    }
}
