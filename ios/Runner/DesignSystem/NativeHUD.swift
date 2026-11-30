import UIKit

enum NativeHUD {
    static func showSuccess(_ message: String, in window: UIWindow) {
        var config = UIButton.Configuration.glass()
        config.title = message
        config.image = UIImage(systemName: "checkmark.circle.fill")
        config.imagePadding = 8
        config.cornerStyle = .capsule
        let hud = UIButton(configuration: config)
        hud.isUserInteractionEnabled = false
        hud.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(hud)
        NSLayoutConstraint.activate([
            hud.centerXAnchor.constraint(equalTo: window.centerXAnchor),
            hud.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 8),
            hud.widthAnchor.constraint(lessThanOrEqualTo: window.safeAreaLayoutGuide.widthAnchor, constant: -16)
        ])
        UIAccessibility.post(notification: .announcement, argument: message)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { hud.removeFromSuperview() }
    }
}
