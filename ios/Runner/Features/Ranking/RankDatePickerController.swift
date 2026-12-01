import UIKit
import Flutter

final class RankDatePickerController: UIViewController, UIAdaptivePresentationControllerDelegate {
    private let picker = UIDatePicker()
    private let calendar: Calendar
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
        self.result = result
        super.init(nibName: nil, bundle: nil)

        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        picker.calendar = calendar
        if let locale = arguments["locale"] as? String { picker.locale = Locale(identifier: locale) }
        picker.minimumDate = minimum
        picker.maximumDate = maximum
        picker.date = min(maximum, max(minimum, initial))
        navigationItem.title = arguments["title"] as? String
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: arguments["cancel"] as? String, style: .plain, target: self, action: #selector(cancel)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: arguments["done"] as? String, style: .prominent, target: self, action: #selector(confirm)
        )
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        picker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(picker)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            picker.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            picker.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            picker.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            picker.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor),
            picker.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor),
        ])
        updatePreferredContentSize()
    }

    /// The inline calendar sizes itself to its content. Report that size so a
    /// `.pageSheet` / `.medium()` detent can show the whole month without clipping.
    private func updatePreferredContentSize() {
        let width: CGFloat = 420
        let fitting = picker.systemLayoutSizeFitting(
            CGSize(width: width - 24, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        let pickerHeight = fitting.height > 1 ? ceil(fitting.height) : 350
        let contentSize = CGSize(width: width, height: pickerHeight + 16)
        if preferredContentSize != contentSize {
            preferredContentSize = contentSize
        }
        if let navigation = navigationController {
            let barHeight = max(44, navigation.navigationBar.frame.height)
            let navigationSize = CGSize(width: width, height: contentSize.height + barHeight + 8)
            if navigation.preferredContentSize != navigationSize {
                navigation.preferredContentSize = navigationSize
            }
        }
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
        dismiss(animated: true) { completion(date) }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        result?(nil)
        result = nil
    }
}
