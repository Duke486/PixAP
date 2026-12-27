import AppKit
import SwiftUI

private struct MacHScrollMetrics: Equatable {
    var offsetX: CGFloat = 0
    var contentWidth: CGFloat = 0
    var containerWidth: CGFloat = 0

    var maxOffsetX: CGFloat {
        max(0, contentWidth - containerWidth)
    }

    var canScrollLeft: Bool {
        offsetX > 2
    }

    var canScrollRight: Bool {
        maxOffsetX > 2 && offsetX < (maxOffsetX - 2)
    }
}

private final class MacHorizontalScrollHostRef {
    weak var view: NSView?
}

private struct MacHorizontalScrollHostAnchor: NSViewRepresentable {
    let ref: MacHorizontalScrollHostRef

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        ref.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        ref.view = nsView
    }
}

/// Mouse-friendly universal horizontal scroll container for macOS 26.
/// Combines native `ScrollPosition` + `onScrollGeometryChange` with always-discoverable
/// single-layer Liquid Glass left/right edge scroll buttons and `Shift + Wheel` hover scrolling.
struct MacHorizontalScrollView<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    private let stepWidth: CGFloat
    private let showsIndicators: Bool
    private let content: Content

    @State private var scrollPosition = ScrollPosition(x: 0)
    @State private var metrics = MacHScrollMetrics()
    @State private var isHovered: Bool = false
    @State private var isLeftHovered: Bool = false
    @State private var isRightHovered: Bool = false
    @State private var eventMonitor: Any?
    @State private var hostRef = MacHorizontalScrollHostRef()

    init(
        stepWidth: CGFloat = 340,
        showsIndicators: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.stepWidth = stepWidth
        self.showsIndicators = showsIndicators
        self.content = content()
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: showsIndicators) {
            content
        }
        .fixedSize(horizontal: false, vertical: true)
        .scrollPosition($scrollPosition)
        .background(MacHorizontalScrollHostAnchor(ref: hostRef).allowsHitTesting(false))
        .onScrollGeometryChange(for: MacHScrollMetrics.self) { geo in
            MacHScrollMetrics(
                offsetX: (geo.contentOffset.x + geo.contentInsets.leading).rounded(),
                contentWidth: geo.contentSize.width.rounded(),
                containerWidth: geo.containerSize.width.rounded()
            )
        } action: { _, newMetrics in
            metrics = newMetrics
        }
        .overlay(alignment: .leading) {
            if metrics.canScrollLeft {
                edgeControl(isLeading: true)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .trailing) {
            if metrics.canScrollRight {
                edgeControl(isLeading: false)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: metrics.canScrollLeft)
        .animation(.easeInOut(duration: 0.18), value: metrics.canScrollRight)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                isHovered = hovering
            }
            updateEventMonitor(active: hovering)
        }
        .onDisappear {
            updateEventMonitor(active: false)
        }
    }

    @ViewBuilder
    private func edgeControl(isLeading: Bool) -> some View {
        let buttonHovered = isLeading ? isLeftHovered : isRightHovered
        let activeOpacity: Double = (isHovered || buttonHovered) ? 1.0 : 0.62
        let fadeColor = colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.06)

        ZStack(alignment: isLeading ? .leading : .trailing) {
            LinearGradient(
                colors: isLeading ? [fadeColor, .clear] : [.clear, fadeColor],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 38)
            .allowsHitTesting(false)

            Button {
                scrollBy(isLeading ? -stepWidth : stepWidth)
            } label: {
                Image(systemName: isLeading ? "chevron.left" : "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: MacLayoutTokens.circleGlassButtonSize, height: MacLayoutTokens.circleGlassButtonSize)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.14), radius: 6, y: 2)
            .padding(isLeading ? .leading : .trailing, 6)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.14)) {
                    if isLeading {
                        isLeftHovered = hovering
                    } else {
                        isRightHovered = hovering
                    }
                }
            }
        }
        .opacity(activeOpacity)
    }

    private func scrollBy(_ delta: CGFloat) {
        let clampedTarget = min(max(0, metrics.offsetX + delta), metrics.maxOffsetX)
        withAnimation(.easeInOut(duration: 0.28)) {
            scrollPosition.scrollTo(x: clampedTarget)
        }
    }

    private func updateEventMonitor(active: Bool) {
        if active {
            guard eventMonitor == nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { event in
                guard isHovered,
                      metrics.maxOffsetX > 2,
                      event.modifierFlags.contains(.shift),
                      abs(event.scrollingDeltaY) > 0.1,
                      abs(event.scrollingDeltaX) < 0.1,
                      let hostView = hostRef.view,
                      let hostWindow = hostView.window,
                      hostWindow.isKeyWindow,
                      hostWindow.attachedSheet == nil,
                      event.window === hostWindow
                else {
                    return event
                }
                let localPoint = hostView.convert(event.locationInWindow, from: nil)
                guard hostView.bounds.contains(localPoint) else {
                    return event
                }
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 18.0
                let target = min(max(0, metrics.offsetX - event.scrollingDeltaY * scale), metrics.maxOffsetX)
                scrollPosition.scrollTo(x: target)
                return nil
            }
        } else if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}
