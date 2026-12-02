import Flutter
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Native iOS 27 Reverse Image Search (`以图搜图` / SauceNAO) screen.
///
/// - Completely redesigned for both iPhone and iPad with unambiguous constraints
///   and unified smooth vertical scrolling:
///   - iPhone: Single full-height `UICollectionView` (compositional layout) where the
///     compact Liquid Glass query header scrolls seamlessly above the 2-column match
///     grid — results NEVER clip outside the bottom edge and ALWAYS scroll smoothly.
///   - iPad: Spacious two-column split layout with a clean left query sidebar (framed
///     preview, status, and single source-switcher menu button) and a full-height
///     multi-column scrolling grid on the right.
///   - Navigation bar houses a single top-right source menu (`相册 / 文件 / 剪贴板`)
///     so there is zero redundant button clutter.
final class ReverseImageSearchViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    PHPickerViewControllerDelegate,
    UIDocumentPickerDelegate,
    ArtworkZoomSourceProviding {

    enum InitialSource {
        case none
        case photos
        case files
        case pasteboard
    }

    private struct MatchEntry: Decodable, Hashable {
        let similarity: String?
        let card: ArtworkCardItem
    }

    private struct SearchResponsePayload: Decodable {
        let error: String?
        let results: [MatchEntry]?
    }

    private enum Phase: Equatable {
        case idle
        case searching
        case results
        case error(String)
    }

    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private let initialSource: InitialSource
    private var didTriggerInitialPicker = false

    private var phase: Phase = .idle
    private var queryImage: UIImage?
    private var queryImagePath: String?
    private var matches: [MatchEntry] = []
    private var requestGeneration = 0

    // iPad sidebar (hidden on iPhone compact mode where Section 0 renders the compact query header)
    private let padSidebar = UIView()
    private let padDivider = UIView()
    private let padPreviewContainer = UIView()
    private let padPreviewImageView = UIImageView()
    private let padEmptyHintLabel = UILabel()
    private let padStatusLabel = UILabel()
    private let padProgressBar = NonLinearHorizontalProgressBar(style: .spotlight)
    private let padSwitchSourceButton = UIButton(type: .system)
    private let padRetryButton = UIButton(type: .system)

    // Primary scrolling collection view (full-screen on iPhone, right pane on iPad)
    private var collectionView: UICollectionView!
    private var isTwoColumnMode = false
    private var activeConstraints: [NSLayoutConstraint] = []

    init(messenger: FlutterBinaryMessenger, initialSource: InitialSource = .none) {
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        self.initialSource = initialSource
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "以图搜图"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "xmark"),
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
        )
        let changeItem = UIBarButtonItem(
            title: "换图",
            image: UIImage(systemName: "photo.badge.plus"),
            primaryAction: nil,
            menu: makeSourcePickerMenu()
        )
        navigationItem.rightBarButtonItem = changeItem

        buildPadSidebar()
        buildCollectionView()
        applyResponsiveLayout(force: true)
        renderState()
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
        case .files:
            presentFilesPicker()
        case .pasteboard:
            importFromPasteboard()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyResponsiveLayout(force: false)
    }

    private func makeSourcePickerMenu() -> UIMenu {
        let photos = UIAction(title: "从相册选择", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in
            self?.presentPhotosPicker()
        }
        let files = UIAction(title: "从文件选择", image: UIImage(systemName: "folder")) { [weak self] _ in
            self?.presentFilesPicker()
        }
        let paste = UIAction(title: "从剪贴板粘贴", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in
            self?.importFromPasteboard()
        }
        return UIMenu(title: "选择图片来源", children: [photos, files, paste])
    }

    // MARK: - UI Construction

    private func buildPadSidebar() {
        padSidebar.backgroundColor = .clear
        padSidebar.translatesAutoresizingMaskIntoConstraints = false

        padDivider.backgroundColor = UIColor.separator.withAlphaComponent(0.28)
        padDivider.translatesAutoresizingMaskIntoConstraints = false

        padPreviewContainer.backgroundColor = .secondarySystemGroupedBackground
        padPreviewContainer.layer.cornerRadius = 20
        padPreviewContainer.layer.cornerCurve = .continuous
        padPreviewContainer.layer.borderWidth = 0.5
        padPreviewContainer.layer.borderColor = UIColor.separator.withAlphaComponent(0.22).cgColor
        padPreviewContainer.clipsToBounds = true
        padPreviewContainer.translatesAutoresizingMaskIntoConstraints = false

        padPreviewImageView.contentMode = .scaleAspectFit
        padPreviewImageView.clipsToBounds = true
        padPreviewImageView.backgroundColor = .clear
        padPreviewImageView.translatesAutoresizingMaskIntoConstraints = false

        padEmptyHintLabel.text = "尚未选择图片"
        padEmptyHintLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        padEmptyHintLabel.textColor = .tertiaryLabel
        padEmptyHintLabel.textAlignment = .center
        padEmptyHintLabel.translatesAutoresizingMaskIntoConstraints = false

        padPreviewContainer.addSubview(padPreviewImageView)
        padPreviewContainer.addSubview(padEmptyHintLabel)

        padStatusLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        padStatusLabel.textColor = .secondaryLabel
        padStatusLabel.numberOfLines = 0
        padStatusLabel.textAlignment = .center
        padStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        padProgressBar.isHidden = true
        padProgressBar.translatesAutoresizingMaskIntoConstraints = false

        var switchCfg = UIButton.Configuration.prominentGlass()
        switchCfg.cornerStyle = .capsule
        switchCfg.baseBackgroundColor = .systemBlue
        switchCfg.baseForegroundColor = .white
        switchCfg.image = UIImage(systemName: "photo.badge.plus")
        switchCfg.imagePadding = 6
        switchCfg.title = "选择图片"
        switchCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18)
        padSwitchSourceButton.configuration = switchCfg
        padSwitchSourceButton.showsMenuAsPrimaryAction = true
        padSwitchSourceButton.menu = makeSourcePickerMenu()
        padSwitchSourceButton.translatesAutoresizingMaskIntoConstraints = false

        var retryCfg = UIButton.Configuration.glass()
        retryCfg.cornerStyle = .capsule
        retryCfg.image = UIImage(systemName: "arrow.clockwise")
        retryCfg.imagePadding = 6
        retryCfg.title = "重新搜索"
        retryCfg.baseForegroundColor = .label
        retryCfg.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 18, bottom: 9, trailing: 18)
        padRetryButton.configuration = retryCfg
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
                let cardH = round(cardW * 1.05) + 56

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
                    top: self.isTwoColumnMode ? 16 : 4,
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
            ]
        } else {
            padSidebar.isHidden = true
            padDivider.isHidden = true
            activeConstraints = [
                collectionView.topAnchor.constraint(equalTo: view.topAnchor),
                collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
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
            return "选择图片以查找 Pixiv 原作"
        case .searching:
            return "正在检索 SauceNAO…"
        case .error:
            return "搜图未能完成"
        case .results:
            return matches.isEmpty ? "未找到匹配的 Pixiv 作品" : "匹配到 \(matches.count) 件相关作品"
        }
    }

    private var statusDetail: String {
        switch phase {
        case .idle:
            return "支持相册图片、本地文件或剪贴板截图"
        case .searching:
            return "正在比对相似度并同步作品详情"
        case .error(let msg):
            return msg
        case .results:
            return matches.isEmpty ? "可尝试更换更清晰、未裁剪的原图再次检索" : "点击任意卡片即可进入全屏详情"
        }
    }

    private func renderState() {
        padPreviewImageView.image = queryImage
        padEmptyHintLabel.isHidden = (queryImage != nil)
        padStatusLabel.text = statusHeadline
        if case .searching = phase {
            padProgressBar.startAnimating()
        } else {
            padProgressBar.stopAnimating(animated: true)
        }
        var switchCfg = padSwitchSourceButton.configuration
        switchCfg?.title = queryImage == nil ? "选择图片" : "更换图片"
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

    private func presentFilesPicker() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        present(picker, animated: true)
    }

    private func importFromPasteboard() {
        guard let img = UIPasteboard.general.image else {
            phase = .error("剪贴板中当前没有可用的图片，请先复制图片或从相册选择。")
            renderState()
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        saveTemporaryImageAndSearch(img)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return }

        if provider.canLoadObject(ofClass: UIImage.self) {
            provider.loadObject(ofClass: UIImage.self) { [weak self] obj, err in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let image = obj as? UIImage {
                        self.saveTemporaryImageAndSearch(image)
                    } else {
                        self.phase = .error(err?.localizedDescription ?? "无法读取所选相册图片")
                        self.renderState()
                    }
                }
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] url, err in
                guard let url else {
                    DispatchQueue.main.async {
                        self?.phase = .error(err?.localizedDescription ?? "无法读取图片文件")
                        self?.renderState()
                    }
                    return
                }
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("saucenao_\(UUID().uuidString).\(url.pathExtension.isEmpty ? "jpg" : url.pathExtension)")
                try? FileManager.default.copyItem(at: url, to: tmp)
                let decoded = UIImage(contentsOfFile: tmp.path)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.queryImage = decoded
                    self.startSearch(withFileAt: tmp.path)
                }
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("saucenao_\(UUID().uuidString).\(url.pathExtension.isEmpty ? "jpg" : url.pathExtension)")
        do {
            if FileManager.default.fileExists(atPath: tmp.path) {
                try FileManager.default.removeItem(at: tmp)
            }
            try FileManager.default.copyItem(at: url, to: tmp)
            queryImage = UIImage(contentsOfFile: tmp.path)
            startSearch(withFileAt: tmp.path)
        } catch {
            phase = .error("无法读取所选文件：\(error.localizedDescription)")
            renderState()
        }
    }

    private func saveTemporaryImageAndSearch(_ image: UIImage) {
        queryImage = image
        phase = .searching
        renderState()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let maxSide: CGFloat = 1280
            let size = image.size
            let scale = max(size.width, size.height) > maxSide
                ? maxSide / max(size.width, size.height)
                : 1.0
            let targetSize = CGSize(width: max(1, round(size.width * scale)), height: max(1, round(size.height * scale)))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let resized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("saucenao_\(UUID().uuidString).jpg")
            guard let data = resized.jpegData(compressionQuality: 0.82),
                  (try? data.write(to: tmp)) != nil else {
                DispatchQueue.main.async {
                    self?.phase = .error("图片编码失败，请尝试其他图片")
                    self?.renderState()
                }
                return
            }
            DispatchQueue.main.async {
                self?.startSearch(withFileAt: tmp.path)
            }
        }
    }

    private func startSearch(withFileAt path: String) {
        queryImagePath = path
        if queryImage == nil {
            queryImage = UIImage(contentsOfFile: path)
        }
        requestGeneration += 1
        let gen = requestGeneration
        matches.removeAll()
        phase = .searching
        renderState()

        channel.invokeMethod("searchSauceNao", arguments: path) { [weak self] raw in
            guard let self, self.requestGeneration == gen else { return }
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let payload = try? JSONDecoder().decode(SearchResponsePayload.self, from: data) else {
                self.phase = .error("解析搜图结果失败，请稍后重试")
                self.renderState()
                return
            }
            if let err = payload.error, !err.isEmpty {
                self.phase = .error(err)
                self.renderState()
                return
            }
            self.matches = payload.results ?? []
            self.phase = .results
            UINotificationFeedbackGenerator().notificationOccurred(self.matches.isEmpty ? .warning : .success)
            self.renderState()
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int { 2 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if section == 0 {
            return isTwoColumnMode ? 0 : (queryImage != nil || phase == .searching ? 1 : 0)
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
                isSearching: phase == .searching,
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
            cell.configure(card: entry.card, similarity: entry.similarity)
            return cell
        }

        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: SauceStatusCell.reuseIdentifier,
            for: indexPath
        ) as! SauceStatusCell
        switch phase {
        case .idle:
            cell.configure(
                symbol: "camera.viewfinder",
                tint: .systemBlue,
                title: isTwoColumnMode ? "等待选择图片" : statusHeadline,
                subtitle: isTwoColumnMode ? "在左侧或右上角选择相册、文件或剪贴板图片后，匹配的 Pixiv 作品将在此展示" : statusDetail,
                isSearching: false,
                actionTitle: isTwoColumnMode ? nil : "选择图片",
                actionMenu: isTwoColumnMode ? nil : makeSourcePickerMenu(),
                onAction: nil
            )
        case .searching:
            cell.configure(
                symbol: nil,
                tint: .systemBlue,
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
                title: "搜图未能完成",
                subtitle: msg,
                isSearching: false,
                actionTitle: queryImagePath != nil ? "重新搜索" : "选择图片",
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
                actionTitle: "更换图片",
                actionMenu: makeSourcePickerMenu(),
                onAction: nil
            )
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.section == 1, phase == .results, matches.indices.contains(indexPath.item) else { return }
        let cards = matches.map(\.card)
        let pager = ArtworkPagerViewController(
            items: cards,
            initialIndex: indexPath.item,
            nsfwMode: "show",
            messenger: messenger,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        present(pager, animated: true)
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = matches.firstIndex(where: { $0.card.id == id }) else { return nil }
        let ip = IndexPath(item: idx, section: 1)
        if let cell = collectionView.cellForItem(at: ip) as? SauceMatchCardCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: ip, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: ip) as? SauceMatchCardCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {}

    #if targetEnvironment(simulator)
    func triggerDemoPreviewSearch() {
        guard UserDefaults.standard.bool(forKey: "flutter.demo_mode_enabled") else { return }
        let assetKey = FlutterDartProject.lookupKey(forAsset: "assets/demo/landscape-2.png")
        if let path = Bundle.main.path(forResource: assetKey, ofType: nil) {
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
        changeButton.showsMenuAsPrimaryAction = true
        changeButton.accessibilityLabel = "更换图片"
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
    }

    func configure(image: UIImage?, headline: String, detail: String, isSearching: Bool, sourceMenu: UIMenu) {
        thumbView.image = image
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
        btnCfg.baseBackgroundColor = .systemBlue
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

// MARK: - SauceNAO Match Card Cell

private final class SauceMatchCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SauceMatchCardCell"

    private let imageView = UIImageView()
    private let similarityPill = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let similarityLabel = UILabel()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private var token: UUID?
    private var representedId: Int?

    var transitionImageView: UIImageView { imageView }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor
        contentView.clipsToBounds = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .tertiarySystemFill
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)

        similarityPill.clipsToBounds = true
        similarityPill.layer.cornerRadius = 10
        similarityPill.translatesAutoresizingMaskIntoConstraints = false
        similarityLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        similarityLabel.textColor = .white
        similarityLabel.translatesAutoresizingMaskIntoConstraints = false
        similarityPill.contentView.addSubview(similarityLabel)
        contentView.addSubview(similarityPill)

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
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -56),

            similarityPill.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            similarityPill.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            similarityLabel.leadingAnchor.constraint(equalTo: similarityPill.contentView.leadingAnchor, constant: 8),
            similarityLabel.trailingAnchor.constraint(equalTo: similarityPill.contentView.trailingAnchor, constant: -8),
            similarityLabel.topAnchor.constraint(equalTo: similarityPill.contentView.topAnchor, constant: 3),
            similarityLabel.bottomAnchor.constraint(equalTo: similarityPill.contentView.bottomAnchor, constant: -3),

            titleLabel.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 9),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),

            authorLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            authorLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            authorLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        representedId = nil
        imageView.image = nil
        imageView.alpha = 1
    }

    func configure(card: ArtworkCardItem, similarity: String?) {
        representedId = card.id
        titleLabel.text = card.title.isEmpty ? "Pixiv #\(card.id)" : card.title
        authorLabel.text = card.authorName.isEmpty ? "#\(card.id)" : "\(card.authorName) · #\(card.id)"

        if let sim = similarity, !sim.isEmpty {
            similarityLabel.text = "相似度 \(sim)"
            similarityPill.isHidden = false
        } else {
            similarityPill.isHidden = true
        }

        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: card.imagePath, url: card.imageUrl) {
            imageView.setArtworkImage(cached, animated: false)
        } else {
            imageView.image = nil
            imageView.alpha = 0
            token = NativeArtworkImageLoader.shared.loadImage(path: card.imagePath, url: card.imageUrl, priority: true) { [weak self] img in
                guard let self, self.representedId == card.id, let img else { return }
                self.imageView.setArtworkImage(img, animated: true)
            }
        }
    }
}
