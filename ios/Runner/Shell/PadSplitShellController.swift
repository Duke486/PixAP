import Flutter
import SwiftUI

final class GlassRailFactory: NSObject, FlutterPlatformViewFactory {
    let messenger: FlutterBinaryMessenger
    init(_ messenger: FlutterBinaryMessenger) { self.messenger = messenger }
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
    func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments: Any?) -> FlutterPlatformView {
        let args = arguments as? [String: Any] ?? [:]
        if args["phoneTabs"] as? Bool == true {
            return SystemPhoneTabs(frame, id, args, messenger)
        }
        return GlassRailView(frame, id, args, messenger)
    }
}

func navigationTint(_ args: [String: Any]) -> UIColor? {
    guard let tint = (args["tint"] as? NSNumber)?.uint32Value else { return nil }
    return UIColor(red: CGFloat((tint >> 16) & 255) / 255,
                   green: CGFloat((tint >> 8) & 255) / 255,
                   blue: CGFloat(tint & 255) / 255,
                   alpha: CGFloat(tint >> 24) / 255)
}

private final class GlassRailView: NSObject, FlutterPlatformView {
    private let host: UIHostingController<ArtworkNavigation>
    private let channel: FlutterMethodChannel
    init(_ frame: CGRect, _ id: Int64, _ args: [String: Any], _ messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "pixez/glassRail/\(id)", binaryMessenger: messenger)
        self.channel = channel
        let selection = ArtworkNavigationSelection(args["index"] as? Int ?? 0)
        func content(_ args: [String: Any]) -> ArtworkNavigation {
            let horizontal = args["horizontal"] as? Bool ?? false
            let labels = args["labels"] as? [String] ?? []
            return ArtworkNavigation(labels: horizontal ? labels : Array(labels.prefix(5)), selectionState: selection, horizontal: horizontal,
                                     prominent: args["prominent"] as? Bool ?? false,
                                     segmentWidths: (args["widths"] as? [NSNumber])?.map { CGFloat($0.doubleValue) },
                                     tint: navigationTint(args).map { Color(uiColor: $0) }) {
                channel.invokeMethod("select", arguments: $0)
            }
        }
        host = UIHostingController(rootView: content(args))
        super.init()
        host.view.frame = frame
        host.view.backgroundColor = .clear
        channel.setMethodCallHandler { [weak self] call, result in
            if call.method == "page", let page = call.arguments as? NSNumber {
                let value = CGFloat(page.doubleValue)
                if value == value.rounded() {
                    selection.index = Int(value)
                    selection.page = nil
                } else {
                    selection.page = value
                }
                result(nil)
                return
            }
            guard call.method == "update", let args = call.arguments as? [String: Any] else {
                result(FlutterMethodNotImplemented)
                return
            }
            if let host = self?.host {
                let updated = content(args)
                let current = host.rootView
                if current.labels != updated.labels || current.horizontal != updated.horizontal ||
                    current.prominent != updated.prominent || current.segmentWidths != updated.segmentWidths ||
                    current.tint != updated.tint {
                    host.rootView = updated
                }
                if let index = args["index"] as? Int, selection.index != index {
                    selection.index = index
                }
            }
            result(nil)
        }
    }
    deinit { channel.setMethodCallHandler(nil) }
    func view() -> UIView { host.view }
}
