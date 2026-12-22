import ObjectiveC.runtime
import SwiftUI
import UIKit
#if targetEnvironment(macCatalyst)
import WebKit
#endif

// MARK: - Mac Catalyst Global UIKit Polish (Mac-only; zero impact on iOS/iPadOS)

/// Centralizes Mac Catalyst ("Optimize for Mac") visual polish so UIKit and SwiftUI controls
/// match PixAP's Apple Liquid Glass aesthetic instead of degrading into flat AppKit bezels,
/// legacy checkboxes, grey `NSPopUpButton` boxes, and harsh blue focus rings.
///
/// Every behavioral change here is strictly guarded by `#if targetEnvironment(macCatalyst)`.
enum MacCatalystUIPolish {
    #if targetEnvironment(macCatalyst)
    private static var didInstall = false
    #endif

    @MainActor
    static func install() {
        #if targetEnvironment(macCatalyst)
        guard !didInstall else { return }
        didInstall = true

        // Prevent Mac Catalyst from hoisting UIKit navigation bars into mismatched NSToolbars.
        UINavigationBar.appearance().preferredBehavioralStyle = .pad

        swizzle(
            UIButton.self,
            original: #selector(UIView.didMoveToWindow),
            swizzled: #selector(UIButton.pixap_macDidMoveToWindow)
        )
        swizzle(
            UISlider.self,
            original: #selector(UIView.didMoveToWindow),
            swizzled: #selector(UISlider.pixap_macDidMoveToWindow)
        )
        MacKeyCommandBridge.install()
        #endif
    }

    #if targetEnvironment(macCatalyst)
    private static func swizzle(_ cls: AnyClass, original: Selector, swizzled: Selector) {
        guard let originalMethod = class_getInstanceMethod(cls, original),
              let swizzledMethod = class_getInstanceMethod(cls, swizzled) else {
            return
        }
        let added = class_addMethod(
            cls,
            original,
            method_getImplementation(swizzledMethod),
            method_getTypeEncoding(swizzledMethod)
        )
        if added {
            class_replaceMethod(
                cls,
                swizzled,
                method_getImplementation(originalMethod),
                method_getTypeEncoding(originalMethod)
            )
        } else {
            method_exchangeImplementations(originalMethod, swizzledMethod)
        }
    }

    fileprivate static func shouldApplyPadBehavioralStyle(to view: UIView) -> Bool {
        guard view.window != nil else { return false }
        // Never interfere with system alerts, pickers, web views, share sheets, popovers,
        // context menus, navigation bars, tab bars, search bars, or system sheets.
        let excludedTokens = [
            "Alert", "_UIDocument", "ColorPicker",
            "Picker", "Activity", "Share", "Popover", "PopoverView",
            "Sheet", "WK", "DatePicker", "Calendar", "Menu", "ContextMenu",
        ]
        var cursor: UIView? = view
        while let current = cursor {
            if current is UINavigationBar
                || current is UITabBar
                || current is UISearchBar
                || current is UIDatePicker
                || current is UICalendarView
                || current is UIPickerView
                || current is WKWebView {
                return false
            }
            let rawName = String(describing: type(of: current))
            let baseName = rawName.split(separator: "<", maxSplits: 1).first.map(String.init) ?? rawName
            if !baseName.hasPrefix("PixAP"),
               excludedTokens.contains(where: { baseName.contains($0) }) {
                return false
            }
            cursor = current.superview
        }
        return true
    }
    #endif
}

#if targetEnvironment(macCatalyst)
private extension UIButton {
    @objc func pixap_macDidMoveToWindow() {
        pixap_macDidMoveToWindow()
        if window != nil,
           preferredBehavioralStyle == .automatic,
           MacCatalystUIPolish.shouldApplyPadBehavioralStyle(to: self) {
            preferredBehavioralStyle = .pad
        }
    }
}

private extension UISlider {
    @objc func pixap_macDidMoveToWindow() {
        pixap_macDidMoveToWindow()
        if window != nil,
           preferredBehavioralStyle == .automatic,
           MacCatalystUIPolish.shouldApplyPadBehavioralStyle(to: self) {
            preferredBehavioralStyle = .pad
        }
    }
}
#endif

// MARK: - UIKit Focus Ring & Sheet Sizing Helpers (Mac-only no-op on iOS/iPadOS)

extension UIView {
    /// Removes the harsh rectangular macOS AppKit focus ring around custom glass-capsule text inputs on Mac Catalyst.
    func disableMacFocusRing() {
        #if targetEnvironment(macCatalyst)
        focusEffect = nil
        #endif
    }
}

extension UIViewController {
    /// Applies a comfortable desktop modal size on Mac Catalyst without affecting iPhone/iPad sheet detents.
    func applyMacPreferredSheetSize(width: CGFloat, height: CGFloat) {
        #if targetEnvironment(macCatalyst)
        preferredContentSize = CGSize(width: width, height: height)
        #endif
    }
}

// MARK: - SwiftUI Cross-Platform Modifiers (No-op on iOS/iPadOS, Polished on Mac Catalyst)

extension View {
    /// Applies consistent Mac Catalyst desktop typography, switch toggles, grouped forms,
    /// and uniform row rhythm strictly on Mac Catalyst (zero impact on iOS/iPadOS).
    @ViewBuilder
    func macSettingsPolish() -> some View {
        #if targetEnvironment(macCatalyst)
        self
            .toggleStyle(.switch)
            .formStyle(.grouped)
            .listSectionSpacing(14)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.defaultMinListRowHeight, 42)
        #else
        self
        #endif
    }

    /// Centers grouped settings lists within a comfortable reading column (~760pt iPad / ~820pt Mac)
    /// when presented in wide split-view detail panes using `.onGeometryChange` + horizontal
    /// `.contentMargins` so `List` is never wrapped in `GeometryReader` and top margins / scroll-edge
    /// effects remain intact. Automatically a no-op on narrow iPhone canvases.
    @ViewBuilder
    func macSettingsDetailContainer() -> some View {
        self.modifier(MacSettingsDetailContainerModifier())
    }

    /// Preserves native symmetric `insetGrouped` horizontal margins in the More sidebar while
    /// tightening the top inset under the inline navigation bar on Mac Catalyst.
    @ViewBuilder
    func macMoreSidebarLayout() -> some View {
        #if targetEnvironment(macCatalyst)
        self
            .contentMargins(.top, 8, for: .scrollContent)
        #else
        self
        #endif
    }

    /// Removes AppKit grey bezel button chrome from inline rows inside SwiftUI `List` / `Form` on Mac Catalyst.
    @ViewBuilder
    func macPlainButtonIfNeeded() -> some View {
        #if targetEnvironment(macCatalyst)
        self.buttonStyle(.plain)
        #else
        self
        #endif
    }

    /// Prevents Mac Catalyst from wrapping custom glass capsule `Menu` controls in an AppKit pull-down bezel.
    @ViewBuilder
    func macCleanMenuButton() -> some View {
        #if targetEnvironment(macCatalyst)
        self
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        #else
        self
        #endif
    }

    /// Renders borderless inputs cleanly inside custom glass capsules / grouped rows on Mac Catalyst.
    @ViewBuilder
    func macCleanTextField() -> some View {
        #if targetEnvironment(macCatalyst)
        self
            .textFieldStyle(.plain)
            .focusEffectDisabled()
        #else
        self
        #endif
    }

    /// Gives SwiftUI `.sheet` presentations a comfortable desktop window size on Mac Catalyst.
    @ViewBuilder
    func macSheetSize(width: CGFloat = 560, height: CGFloat = 640) -> some View {
        #if targetEnvironment(macCatalyst)
        self.frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
        #else
        self
        #endif
    }

    /// Uses compact `.inline` navigation titles on Mac Catalyst where the system titlebar is hidden.
    @ViewBuilder
    func macInlineNavigationTitleIfNeeded() -> some View {
        #if targetEnvironment(macCatalyst)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self.navigationBarTitleDisplayMode(.large)
        #endif
    }
}

private struct MacSettingsDetailContainerModifier: ViewModifier {
    @State private var containerWidth: CGFloat = 0

    private var horizontalMargin: CGFloat? {
        #if targetEnvironment(macCatalyst)
        let targetMaxWidth: CGFloat = 820
        #else
        let targetMaxWidth: CGFloat = 760
        #endif
        let extra = floor((containerWidth - targetMaxWidth) / 2)
        return extra > 20 ? extra : nil
    }

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, horizontalMargin, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                if abs(containerWidth - newWidth) > 0.5 {
                    containerWidth = newWidth
                }
            }
    }
}

// MARK: - Mac Clean Inline Menu Picker Row

/// Replaces AppKit's chunky grey `NSPopUpButton` box inside grouped SwiftUI settings lists on Mac Catalyst
/// with a clean, borderless right-aligned value + chevron menu row, while leaving iOS/iPadOS untouched.
struct MacCleanMenuPickerRow<SelectionValue: Hashable>: View {
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    let options: [(value: SelectionValue, label: String, subtitle: String?)]
    @Binding var selection: SelectionValue

    init(
        title: String,
        detail: String? = nil,
        symbol: String? = nil,
        options: [(value: SelectionValue, label: String)],
        selection: Binding<SelectionValue>
    ) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.options = options.map { ($0.value, $0.label, nil) }
        self._selection = selection
    }

    init(
        title: String,
        detail: String? = nil,
        symbol: String? = nil,
        detailedOptions: [(value: SelectionValue, label: String, subtitle: String?)],
        selection: Binding<SelectionValue>
    ) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.options = detailedOptions
        self._selection = selection
    }

    private var selectedLabel: String {
        options.first(where: { $0.value == selection })?.label ?? ""
    }

    var body: some View {
        #if targetEnvironment(macCatalyst)
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button {
                    selection = option.value
                } label: {
                    if option.value == selection {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                    if let sub = option.subtitle, !sub.isEmpty {
                        Text(sub)
                    }
                }
            }
        } label: {
            HStack(spacing: 10) {
                SettingsRowLabel(title: title, detail: detail, symbol: symbol)
                Spacer(minLength: 12)
                HStack(spacing: 5) {
                    Text(selectedLabel)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        #else
        Picker(selection: $selection) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                if let sub = option.subtitle, !sub.isEmpty {
                    VStack(alignment: .leading) {
                        Text(option.label)
                        Text(sub)
                    }
                    .tag(option.value)
                } else {
                    Text(option.label).tag(option.value)
                }
            }
        } label: {
            SettingsRowLabel(title: title, detail: detail, symbol: symbol)
        }
        .pickerStyle(.menu)
        #endif
    }
}
