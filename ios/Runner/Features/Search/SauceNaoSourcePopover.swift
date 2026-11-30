import UIKit
import Flutter

final class SauceNaoSourcePopover: UIViewController, UIPopoverPresentationControllerDelegate {
    private let photos: String
    private let files: String
    private let hint: String
    private var result: FlutterResult?

    init(photos: String, files: String, hint: String, result: @escaping FlutterResult) {
        self.photos = photos
        self.files = files
        self.hint = hint
        self.result = result
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        let hintLabel = UILabel()
        hintLabel.text = hint
        hintLabel.numberOfLines = 0
        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.textColor = .secondaryLabel
        hintLabel.adjustsFontForContentSizeCategory = true
        let divider = UIView()
        divider.backgroundColor = .separator
        divider.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        let stack = UIStackView(arrangedSubviews: [
            hintLabel,
            button(photos, icon: "photo.on.rectangle", source: "photos"),
            divider,
            button(files, icon: "folder", source: "files"),
        ])
        stack.axis = .vertical
        stack.setCustomSpacing(4, after: hintLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        let width = min(290, max(140, (presentingViewController?.view.bounds.width ?? 320) - 36))
        let size = stack.systemLayoutSizeFitting(
            CGSize(width: width - 24, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        preferredContentSize = CGSize(width: width, height: ceil(size.height) + 20)
    }

    private func button(_ title: String, icon: String, source: String) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: icon)
        configuration.imagePadding = 8
        configuration.baseForegroundColor = .label
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.dismiss(animated: true) { self.complete(source) }
        })
        button.contentHorizontalAlignment = .leading
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    func adaptivePresentationStyle(
        for controller: UIPresentationController,
        traitCollection: UITraitCollection
    ) -> UIModalPresentationStyle {
        .none
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        complete(nil)
    }

    private func complete(_ source: String?) {
        let callback = result
        result = nil
        callback?(source)
    }
}
