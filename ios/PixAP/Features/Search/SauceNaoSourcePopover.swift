import PhotosUI
import PixAPCore
import SafariServices
import UIKit
import UniformTypeIdentifiers

private func reverseSearchL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

/// Native iOS 27 Multi-Engine Reverse Image Search (`以图搜图` / SauceNAO · Ascii2D · Trace.moe) screen.
///
/// - Responsive iPhone & iPad split layout with unified smooth vertical scrolling:
///   - Floating single-layer `LiquidGlassSegmentedControl` switches between SauceNAO, Ascii2D, and Trace.moe.
///   - iPhone: Single full-height `UICollectionView` where the compact Liquid Glass query header
///     scrolls seamlessly above the 2-column match grid underneath the floating engine capsule.
///   - iPad: Spacious two-column split layout with left query sidebar and full-height scrolling results grid.
///   - Navigation bar houses a source menu (`相册 / 拍照 / 文件 / 剪贴板`) and SauceNAO personal API Key button.
final class ReverseImageSearchViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    PHPickerViewControllerDelegate,
    UIDocumentPickerDelegate,
    UIImagePickerControllerDelegate,
    UINavigationControllerDelegate,
    ArtworkZoomSourceProviding {

    enum InitialSource {
        case none
        case photos
        case camera
        case files
        case pasteboard
        case image(UIImage)
    }

    private enum Phase: Equatable {
        case idle
        case preparingImage
        case searching
        case results
        case error(String)

        var isBusy: Bool {
            self == .preparingImage || self == .searching
        }
    }

    private let initialSource: InitialSource
    private var didTriggerInitialPicker = false

    private var selectedEngine: ReverseSearchEngine = .sauceNao
    private var phase: Phase = .idle
    private var queryImage: UIImage?
    private var queryImagePath: String?
    private var ownedTemporaryImagePaths: Set<String> = []
    private var matches: [ReverseSearchEntry] = []
    private var cachedResultsByEngine: [ReverseSearchEngine: [ReverseSearchEntry]] = [:]
    private var requestGeneration = 0
    private var imageSelectionGeneration = 0
    private var searchTask: Task<Void, Never>?

    // 用户决策：以图搜图引擎切换器必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回裸 UISegmentedControl 或双层玻璃包裹。
    private let engineSegmentedControl = LiquidGlassSegmentedControl(
        items: ReverseSearchEngine.allCases.map(\.displayName)
    )
    private var apiKeyBarButtonItem: UIBarButtonItem!

    // iPad sidebar (hidden on iPhone compact mode where Section 0 renders the compact query header)
    private let padSidebar = UIView()
    private let padDivider = UIView()
    private let padPreviewContainer = UIView()
    private let padPreviewImageView = UIImageView()
    private let padDecodeSpinner = UIActivityIndicatorView(style: .medium)
    private let padEmptyHintLabel = UILabel()
    private let padStatusLabel = UILabel()
    private let padProgressBar = NonLinearHorizontalProgressBar(style: .spotlight)
    private let padSwitchSourceButton = UIButton(type: .system)
    private let padRetryButton = UIButton(type: .system)

    // Primary scrolling collection view (full-screen on iPhone, right pane on iPad)
    private var collectionView: UICollectionView!
    private var isTwoColumnMode = false
    private var activeConstraints: [NSLayoutConstraint] = []

    init(initialSource: InitialSource = .none) {
        self.initialSource = initialSource
        super.init(nibName: nil, bundle: nil)
    }

    convenience init(image: UIImage) {
        self.init(initialSource: .image(image))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        searchTask?.cancel()
        let pathsToClean = ownedTemporaryImagePaths
        for path in pathsToClean {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    private func replaceOwnedTemporaryImagePath(with newPath: String?) {
        for existing in ownedTemporaryImagePaths where existing != newPath {
            try? FileManager.default.removeItem(atPath: existing)
        }
        ownedTemporaryImagePaths.removeAll()
        if let newPath {
            ownedTemporaryImagePaths.insert(newPath)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = reverseSearchL10n("reverse_image_search", fallback: "以图搜图")
        view.backgroundColor = .pixapGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "xmark"),
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
        )

        let changeItem = UIBarButtonItem(
            title: reverseSearchL10n("reverse_search_change_image_short", fallback: "换图"),
            image: UIImage(systemName: "photo.badge.plus"),
            primaryAction: nil,
            menu: makeSourcePickerMenu()
        )
        apiKeyBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "key.fill"),
            primaryAction: UIAction { [weak self] _ in self?.presentApiKeyEditor() }
        )
        apiKeyBarButtonItem.accessibilityLabel = "SauceNAO API Key"
        updateApiKeyButtonAppearance()
        navigationItem.rightBarButtonItems = [changeItem, apiKeyBarButtonItem]

        if case .image(let img) = initialSource {
            queryImage = img
            phase = .preparingImage
        } else if case .pasteboard = initialSource {
            phase = .preparingImage
        }

        buildPadSidebar()
        buildCollectionView()
        buildEngineSegmentedControl()
        applyResponsiveLayout(force: true)
        renderState()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateDynamicBorders()
        }
    }

    private func updateDynamicBorders() {
        padPreviewContainer.layer.borderColor = UIColor.separator.withAlphaComponent(0.22).resolvedColor(with: traitCollection).cgColor
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setContentScrollView(collectionView, for: .all)
        guard !didTriggerInitialPicker else { return }
        didTriggerInitialPicker = true
        switch initialSource {
        case .none:
            break
        case .photos:
            presentPhotosPicker()
        case .camera:
            presentCameraPicker()
        case .files:
            presentFilesPicker()
        case .pasteboard:
            importFromPasteboard()
        case .image(let img):
            saveTemporaryImageAndSearch(img)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || (navigationController?.isBeingDismissed ?? false) {
            searchTask?.cancel()
            searchTask = nil
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyResponsiveLayout(force: false)
    }

    private func makeSourcePickerMenu() -> UIMenu {
        var actions: [UIAction] = [
            UIAction(title: reverseSearchL10n("reverse_search_from_photos", fallback: "从相册选择"), image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in
                self?.presentPhotosPicker()
            }
        ]
        // 用户决策：Mac 端不提供拍照识图，隐藏拍照入口（仅保留相册、文件与剪贴板）。
        #if !targetEnvironment(macCatalyst)
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            actions.append(UIAction(title: reverseSearchL10n("reverse_search_camera", fallback: "拍照识图"), image: UIImage(systemName: "camera")) { [weak self] _ in
                self?.presentCameraPicker()
            })
        }
        #endif
        actions.append(UIAction(title: reverseSearchL10n("reverse_search_from_files", fallback: "从文件选择"), image: UIImage(systemName: "folder")) { [weak self] _ in
            self?.presentFilesPicker()
        })
        actions.append(UIAction(title: reverseSearchL10n("reverse_search_from_clipboard", fallback: "从剪贴板粘贴"), image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in
            self?.importFromPasteboard()
        })
        return UIMenu(title: reverseSearchL10n("reverse_search_choose_source", fallback: "选择图片来源"), children: actions)
    }

    // MARK: - SauceNAO API Key Configuration

    private func updateApiKeyButtonAppearance() {
        let hasKey = !PixAPRuntime.shared.settings.sauceNaoApiKey.isEmpty
        apiKeyBarButtonItem.image = UIImage(systemName: hasKey ? "key.fill" : "key")
        apiKeyBarButtonItem.tintColor = hasKey ? .systemGreen : nil
    }

    private func presentApiKeyEditor() {
        let currentKey = PixAPRuntime.shared.settings.sauceNaoApiKey
        let alert = UIAlertController(
            title: "SauceNAO API Key",
            message: reverseSearchL10n(
                "reverse_search_api_key_message",
                fallback: "填写个人 SauceNAO API Key 可突破每日匿名搜图配额限制；留空则使用匿名模式。"
            ),
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = reverseSearchL10n("reverse_search_api_key_placeholder", fallback: "粘贴个人 API Key")
            tf.text = currentKey
            tf.clearButtonMode = .whileEditing
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
            tf.spellCheckingType = .no
            tf.returnKeyType = .done
        }
        alert.addAction(
            UIAlertAction(
                title: reverseSearchL10n("reverse_search_api_key_save", fallback: "保存"),
                style: .default
            ) { [weak self] _ in
                guard let self else { return }
                let raw = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let previous = PixAPRuntime.shared.settings.sauceNaoApiKey
                guard PixAPRuntime.shared.settings.updateSauceNaoApiKey(raw) else {
                    NativeHUD.showError(reverseSearchL10n("failed", fallback: "操作失败"))
                    return
                }
                self.updateApiKeyButtonAppearance()
                NativeHUD.showSuccess(
                    raw.isEmpty
                        ? reverseSearchL10n("reverse_search_api_key_anonymous_mode", fallback: "已切换为 SauceNAO 匿名模式")
                        : reverseSearchL10n("reverse_search_api_key_saved", fallback: "已保存 SauceNAO API Key")
                )
                if raw != previous, self.selectedEngine == .sauceNao, let path = self.queryImagePath {
                    self.cachedResultsByEngine.removeValue(forKey: .sauceNao)
                    self.startSearch(withFileAt: path)
                }
            }
        )
        if !currentKey.isEmpty {
            alert.addAction(
                UIAlertAction(
                    title: reverseSearchL10n("reverse_search_api_key_clear", fallback: "清除 Key"),
                    style: .destructive
                ) { [weak self] _ in
                    guard let self else { return }
                    guard PixAPRuntime.shared.settings.updateSauceNaoApiKey("") else {
                        NativeHUD.showError(reverseSearchL10n("failed", fallback: "操作失败"))
                        return
                    }
                    self.updateApiKeyButtonAppearance()
                    self.cachedResultsByEngine.removeValue(forKey: .sauceNao)
                    NativeHUD.showInfo(reverseSearchL10n("reverse_search_api_key_cleared", fallback: "已清除 SauceNAO API Key"))
                    if self.selectedEngine == .sauceNao, let path = self.queryImagePath {
                        self.startSearch(withFileAt: path)
                    }
                }
            )
        }
        alert.addAction(
            UIAlertAction(
                title: reverseSearchL10n("reverse_search_api_key_get", fallback: "获取 Key"),
                style: .default
            ) { [weak self] _ in
                guard let url = URL(string: "https://saucenao.com/user.php?page=search-api") else { return }
                self?.present(SFSafariViewController(url: url), animated: true)
            }
        )
        alert.addAction(
            UIAlertAction(title: reverseSearchL10n("cancel", fallback: "取消"), style: .cancel)
        )
        present(alert, animated: true)
    }

    // MARK: - UI Construction

    private func buildEngineSegmentedControl() {
        engineSegmentedControl.apportionsSegmentWidthsByContent = true
        engineSegmentedControl.horizontalItemPadding = 14
        engineSegmentedControl.preferredControlHeight = 38
        engineSegmentedControl.selectedSegmentIndex = ReverseSearchEngine.allCases.firstIndex(of: selectedEngine) ?? 0
        engineSegmentedControl.addTarget(self, action: #selector(handleEngineChanged), for: .valueChanged)
        engineSegmentedControl.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(engineSegmentedControl)
    }

    @objc private func handleEngineChanged() {
        let idx = engineSegmentedControl.selectedSegmentIndex
        guard ReverseSearchEngine.allCases.indices.contains(idx) else { return }
        let nextEngine = ReverseSearchEngine.allCases[idx]
        guard nextEngine != selectedEngine else { return }
        selectedEngine = nextEngine
        PixAPHaptics.selection()

        if let path = queryImagePath {
            if let cached = cachedResultsByEngine[nextEngine] {
                searchTask?.cancel()
                searchTask = nil
                requestGeneration += 1
                matches = cached
                phase = .results
                renderState()
            } else {
                startSearch(withFileAt: path)
            }
        } else {
            renderState()
        }
    }

    private func buildPadSidebar() {
        padSidebar.backgroundColor = .clear
        padSidebar.translatesAutoresizingMaskIntoConstraints = false

        padDivider.backgroundColor = UIColor.separator.withAlphaComponent(0.28)
        padDivider.translatesAutoresizingMaskIntoConstraints = false

        padPreviewContainer.backgroundColor = .pixapCardBackground
        padPreviewContainer.layer.cornerRadius = 20
        padPreviewContainer.layer.cornerCurve = .continuous
        padPreviewContainer.layer.borderWidth = 0.5
        padPreviewContainer.clipsToBounds = true
        padPreviewContainer.translatesAutoresizingMaskIntoConstraints = false
        updateDynamicBorders()

        padPreviewImageView.contentMode = .scaleAspectFit
        padPreviewImageView.clipsToBounds = true
        padPreviewImageView.backgroundColor = .clear
        padPreviewImageView.translatesAutoresizingMaskIntoConstraints = false

        padDecodeSpinner.hidesWhenStopped = true
        padDecodeSpinner.translatesAutoresizingMaskIntoConstraints = false

        padEmptyHintLabel.text = reverseSearchL10n("reverse_search_no_image", fallback: "尚未选择图片")
        padEmptyHintLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        padEmptyHintLabel.textColor = .tertiaryLabel
        padEmptyHintLabel.textAlignment = .center
        padEmptyHintLabel.translatesAutoresizingMaskIntoConstraints = false

        padPreviewContainer.addSubview(padPreviewImageView)
        padPreviewContainer.addSubview(padEmptyHintLabel)
        padPreviewContainer.addSubview(padDecodeSpinner)

        padStatusLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        padStatusLabel.textColor = .secondaryLabel
        padStatusLabel.numberOfLines = 0
        padStatusLabel.textAlignment = .center
        padStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        padProgressBar.isHidden = true
        padProgressBar.translatesAutoresizingMaskIntoConstraints = false

        var switchCfg = UIButton.Configuration.prominentGlass()
        switchCfg.cornerStyle = .capsule
        switchCfg.baseBackgroundColor = .tintColor
        switchCfg.baseForegroundColor = .white
        switchCfg.image = UIImage(systemName: "photo.badge.plus")
        switchCfg.imagePadding = 6
        switchCfg.title = reverseSearchL10n("reverse_search_choose_image", fallback: "选择图片")
        switchCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18)
        padSwitchSourceButton.configuration = switchCfg
        padSwitchSourceButton.showsMenuAsPrimaryAction = true
        padSwitchSourceButton.menu = makeSourcePickerMenu()
        padSwitchSourceButton.translatesAutoresizingMaskIntoConstraints = false

        var retryCfg = UIButton.Configuration.glass()
        retryCfg.cornerStyle = .capsule
        retryCfg.image = UIImage(systemName: "arrow.clockwise")
        retryCfg.imagePadding = 6
        retryCfg.title = reverseSearchL10n("reverse_search_retry", fallback: "重新搜索")
        retryCfg.baseForegroundColor = .label
        retryCfg.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 18, bottom: 9, trailing: 18)
        padRetryButton.configuration = retryCfg
        padRetryButton.applyLiquidGlassButtonStyle()
        padRetryButton.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)
        padRetryButton.isHidden = true
        padRetryButton.translatesAutoresizingMaskIntoConstraints = false

        padSidebar.addSubview(padPreviewContainer)
        padSidebar.addSubview(padStatusLabel)
        padSidebar.addSubview(padProgressBar)
        padSidebar.addSubview(padSwitchSourceButton)
        padSidebar.addSubview(padRetryButton)

        NSLayoutConstraint.activate([
            padPreviewContainer.topAnchor.constraint(equalTo: padSidebar.topAnchor, constant: 16),
            padPreviewContainer.leadingAnchor.constraint(equalTo: padSidebar.leadingAnchor, constant: 16),
            padPreviewContainer.trailingAnchor.constraint(equalTo: padSidebar.trailingAnchor, constant: -16),
            padPreviewContainer.heightAnchor.constraint(equalToConstant: 260),

            padPreviewImageView.topAnchor.constraint(equalTo: padPreviewContainer.topAnchor, constant: 8),
            padPreviewImageView.leadingAnchor.constraint(equalTo: padPreviewContainer.leadingAnchor, constant: 8),
            padPreviewImageView.trailingAnchor.constraint(equalTo: padPreviewContainer.trailingAnchor, constant: -8),
            padPreviewImageView.bottomAnchor.constraint(equalTo: padPreviewContainer.bottomAnchor, constant: -8),

            padEmptyHintLabel.centerXAnchor.constraint(equalTo: padPreviewContainer.centerXAnchor),
            padEmptyHintLabel.centerYAnchor.constraint(equalTo: padPreviewContainer.centerYAnchor),

            padDecodeSpinner.centerXAnchor.constraint(equalTo: padPreviewContainer.centerXAnchor),
            padDecodeSpinner.centerYAnchor.constraint(equalTo: padPreviewContainer.centerYAnchor),

            padStatusLabel.topAnchor.constraint(equalTo: padPreviewContainer.bottomAnchor, constant: 14),
            padStatusLabel.leadingAnchor.constraint(equalTo: padSidebar.leadingAnchor, constant: 18),
            padStatusLabel.trailingAnchor.constraint(equalTo: padSidebar.trailingAnchor, constant: -18),

            padProgressBar.topAnchor.constraint(equalTo: padStatusLabel.bottomAnchor, constant: 10),
            padProgressBar.leadingAnchor.constraint(equalTo: padSidebar.leadingAnchor, constant: 24),
            padProgressBar.trailingAnchor.constraint(equalTo: padSidebar.trailingAnchor, constant: -24),
            padProgressBar.heightAnchor.constraint(equalToConstant: 3.5),

            padSwitchSourceButton.topAnchor.constraint(equalTo: padProgressBar.bottomAnchor, constant: 16),
            padSwitchSourceButton.leadingAnchor.constraint(equalTo: padSidebar.leadingAnchor, constant: 20),
            padSwitchSourceButton.trailingAnchor.constraint(equalTo: padSidebar.trailingAnchor, constant: -20),
            padSwitchSourceButton.heightAnchor.constraint(equalToConstant: 44),

            padRetryButton.topAnchor.constraint(equalTo: padSwitchSourceButton.bottomAnchor, constant: 10),
            padRetryButton.leadingAnchor.constraint(equalTo: padSidebar.leadingAnchor, constant: 20),
            padRetryButton.trailingAnchor.constraint(equalTo: padSidebar.trailingAnchor, constant: -20),
            padRetryButton.heightAnchor.constraint(equalToConstant: 42),
        ])

        view.addSubview(padSidebar)
        view.addSubview(padDivider)
    }

    private func buildCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, env in
            guard let self else { return nil }
            let width = max(240, env.container.effectiveContentSize.width)

            // Section 0: Compact Query Header on iPhone only (empty on iPad where sidebar shows it)
            if sectionIndex == 0 {
                if self.isTwoColumnMode {
                    let item = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1))
                    )
                    let group = NSCollectionLayoutGroup.vertical(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1)),
                        subitems: [item]
                    )
                    return NSCollectionLayoutSection(group: group)
                }
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(104))
                )
                let group = NSCollectionLayoutGroup.vertical(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(104)),
                    subitems: [item]
                )
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 12, trailing: 16)
                return section
            }

            // Section 1: Either Match Results Grid or Centered Status/Empty/Error Card
            if self.phase == .results && !self.matches.isEmpty {
                let cols: Int = width >= 540 ? 3 : 2
                let spacing: CGFloat = 12
                let hInset: CGFloat = 16
                let availW = max(160, width - hInset * 2 - CGFloat(cols - 1) * spacing)
                let cardW = floor(availW / CGFloat(cols))
                let imageRatio: CGFloat = (self.selectedEngine == .traceMoe) ? 0.68 : 1.05
                let cardH = round(cardW * imageRatio) + 58

                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1.0 / CGFloat(cols)),
                        heightDimension: .absolute(cardH)
                    )
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1.0),
                        heightDimension: .absolute(cardH)
                    ),
                    repeatingSubitem: item,
                    count: cols
                )
                group.interItemSpacing = .fixed(spacing)

                let section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = spacing
                section.contentInsets = NSDirectionalEdgeInsets(
                    top: self.isTwoColumnMode ? 12 : 4,
                    leading: hInset,
                    bottom: 28,
                    trailing: hInset
                )
                return section
            } else {
                // Full-width status/empty/searching cell
                let minH: CGFloat = self.isTwoColumnMode ? 360 : 280
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(minH))
                )
                let group = NSCollectionLayoutGroup.vertical(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(minH)),
                    subitems: [item]
                )
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 32, trailing: 20)
                return section
            }
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .automatic
        collectionView.contentInset.top = 54
        collectionView.verticalScrollIndicatorInsets.top = 54
        collectionView.topEdgeEffect.style = .soft
        collectionView.bottomEdgeEffect.style = .soft
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            SaucePhoneQueryHeaderCell.self,
            forCellWithReuseIdentifier: SaucePhoneQueryHeaderCell.reuseIdentifier
        )
        collectionView.register(
            SauceMatchCardCell.self,
            forCellWithReuseIdentifier: SauceMatchCardCell.reuseIdentifier
        )
        collectionView.register(
            SauceStatusCell.self,
            forCellWithReuseIdentifier: SauceStatusCell.reuseIdentifier
        )
        view.addSubview(collectionView)
    }

    private func applyResponsiveLayout(force: Bool) {
        let wide = view.bounds.width >= 660
        guard force || wide != isTwoColumnMode else { return }
        isTwoColumnMode = wide

        NSLayoutConstraint.deactivate(activeConstraints)
        activeConstraints.removeAll()

        let safe = view.safeAreaLayoutGuide
        if wide {
            padSidebar.isHidden = false
            padDivider.isHidden = false
            activeConstraints = [
                padSidebar.topAnchor.constraint(equalTo: safe.topAnchor),
                padSidebar.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
                padSidebar.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
                padSidebar.widthAnchor.constraint(equalToConstant: 268),

                padDivider.topAnchor.constraint(equalTo: view.topAnchor),
                padDivider.leadingAnchor.constraint(equalTo: padSidebar.trailingAnchor),
                padDivider.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                padDivider.widthAnchor.constraint(equalToConstant: 0.5),

                collectionView.topAnchor.constraint(equalTo: view.topAnchor),
                collectionView.leadingAnchor.constraint(equalTo: padDivider.trailingAnchor),
                collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                engineSegmentedControl.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
                engineSegmentedControl.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
                engineSegmentedControl.leadingAnchor.constraint(greaterThanOrEqualTo: collectionView.leadingAnchor, constant: 16),
                engineSegmentedControl.trailingAnchor.constraint(lessThanOrEqualTo: collectionView.trailingAnchor, constant: -16),
                engineSegmentedControl.heightAnchor.constraint(equalToConstant: 38),
            ]
        } else {
            padSidebar.isHidden = true
            padDivider.isHidden = true
            activeConstraints = [
                collectionView.topAnchor.constraint(equalTo: view.topAnchor),
                collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                engineSegmentedControl.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
                engineSegmentedControl.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                engineSegmentedControl.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
                engineSegmentedControl.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
                engineSegmentedControl.heightAnchor.constraint(equalToConstant: 38),
            ]
        }
        NSLayoutConstraint.activate(activeConstraints)
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.reloadData()
    }

    // MARK: - State Rendering

    private var statusHeadline: String {
        switch phase {
        case .idle:
            switch selectedEngine {
            case .sauceNao:
                return reverseSearchL10n("reverse_search_idle_saucenao", fallback: "选择图片以查找 Pixiv 原作")
            case .ascii2d:
                return reverseSearchL10n("reverse_search_idle_ascii2d", fallback: "使用 Ascii2D 检索插画来源")
            case .traceMoe:
                return reverseSearchL10n("reverse_search_idle_tracemoe", fallback: "使用 Trace.moe 识别番剧出处")
            }
        case .preparingImage:
            return reverseSearchL10n("reverse_search_preparing_image", fallback: "正在读取图片…")
        case .searching:
            let fmt = reverseSearchL10n("reverse_search_searching_format", fallback: "正在检索 %@…")
            return String(format: fmt, selectedEngine.displayName)
        case .error:
            let fmt = reverseSearchL10n("reverse_search_failed_format", fallback: "%@ 搜图未能完成")
            return String(format: fmt, selectedEngine.displayName)
        case .results:
            if matches.isEmpty {
                return selectedEngine == .traceMoe
                    ? reverseSearchL10n("reverse_search_empty_tracemoe", fallback: "未找到匹配的番剧镜头")
                    : reverseSearchL10n("reverse_search_empty_default", fallback: "未找到高相似度匹配结果")
            }
            let fmt = reverseSearchL10n("reverse_search_results_count_format", fallback: "匹配到 %d 条相关结果")
            return String(format: fmt, matches.count)
        }
    }

    private var statusDetail: String {
        switch phase {
        case .idle:
            let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)
            return hasCamera
                ? reverseSearchL10n("reverse_search_idle_detail_with_camera", fallback: "支持相册图片、拍照识图、本地文件或剪贴板截图")
                : reverseSearchL10n("reverse_search_idle_detail_no_camera", fallback: "支持相册图片、本地文件或剪贴板截图")
        case .preparingImage:
            return reverseSearchL10n("reverse_search_preparing_detail", fallback: "正在解析所选图片，马上开始检索")
        case .searching:
            switch selectedEngine {
            case .sauceNao:
                return reverseSearchL10n("reverse_search_searching_saucenao", fallback: "正在比对相似度并同步 Pixiv 作品详情")
            case .ascii2d:
                return reverseSearchL10n("reverse_search_searching_ascii2d", fallback: "正在执行色合/特征检索并解析出处链接")
            case .traceMoe:
                return reverseSearchL10n("reverse_search_searching_tracemoe", fallback: "正在匹配番剧帧并读取集数与时间轴")
            }
        case .error(let msg):
            return msg
        case .results:
            if matches.isEmpty {
                return selectedEngine == .sauceNao
                    ? reverseSearchL10n("reverse_search_empty_hint_saucenao", fallback: "可尝试切换 Ascii2D / Trace.moe，或使用更清晰未裁剪的原图")
                    : reverseSearchL10n("reverse_search_empty_hint_other", fallback: "可尝试切换上方搜图引擎或更换更清晰的原图再次检索")
            }
            return selectedEngine == .traceMoe
                ? reverseSearchL10n("reverse_search_results_hint_tracemoe", fallback: "点击卡片可在内置浏览器查看 AniList 番剧详情")
                : reverseSearchL10n("reverse_search_results_hint_default", fallback: "点击 Pixiv 卡片进入详情，点击站外卡片在浏览器打开")
        }
    }

    private func renderState() {
        padPreviewImageView.image = queryImage
        let isDecodingWithoutPreview = (phase == .preparingImage && queryImage == nil)
        padEmptyHintLabel.isHidden = (queryImage != nil) || isDecodingWithoutPreview
        if isDecodingWithoutPreview {
            padDecodeSpinner.startAnimating()
        } else {
            padDecodeSpinner.stopAnimating()
        }
        padStatusLabel.text = statusHeadline
        if phase.isBusy {
            padProgressBar.startAnimating()
        } else {
            padProgressBar.stopAnimating(animated: true)
        }
        var switchCfg = padSwitchSourceButton.configuration
        switchCfg?.title = queryImage == nil
            ? reverseSearchL10n("reverse_search_choose_image", fallback: "选择图片")
            : reverseSearchL10n("reverse_search_change_image", fallback: "更换图片")
        padSwitchSourceButton.configuration = switchCfg
        if case .error = phase, queryImagePath != nil {
            padRetryButton.isHidden = false
        } else {
            padRetryButton.isHidden = true
        }

        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.reloadData()
    }

    // MARK: - Image Pickers & Search Execution

    @objc private func handleRetry() {
        guard let path = queryImagePath else { return }
        cachedResultsByEngine.removeValue(forKey: selectedEngine)
        startSearch(withFileAt: path)
    }

    private func presentPhotosPicker() {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .compatible
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func presentCameraPicker() {
        #if targetEnvironment(macCatalyst)
        return
        #else
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            phase = .error(reverseSearchL10n("reverse_search_camera_unavailable", fallback: "当前设备不支持拍照识图，请从相册、文件或剪贴板选择图片。"))
            renderState()
            return
        }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.delegate = self
        present(picker, animated: true)
        #endif
    }

    private func presentFilesPicker() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        present(picker, animated: true)
    }

    private func importFromPasteboard() {
        guard let img = UIPasteboard.general.image else {
            phase = .error(
                reverseSearchL10n(
                    "reverse_search_clipboard_empty",
                    fallback: "剪贴板中当前没有可用的图片，请先复制图片或从相册选择。"
                )
            )
            renderState()
            return
        }
        PixAPHaptics.impact(.light)
        saveTemporaryImageAndSearch(img)
    }

    func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        picker.dismiss(animated: true)
        guard let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage) else {
            phase = .error(reverseSearchL10n("reverse_search_camera_read_failed", fallback: "未能读取拍摄的照片，请重试"))
            renderState()
            return
        }
        PixAPHaptics.impact(.light)
        saveTemporaryImageAndSearch(image)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }

    private func beginPreparingPickedImage() -> Int {
        imageSelectionGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        requestGeneration += 1
        matches.removeAll()
        cachedResultsByEngine.removeAll()
        queryImage = nil
        queryImagePath = nil
        phase = .preparingImage
        renderState()
        return imageSelectionGeneration
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return }
        let selectionGen = beginPreparingPickedImage()

        if provider.canLoadObject(ofClass: UIImage.self) {
            provider.loadObject(ofClass: UIImage.self) { [weak self] obj, err in
                DispatchQueue.main.async {
                    guard let self, self.imageSelectionGeneration == selectionGen else { return }
                    if let image = obj as? UIImage {
                        self.saveTemporaryImageAndSearch(image, existingSelectionGeneration: selectionGen)
                    } else {
                        self.phase = .error(
                            err?.localizedDescription
                                ?? reverseSearchL10n("reverse_search_photo_read_failed", fallback: "无法读取所选相册图片")
                        )
                        self.renderState()
                    }
                }
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] url, err in
                guard let url else {
                    DispatchQueue.main.async {
                        guard let self, self.imageSelectionGeneration == selectionGen else { return }
                        self.phase = .error(
                            err?.localizedDescription
                                ?? reverseSearchL10n("reverse_search_file_read_failed", fallback: "无法读取图片文件")
                        )
                        self.renderState()
                    }
                    return
                }
                let decoded = UIImage(contentsOfFile: url.path)
                DispatchQueue.main.async {
                    guard let self, self.imageSelectionGeneration == selectionGen else { return }
                    if let decoded {
                        self.saveTemporaryImageAndSearch(decoded, existingSelectionGeneration: selectionGen)
                    } else {
                        self.phase = .error(
                            reverseSearchL10n("reverse_search_file_decode_failed", fallback: "无法解码所选图片文件")
                        )
                        self.renderState()
                    }
                }
            }
        } else {
            phase = .error(reverseSearchL10n("reverse_search_file_read_failed", fallback: "无法读取图片文件"))
            renderState()
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let selectionGen = beginPreparingPickedImage()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let hasScope = url.startAccessingSecurityScopedResource()
            defer { if hasScope { url.stopAccessingSecurityScopedResource() } }

            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("reverse_raw_\(UUID().uuidString).\(url.pathExtension.isEmpty ? "jpg" : url.pathExtension)")
            do {
                if FileManager.default.fileExists(atPath: tmp.path) {
                    try FileManager.default.removeItem(at: tmp)
                }
                try FileManager.default.copyItem(at: url, to: tmp)
                if let decoded = UIImage(contentsOfFile: tmp.path) {
                    try? FileManager.default.removeItem(at: tmp)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.imageSelectionGeneration == selectionGen else { return }
                        self.saveTemporaryImageAndSearch(decoded, existingSelectionGeneration: selectionGen)
                    }
                } else {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.imageSelectionGeneration == selectionGen else {
                            try? FileManager.default.removeItem(at: tmp)
                            return
                        }
                        self.replaceOwnedTemporaryImagePath(with: tmp.path)
                        self.queryImage = nil
                        self.cachedResultsByEngine.removeAll()
                        self.startSearch(withFileAt: tmp.path)
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.imageSelectionGeneration == selectionGen else { return }
                    let fmt = reverseSearchL10n("reverse_search_file_open_failed_format", fallback: "无法读取所选文件：%@")
                    self.phase = .error(String(format: fmt, error.localizedDescription))
                    self.renderState()
                }
            }
        }
    }

    /// Normalizes EXIF orientation upright, scales down only when larger than 1280px,
    /// renders onto an opaque white background, and encodes crisp 0.88 JPEG for reverse search.
    private func saveTemporaryImageAndSearch(_ image: UIImage, existingSelectionGeneration: Int? = nil) {
        let selectionGen: Int
        if let existingSelectionGeneration {
            selectionGen = existingSelectionGeneration
        } else {
            imageSelectionGeneration += 1
            selectionGen = imageSelectionGeneration
        }
        searchTask?.cancel()
        searchTask = nil
        requestGeneration += 1
        queryImage = image
        cachedResultsByEngine.removeAll()
        phase = .preparingImage
        renderState()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let maxSide: CGFloat = 1280
            // `UIImage.size` is already orientation-adjusted in points; multiply by `scale` for true pixels.
            let pixelW = max(1, image.size.width * image.scale)
            let pixelH = max(1, image.size.height * image.scale)
            let longest = max(pixelW, pixelH)
            let ratio = longest > maxSide ? (maxSide / longest) : 1.0
            let targetSize = CGSize(
                width: max(1, round(pixelW * ratio)),
                height: max(1, round(pixelH * ratio))
            )

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let normalized = UIGraphicsImageRenderer(size: targetSize, format: format).image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: targetSize))
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }

            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("reverse_\(UUID().uuidString).jpg")
            guard let data = normalized.jpegData(compressionQuality: 0.88),
                  (try? data.write(to: tmp)) != nil else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.imageSelectionGeneration == selectionGen else { return }
                    self.phase = .error(
                        reverseSearchL10n("reverse_search_encode_failed", fallback: "图片编码失败，请尝试其他图片")
                    )
                    self.renderState()
                }
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.imageSelectionGeneration == selectionGen else {
                    try? FileManager.default.removeItem(at: tmp)
                    return
                }
                self.replaceOwnedTemporaryImagePath(with: tmp.path)
                self.queryImage = normalized
                self.startSearch(withFileAt: tmp.path)
            }
        }
    }

    private func startSearch(withFileAt path: String) {
        if queryImagePath != path {
            cachedResultsByEngine.removeAll()
        }
        queryImagePath = path
        if queryImage == nil {
            queryImage = UIImage(contentsOfFile: path)
        }
        searchTask?.cancel()
        requestGeneration += 1
        let gen = requestGeneration
        let engine = selectedEngine
        matches.removeAll()
        phase = .searching
        renderState()

        searchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await NativeCoreService.shared.searchReverseImage(imagePath: path, engine: engine)
            guard !Task.isCancelled, self.requestGeneration == gen, self.selectedEngine == engine else { return }
            self.searchTask = nil
            if let err = snapshot.error, !err.isEmpty {
                self.phase = .error(err)
                self.renderState()
                return
            }
            self.matches = snapshot.results
            self.cachedResultsByEngine[engine] = snapshot.results
            self.phase = .results
            PixAPHaptics.notification(self.matches.isEmpty ? .warning : .success)
            self.renderState()
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int { 2 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if section == 0 {
            return isTwoColumnMode ? 0 : (queryImage != nil || phase.isBusy ? 1 : 0)
        }
        if phase == .results && !matches.isEmpty {
            return matches.count
        }
        return 1
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if indexPath.section == 0 {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SaucePhoneQueryHeaderCell.reuseIdentifier,
                for: indexPath
            ) as! SaucePhoneQueryHeaderCell
            cell.configure(
                image: queryImage,
                headline: statusHeadline,
                detail: statusDetail,
                isSearching: phase.isBusy,
                sourceMenu: makeSourcePickerMenu()
            )
            return cell
        }

        if phase == .results && !matches.isEmpty {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SauceMatchCardCell.reuseIdentifier,
                for: indexPath
            ) as! SauceMatchCardCell
            let entry = matches[indexPath.item]
            cell.configure(
                entry: entry,
                index: indexPath.item,
                nsfwMode: PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
            )
            return cell
        }

        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: SauceStatusCell.reuseIdentifier,
            for: indexPath
        ) as! SauceStatusCell
        switch phase {
        case .idle:
            let padIdleFmt = reverseSearchL10n(
                "reverse_search_pad_idle_detail_format",
                fallback: "在左侧或右上角选择相册、拍照、文件或剪贴板图片后，%@ 匹配结果将在此展示"
            )
            cell.configure(
                symbol: "camera.viewfinder",
                tint: .tintColor,
                title: isTwoColumnMode
                    ? reverseSearchL10n("reverse_search_waiting_image", fallback: "等待选择图片")
                    : statusHeadline,
                subtitle: isTwoColumnMode
                    ? String(format: padIdleFmt, selectedEngine.displayName)
                    : statusDetail,
                isSearching: false,
                actionTitle: isTwoColumnMode ? nil : reverseSearchL10n("reverse_search_choose_image", fallback: "选择图片"),
                actionMenu: isTwoColumnMode ? nil : makeSourcePickerMenu(),
                onAction: nil
            )
        case .preparingImage, .searching:
            cell.configure(
                symbol: nil,
                tint: .tintColor,
                title: statusHeadline,
                subtitle: statusDetail,
                isSearching: true,
                actionTitle: nil,
                actionMenu: nil,
                onAction: nil
            )
        case .error(let msg):
            cell.configure(
                symbol: "exclamationmark.triangle",
                tint: .systemOrange,
                title: statusHeadline,
                subtitle: msg,
                isSearching: false,
                actionTitle: queryImagePath != nil
                    ? reverseSearchL10n("reverse_search_retry", fallback: "重新搜索")
                    : reverseSearchL10n("reverse_search_choose_image", fallback: "选择图片"),
                actionMenu: queryImagePath != nil ? nil : makeSourcePickerMenu(),
                onAction: queryImagePath != nil ? { [weak self] in self?.handleRetry() } : nil
            )
        case .results:
            cell.configure(
                symbol: "photo.badge.magnifyingglass",
                tint: .secondaryLabel,
                title: statusHeadline,
                subtitle: statusDetail,
                isSearching: false,
                actionTitle: reverseSearchL10n("reverse_search_change_image", fallback: "更换图片"),
                actionMenu: makeSourcePickerMenu(),
                onAction: nil
            )
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.section == 1, phase == .results, matches.indices.contains(indexPath.item) else { return }
        let entry = matches[indexPath.item]

        if let card = entry.card {
            let pixivCards = matches.compactMap(\.card)
            let initialIdx = pixivCards.firstIndex(where: { $0.id == card.id }) ?? 0
            let pager = ArtworkPagerViewController(
                items: pixivCards,
                initialIndex: initialIdx,
                nsfwMode: PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue,
                zoomSource: self
            )
            pager.modalPresentationStyle = .fullScreen
            let options = pager.makeZoomOptions()
            pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
                guard let self, let pager else { return nil }
                return self.sourceImageView(forArtworkID: pager.currentArtworkID)
            }
            present(pager, animated: true)
            return
        }

        if let urlStr = entry.externalUrl, let url = URL(string: urlStr),
           let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            let safari = SFSafariViewController(url: url)
            present(safari, animated: true)
        }
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = matches.firstIndex(where: { $0.card?.id == id }) else { return nil }
        let ip = IndexPath(item: idx, section: 1)
        if let cell = collectionView.cellForItem(at: ip) as? SauceMatchCardCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: ip, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: ip) as? SauceMatchCardCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {}

    #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
    func triggerDemoPreviewSearch() {
        guard PixAPRuntime.shared.isDemoMode else { return }
        if let path = DemoAssetBundle.filePath(for: "assets/demo/landscape-2.png") {
            queryImage = UIImage(contentsOfFile: path)
            startSearch(withFileAt: path)
        }
    }
    #endif
}

// MARK: - Compact iPhone Query Summary Header Cell (Scrolls With Results)

private final class SaucePhoneQueryHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "SaucePhoneQueryHeaderCell"

    private let cardView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let thumbView = UIImageView()
    private let decodeSpinner = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let progressBar = NonLinearHorizontalProgressBar(style: .spotlight)
    private let changeButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        cardView.cornerConfiguration = .corners(radius: 20)
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        thumbView.contentMode = .scaleAspectFill
        thumbView.clipsToBounds = true
        thumbView.layer.cornerRadius = 12
        thumbView.layer.cornerCurve = .continuous
        thumbView.backgroundColor = .tertiarySystemFill
        thumbView.translatesAutoresizingMaskIntoConstraints = false

        decodeSpinner.hidesWhenStopped = true
        decodeSpinner.translatesAutoresizingMaskIntoConstraints = false
        thumbView.addSubview(decodeSpinner)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 2
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        progressBar.isHidden = true
        progressBar.translatesAutoresizingMaskIntoConstraints = false

        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: "arrow.triangle.2.circlepath",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        cfg.baseForegroundColor = .label
        cfg.contentInsets = .zero
        changeButton.configuration = cfg
        changeButton.applyLiquidGlassButtonStyle()
        changeButton.showsMenuAsPrimaryAction = true
        changeButton.accessibilityLabel = reverseSearchL10n("reverse_search_change_image", fallback: "更换图片")
        changeButton.translatesAutoresizingMaskIntoConstraints = false

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, progressBar])
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false

        cardView.contentView.addSubview(thumbView)
        cardView.contentView.addSubview(textStack)
        cardView.contentView.addSubview(changeButton)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            thumbView.leadingAnchor.constraint(equalTo: cardView.contentView.leadingAnchor, constant: 12),
            thumbView.topAnchor.constraint(equalTo: cardView.contentView.topAnchor, constant: 12),
            thumbView.bottomAnchor.constraint(lessThanOrEqualTo: cardView.contentView.bottomAnchor, constant: -12),
            thumbView.widthAnchor.constraint(equalToConstant: 64),
            thumbView.heightAnchor.constraint(equalToConstant: 64),

            decodeSpinner.centerXAnchor.constraint(equalTo: thumbView.centerXAnchor),
            decodeSpinner.centerYAnchor.constraint(equalTo: thumbView.centerYAnchor),

            changeButton.trailingAnchor.constraint(equalTo: cardView.contentView.trailingAnchor, constant: -12),
            changeButton.centerYAnchor.constraint(equalTo: cardView.contentView.centerYAnchor),
            changeButton.widthAnchor.constraint(equalToConstant: 36),
            changeButton.heightAnchor.constraint(equalToConstant: 36),

            textStack.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: changeButton.leadingAnchor, constant: -10),
            textStack.centerYAnchor.constraint(equalTo: cardView.contentView.centerYAnchor),
            textStack.topAnchor.constraint(greaterThanOrEqualTo: cardView.contentView.topAnchor, constant: 12),
            textStack.bottomAnchor.constraint(lessThanOrEqualTo: cardView.contentView.bottomAnchor, constant: -12),

            progressBar.heightAnchor.constraint(equalToConstant: 3.5),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        progressBar.stopAnimating(animated: false)
        decodeSpinner.stopAnimating()
    }

    func configure(image: UIImage?, headline: String, detail: String, isSearching: Bool, sourceMenu: UIMenu) {
        thumbView.image = image
        if image == nil && isSearching {
            decodeSpinner.startAnimating()
        } else {
            decodeSpinner.stopAnimating()
        }
        titleLabel.text = headline
        subtitleLabel.text = detail
        changeButton.menu = sourceMenu
        if isSearching {
            progressBar.startAnimating()
        } else {
            progressBar.stopAnimating(animated: false)
        }
    }
}

// MARK: - Centered Status / Idle / Searching / Empty / Error Cell

private final class SauceStatusCell: UICollectionViewCell {
    static let reuseIdentifier = "SauceStatusCell"

    private let iconView = UIImageView()
    private let progressBar = NonLinearHorizontalProgressBar(style: .spotlight)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private var onAction: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)

        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 38, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.isHidden = true

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0

        subtitleLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 0

        var btnCfg = UIButton.Configuration.prominentGlass()
        btnCfg.cornerStyle = .capsule
        btnCfg.baseBackgroundColor = .tintColor
        btnCfg.baseForegroundColor = .white
        btnCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 22, bottom: 10, trailing: 22)
        actionButton.configuration = btnCfg
        actionButton.addTarget(self, action: #selector(handleActionTap), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [iconView, progressBar, titleLabel, subtitleLabel, actionButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            progressBar.widthAnchor.constraint(equalToConstant: 140),
            progressBar.heightAnchor.constraint(equalToConstant: 4),

            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 48),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -32),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        progressBar.stopAnimating(animated: false)
        onAction = nil
    }

    @objc private func handleActionTap() {
        onAction?()
    }

    func configure(
        symbol: String?,
        tint: UIColor,
        title: String,
        subtitle: String,
        isSearching: Bool,
        actionTitle: String?,
        actionMenu: UIMenu?,
        onAction: (() -> Void)?
    ) {
        if let symbol {
            iconView.image = UIImage(systemName: symbol)
            iconView.tintColor = tint
            iconView.isHidden = false
        } else {
            iconView.isHidden = true
        }

        if isSearching {
            progressBar.startAnimating()
        } else {
            progressBar.stopAnimating(animated: false)
        }

        titleLabel.text = title
        subtitleLabel.text = subtitle
        self.onAction = onAction

        if let actionTitle {
            var cfg = actionButton.configuration
            cfg?.title = actionTitle
            actionButton.configuration = cfg
            actionButton.menu = actionMenu
            actionButton.showsMenuAsPrimaryAction = (actionMenu != nil)
            actionButton.isHidden = false
        } else {
            actionButton.isHidden = true
        }
    }
}

// MARK: - Unified Reverse Search Match Card Cell

private final class SauceMatchCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SauceMatchCardCell"

    private let imageContainer = UIView()
    private let imageView = UIImageView()
    private let nsfwOverlay = NsfwStarMaskView()
    private let similarityPill = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let similarityLabel = UILabel()
    private let sourcePill = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let sourceLabel = UILabel()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private var token: UUID?
    private var representedKey: String?

    deinit {
        NativeArtworkImageLoader.shared.cancel(token)
    }

    var transitionImageView: UIImageView { imageView }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.clipsToBounds = true
        updateBorderColor()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColor()
        }

        imageContainer.clipsToBounds = true
        imageContainer.backgroundColor = .tertiarySystemFill
        imageContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageContainer)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .clear
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageContainer.addSubview(imageView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        imageContainer.addSubview(nsfwOverlay)

        similarityPill.clipsToBounds = true
        similarityPill.layer.cornerRadius = 10
        similarityPill.translatesAutoresizingMaskIntoConstraints = false
        similarityLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        similarityLabel.textColor = .white
        similarityLabel.translatesAutoresizingMaskIntoConstraints = false
        similarityPill.contentView.addSubview(similarityLabel)
        contentView.addSubview(similarityPill)

        sourcePill.clipsToBounds = true
        sourcePill.layer.cornerRadius = 10
        sourcePill.translatesAutoresizingMaskIntoConstraints = false
        sourceLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        sourceLabel.textColor = .white
        sourceLabel.translatesAutoresizingMaskIntoConstraints = false
        sourcePill.contentView.addSubview(sourceLabel)
        contentView.addSubview(sourcePill)

        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        authorLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(authorLabel)

        NSLayoutConstraint.activate([
            imageContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -58),

            imageView.topAnchor.constraint(equalTo: imageContainer.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: imageContainer.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: imageContainer.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: imageContainer.bottomAnchor),

            nsfwOverlay.topAnchor.constraint(equalTo: imageContainer.topAnchor),
            nsfwOverlay.leadingAnchor.constraint(equalTo: imageContainer.leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: imageContainer.trailingAnchor),
            nsfwOverlay.bottomAnchor.constraint(equalTo: imageContainer.bottomAnchor),

            similarityPill.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            similarityPill.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            similarityLabel.leadingAnchor.constraint(equalTo: similarityPill.contentView.leadingAnchor, constant: 8),
            similarityLabel.trailingAnchor.constraint(equalTo: similarityPill.contentView.trailingAnchor, constant: -8),
            similarityLabel.topAnchor.constraint(equalTo: similarityPill.contentView.topAnchor, constant: 3),
            similarityLabel.bottomAnchor.constraint(equalTo: similarityPill.contentView.bottomAnchor, constant: -3),

            sourcePill.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            sourcePill.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            sourcePill.leadingAnchor.constraint(greaterThanOrEqualTo: similarityPill.trailingAnchor, constant: 6),
            sourceLabel.leadingAnchor.constraint(equalTo: sourcePill.contentView.leadingAnchor, constant: 7),
            sourceLabel.trailingAnchor.constraint(equalTo: sourcePill.contentView.trailingAnchor, constant: -7),
            sourceLabel.topAnchor.constraint(equalTo: sourcePill.contentView.topAnchor, constant: 3),
            sourceLabel.bottomAnchor.constraint(equalTo: sourcePill.contentView.bottomAnchor, constant: -3),

            titleLabel.topAnchor.constraint(equalTo: imageContainer.bottomAnchor, constant: 9),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),

            authorLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            authorLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            authorLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateBorderColor() {
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).resolvedColor(with: traitCollection).cgColor
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        representedKey = nil
        imageView.image = nil
        imageView.isHidden = false
        imageView.alpha = 1
        nsfwOverlay.reset()
    }

    func configure(entry: ReverseSearchEntry, index: Int, nsfwMode: String = "show") {
        let key = "\(entry.engine.rawValue)|\(entry.card?.id ?? -1)|\(entry.externalUrl ?? entry.title)|\(index)"
        representedKey = key
        titleLabel.text = entry.title
        authorLabel.text = entry.subtitle

        if let sim = entry.similarity, !sim.isEmpty {
            let fmt = reverseSearchL10n("reverse_search_similarity_format", fallback: "相似度 %@")
            similarityLabel.text = String(format: fmt, sim)
            similarityPill.isHidden = false
        } else {
            similarityPill.isHidden = true
        }

        if entry.card != nil {
            sourceLabel.text = "Pixiv"
            sourcePill.isHidden = false
        } else if entry.engine == .traceMoe {
            sourceLabel.text = reverseSearchL10n("reverse_search_source_anime", fallback: "番剧")
            sourcePill.isHidden = false
        } else if entry.externalUrl != nil {
            sourceLabel.text = reverseSearchL10n("reverse_search_source_external", fallback: "站外")
            sourcePill.isHidden = false
        } else {
            sourcePill.isHidden = true
        }

        let isNsfw = entry.card?.isNsfw == true
        let effectiveNsfwMode = isNsfw ? (entry.card?.maskMode ?? nsfwMode) : "show"
        let replaces = effectiveNsfwMode == "replace"
        let blurred = effectiveNsfwMode == "mask"
        imageView.isHidden = replaces
        nsfwOverlay.apply(mode: effectiveNsfwMode, seed: entry.card?.id ?? index)

        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        guard !replaces else {
            imageView.image = nil
            return
        }
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: entry.thumbnailPath,
            url: entry.thumbnailUrl,
            blurred: blurred,
            maxPixelDimension: 512
        ) {
            imageView.setArtworkImage(cached, animated: false)
        } else if entry.thumbnailPath != nil || (entry.thumbnailUrl?.isEmpty == false) {
            imageView.image = nil
            imageView.alpha = 0
            token = NativeArtworkImageLoader.shared.loadImage(
                path: entry.thumbnailPath,
                url: entry.thumbnailUrl,
                blurred: blurred,
                priority: true,
                maxPixelDimension: 512
            ) { [weak self] img in
                guard let self, self.representedKey == key, let img else { return }
                self.imageView.setArtworkImage(img, animated: true)
            }
        } else {
            imageView.image = UIImage(systemName: "photo")
            imageView.tintColor = .tertiaryLabel
            imageView.contentMode = .center
            imageView.alpha = 1
            return
        }
        imageView.contentMode = .scaleAspectFill
    }
}
