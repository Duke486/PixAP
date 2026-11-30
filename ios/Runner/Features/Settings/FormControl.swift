import UIKit
import Flutter

final class FormControlFactory: NSObject, FlutterPlatformViewFactory {
    let messenger: FlutterBinaryMessenger
    init(_ messenger: FlutterBinaryMessenger) { self.messenger = messenger }
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
    func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments: Any?) -> FlutterPlatformView {
        FormControlView(frame, id, arguments as? [String: Any] ?? [:], messenger)
    }
}

private final class SettingsActionButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -3).contains(point)
    }
}

private final class FormControlView: NSObject, FlutterPlatformView {
    private let container: UIView
    private let control: UIControl
    private let channel: FlutterMethodChannel

    init(_ frame: CGRect, _ id: Int64, _ args: [String: Any], _ messenger: FlutterBinaryMessenger) {
        container = UIView(frame: frame)
        channel = FlutterMethodChannel(name: "pixez/formControl/\(id)", binaryMessenger: messenger)
        switch args["kind"] as? String {
        case "switch": control = UISwitch()
        case "slider": control = UISlider()
        case "action" where args["compact"] as? Bool == true: control = SettingsActionButton(type: .system)
        default: control = UIButton(type: .system)
        }
        super.init()
        container.addSubview(control)
        control.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            control.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            control.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        if !(control is UISwitch) {
            control.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
            control.heightAnchor.constraint(equalTo: container.heightAnchor, constant: control is SettingsActionButton ? -6 : 0).isActive = true
        }
        if args["kind"] as? String == "action" {
            control.addTarget(self, action: #selector(activate), for: .primaryActionTriggered)
        }
        control.addTarget(self, action: #selector(changed), for: .valueChanged)
        control.addTarget(self, action: #selector(ended), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        update(args)
        channel.setMethodCallHandler { [weak self] call, result in
            guard call.method == "update", let args = call.arguments as? [String: Any] else {
                result(FlutterMethodNotImplemented)
                return
            }
            self?.update(args)
            result(nil)
        }
    }
    func view() -> UIView { container }

    private func update(_ args: [String: Any]) {
        control.isEnabled = args["enabled"] as? Bool ?? true
        control.accessibilityLabel = args["label"] as? String
        if let dark = args["dark"] as? Bool { container.overrideUserInterfaceStyle = dark ? .dark : .light }
        if let toggle = control as? UISwitch {
            toggle.onTintColor = AppleThemeTokens.pixivBlue
            toggle.setOn(args["value"] as? Bool ?? false, animated: toggle.window != nil)
        } else if let slider = control as? UISlider {
            slider.tintColor = AppleThemeTokens.pixivBlue
            slider.minimumTrackTintColor = AppleThemeTokens.pixivBlue
            slider.minimumValue = (args["min"] as? NSNumber)?.floatValue ?? 0
            slider.maximumValue = (args["max"] as? NSNumber)?.floatValue ?? 1
            if !slider.isTracking { slider.value = (args["value"] as? NSNumber)?.floatValue ?? 0 }
            if args["clearTrack"] as? Bool == true {
                slider.minimumTrackTintColor = .clear
                slider.maximumTrackTintColor = .clear
            }
        } else if let button = control as? UIButton {
            if args["kind"] as? String == "action" {
                let prominent = args["prominent"] as? Bool == true
                var config: UIButton.Configuration
                if #available(iOS 26, *) {
                    config = prominent ? .prominentGlass() : .glass()
                } else {
                    config = prominent ? .filled() : .tinted()
                }
                config.cornerStyle = .capsule
                if prominent { config.baseBackgroundColor = AppleThemeTokens.pixivBlue }
                config.title = args["label"] as? String
                if args["compact"] as? Bool == true {
                    config.buttonSize = .medium
                    config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
                    var title = AttributedString(config.title ?? "")
                    title.font = .systemFont(ofSize: CGFloat((args["fontSize"] as? NSNumber)?.doubleValue ?? 16), weight: .medium)
                    config.attributedTitle = title
                }
                if let symbol = args["symbol"] as? String {
                    config.image = UIImage(systemName: symbol)
                    if args["iconOnly"] as? Bool == true {
                        config.title = nil
                        config.contentInsets = .zero
                        config.baseForegroundColor = .label
                    } else {
                        config.imagePadding = 6
                    }
                }
                button.configuration = config
                return
            }
            let labels = args["labels"] as? [String] ?? []
            let selected = args["index"] as? Int ?? -1
            let symbol = args["symbol"] as? String
            var config = UIButton.Configuration.plain()
            if args["glass"] as? Bool == true {
                if #available(iOS 26, *) { config = .glass() } else { config = .tinted() }
                config.cornerStyle = .capsule
                config.contentInsets = .zero
            }
            config.image = UIImage(systemName: symbol ?? "chevron.up.chevron.down")
            config.baseForegroundColor = args["active"] as? Bool == true ? .systemBlue : (symbol == nil ? .secondaryLabel : .label)
            if symbol == nil, labels.indices.contains(selected) {
                var title = AttributedString(labels[selected])
                title.font = .systemFont(ofSize: CGFloat((args["fontSize"] as? NSNumber)?.doubleValue ?? 17))
                config.attributedTitle = title
                config.titleLineBreakMode = .byTruncatingTail
                config.imagePlacement = .trailing
                config.imagePadding = 3
                config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 10)
                config.contentInsets = .init(top: 2, leading: 6, bottom: 2, trailing: 0)
            }
            button.configuration = config
            button.contentHorizontalAlignment = symbol == nil ? .trailing : .center
            button.titleLabel?.numberOfLines = 1
            button.showsMenuAsPrimaryAction = true
            if #available(iOS 16, *) {
                button.preferredMenuElementOrder = args["fixedOrder"] as? Bool == true ? .fixed : .automatic
            }
            let symbols = args["symbols"] as? [String] ?? []
            let destructiveFrom = args["destructiveFrom"] as? Int ?? labels.count
            let actions = labels.enumerated().map { index, label in
                UIAction(title: label, image: symbols.indices.contains(index) ? UIImage(systemName: symbols[index]) : nil,
                         attributes: index >= destructiveFrom ? .destructive : [], state: index == selected ? .on : .off) { [weak self] _ in
                    self?.channel.invokeMethod("change", arguments: index)
                }
            }
            if destructiveFrom < actions.count {
                button.menu = UIMenu(children: [
                    UIMenu(options: .displayInline, children: Array(actions.prefix(destructiveFrom))),
                    UIMenu(options: .displayInline, children: Array(actions.dropFirst(destructiveFrom)))
                ])
            } else {
                button.menu = UIMenu(children: actions)
            }
        }
    }
    @objc private func activate() { channel.invokeMethod("change", arguments: nil) }
    @objc private func changed() {
        if let toggle = control as? UISwitch { channel.invokeMethod("change", arguments: toggle.isOn) }
        if let slider = control as? UISlider { channel.invokeMethod("change", arguments: Double(slider.value)) }
    }
    @objc private func ended() {
        if let slider = control as? UISlider { channel.invokeMethod("end", arguments: Double(slider.value)) }
    }
}
