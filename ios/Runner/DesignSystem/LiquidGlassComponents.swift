import SwiftUI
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

extension View {
    func railGlass<S: Shape>(in shape: S) -> some View {
        glassEffect(.regular.interactive(), in: shape)
    }
}
