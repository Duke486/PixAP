import Flutter
import UIKit

final class GlassSurfaceFactory: NSObject, FlutterPlatformViewFactory {
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
    func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments: Any?) -> FlutterPlatformView {
        let args = arguments as? [String: Any]
        return GlassSurfaceView(
            frame: frame,
            dark: args?["dark"] as? Bool ?? false,
            circular: args?["circular"] as? Bool ?? false,
            tint: (args?["tint"] as? NSNumber)?.uint32Value
        )
    }
}

private final class GlassSurfaceView: NSObject, FlutterPlatformView {
    private let surface: UIVisualEffectView

    init(frame: CGRect, dark: Bool, circular: Bool, tint: UInt32?) {
        let effect: UIVisualEffect
        if #available(iOS 26, *) {
            let glass = UIGlassEffect(style: .regular)
            if let tint {
                glass.tintColor = UIColor(
                    red: CGFloat((tint >> 16) & 255) / 255,
                    green: CGFloat((tint >> 8) & 255) / 255,
                    blue: CGFloat(tint & 255) / 255,
                    alpha: CGFloat(tint >> 24) / 255
                )
            } else if circular {
                glass.tintColor = UIColor.label.withAlphaComponent(0.07)
            }
            effect = glass
        } else {
            effect = UIBlurEffect(style: .systemMaterial)
        }
        surface = circular ? CircularGlassEffectView(effect: effect) : UIVisualEffectView(effect: effect)
        super.init()
        if dark { surface.overrideUserInterfaceStyle = .dark }
        surface.frame = frame
        surface.layer.cornerRadius = 22
        surface.layer.cornerCurve = .continuous
        surface.clipsToBounds = true
        surface.isUserInteractionEnabled = false
        surface.accessibilityElementsHidden = true
    }

    func view() -> UIView { surface }
}


private final class CircularGlassEffectView: UIVisualEffectView {
    override func layoutSubviews() {
        layer.cornerRadius = min(bounds.width, bounds.height) / 2
        super.layoutSubviews()
    }
}

final class FadingBackdropFactory: NSObject, FlutterPlatformViewFactory {
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
    func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments: Any?) -> FlutterPlatformView {
        let args = arguments as? [String: Any]
        return FadingBackdrop(frame: frame, direction: args?["direction"] as? String ?? "down",
                              dark: args?["dark"] as? Bool ?? false)
    }
}

private final class BackdropMask: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
}

private final class FadingBackdrop: UIVisualEffectView, FlutterPlatformView {
    private let fade = BackdropMask()
    private var maskedSize = CGSize.zero

    init(frame: CGRect, direction: String, dark: Bool) {
        super.init(effect: UIBlurEffect(style: direction == "down" ? .systemMaterial : .systemUltraThinMaterial))
        self.frame = frame
        overrideUserInterfaceStyle = dark ? .dark : .light
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        let gradient = fade.layer as! CAGradientLayer
        switch direction {
        case "left": gradient.startPoint = CGPoint(x: 1, y: 0.5); gradient.endPoint = CGPoint(x: 0, y: 0.5)
        case "right": gradient.startPoint = CGPoint(x: 0, y: 0.5); gradient.endPoint = CGPoint(x: 1, y: 0.5)
        default: gradient.startPoint = CGPoint(x: 0.5, y: 0); gradient.endPoint = CGPoint(x: 0.5, y: 1)
        }
        gradient.colors = [UIColor.black.cgColor, UIColor.clear.cgColor]
        fade.isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != maskedSize else { return }
        maskedSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        // UIVisualEffectView copies its mask to internal views. Reassign on resize.
        mask = fade
        CATransaction.commit()
    }
    func view() -> UIView { self }
}
