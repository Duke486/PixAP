import Flutter
import SwiftUI
import UIKit

private final class RailItems: ObservableObject {
    @Published var titles = Array(repeating: "", count: 5)
    @Published var selection = 0
    @Published var account: String?
    @Published var avatar: UIImage?
    var choose: (Int) -> Void = { _ in }
    var profile: () -> Void = {}
}

private struct PadRail: View {
    @ObservedObject var items: RailItems
    @Namespace private var highlight
    @State private var dragged: Int?
    @State private var pressed: Int?
    private let symbols = ["house", "chart.bar", "heart", "magnifyingglass", "ellipsis"]
    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                VStack(spacing: 0) {
                    ForEach(symbols.indices, id: \.self) { index in
                        let active = items.selection == index
                        let pressing = pressed == index || dragged == index
                        Button { items.choose(index) } label: {
                            Image(systemName: symbols[index])
                                .symbolVariant(active ? .fill : .none)
                                .foregroundStyle(active ? Color.accentColor : Color.primary)
                                .scaleEffect(pressing ? 1.14 : 1.0)
                                .frame(width: 50, height: 48)
                                .background {
                                    if active {
                                        Capsule()
                                            .fill(Color.accentColor.opacity(0.14))
                                            .glassEffect(.regular.interactive(), in: Capsule())
                                            .glassEffectID("selection", in: highlight)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(DragGesture(minimumDistance: 0)
                            .onChanged { _ in if pressed != index { pressed = index } }
                            .onEnded { _ in if pressed == index { pressed = nil } })
                        .accessibilityLabel(items.titles[index])
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(4)
                .contentShape(Capsule())
                .simultaneousGesture(DragGesture(minimumDistance: 8)
                    .onChanged { event in
                        let index = min(4, max(0, Int((event.location.y - 4) / 48)))
                        if dragged != index {
                            dragged = index
                            if items.selection != index { items.choose(index) }
                        }
                    }.onEnded { _ in dragged = nil; pressed = nil })
                .railGlass(in: Capsule())
                if let account = items.account {
                    Button(action: items.profile) {
                        Group {
                            if let avatar = items.avatar {
                                Image(uiImage: avatar).resizable().scaledToFill().frame(width: 38, height: 38).clipShape(Circle())
                            } else { Image(systemName: "person.crop.circle") }
                        }.frame(width: 48, height: 48)
                    }.buttonStyle(.plain).railGlass(in: Circle()).accessibilityLabel(account)
                }
            }
        }
        .animation(.spring(duration: 0.32, bounce: 0.25), value: items.selection)
        .animation(.spring(duration: 0.22, bounce: 0.30), value: pressed)
    }
}

final class PadRailShellController: PhoneTabShellController {
    private let items = RailItems()
    private lazy var rail = UIHostingController(rootView: PadRail(items: items))
    private var avatarPath: String?
    private var railShown = false
    private var compactOverride = false
    private static let railWidth: CGFloat = 58
    private static let railMargin: CGFloat = 11
    override var usesFloatingRail: Bool { isViewLoaded && view.bounds.width >= 600 }

    override func viewDidLoad() {
        super.viewDidLoad()
        rail.view.backgroundColor = .clear
        rail.view.alpha = 0
        rail.view.transform = CGAffineTransform(translationX: -75, y: 0)
        rail.view.isUserInteractionEnabled = false
        rail.sizingOptions = .intrinsicContentSize
        rail.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(rail)
        view.addSubview(rail.view)
        NSLayoutConstraint.activate([
            rail.view.leftAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leftAnchor, constant: Self.railMargin),
            rail.view.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            rail.view.widthAnchor.constraint(equalToConstant: Self.railWidth)
        ])
        rail.didMove(toParent: self)
        items.choose = { [weak self] index in
            guard let self else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            self.select(index)
            self.channel.invokeMethod("select", arguments: index)
        }
        items.profile = { [weak self] in self?.channel.invokeMethod("profile", arguments: nil) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let compact = !usesFloatingRail
        if compactOverride != compact {
            compactOverride = compact
            traitOverrides.horizontalSizeClass = compact ? .compact : .unspecified
        }
        refreshNavigation(animated: view.window != nil)
        view.bringSubviewToFront(rail.view)
    }

    override func select(_ index: Int) {
        super.select(index)
        if items.selection != index { items.selection = index }
    }

    override func refreshNavigation(animated: Bool) {
        super.refreshNavigation(animated: animated)
        let visible = usesFloatingRail && chromeVisible
        // Flutter, UIKit toolbars, and SwiftUI settings share the same physical content boundary.
        let inset = visible ? view.safeAreaInsets.left + Self.railWidth + 2 * Self.railMargin : 0
        reserveRailSpace(inset)
        guard visible != railShown else { return }
        railShown = visible
        rail.view.isUserInteractionEnabled = visible
        rail.view.accessibilityElementsHidden = !visible
        let change = {
            self.rail.view.alpha = visible ? 1 : 0
            self.rail.view.transform = visible ? .identity : CGAffineTransform(translationX: -75, y: 0)
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.34, bounce: 0.08, initialSpringVelocity: 0,
                           delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: change)
        } else { change() }
    }

    override func updateAccount(_ args: [String: Any]) {
        if let titles = args["labels"] as? [String], titles.count == 5, titles != items.titles { items.titles = titles }
        let account = args["account"] as? String
        if items.account != account { items.account = account }
        let path = args["avatar"] as? String
        if avatarPath != path {
            avatarPath = path
            items.avatar = path.flatMap(UIImage.init(contentsOfFile:))
        }
    }
}
