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
        if kind == "success" { UINotificationFeedbackGenerator().notificationOccurred(.success) }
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
