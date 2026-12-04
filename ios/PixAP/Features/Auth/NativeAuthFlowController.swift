import AuthenticationServices
import PixAPCore
import SwiftUI
import UIKit
import WebKit

// MARK: - Native OOBE Controller (Language + Network Setup)

final class NativeOOBEViewController: UIHostingController<NativeOOBEView> {
    init(onComplete: @escaping () -> Void) {
        let model = NativeOOBEModel(onComplete: onComplete)
        super.init(rootView: NativeOOBEView(model: model))
        modalPresentationStyle = UIDevice.current.isPadOrMac ? .formSheet : .fullScreen
        if UIDevice.current.isPadOrMac {
            preferredContentSize = CGSize(width: 540, height: 640)
        }
        isModalInPresentation = true
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("Use init(onComplete:)")
    }
}

@MainActor
final class NativeOOBEModel: ObservableObject {
    struct LanguageOption: Identifiable {
        let index: Int
        let title: String
        let subtitle: String
        var id: Int { index }
    }

    struct NetworkOption: Identifiable {
        let code: String
        let title: String
        let detail: String
        let symbol: String
        var id: String { code }
    }

    static let languages: [LanguageOption] = [
        .init(index: 1, title: "简体中文", subtitle: "Simplified Chinese"),
        .init(index: 2, title: "繁體中文", subtitle: "Traditional Chinese"),
        .init(index: 0, title: "English", subtitle: "English (US)"),
        .init(index: 3, title: "日本語", subtitle: "Japanese"),
        .init(index: 4, title: "한국어", subtitle: "Korean"),
    ]

    static let networkModes: [NetworkOption] = [
        .init(code: "standard", title: "标准连接", detail: "直接通过系统网络或代理访问 Pixiv", symbol: "network"),
        .init(code: "compat", title: "兼容直连", detail: "启用内置兼容连接方式，适合直连受限环境", symbol: "bolt.shield"),
        .init(code: "ech", title: "ECH 增强连接", detail: "使用加密客户端问候（ECH）建立直连", symbol: "lock.shield"),
    ]

    @Published var step = 0
    @Published var selectedLanguage: Int = 1
    @Published var selectedNetworkMode: String = "ech"
    @Published var isBusy = false

    private let onComplete: () -> Void

    init(onComplete: @escaping () -> Void) {
        self.onComplete = onComplete
        loadState()
    }

    private func loadState() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let state = await NativeCoreService.shared.fetchOOBEState()
            self.selectedLanguage = state.languageNum
            self.selectedNetworkMode = state.networkMode.rawValue
        }
    }

    func selectLanguage(_ index: Int) {
        selectedLanguage = index
        NativeCoreService.shared.setLanguage(index: index)
    }

    func selectNetworkMode(_ code: String) {
        selectedNetworkMode = code
        if let mode = NetworkMode(rawValue: code) {
            Task {
                await NativeCoreService.shared.setNetworkMode(mode)
            }
        }
    }

    func advance() {
        if step == 0 {
            selectLanguage(selectedLanguage)
            withAnimation(.spring(duration: 0.34, bounce: 0.08)) {
                step = 1
            }
        } else {
            isBusy = true
            NativeCoreService.shared.completeOOBE()
            isBusy = false
            onComplete()
        }
    }
}

// 用户决策：App 图标、README、OOBE 与登录界面全面统一采用 V4 精修版自适应亮暗色品牌图标。
private struct PixAPBrandIconBadge: View {
    let size: CGFloat

    var body: some View {
        let radius = size * 0.225
        Image("PixAPBrandIcon")
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.16), radius: size * 0.16, y: size * 0.07)
    }
}

struct NativeOOBEView: View {
    @ObservedObject var model: NativeOOBEModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.step == 0 {
                    languageStep
                        .transition(.asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .leading)))
                } else {
                    networkStep
                        .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)))
                }

                Divider()
                HStack {
                    if model.step > 0 {
                        Button("上一步") {
                            withAnimation(.spring(duration: 0.32, bounce: 0.08)) {
                                model.step = 0
                            }
                        }
                        .disabled(model.isBusy)
                    }
                    Spacer()
                    Button {
                        model.advance()
                    } label: {
                        HStack(spacing: 6) {
                            Text(model.step == 0 ? "下一步" : "完成")
                                .fontWeight(.semibold)
                            Image(systemName: model.step == 0 ? "arrow.right" : "checkmark")
                                .font(.footnote.weight(.bold))
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(model.isBusy)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .background(Color.pixapGroupedBackground)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var languageStep: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    PixAPBrandIconBadge(size: 76)
                        .padding(.bottom, 2)
                    Text("选择语言")
                        .font(.title2.weight(.bold))
                    Text("选择后将立即应用于界面与翻译策略")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .listRowBackground(Color.clear)
            }

            Section {
                ForEach(NativeOOBEModel.languages) { option in
                    Button {
                        model.selectLanguage(option.index)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                    .foregroundStyle(.primary)
                                    .font(.body.weight(.medium))
                                Text(option.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if model.selectedLanguage == option.index {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                                    .font(.title3)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground)
    }

    private var networkStep: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    PixAPBrandIconBadge(size: 72)
                        .padding(.bottom, 2)
                    Text("网络连接方式")
                        .font(.title2.weight(.bold))
                    Text("随时可以在「更多 → 网络设置」中调整")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .listRowBackground(Color.clear)
            }

            Section {
                ForEach(NativeOOBEModel.networkModes) { option in
                    Button {
                        model.selectNetworkMode(option.code)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.symbol)
                                .font(.title3)
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                    .foregroundStyle(.primary)
                                    .font(.body.weight(.medium))
                                Text(option.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if model.selectedNetworkMode == option.code {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                                    .font(.title3)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground)
    }
}

// MARK: - Native Login Controller (OAuth + Token + ASWebAuthenticationSession)

final class NativeLoginViewController: UIHostingController<NativeLoginView> {
    init(onLoginSuccess: @escaping () -> Void) {
        let model = NativeLoginModel(onLoginSuccess: onLoginSuccess)
        super.init(rootView: NativeLoginView(model: model))
        model.presenterProvider = { [weak self] in self }
        modalPresentationStyle = UIDevice.current.isPadOrMac ? .formSheet : .pageSheet
        if UIDevice.current.isPadOrMac {
            preferredContentSize = CGSize(width: 480, height: 580)
        }
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("Use init(onLoginSuccess:)")
    }
}

@MainActor
final class NativeLoginModel: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published var showTokenSheet = false
    @Published var tokenInput = ""
    @Published var tokenError: String?
    @Published var isSubmittingToken = false

    private let onLoginSuccess: () -> Void
    private var authSession: ASWebAuthenticationSession?
    var presenterProvider: (() -> UIViewController?)?

    init(onLoginSuccess: @escaping () -> Void) {
        self.onLoginSuccess = onLoginSuccess
        super.init()
    }

    func startOAuth(create: Bool, preferSystemSession: Bool = false) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            let (urlString, usesCompat) = await NativeCoreService.shared.generateLoginURL(create: create)
            self.isBusy = false
            guard let url = URL(string: urlString), !urlString.isEmpty else {
                self.errorMessage = "无法生成登录链接"
                return
            }
            if preferSystemSession {
                self.launchSystemAuthSession(url: url)
            } else {
                self.presentAuthWebView(url: url, usesCompat: usesCompat)
            }
        }
    }

    private func launchSystemAuthSession(url: URL) {
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "pixiv") { [weak self] callbackURL, error in
            guard let self else { return }
            Task { @MainActor in
                self.authSession = nil
                if let callbackURL {
                    self.completeOAuth(callbackURL: callbackURL.absoluteString)
                } else if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                    return
                } else if let error {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        session.start()
    }

    private func presentAuthWebView(url: URL, usesCompat: Bool) {
        guard let presenter = presenterProvider?() else { return }
        let webVC = NativeWebViewController(
            url: url,
            title: "登录 Pixiv",
            isAuthFlow: true,
            usesCompatibleConnection: usesCompat,
            onAuthCallback: { [weak self] callbackUrl in
                self?.completeOAuth(callbackURL: callbackUrl)
            },
            onOpenSystemSession: { [weak self] currentUrl in
                self?.launchSystemAuthSession(url: currentUrl)
            }
        )
        let nav = UINavigationController(rootViewController: webVC)
        nav.modalPresentationStyle = .pageSheet
        presenter.present(nav, animated: true)
    }

    func completeOAuth(callbackURL: String) {
        isBusy = true
        errorMessage = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await NativeCoreService.shared.completeOAuth(callbackURL: callbackURL)
            self.isBusy = false
            if outcome.ok {
                if let window = self.presenterProvider?()?.view.window {
                    NativeHUD.showSuccess("登录成功", in: window)
                }
                self.onLoginSuccess()
            } else {
                self.errorMessage = outcome.error ?? "登录授权失败，请重试"
            }
        }
    }

    func submitToken() {
        let trimmed = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSubmittingToken else { return }
        isSubmittingToken = true
        tokenError = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await NativeCoreService.shared.loginWithRefreshToken(trimmed)
            self.isSubmittingToken = false
            if outcome.ok {
                self.showTokenSheet = false
                if let window = self.presenterProvider?()?.view.window {
                    NativeHUD.showSuccess("登录成功", in: window)
                }
                self.onLoginSuccess()
            } else {
                self.tokenError = outcome.error ?? "Token 无效或已过期"
            }
        }
    }

    func openTerms() {
        guard let url = URL(string: "https://www.pixiv.net/terms/?page=term") else { return }
        UIApplication.shared.open(url)
    }

    func dismiss() {
        presenterProvider?()?.dismiss(animated: true)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let window = presenterProvider?()?.view.window {
            return window
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        if let existingWindow = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first {
            return existingWindow
        }
        if let activeScene {
            return ASPresentationAnchor(windowScene: activeScene)
        }
        preconditionFailure("No active UIWindowScene available for ASWebAuthenticationSession presentation")
    }
}

struct NativeLoginView: View {
    @ObservedObject var model: NativeLoginModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 14) {
                    PixAPBrandIconBadge(size: 88)

                    Text("PixAP")
                        .font(.largeTitle.weight(.bold))
                    Text("为 Apple 生态打造的原生 Pixiv 客户端")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.bottom, 32)

                VStack(spacing: 12) {
                    Button {
                        model.startOAuth(create: false, preferSystemSession: false)
                    } label: {
                        HStack {
                            if model.isBusy {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "person.crop.circle.fill")
                                Text("登录 Pixiv")
                                    .fontWeight(.semibold)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(model.isBusy)

                    Button {
                        model.startOAuth(create: false, preferSystemSession: true)
                    } label: {
                        Label("通过系统浏览器安全登录", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .disabled(model.isBusy)

                    Button {
                        model.tokenError = nil
                        model.showTokenSheet = true
                    } label: {
                        Label("使用 Refresh Token 登录", systemImage: "key.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .disabled(model.isBusy)

                    if let error = model.errorMessage, !error.isEmpty {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: 340)
                .padding(.horizontal, 24)

                Spacer()

                HStack(spacing: 14) {
                    Button("注册账号") {
                        model.startOAuth(create: true, preferSystemSession: false)
                    }
                    .font(.footnote)
                    Text("|")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                    Button("服务条款") {
                        model.openTerms()
                    }
                    .font(.footnote)
                }
                .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.pixapGroupedBackground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { model.dismiss() }
                }
            }
            .sheet(isPresented: $model.showTokenSheet) {
                NativeTokenSheetView(model: model)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

private struct NativeTokenSheetView: View {
    @ObservedObject var model: NativeLoginModel

    var body: some View {
        NavigationStack {
            Form {
                Section("Pixiv Refresh Token") {
                    TextField("粘贴 Refresh Token", text: $model.tokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                        .listRowBackground(Color.pixapCardBackground)
                }
                if let err = model.tokenError, !err.isEmpty {
                    Section {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .listRowBackground(Color.pixapCardBackground)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle("Token 登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { model.showTokenSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("登录") {
                        model.submitToken()
                    }
                    .fontWeight(.semibold)
                    .disabled(model.isSubmittingToken || model.tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Native WKWebView Controller (OAuth & General Web Pages)

final class NativeWebViewController: UIViewController, WKNavigationDelegate {
    private let initialURL: URL
    private let isAuthFlow: Bool
    private let usesCompatibleConnection: Bool
    private let onAuthCallback: ((String) -> Void)?
    private let onOpenSystemSession: ((URL) -> Void)?

    private var webView: WKWebView!
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private var progressObservation: NSKeyValueObservation?
    private var handledAuthCallback = false

    init(
        url: URL,
        title: String? = nil,
        isAuthFlow: Bool = false,
        usesCompatibleConnection: Bool = false,
        onAuthCallback: ((String) -> Void)? = nil,
        onOpenSystemSession: ((URL) -> Void)? = nil
    ) {
        self.initialURL = url
        self.isAuthFlow = isAuthFlow
        self.usesCompatibleConnection = usesCompatibleConnection
        self.onAuthCallback = onAuthCallback
        self.onOpenSystemSession = onOpenSystemSession
        super.init(nibName: nil, bundle: nil)
        self.title = title ?? (isAuthFlow ? "登录 Pixiv" : "网页")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(url:...)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleClose)
        )
        let reloadItem = UIBarButtonItem(
            image: UIImage(systemName: "arrow.clockwise"),
            style: .plain,
            target: self,
            action: #selector(handleReload)
        )
        let safariItem = UIBarButtonItem(
            image: UIImage(systemName: "safari"),
            style: .plain,
            target: self,
            action: #selector(handleOpenExternal)
        )
        navigationItem.rightBarButtonItems = [reloadItem, safariItem]

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        view.addSubview(progressView)

        NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            guard let self else { return }
            let p = Float(wv.estimatedProgress)
            self.progressView.setProgress(p, animated: true)
            self.progressView.isHidden = p >= 1.0
        }

        webView.load(URLRequest(url: initialURL))
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleReload() {
        webView.reload()
    }

    @objc private func handleOpenExternal() {
        let target = webView.url ?? initialURL
        if isAuthFlow, let onOpenSystemSession {
            dismiss(animated: true) {
                onOpenSystemSession(target)
            }
        } else {
            UIApplication.shared.open(target)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard isAuthFlow, usesCompatibleConnection,
              let host = webView.url?.host, host == "accounts.pixiv.net" else { return }
        let js = """
        (function() {
          let forms = document.getElementsByTagName('form');
          for (let f of forms) {
            if (f['method'] === 'post' || f['method'] === 'POST') {
              f.style.display = 'none';
            }
          }
          let list = document.getElementsByClassName('sns-button-list');
          for (let el of list) { el.style.display = 'none'; }
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if isAuthFlow, let callback = extractPixivAuthCallback(from: url) {
            if !handledAuthCallback {
                handledAuthCallback = true
                dismiss(animated: true) { [onAuthCallback] in
                    onAuthCallback?(callback)
                }
            }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    private func extractPixivAuthCallback(from url: URL) -> String? {
        if url.scheme == "pixiv", let host = url.host, host.contains("account") {
            return url.absoluteString
        }
        // Handle Pixiv's https redirect wrapper carrying `pixiv://account/login?code=...` or `?code=...`
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            if let host = url.host, host.contains("pixiv"),
               url.path.contains("/web/v1/users/auth/pixiv/callback"),
               let code = components.queryItems?.first(where: { $0.name == "code" })?.value,
               !code.isEmpty {
                return "pixiv://account/login?code=\(code)"
            }
        }
        return nil
    }
}
