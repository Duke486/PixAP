import Flutter
import UIKit

/// Liquid Glass ranking date picker (Requirement #10):
/// - On iPhone: bottom-anchored floating Liquid Glass popup card over a soft
///   dimmed backdrop (never occupying the entire screen!).
/// - On iPad: compact popover anchored directly to the ranking menu button (or
///   centered floating Liquid Glass card when no anchor is visible).
final class RankDatePickerController: UIViewController,
    UIPopoverPresentationControllerDelegate,
    UIAdaptivePresentationControllerDelegate {

    private let picker = UIDatePicker()
    private let calendar: Calendar
    private let titleText: String
    private let cancelText: String
    private let doneText: String
    private let isPopoverMode: Bool
    private var result: FlutterResult?

    private let backdropView = UIView()
    private let glassCard = UIVisualEffectView(effect: UIGlassEffect(style: .regular))

    init?(arguments: [String: Any], isPopover: Bool = false, result: @escaping FlutterResult) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func date(_ key: String) -> Date? {
            guard let parts = arguments[key] as? [Int], parts.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
        guard let minimum = date("minimum"), let maximum = date("maximum"),
              let initial = date("initial"), minimum <= maximum else { return nil }
        self.calendar = calendar
        self.isPopoverMode = isPopover
        self.titleText = (arguments["title"] as? String) ?? "选择日期"
        self.cancelText = (arguments["cancel"] as? String) ?? "取消"
        self.doneText = (arguments["done"] as? String) ?? "确定"
        self.result = result
        super.init(nibName: nil, bundle: nil)

        if let dark = arguments["dark"] as? Bool {
            overrideUserInterfaceStyle = dark ? .dark : .light
        }
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        picker.calendar = calendar
        if let locale = arguments["locale"] as? String {
            picker.locale = Locale(identifier: locale)
        }
        picker.minimumDate = minimum
        picker.maximumDate = maximum
        picker.date = min(maximum, max(minimum, initial))

        if isPopover {
            modalPresentationStyle = .popover
            preferredContentSize = CGSize(width: 368, height: 420)
        } else {
            modalPresentationStyle = .overFullScreen
            modalTransitionStyle = .crossDissolve
        }
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        if isPopoverMode {
            view.backgroundColor = .clear
            buildCardContents(in: view, inset: 12)
            updatePopoverSize()
            return
        }

        view.backgroundColor = .clear

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.24)
        backdropView.alpha = 0
        backdropView.frame = view.bounds
        backdropView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let tap = UITapGestureRecognizer(target: self, action: #selector(cancel))
        backdropView.addGestureRecognizer(tap)
        view.addSubview(backdropView)

        glassCard.cornerConfiguration = .corners(radius: 28)
        glassCard.layer.shadowColor = UIColor.black.cgColor
        glassCard.layer.shadowOpacity = 0.22
        glassCard.layer.shadowRadius = 26
        glassCard.layer.shadowOffset = CGSize(width: 0, height: 10)
        glassCard.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(glassCard)

        buildCardContents(in: glassCard.contentView, inset: 14)

        let safe = view.safeAreaLayoutGuide
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        if isPad {
            NSLayoutConstraint.activate([
                glassCard.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                glassCard.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
                glassCard.widthAnchor.constraint(equalToConstant: 380),
            ])
            glassCard.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            glassCard.alpha = 0
        } else {
            NSLayoutConstraint.activate([
                glassCard.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
                glassCard.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
                glassCard.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -10),
            ])
            glassCard.transform = CGAffineTransform(translationX: 0, y: 80)
            glassCard.alpha = 0
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !isPopoverMode else { return }
        UIView.animate(springDuration: 0.34, bounce: 0.14) {
            self.backdropView.alpha = 1
            self.glassCard.alpha = 1
            self.glassCard.transform = .identity
        }
    }

    private func buildCardContents(in host: UIView, inset: CGFloat) {
        let headerRow = UIView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let cancelBtn = UIButton(type: .system)
        cancelBtn.setTitle(cancelText, for: .normal)
        cancelBtn.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        cancelBtn.setTitleColor(.secondaryLabel, for: .normal)
        cancelBtn.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = UILabel()
        titleLbl.text = titleText
        titleLbl.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLbl.textColor = .label
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        let doneBtn = UIButton(type: .system)
        var doneCfg = UIButton.Configuration.prominentGlass()
        doneCfg.cornerStyle = .capsule
        doneCfg.baseBackgroundColor = .systemBlue
        doneCfg.baseForegroundColor = .white
        doneCfg.title = doneText
        doneCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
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

        picker.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(headerRow)
        host.addSubview(picker)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: host.topAnchor, constant: inset),
            headerRow.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: inset + 2),
            headerRow.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -(inset + 2)),
            headerRow.heightAnchor.constraint(equalToConstant: 36),

            cancelBtn.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            cancelBtn.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            titleLbl.centerXAnchor.constraint(equalTo: headerRow.centerXAnchor),
            titleLbl.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            doneBtn.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            doneBtn.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            picker.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 4),
            picker.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: inset - 2),
            picker.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -(inset - 2)),
            picker.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -inset),
        ])
    }

    private func updatePopoverSize() {
        let width: CGFloat = 368
        let fitting = picker.systemLayoutSizeFitting(
            CGSize(width: width - 24, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        let h = (fitting.height > 1 ? ceil(fitting.height) : 340) + 68
        preferredContentSize = CGSize(width: width, height: h)
    }

    @objc private func cancel() { finish(nil) }

    @objc private func confirm() {
        let parts = calendar.dateComponents([.year, .month, .day], from: picker.date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else {
            finish(nil)
            return
        }
        finish([year, month, day])
    }

    private func finish(_ date: [Int]?) {
        guard let completion = result else { return }
        result = nil
        if isPopoverMode {
            dismiss(animated: true) { completion(date) }
        } else {
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            UIView.animate(springDuration: 0.24, bounce: 0) {
                self.backdropView.alpha = 0
                self.glassCard.alpha = 0
                self.glassCard.transform = isPad
                    ? CGAffineTransform(scaleX: 0.94, y: 0.94)
                    : CGAffineTransform(translationX: 0, y: 80)
            } completion: { _ in
                self.dismiss(animated: false) { completion(date) }
            }
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        result?(nil)
        result = nil
    }
}
