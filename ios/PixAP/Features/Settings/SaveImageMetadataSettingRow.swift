import PixAPCore
import SwiftUI
import UIKit

// MARK: - Inline Expandable & Draggable Image Metadata Field Selector

// 用户决策：偏好设置新增「保存图片时写入作品信息」开关；开启后选项行平滑变高，下方灰字提示「拖动即可排序」，
// 提供内联 Tag 风格多选勾选器（不使用 {title} 等代码占位符），默认勾选：标题、译文标题（如果可用）、插画ID、Part，
// 默认不勾选：画师ID、作品链接。
struct SaveImageMetadataSettingRow: View {
    @ObservedObject var model: MoreSettingsModel

    var body: some View {
        let _ = model.settingsRevision
        let s = model.settings
        let isEnabled = s.saveImageEmbedMetadata
        let orderedFields = s.saveImageMetadataFieldOrder
        let enabledSet = s.saveImageMetadataEnabledFields

        VStack(alignment: .leading, spacing: isEnabled ? 10 : 0) {
            Toggle(
                model.l10n("save_image_embed_metadata", fallback: "保存图片时写入作品信息"),
                isOn: Binding(
                    get: { s.saveImageEmbedMetadata },
                    set: { newValue in
                        model.triggerHaptic()
                        withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
                            s.saveImageEmbedMetadata = newValue
                            model.bumpRevision()
                        }
                    }
                )
            )
            .accessibilityIdentifier("settings-quality-save_image_embed_metadata")

            if isEnabled {
                Text(model.l10n("drag_to_reorder", fallback: "拖动即可排序"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                MetadataTagFlowReorderRepresentable(
                    orderedFields: orderedFields,
                    enabledFields: enabledSet,
                    labels: Dictionary(uniqueKeysWithValues: ImageMetadataField.allCases.map { ($0, label(for: $0)) }),
                    onToggle: { field in
                        toggle(field: field, in: s)
                    },
                    onReorder: { newOrder in
                        s.saveImageMetadataFieldOrder = newOrder
                        model.bumpRevision()
                    }
                )
                .padding(.top, 2)
                .padding(.bottom, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.spring(duration: 0.28, bounce: 0.08), value: isEnabled)
        .settingsRowBackground()
    }

    private func label(for field: ImageMetadataField) -> String {
        switch field {
        case .title:
            return model.l10n("metadata_field_title", fallback: "标题")
        case .translatedTitle:
            return model.l10n("metadata_field_translated_title", fallback: "译文标题（如果可用）")
        case .illustId:
            return model.l10n("metadata_field_illust_id", fallback: "插画ID")
        case .part:
            return model.l10n("metadata_field_part", fallback: "Part")
        case .userId:
            return model.l10n("metadata_field_user_id", fallback: "画师ID")
        case .artworkUrl:
            return model.l10n("metadata_field_artwork_url", fallback: "作品链接")
        }
    }

    private func toggle(field: ImageMetadataField, in settings: AppSettingsStore) {
        PixAPHaptics.selection()
        var current = settings.saveImageMetadataEnabledFields
        if current.contains(field) {
            current.remove(field)
        } else {
            current.insert(field)
        }
        settings.saveImageMetadataEnabledFields = current
        model.bumpRevision()
    }
}

// MARK: - Native UIKit Single-Tag Drag-to-Reorder Flow Container

/// Avoids SwiftUI `List` + `.onDrag` (`UIDragInteraction`), which lifts the entire `UICollectionViewListCell`
/// row as a translucent ghost preview on iOS. Instead drives single-chip press-and-drag directly with
/// `UILongPressGestureRecognizer`, keeping only the grabbed tag floating under the finger while sibling
/// tags animate smoothly into their new slots.
private struct MetadataTagFlowReorderRepresentable: UIViewRepresentable {
    let orderedFields: [ImageMetadataField]
    let enabledFields: Set<ImageMetadataField>
    let labels: [ImageMetadataField: String]
    let onToggle: (ImageMetadataField) -> Void
    let onReorder: ([ImageMetadataField]) -> Void

    func makeUIView(context: Context) -> MetadataTagFlowContainerView {
        let view = MetadataTagFlowContainerView()
        view.onToggle = onToggle
        view.onReorder = onReorder
        view.configure(orderedFields: orderedFields, enabledFields: enabledFields, labels: labels)
        return view
    }

    func updateUIView(_ uiView: MetadataTagFlowContainerView, context: Context) {
        uiView.onToggle = onToggle
        uiView.onReorder = onReorder
        uiView.configure(orderedFields: orderedFields, enabledFields: enabledFields, labels: labels)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: MetadataTagFlowContainerView,
        context: Context
    ) -> CGSize? {
        let width = proposal.width ?? uiView.bounds.width
        let effectiveWidth = width > 1 ? width : 320
        return uiView.measureSize(forWidth: effectiveWidth)
    }
}

@MainActor
private final class MetadataTagFlowContainerView: UIView, UIGestureRecognizerDelegate {
    private let hSpacing: CGFloat = 8
    private let vSpacing: CGFloat = 8

    var onToggle: ((ImageMetadataField) -> Void)?
    var onReorder: (([ImageMetadataField]) -> Void)?

    private var orderedFields: [ImageMetadataField] = ImageMetadataField.defaultOrder
    private var enabledFields: Set<ImageMetadataField> = Set(ImageMetadataField.defaultEnabled)
    private var labels: [ImageMetadataField: String] = [:]
    private var chipViews: [ImageMetadataField: MetadataTagChipView] = [:]

    private var draggingField: ImageMetadataField?
    private var orderBeforeDrag: [ImageMetadataField]?
    private var dragGrabOffset: CGPoint = .zero
    private var lastMeasuredWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.18
        longPress.allowableMovement = 14
        longPress.cancelsTouchesInView = true
        longPress.delegate = self
        addGestureRecognizer(longPress)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.refreshAllChipAppearances()
            self.setNeedsLayout()
            self.invalidateIntrinsicContentSize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        orderedFields: [ImageMetadataField],
        enabledFields: Set<ImageMetadataField>,
        labels: [ImageMetadataField: String]
    ) {
        // While actively dragging, preserve the live in-flight order owned by the drag gesture.
        if draggingField == nil {
            self.orderedFields = orderedFields
        }
        self.enabledFields = enabledFields
        self.labels = labels

        for field in self.orderedFields {
            let chip: MetadataTagChipView
            if let existing = chipViews[field] {
                chip = existing
            } else {
                chip = MetadataTagChipView(field: field)
                chip.onTap = { [weak self] tapped in
                    guard let self, self.draggingField == nil else { return }
                    self.onToggle?(tapped)
                }
                chipViews[field] = chip
                addSubview(chip)
            }
            let title = labels[field] ?? field.rawValue
            let checked = enabledFields.contains(field)
            chip.configure(title: title, checked: checked, accentColor: tintColor ?? .systemBlue)
            updateAccessibilityActions(for: chip, field: field)
        }

        if draggingField == nil {
            setNeedsLayout()
            invalidateIntrinsicContentSize()
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil && draggingField != nil {
            finishDrag(commit: false)
        }
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        refreshAllChipAppearances()
    }

    private func refreshAllChipAppearances() {
        let accent = tintColor ?? .systemBlue
        for (field, chip) in chipViews {
            chip.configure(
                title: labels[field] ?? field.rawValue,
                checked: enabledFields.contains(field),
                accentColor: accent
            )
        }
    }

    private func updateAccessibilityActions(for chip: MetadataTagChipView, field: ImageMetadataField) {
        guard let idx = orderedFields.firstIndex(of: field) else { return }
        var actions: [UIAccessibilityCustomAction] = []
        if idx > 0 {
            actions.append(UIAccessibilityCustomAction(name: "←") { [weak self] _ in
                self?.stepField(field, by: -1)
                return true
            })
        }
        if idx + 1 < orderedFields.count {
            actions.append(UIAccessibilityCustomAction(name: "→") { [weak self] _ in
                self?.stepField(field, by: 1)
                return true
            })
        }
        chip.accessibilityCustomActions = actions
    }

    private func stepField(_ field: ImageMetadataField, by delta: Int) {
        guard let from = orderedFields.firstIndex(of: field) else { return }
        let to = from + delta
        guard orderedFields.indices.contains(to) else { return }
        let moved = orderedFields.remove(at: from)
        orderedFields.insert(moved, at: to)
        PixAPHaptics.selection()
        UIView.animate(springDuration: 0.24, bounce: 0.08) {
            self.applyFlowLayout(width: self.bounds.width, skipField: nil)
        }
        for (f, chip) in chipViews { updateAccessibilityActions(for: chip, field: f) }
        onReorder?(orderedFields)
    }

    func measureSize(forWidth width: CGFloat) -> CGSize {
        let maxW = max(120, width)
        let (_, totalHeight) = computeFrames(for: orderedFields, maxWidth: maxW)
        return CGSize(width: maxW, height: max(32, totalHeight))
    }

    override var intrinsicContentSize: CGSize {
        let width = bounds.width > 1 ? bounds.width : (lastMeasuredWidth > 1 ? lastMeasuredWidth : 320)
        return measureSize(forWidth: width)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1 else { return }
        let widthChanged = abs(bounds.width - lastMeasuredWidth) > 0.5
        lastMeasuredWidth = bounds.width
        applyFlowLayout(width: bounds.width, skipField: draggingField)
        if widthChanged {
            invalidateIntrinsicContentSize()
        }
    }

    private func computeFrames(
        for fields: [ImageMetadataField],
        maxWidth: CGFloat
    ) -> ([ImageMetadataField: CGRect], CGFloat) {
        var frames: [ImageMetadataField: CGRect] = [:]
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for field in fields {
            guard let chip = chipViews[field] else { continue }
            let size = chip.measuredChipSize(maxWidth: maxWidth)
            if x > 0 && x + size.width > maxWidth + 0.5 {
                x = 0
                y += rowHeight + vSpacing
                rowHeight = 0
            }
            frames[field] = CGRect(x: x, y: y, width: min(size.width, maxWidth), height: size.height)
            x += size.width + hSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return (frames, y + rowHeight)
    }

    private func applyFlowLayout(width: CGFloat, skipField: ImageMetadataField?) {
        let (frames, _) = computeFrames(for: orderedFields, maxWidth: max(120, width))
        for (field, frame) in frames where field != skipField {
            if let chip = chipViews[field] {
                chip.bounds = CGRect(origin: .zero, size: frame.size)
                chip.center = CGPoint(x: frame.midX, y: frame.midY)
            }
        }
    }

    // MARK: - Single-Chip Long-Press Drag Reordering

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let pt = gestureRecognizer.location(in: self)
        return field(at: pt) != nil
    }

    private func field(at point: CGPoint) -> ImageMetadataField? {
        for field in orderedFields {
            if let chip = chipViews[field], chip.frame.insetBy(dx: -3, dy: -3).contains(point) {
                return field
            }
        }
        return nil
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        let location = gesture.location(in: self)
        switch gesture.state {
        case .began:
            guard let grabbed = field(at: location),
                  let chip = chipViews[grabbed] else { return }
            draggingField = grabbed
            orderBeforeDrag = orderedFields
            dragGrabOffset = CGPoint(x: location.x - chip.center.x, y: location.y - chip.center.y)
            bringSubviewToFront(chip)
            PixAPHaptics.impact(.medium)
            chip.setDraggingAppearance(true)

        case .changed:
            guard let grabbed = draggingField,
                  let chip = chipViews[grabbed] else { return }
            let newCenter = CGPoint(x: location.x - dragGrabOffset.x, y: location.y - dragGrabOffset.y)
            chip.center = newCenter
            reorderIfNeeded(forDraggedField: grabbed, at: newCenter)

        case .ended:
            finishDrag(commit: true)

        case .cancelled, .failed:
            finishDrag(commit: false)

        default:
            break
        }
    }

    private func reorderIfNeeded(forDraggedField grabbed: ImageMetadataField, at center: CGPoint) {
        guard let fromIndex = orderedFields.firstIndex(of: grabbed) else { return }
        let (frames, _) = computeFrames(for: orderedFields, maxWidth: max(120, bounds.width))

        // Prefer direct hit inside another chip's slot; fall back to nearest slot on the same row
        // when dragging horizontally into inter-chip spacing.
        var targetIndex: Int?
        for (idx, candidate) in orderedFields.enumerated() where candidate != grabbed {
            if let rect = frames[candidate], rect.insetBy(dx: -4, dy: -4).contains(center) {
                targetIndex = idx
                break
            }
        }
        if targetIndex == nil {
            var bestIdx: Int?
            var bestDist = CGFloat.greatestFiniteMagnitude
            for (idx, candidate) in orderedFields.enumerated() where candidate != grabbed {
                guard let rect = frames[candidate] else { continue }
                let dy = abs(center.y - rect.midY)
                guard dy <= rect.height * 0.75 else { continue }
                let dx = abs(center.x - rect.midX)
                let dist = dx + dy * 1.5
                if dist < bestDist && dist < rect.width * 0.65 {
                    bestDist = dist
                    bestIdx = idx
                }
            }
            targetIndex = bestIdx
        }

        guard let toIndex = targetIndex, toIndex != fromIndex else { return }
        let moved = orderedFields.remove(at: fromIndex)
        orderedFields.insert(moved, at: toIndex)
        PixAPHaptics.selection()
        UIView.animate(springDuration: 0.24, bounce: 0.08) {
            self.applyFlowLayout(width: self.bounds.width, skipField: grabbed)
        }
    }

    private func finishDrag(commit: Bool) {
        guard let grabbed = draggingField else { return }
        if !commit, let previousOrder = orderBeforeDrag {
            orderedFields = previousOrder
        }
        let finalOrder = orderedFields
        draggingField = nil
        orderBeforeDrag = nil
        let chip = chipViews[grabbed]
        UIView.animate(springDuration: 0.26, bounce: 0.12) {
            chip?.setDraggingAppearance(false)
            self.applyFlowLayout(width: self.bounds.width, skipField: nil)
        }
        for (f, c) in chipViews { updateAccessibilityActions(for: c, field: f) }
        invalidateIntrinsicContentSize()
        if commit {
            onReorder?(finalOrder)
        }
    }
}

@MainActor
private final class MetadataTagChipView: UIView {
    let field: ImageMetadataField
    var onTap: ((ImageMetadataField) -> Void)?

    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var isChecked = false

    init(field: ImageMetadataField) {
        self.field = field
        super.init(frame: .zero)
        isUserInteractionEnabled = true
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.8

        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 5),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)

        isAccessibilityElement = true
        accessibilityIdentifier = "settings-metadata-tag-\(field.rawValue)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    func configure(title: String, checked: Bool, accentColor: UIColor) {
        isChecked = checked
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        iconView.image = UIImage(
            systemName: checked ? "checkmark.circle.fill" : "circle",
            withConfiguration: symbolConfig
        )
        iconView.tintColor = checked ? accentColor : .secondaryLabel

        let baseFont = UIFont.preferredFont(forTextStyle: .footnote)
        let weight: UIFont.Weight = checked ? .semibold : .medium
        titleLabel.font = UIFont.systemFont(ofSize: baseFont.pointSize, weight: weight)
        titleLabel.text = title
        titleLabel.textColor = checked ? .label : .secondaryLabel

        backgroundColor = checked
            ? accentColor.withAlphaComponent(0.14)
            : UIColor.secondaryLabel.withAlphaComponent(0.10)
        layer.borderColor = (checked
            ? accentColor.withAlphaComponent(0.45)
            : UIColor.secondaryLabel.withAlphaComponent(0.24)).cgColor

        accessibilityLabel = title
        accessibilityTraits = checked ? [.button, .selected] : [.button]
    }

    func measuredChipSize(maxWidth: CGFloat) -> CGSize {
        let chromeW: CGFloat = 10 + 14 + 5 + 11
        let maxTextW = max(40, maxWidth - chromeW)
        let textRect = titleLabel.sizeThatFits(CGSize(width: maxTextW, height: .greatestFiniteMagnitude))
        let w = ceil(min(maxWidth, textRect.width + chromeW))
        let h = ceil(max(30, textRect.height + 14))
        return CGSize(width: w, height: h)
    }

    func setDraggingAppearance(_ dragging: Bool) {
        if dragging {
            transform = CGAffineTransform(scaleX: 1.06, y: 1.06)
            alpha = 0.94
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.22
            layer.shadowRadius = 8
            layer.shadowOffset = CGSize(width: 0, height: 4)
        } else {
            transform = .identity
            alpha = 1.0
            layer.shadowOpacity = 0
            layer.shadowRadius = 0
            layer.shadowOffset = .zero
        }
    }

    @objc private func handleTap() {
        onTap?(field)
    }
}
