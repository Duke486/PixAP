import PixAPCore
import UIKit

enum NativeHUD {
    private static weak var current: UIView?
    private static var finish: ((Int?) -> Void)?
    private static weak var currentBottomTip: UIView?
    private static var finishBottomTip: (() -> Void)?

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

    // 用户决策：长按爱心执行私密收藏时，在屏幕底部弹出轻量小 tip（如「已私密收藏」）。
    static func showBottomTip(_ message: String, symbol: String = "lock.fill", in window: UIWindow? = nil) {
        guard let target = window ?? keyWindow() else { return }
        finishBottomTip?()

        var config = UIButton.Configuration.glass()
        config.title = message
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13.5, weight: .semibold)
            return out
        }
        config.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        config.cornerStyle = .capsule

        let tip = UIButton(configuration: config)
        tip.applyLiquidGlassButtonStyle()
        tip.isUserInteractionEnabled = false
        tip.translatesAutoresizingMaskIntoConstraints = false
        target.addSubview(tip)

        NSLayoutConstraint.activate([
            tip.centerXAnchor.constraint(equalTo: target.centerXAnchor),
            tip.bottomAnchor.constraint(equalTo: target.safeAreaLayoutGuide.bottomAnchor, constant: -68),
            tip.widthAnchor.constraint(lessThanOrEqualTo: target.safeAreaLayoutGuide.widthAnchor, constant: -32),
            tip.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])

        currentBottomTip = tip
        finishBottomTip = { [weak tip] in
            guard let tip, currentBottomTip === tip else { return }
            finishBottomTip = nil
            currentBottomTip = nil
            UIView.animate(springDuration: 0.28, bounce: 0.15, animations: {
                tip.alpha = 0
                tip.transform = CGAffineTransform(translationX: 0, y: 10)
            }) { _ in
                tip.removeFromSuperview()
            }
        }

        tip.alpha = 0
        tip.transform = CGAffineTransform(translationX: 0, y: 12)
        UIView.animate(springDuration: 0.30, bounce: 0.20) {
            tip.alpha = 1
            tip.transform = .identity
        }
        UIAccessibility.post(notification: .announcement, argument: message)
        PixAPHaptics.notification(.success)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) { [weak tip] in
            if let tip, currentBottomTip === tip {
                finishBottomTip?()
            }
        }
    }

    static func dismiss() {
        finish?(nil)
    }

    static func show(_ message: String, kind: String, actions: [String], in window: UIWindow,
                     completion: @escaping (Int?) -> Void) {
        finish?(nil)
        let symbols = ["success": "checkmark.circle.fill", "warning": "exclamationmark.triangle.fill",
                       "error": "xmark.circle.fill", "info": "info.circle"]
        var config = UIButton.Configuration.glass()
        config.title = message
        config.titleLineBreakMode = .byWordWrapping
        if actions.count == 1, let actionLabel = actions.first, !actionLabel.isEmpty {
            config.subtitle = actionLabel
            config.titleAlignment = .leading
        } else if message.count > 36 || message.contains("\n") {
            config.titleAlignment = .leading
        }
        config.image = UIImage(systemName: symbols[kind] ?? "info.circle")
        config.imagePadding = 8
        config.cornerStyle = (message.count > 52 || message.contains("\n")) ? .large : .capsule
        let hud = UIButton(configuration: config)
        hud.applyLiquidGlassButtonStyle()
        // 用户决策：HUD 提示支持多行换行与最大宽度约束，避免 403 诊断等较长提示被单行截断。
        hud.titleLabel?.numberOfLines = 0
        hud.titleLabel?.lineBreakMode = .byWordWrapping
        hud.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(hud)
        NSLayoutConstraint.activate([
            hud.centerXAnchor.constraint(equalTo: window.centerXAnchor),
            hud.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 8),
            hud.widthAnchor.constraint(lessThanOrEqualTo: window.safeAreaLayoutGuide.widthAnchor, constant: -24),
            hud.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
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
        let displayDuration: TimeInterval
        if !actions.isEmpty {
            displayDuration = 5
        } else if kind == "error" && (message.count > 40 || message.contains("\n")) {
            displayDuration = 4
        } else {
            displayDuration = 2
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + displayDuration) { [weak hud] in
            if let hud, current === hud { finish?(nil) }
        }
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

        // 用户决策：玻璃容器使用现代 cornerConfiguration 裁切，内部主按钮改用非玻璃 `.filled()` 消除玻璃叠玻璃。
        card.cornerConfiguration = .corners(radius: 26)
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

        titleLabel.font = UIFontMetrics(forTextStyle: .headline)
            .scaledFont(for: .systemFont(ofSize: 17, weight: .semibold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0

        messageLabel.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 13.5))
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = .secondaryLabel
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0

        var cfg = UIButton.Configuration.filled()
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
            : PixAPL10n.text("network_error_hint", language: lang, fallback: "请检查网络连接后重试")
        messageLabel.text = detail
        var cfg = retryButton.configuration ?? UIButton.Configuration.filled()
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
