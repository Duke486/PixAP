import Flutter
import UIKit

/// Native iOS 26/27 Ranking Date Picker (Requirement #17 / Follow-up #6):
/// - Uses standard UIKit `.formSheet` (iPad) and `.pageSheet` with custom detent (iPhone)
///   plus `UIAdaptivePresentationControllerDelegate` so swipe-down / tap-outside ALWAYS
///   resolves the `FlutterResult` cleanly and NEVER leaves a stuck invisible overlay
///   freezing touch input across the app!
final class RankDatePickerController: UIViewController, UIAdaptivePresentationControllerDelegate {

    private let picker = UIDatePicker()
    private let calendar: Calendar
    private let titleText: String
    private let cancelText: String
    private let doneText: String
    private var result: FlutterResult?

    init?(arguments: [String: Any], result: @escaping FlutterResult) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func date(_ key: String) -> Date? {
            guard let parts = arguments[key] as? [Int], parts.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
        guard let minimum = date("minimum"), let maximum = date("maximum"),
              let initial = date("initial"), minimum <= maximum else { return nil }
        self.calendar = calendar
        let rawTitle = (arguments["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.titleText = rawTitle.isEmpty ? "选择日期" : rawTitle
        self.cancelText = (arguments["cancel"] as? String) ?? "取消"
        self.doneText = (arguments["done"] as? String) ?? "确定"
        self.result = result
        super.init(nibName: nil, bundle: nil)

        if let dark = arguments["dark"] as? Bool {
            overrideUserInterfaceStyle = dark ? .dark : .light
        }
        picker.calendar = calendar
        if let locale = arguments["locale"] as? String {
            picker.locale = Locale(identifier: locale)
        }
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        picker.minimumDate = minimum
        picker.maximumDate = maximum
        picker.date = min(maximum, max(minimum, initial))

        if UIDevice.current.userInterfaceIdiom == .pad {
            modalPresentationStyle = .formSheet
            preferredContentSize = CGSize(width: 392, height: 446)
        } else {
            modalPresentationStyle = .pageSheet
            preferredContentSize = CGSize(width: 392, height: 456)
        }
    }

    required init?(coder: NSCoder) { nil }

    func configureSheetIfNeeded() {
        presentationController?.delegate = self
        if let sheet = sheetPresentationController {
            sheet.detents = [
                .custom(identifier: .init("rankDateDetent")) { _ in 456 }
            ]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 28
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        let headerRow = UIView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let cancelBtn = UIButton(type: .system)
        cancelBtn.setTitle(cancelText, for: .normal)
        cancelBtn.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        cancelBtn.setTitleColor(.secondaryLabel, for: .normal)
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
        doneCfg.baseBackgroundColor = .systemBlue
        doneCfg.baseForegroundColor = .white
        doneCfg.title = doneText
        doneCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
        doneCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        doneBtn.configuration = doneCfg
        doneBtn.addTarget(self, action: #selector(confirm), for: .touchUpInside)
        doneBtn.translatesAutoresizingMaskIntoConstraints = false

        headerRow.addSubview(cancelBtn)
        headerRow.addSubview(titleLbl)
        headerRow.addSubview(doneBtn)

        let cardContainer = UIView()
        cardContainer.backgroundColor = .secondarySystemGroupedBackground
        cardContainer.layer.cornerRadius = 20
        cardContainer.layer.cornerCurve = .continuous
        cardContainer.translatesAutoresizingMaskIntoConstraints = false

        picker.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(picker)

        view.addSubview(headerRow)
        view.addSubview(cardContainer)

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

            cardContainer.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 10),
            cardContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            cardContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            cardContainer.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor, constant: -12),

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

    private func takeResult() -> FlutterResult? {
        let current = result
        result = nil
        return current
    }

    private func resolveResult(_ value: [Int]?) {
        guard let pending = takeResult() else { return }
        pending(value)
    }
}
