import UIKit

final class ThemeColorPicker: UIColorPickerViewController, UIColorPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    var onSelectARGB: ((Int?) -> Void)?

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) { finish() }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish() }

    private func finish() {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let rgb = selectedColor.cgColor.converted(
            to: CGColorSpace(name: CGColorSpace.sRGB)!,
            intent: .defaultIntent,
            options: nil
        )
        let callback = onSelectARGB
        onSelectARGB = nil
        guard let rgb, UIColor(cgColor: rgb).getRed(&r, green: &g, blue: &b, alpha: &a) else {
            callback?(nil)
            return
        }
        let argb = Int(bitPattern: UInt(0xFF000000 | (Int((r * 255).rounded()) << 16) | (Int((g * 255).rounded()) << 8) | Int((b * 255).rounded())))
        callback?(argb)
    }
}
