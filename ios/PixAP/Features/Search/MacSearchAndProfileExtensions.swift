import ObjectiveC.runtime
import PixAPCore
import UIKit
import UniformTypeIdentifiers

// MARK: - ReverseImageSearchViewController Mac Catalyst Extensions

extension ReverseImageSearchViewController {
    var macIdleStatusDetail: String {
        #if targetEnvironment(macCatalyst)
        let hasCamera = false
        return hasCamera
            ? reverseSearchL10n("reverse_search_idle_detail_with_camera", fallback: "支持相册图片、拍照识图、本地文件或剪贴板截图")
            : reverseSearchL10n("reverse_search_mac_idle_detail", fallback: "拖入图片，或选择文件、相册与剪贴板图片进行搜图")
        #else
        let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)
        return hasCamera
            ? reverseSearchL10n("reverse_search_idle_detail_with_camera", fallback: "支持相册图片、拍照识图、本地文件或剪贴板截图")
            : reverseSearchL10n("reverse_search_idle_detail_no_camera", fallback: "支持相册图片、本地文件或剪贴板截图")
        #endif
    }

    var macPadIdleStatusDetail: String {
        #if targetEnvironment(macCatalyst)
        return reverseSearchL10n(
            "reverse_search_mac_idle_detail",
            fallback: "拖入图片，或选择文件、相册与剪贴板图片进行搜图"
        )
        #else
        let padIdleFmt = reverseSearchL10n(
            "reverse_search_pad_idle_detail_format",
            fallback: "在左侧或右上角选择相册、拍照、文件或剪贴板图片后，%@ 匹配结果将在此展示"
        )
        return String(format: padIdleFmt, selectedEngine.displayName)
        #endif
    }
}

#if targetEnvironment(macCatalyst)
extension ReverseImageSearchViewController: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.hasItemsConforming(toTypeIdentifiers: [UTType.image.identifier, UTType.fileURL.identifier])
            || session.canLoadObjects(ofClass: UIImage.self)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        guard let item = session.items.first(where: {
            $0.itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                || $0.itemProvider.canLoadObject(ofClass: UIImage.self)
                || $0.itemProvider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }) else {
            return
        }
        let provider = item.itemProvider
        let selectionGen = beginPreparingPickedImage()

        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] url, err in
                let decoded = url.flatMap { UIImage(contentsOfFile: $0.path) }
                DispatchQueue.main.async {
                    guard let self, self.imageSelectionGeneration == selectionGen else { return }
                    if let decoded {
                        self.saveTemporaryImageAndSearch(decoded, existingSelectionGeneration: selectionGen)
                    } else {
                        self.phase = .error(
                            err?.localizedDescription
                                ?? reverseSearchL10n("reverse_search_file_decode_failed", fallback: "无法解码所选图片文件")
                        )
                        self.renderState()
                    }
                }
            }
        } else if provider.canLoadObject(ofClass: UIImage.self) {
            provider.loadObject(ofClass: UIImage.self) { [weak self] obj, err in
                DispatchQueue.main.async {
                    guard let self, self.imageSelectionGeneration == selectionGen else { return }
                    if let image = obj as? UIImage {
                        self.saveTemporaryImageAndSearch(image, existingSelectionGeneration: selectionGen)
                    } else {
                        self.phase = .error(
                            err?.localizedDescription
                                ?? reverseSearchL10n("reverse_search_file_read_failed", fallback: "无法读取图片文件")
                        )
                        self.renderState()
                    }
                }
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, err in
                var resolvedURL: URL?
                if let url = item as? URL {
                    resolvedURL = url
                } else if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                }
                let decoded: UIImage? = {
                    guard let url = resolvedURL else { return nil }
                    let hasScope = url.startAccessingSecurityScopedResource()
                    defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
                    return UIImage(contentsOfFile: url.path)
                }()
                DispatchQueue.main.async {
                    guard let self, self.imageSelectionGeneration == selectionGen else { return }
                    if let decoded {
                        self.saveTemporaryImageAndSearch(decoded, existingSelectionGeneration: selectionGen)
                    } else {
                        self.phase = .error(
                            err?.localizedDescription
                                ?? reverseSearchL10n("reverse_search_file_decode_failed", fallback: "无法解码所选图片文件")
                        )
                        self.renderState()
                    }
                }
            }
        }
    }
}
#endif

// MARK: - SearchResultViewController Mac Catalyst Extensions

#if targetEnvironment(macCatalyst)
@MainActor
private enum SearchMacAssocKeys {
    static var lastMacLayoutSize: UInt8 = 0
}

extension SearchResultViewController: MacKeyCommandProvider {
    var macKeyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(
                input: UIKeyCommand.inputEscape,
                modifierFlags: [],
                action: #selector(handleMacEscapeKey)
            )
        ]
    }

    func macDidAppearForKeyCommands() {
        if view.window != nil, standaloneSearchField?.isFirstResponder != true {
            becomeFirstResponder()
        }
    }

    @objc func handleMacEscapeKey() {
        if let field = standaloneSearchField, field.isFirstResponder {
            field.resignFirstResponder()
            return
        }
        if view.endEditing(false) {
            return
        }
        handleBack()
    }

    private var lastMacLayoutSize: CGSize {
        get {
            (objc_getAssociatedObject(self, &SearchMacAssocKeys.lastMacLayoutSize) as? NSValue)?.cgSizeValue ?? .zero
        }
        set {
            objc_setAssociatedObject(
                self,
                &SearchMacAssocKeys.lastMacLayoutSize,
                NSValue(cgSize: newValue),
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
    }
}
#endif

extension SearchResultViewController {
    func macSyncLayoutSizeIfNeeded() {
        #if targetEnvironment(macCatalyst)
        let currentSize = view.bounds.size
        if currentSize.width > 1, currentSize.height > 1,
           abs(currentSize.width - lastMacLayoutSize.width) > 0.5
               || abs(currentSize.height - lastMacLayoutSize.height) > 0.5 {
            lastMacLayoutSize = currentSize
            let live = liveDisplayConfig()
            let targetSpacing: CGFloat = PixAPLayoutTokens.gridSpacing(isPadLayout: currentSize.width >= 600)
            var needsLayoutInvalidate = false
            if live.columns != waterfallLayout.defaultColumns || live.columns != config.columns {
                config = live
                waterfallLayout.defaultColumns = max(1, live.columns)
                needsLayoutInvalidate = true
            }
            if waterfallLayout.columnSpacing != targetSpacing || waterfallLayout.rowSpacing != targetSpacing {
                waterfallLayout.columnSpacing = targetSpacing
                waterfallLayout.rowSpacing = targetSpacing
                needsLayoutInvalidate = true
            }
            if needsLayoutInvalidate {
                waterfallLayout.invalidateLayout()
            }
        }
        #endif
    }

    func macContextMenuConfiguration(
        for collectionView: UICollectionView,
        at indexPath: IndexPath
    ) -> UIContextMenuConfiguration? {
        #if targetEnvironment(macCatalyst)
        if collectionView === artistCollectionView {
            guard artists.indices.contains(indexPath.item) else { return nil }
            let artist = artists[indexPath.item]
            let lang = PixAPRuntime.shared.settings.language
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let openProfile = UIAction(
                    title: PixAPL10n.text("mac_view_artist_profile", language: lang, fallback: "查看画师主页"),
                    image: UIImage(systemName: "person.crop.circle")
                ) { [weak self] _ in
                    self?.openArtistProfile(artist)
                }
                let copyLink = UIAction(
                    title: PixAPL10n.text("mac_copy_artist_link", language: lang, fallback: "复制画师链接"),
                    image: UIImage(systemName: "link")
                ) { _ in
                    UIPasteboard.general.string = "https://www.pixiv.net/users/\(artist.id)"
                    NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
                }
                return UIMenu(title: "", children: [openProfile, copyLink])
            }
        }
        if collectionView === novelCollectionView {
            guard novels.indices.contains(indexPath.item) else { return nil }
            let novel = novels[indexPath.item]
            let lang = PixAPRuntime.shared.settings.language
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let openNovel = UIAction(
                    title: PixAPL10n.text("mac_open_novel", language: lang, fallback: "打开小说"),
                    image: UIImage(systemName: "text.book.closed")
                ) { [weak self] _ in
                    self?.openNovelReader(novel)
                }
                let copyLink = UIAction(
                    title: PixAPL10n.text("mac_copy_novel_link", language: lang, fallback: "复制小说链接"),
                    image: UIImage(systemName: "link")
                ) { _ in
                    UIPasteboard.general.string = "https://www.pixiv.net/novel/show.php?id=\(novel.id)"
                    NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
                }
                return UIMenu(title: "", children: [openNovel, copyLink])
            }
        }
        return nil
        #else
        return nil
        #endif
    }
}

// MARK: - UserProfileViewController Mac Catalyst Extensions

#if targetEnvironment(macCatalyst)
extension UserProfileViewController: MacKeyCommandProvider {
    var macKeyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(
                input: UIKeyCommand.inputEscape,
                modifierFlags: [],
                action: #selector(handleBack)
            )
        ]
    }

    func macDidAppearForKeyCommands() {
        if view.window != nil {
            becomeFirstResponder()
        }
    }
}
#endif

extension UserProfileViewController {
    func macResolvedCurrentDisplayConfig() -> FeedDisplayConfig {
        #if targetEnvironment(macCatalyst)
        let containerSize = (view.bounds.width > 1 && view.bounds.height > 1) ? view.bounds.size : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: containerSize)
        #else
        return NativeCoreService.shared.currentDisplayConfig()
        #endif
    }

    func macApplyLoadedProfileDisplayConfig(decodedConfig: FeedDisplayConfig) {
        #if targetEnvironment(macCatalyst)
        let containerSize = (view.bounds.width > 1 && view.bounds.height > 1) ? view.bounds.size : view.window?.bounds.size
        let liveCols = max(1, NativeCoreService.shared.currentDisplayConfig(containerSize: containerSize).columns)
        config = FeedDisplayConfig(
            columns: liveCols,
            pureImageMode: decodedConfig.pureImageMode,
            showAIBadge: decodedConfig.showAIBadge,
            nsfwMode: decodedConfig.nsfwMode
        )
        waterfallLayout.defaultColumns = liveCols
        #else
        waterfallLayout.defaultColumns = max(1, decodedConfig.columns)
        #endif
    }

    func macNovelContextMenuConfiguration(at indexPath: IndexPath) -> UIContextMenuConfiguration? {
        #if targetEnvironment(macCatalyst)
        guard novelsItems.indices.contains(indexPath.item) else { return nil }
        let novel = novelsItems[indexPath.item]
        let lang = PixAPRuntime.shared.settings.language
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let openAction = UIAction(
                title: PixAPL10n.text("mac_open_novel", language: lang, fallback: "打开小说"),
                image: UIImage(systemName: "text.book.closed")
            ) { [weak self] _ in
                self?.openNovel(novel)
            }
            let copyLink = UIAction(
                title: PixAPL10n.text("mac_copy_novel_link", language: lang, fallback: "复制小说链接"),
                image: UIImage(systemName: "link")
            ) { _ in
                UIPasteboard.general.string = "https://www.pixiv.net/novel/show.php?id=\(novel.id)"
                NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
            }
            return UIMenu(title: "", children: [openAction, copyLink])
        }
        #else
        return nil
        #endif
    }
}
