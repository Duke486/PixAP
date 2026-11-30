import UIKit
import Flutter

final class ThemeColorPicker: UIColorPickerViewController, UIColorPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    var complete: FlutterResult?

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) { finish() }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish() }

    private func finish() {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let rgb = selectedColor.cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  intent: .defaultIntent, options: nil)
        let callback = complete
        complete = nil
        guard let rgb, UIColor(cgColor: rgb).getRed(&r, green: &g, blue: &b, alpha: &a) else { callback?(nil); return }
        callback?(0xff000000 | Int((r * 255).rounded()) << 16 | Int((g * 255).rounded()) << 8 | Int((b * 255).rounded()))
    }
}
