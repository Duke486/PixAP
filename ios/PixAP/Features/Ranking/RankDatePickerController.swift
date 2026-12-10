import UIKit

/// Native iOS 26/27 Ranking Date Picker (pure Swift, zero Flutter dependency).
final class RankDatePickerController: UIViewController, UIAdaptivePresentationControllerDelegate {

    private let picker = UIDatePicker()
    private let calendar: Calendar
    private let titleText: String
    private let cancelText: String
    private let doneText: String
    private let resetText: String?
    private var onSelect: (([Int]?) -> Void)?
    private var onReset: (() -> Void)?

    init?(
        initial: Date,
        minimum: Date,
        maximum: Date,
        title: String = "选择日期",
        cancel: String = "取消",
        done: String = "确定",
        localeIdentifier: String? = nil,
        timeZone: TimeZone = .current,
        resetTitle: String? = nil,
        onReset: (() -> Void)? = nil,
        onSelect: @escaping ([Int]?) -> Void
    ) {
        guard minimum <= maximum else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
        let rawTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.titleText = rawTitle.isEmpty ? "选择日期" : rawTitle
        self.cancelText = cancel
        self.doneText = done
        let trimmedReset = resetTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.resetText = (trimmedReset?.isEmpty == false && onReset != nil) ? trimmedReset : nil
        self.onReset = onReset
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)

        picker.calendar = calendar
        picker.timeZone = timeZone
        if let localeIdentifier {
            picker.locale = Locale(identifier: localeIdentifier)
        }
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        picker.minimumDate = minimum
        picker.maximumDate = maximum
        picker.date = min(maximum, max(minimum, initial))

        let extraResetHeight: CGFloat = self.resetText != nil ? 48 : 0
        if UIDevice.current.isPadOrMac {
            modalPresentationStyle = .formSheet
            preferredContentSize = CGSize(width: 392, height: 446 + extraResetHeight)
        } else {
            modalPresentationStyle = .pageSheet
            preferredContentSize = CGSize(width: 392, height: 456 + extraResetHeight)
        }
    }

    required init?(coder: NSCoder) { nil }

    func configureSheetIfNeeded() {
        presentationController?.delegate = self
        let idealHeight: CGFloat = resetText != nil ? 504 : 456
        if let sheet = sheetPresentationController {
            sheet.detents = [
                .custom(identifier: .init("rankDateDetent")) { context in
                    min(idealHeight, context.maximumDetentValue)
                }
            ]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 28
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground

        let headerRow = UIView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let cancelBtn = UIButton(type: .system)
        var cancelCfg = UIButton.Configuration.glass()
        cancelCfg.cornerStyle = .capsule
        cancelCfg.title = cancelText
        cancelCfg.baseForegroundColor = .label
        cancelCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        cancelBtn.configuration = cancelCfg
        cancelBtn.applyLiquidGlassButtonStyle()
        cancelBtn.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = UILabel()
        titleLbl.text = titleText
        titleLbl.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLbl.textColor = .label
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        let doneBtn = UIButton(type: .system)
        var doneCfg = UIButton.Configuration.prominentGlass()
        doneCfg.cornerStyle = .capsule
        doneCfg.title = doneText
        doneCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
        doneCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        doneBtn.configuration = doneCfg
        doneBtn.applyLiquidGlassButtonStyle()
        doneBtn.addTarget(self, action: #selector(confirm), for: .touchUpInside)
        doneBtn.translatesAutoresizingMaskIntoConstraints = false

        headerRow.addSubview(cancelBtn)
        headerRow.addSubview(titleLbl)
        headerRow.addSubview(doneBtn)

        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = false
        scrollView.showsHorizontalScrollIndicator = false

        let contentStack = UIStackView()
        contentStack.axis = .vertical
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        if let resetText {
            let resetBtn = UIButton(type: .system)
            var resetCfg = UIButton.Configuration.glass()
            resetCfg.cornerStyle = .capsule
            resetCfg.title = resetText
            resetCfg.image = UIImage(
                systemName: "arrow.uturn.backward.circle",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            )
            resetCfg.imagePadding = 6
            resetCfg.baseForegroundColor = .tintColor
            resetCfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
            resetCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 14, weight: .semibold)
                return out
            }
            resetBtn.configuration = resetCfg
            resetBtn.applyLiquidGlassButtonStyle()
            resetBtn.addTarget(self, action: #selector(resetToLatest), for: .touchUpInside)
            resetBtn.translatesAutoresizingMaskIntoConstraints = false
            resetBtn.heightAnchor.constraint(equalToConstant: 38).isActive = true
            contentStack.addArrangedSubview(resetBtn)
        }

        let cardContainer = UIView()
        cardContainer.backgroundColor = .pixapCardBackground
        cardContainer.layer.cornerRadius = 20
        cardContainer.layer.cornerCurve = .continuous
        cardContainer.translatesAutoresizingMaskIntoConstraints = false

        picker.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(picker)
        contentStack.addArrangedSubview(cardContainer)

        view.addSubview(headerRow)
        view.addSubview(scrollView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: safe.topAnchor, constant: 14),
            headerRow.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
            headerRow.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
            headerRow.heightAnchor.constraint(equalToConstant: 38),

            cancelBtn.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            cancelBtn.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            titleLbl.centerXAnchor.constraint(equalTo: headerRow.centerXAnchor),
            titleLbl.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            doneBtn.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            doneBtn.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            scrollView.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -14),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32),

            picker.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 4),
            picker.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 8),
            picker.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -8),
            picker.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -4),
        ])
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Safety net: if dismissed by system/parent for any reason, always resolve pending result!
        if isBeingDismissed || parent == nil && presentingViewController == nil {
            resolveResult(nil)
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        resolveResult(nil)
    }

    @objc private func cancel() {
        let pending = takeResult()
        dismiss(animated: true) {
            pending?(nil)
        }
    }

    @objc private func resetToLatest() {
        _ = takeResult()
        let resetHandler = onReset
        onReset = nil
        dismiss(animated: true) {
            resetHandler?()
        }
    }

    @objc private func confirm() {
        let parts = calendar.dateComponents([.year, .month, .day], from: picker.date)
        let dateArray: [Int]?
        if let year = parts.year, let month = parts.month, let day = parts.day {
            dateArray = [year, month, day]
        } else {
            dateArray = nil
        }
        let pending = takeResult()
        dismiss(animated: true) {
            pending?(dateArray)
        }
    }

    private func takeResult() -> (([Int]?) -> Void)? {
        let current = onSelect
        onSelect = nil
        return current
    }

    private func resolveResult(_ value: [Int]?) {
        guard let pending = takeResult() else { return }
        pending(value)
    }
}
