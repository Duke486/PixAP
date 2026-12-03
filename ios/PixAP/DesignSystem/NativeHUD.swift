import PixAPCore
import UIKit

enum NativeHUD {
    private static weak var current: UIView?
    private static var finish: ((Int?) -> Void)?
    private static weak var loading: UIView?

    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
            ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first
    }

    static func showSuccess(_ message: String, in window: UIWindow? = nil) {
        guard let target = window ?? keyWindow() else { return }
        show(message, kind: "success", actions: [], in: target) { _ in }
    }

    static func showError(_ message: String, in window: UIWindow? = nil) {
        guard let target = window ?? keyWindow() else { return }
        show(message, kind: "error", actions: [], in: target) { _ in }
    }

    static func showInfo(_ message: String, in window: UIWindow? = nil) {
        guard let target = window ?? keyWindow() else { return }
        show(message, kind: "info", actions: [], in: target) { _ in }
    }

    static func show(_ message: String, kind: String, actions: [String], in window: UIWindow,
                     completion: @escaping (Int?) -> Void) {
        finish?(nil)
        let symbols = ["success": "checkmark.circle.fill", "warning": "exclamationmark.triangle.fill",
                       "error": "xmark.circle.fill", "info": "info.circle"]
        var config = UIButton.Configuration.glass()
        config.title = message
        if actions.count == 1, let actionLabel = actions.first, !actionLabel.isEmpty {
            config.subtitle = actionLabel
            config.titleAlignment = .leading
        }
        config.image = UIImage(systemName: symbols[kind] ?? "info.circle")
        config.imagePadding = 8
        config.cornerStyle = .capsule
        let hud = UIButton(configuration: config)
        hud.applyLiquidGlassButtonStyle()
        hud.titleLabel?.numberOfLines = 1
        hud.titleLabel?.lineBreakMode = .byTruncatingTail
        hud.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(hud)
        NSLayoutConstraint.activate([
            hud.centerXAnchor.constraint(equalTo: window.centerXAnchor),
            hud.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 8),
            hud.widthAnchor.constraint(lessThanOrEqualTo: window.safeAreaLayoutGuide.widthAnchor, constant: -16),
            hud.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        current = hud
        finish = { [weak hud] selected in
            guard let hud, current === hud else { return }
            finish = nil
            current = nil
            hud.isUserInteractionEnabled = false
            UIView.animate(springDuration: 0.32, bounce: 0.25, animations: {
                hud.alpha = 0
                hud.transform = CGAffineTransform(translationX: 0, y: -12)
            }) { _ in hud.removeFromSuperview() }
            completion(selected)
        }
        if actions.count > 1 {
            hud.menu = UIMenu(children: actions.enumerated().map { index, title in
                UIAction(title: title) { _ in finish?(index) }
            })
            hud.showsMenuAsPrimaryAction = true
        } else if let label = actions.first {
            hud.accessibilityHint = label
            hud.addAction(UIAction { _ in finish?(0) }, for: .touchUpInside)
        } else { hud.isUserInteractionEnabled = false }
        hud.alpha = 0
        hud.transform = CGAffineTransform(translationX: 0, y: -12)
        UIView.animate(springDuration: 0.32, bounce: 0.25) { hud.alpha = 1; hud.transform = .identity }
        UIAccessibility.post(notification: .announcement, argument: message)
        if kind == "success" { PixAPHaptics.notification(.success) }
        else if kind == "error" { PixAPHaptics.notification(.error) }
        else if kind == "warning" { PixAPHaptics.notification(.warning) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (actions.isEmpty ? 2 : 5)) { [weak hud] in
            if let hud, current === hud { finish?(nil) }
        }
    }

    static func setLoading(_ visible: Bool, in window: UIWindow) {
        loading?.removeFromSuperview()
        loading = nil
        guard visible else { return }
        let cover = UIView(frame: window.bounds)
        cover.backgroundColor = UIColor.black.withAlphaComponent(0.12)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let badge = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        badge.layer.cornerRadius = 20
        badge.layer.cornerCurve = .continuous
        badge.clipsToBounds = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        badge.contentView.addSubview(spinner)
        cover.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            badge.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 76),
            badge.heightAnchor.constraint(equalToConstant: 76),
            spinner.centerXAnchor.constraint(equalTo: badge.contentView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: badge.contentView.centerYAnchor)
        ])
        window.addSubview(cover)
        spinner.startAnimating()
        loading = cover
    }
}

// MARK: - Unified Liquid Glass Error & Retry Surface

/// Shared native Liquid Glass error placeholder with retry button used across feeds
/// whenever an initial fetch fails (eliminates silent network failure states).
final class NativeErrorStateView: UIView {
    private let card = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let stack = UIStackView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private var retryHandler: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        isHidden = true

        card.layer.cornerRadius = 26
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.contentView.addSubview(stack)

        iconView.image = UIImage(
            systemName: "wifi.exclamationmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .medium)
        )
        iconView.tintColor = .secondaryLabel
        iconView.contentMode = .scaleAspectFit

        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center

        messageLabel.font = .systemFont(ofSize: 13.5)
        messageLabel.textColor = .secondaryLabel
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 3

        var cfg = UIButton.Configuration.prominentGlass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        cfg.imagePadding = 6
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        retryButton.configuration = cfg
        retryButton.applyLiquidGlassButtonStyle()
        retryButton.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)

        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(messageLabel)
        stack.setCustomSpacing(16, after: messageLabel)
        stack.addArrangedSubview(retryButton)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 340),
            card.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),

            stack.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -22),
            stack.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -22),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(message: String? = nil, onRetry: @escaping () -> Void) {
        let lang = PixAPRuntime.shared.settings.language
        titleLabel.text = PixAPL10n.text("loading_failed_retry_message", language: lang, fallback: "加载失败")
        let detail = (message?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? message!
            : PixAPL10n.text("network_error_hint", language: lang, fallback: "请检查网络连接或代理设置后重试")
        messageLabel.text = detail
        var cfg = retryButton.configuration ?? UIButton.Configuration.prominentGlass()
        cfg.title = PixAPL10n.text("retry", language: lang, fallback: "重试")
        retryButton.configuration = cfg
        retryHandler = onRetry
        isHidden = false
        alpha = 1
    }

    func hide() {
        isHidden = true
        retryHandler = nil
    }

    @objc private func handleRetry() {
        PixAPHaptics.impact(.light)
        let handler = retryHandler
        hide()
        handler?()
    }
}
