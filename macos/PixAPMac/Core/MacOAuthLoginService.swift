import AppKit
import AuthenticationServices
import Foundation
import PixAPCore

/// Native macOS PKCE OAuth login coordinator using `ASWebAuthenticationSession`
/// and `PixAPCore.AuthSessionManager`.
@MainActor
final class MacOAuthLoginService: NSObject, ASWebAuthenticationPresentationContextProviding {
    enum LoginServiceError: LocalizedError {
        case invalidLoginURL
        case cancelled
        case missingCallbackURL

        var errorDescription: String? {
            switch self {
            case .invalidLoginURL:
                return "Unable to construct Pixiv OAuth login URL."
            case .cancelled:
                return "Login cancelled."
            case .missingCallbackURL:
                return "Missing OAuth callback URL."
            }
        }
    }

    private var activeSession: ASWebAuthenticationSession?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSWindow()
    }

    /// Launches a native macOS `ASWebAuthenticationSession` for Pixiv PKCE login (`pixiv://account/login`)
    /// and exchanges the authorization code through `AuthSessionManager`.
    func signIn(using auth: AuthSessionManager, createAccount: Bool = false) async throws -> AccountRecord {
        let hasExistingAccount = await auth.isLoggedIn()
        let loginURLString = await auth.generateLoginURL(create: createAccount)
        guard let loginURL = URL(string: loginURLString), !loginURLString.isEmpty else {
            throw LoginServiceError.invalidLoginURL
        }

        let callbackURL = try await startWebAuthenticationSession(
            url: loginURL,
            prefersEphemeralSession: hasExistingAccount
        )
        return try await auth.completeOAuth(callbackURLString: callbackURL.absoluteString)
    }

    func signInWithRefreshToken(_ token: String, using auth: AuthSessionManager) async throws -> AccountRecord {
        try await auth.loginWithRefreshToken(token)
    }

    func switchAccount(to account: AccountRecord, using auth: AuthSessionManager) async {
        let accounts = await auth.allAccounts()
        if let index = accounts.firstIndex(where: { existing in
            if let id = account.id, let existingId = existing.id {
                return id == existingId
            }
            return !account.userId.isEmpty && existing.userId == account.userId
        }) {
            await auth.selectAccount(at: index)
        }
    }

    func removeAccount(_ account: AccountRecord, using auth: AuthSessionManager) async throws {
        if let id = account.id {
            try await auth.deleteAccount(id: id)
            return
        }
        let accounts = await auth.allAccounts()
        if let matched = accounts.first(where: { $0.userId == account.userId }),
           let matchedId = matched.id {
            try await auth.deleteAccount(id: matchedId)
        }
    }

    func cancelActiveSession() {
        activeSession?.cancel()
        activeSession = nil
    }

    // MARK: - Private

    private func startWebAuthenticationSession(
        url: URL,
        prefersEphemeralSession: Bool
    ) async throws -> URL {
        cancelActiveSession()

        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: "pixiv"
            ) { [weak self] callbackURL, error in
                Task { @MainActor in
                    self?.activeSession = nil
                    if let callbackURL {
                        continuation.resume(returning: callbackURL)
                    } else if let authError = error as? ASWebAuthenticationSessionError,
                              authError.code == .canceledLogin {
                        continuation.resume(throwing: LoginServiceError.cancelled)
                    } else if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(throwing: LoginServiceError.missingCallbackURL)
                    }
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = prefersEphemeralSession
            self.activeSession = session

            if !session.start() {
                self.activeSession = nil
                continuation.resume(throwing: LoginServiceError.invalidLoginURL)
            }
        }
    }
}
