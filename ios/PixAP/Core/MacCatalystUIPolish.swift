import SwiftUI

extension View {
    /// Centers grouped settings lists within a comfortable reading column (~760pt on iPad)
    /// when presented in wide split-view detail panes using `.onGeometryChange` + horizontal
    /// `.contentMargins` so `List` is never wrapped in `GeometryReader` and top margins / scroll-edge
    /// effects remain intact. Automatically a no-op on narrow iPhone canvases.
    @ViewBuilder
    func macSettingsDetailContainer() -> some View {
        self.modifier(MacSettingsDetailContainerModifier())
    }
}

private struct MacSettingsDetailContainerModifier: ViewModifier {
    @State private var containerWidth: CGFloat = 0

    private var horizontalMargin: CGFloat? {
        let targetMaxWidth: CGFloat = 760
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

/// Clean menu picker row inside grouped SwiftUI settings lists.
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

    var body: some View {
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
    }
}
