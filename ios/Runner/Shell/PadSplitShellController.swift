import Flutter
import UIKit

final class PadSplitShellController: PhoneTabShellController {
    private let profile = UIButton(type: .system)
    private var avatarPath: String?

    override init(flutter: FlutterViewController) {
        super.init(flutter: flutter)
        mode = .tabSidebar
        profile.addAction(UIAction { [weak self] _ in self?.channel.invokeMethod("profile", arguments: nil) }, for: .touchUpInside)
        profile.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("Use init(flutter:)") }

    override func updateAccount(_ args: [String: Any]) {
        guard let name = args["account"] as? String else {
            sidebar.bottomBarView = nil
            avatarPath = nil
            return
        }
        var config = UIButton.Configuration.plain()
        config.title = name
        config.imagePadding = 8
        let path = args["avatar"] as? String
        if path != nil, path == avatarPath { config.image = profile.configuration?.image }
        else if let path, let image = UIImage(contentsOfFile: path) {
            let size = CGSize(width: 32, height: 32)
            config.image = UIGraphicsImageRenderer(size: size).image { _ in
                let rect = CGRect(origin: .zero, size: size)
                UIBezierPath(ovalIn: rect).addClip()
                image.draw(in: rect)
            }.withRenderingMode(.alwaysOriginal)
        }
        if config.image == nil { config.image = UIImage(systemName: "person.crop.circle") }
        avatarPath = path
        profile.configuration = config
        if sidebar.bottomBarView !== profile { sidebar.bottomBarView = profile }
    }
}
