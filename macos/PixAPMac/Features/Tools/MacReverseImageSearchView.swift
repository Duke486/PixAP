import AppKit
import ImageIO
import PixAPCore
import SwiftUI
import UniformTypeIdentifiers

/// Native macOS 26 Reverse Image Search workspace powered by `SauceNaoClient`:
/// - Finder drag-and-drop (`.onDrop`), `NSOpenPanel` chooser, `⌘V` clipboard paste,
///   and incoming `appState.pendingReverseSearchImageURL` auto-trigger
/// - Multi-engine (`SauceNAO` / `Ascii2D` / `Trace.moe`), similarity progress badges,
///   direct Pixiv ID jump, and external source links
struct MacReverseImageSearchView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedEngine: ReverseSearchEngine = .sauceNao
    @State private var previewImage: NSImage?
    @State private var queryJPEGData: Data?
    @State private var sourceCaption: String = ""
    @State private var isDropTargeted = false

    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var results: [ReverseSearchResultItem] = []
    @State private var errorMessage: String?
    @State private var searchGen: UInt64 = 0
    @State private var searchTask: Task<Void, Never>?
    @State private var showSauceNaoKeyPopover = false
    @State private var sauceNaoKeyDraft = ""

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }
    private var cardSurface: Color { colorScheme == .dark ? Color(white: 0.085) : Color(nsColor: .controlBackgroundColor) }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                headerToolbar
                Divider().opacity(colorScheme == .dark ? 0.25 : 0.35)
                HSplitView {
                    leftQueryPane.frame(minWidth: 280, idealWidth: 330, maxWidth: 420)
                    rightResultsPane.frame(minWidth: 380, maxWidth: .infinity)
                }
            }
        }
        .onAppear { consumePendingImageURLIfNeeded() }
        .onDisappear { searchTask?.cancel(); searchTask = nil }
        .onChange(of: appState.pendingReverseSearchImageURL) { _, _ in consumePendingImageURLIfNeeded() }
        .onChange(of: selectedEngine) { _, _ in if queryJPEGData != nil { startSearch() } }
    }

    // MARK: - Top Toolbar

    private var headerToolbar: some View {
        HStack(spacing: 12) {
            Picker("", selection: $selectedEngine) {
                ForEach(ReverseSearchEngine.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 260)

            Spacer(minLength: 12)

            Button { chooseImageFromFilePanel() } label: {
                Label(l10n("choose_image", fallback: "选择图片"), systemImage: "photo.on.rectangle")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.glass)

            Button { pasteImageFromClipboard() } label: {
                Label(l10n("paste_image", fallback: "粘贴图片"), systemImage: "doc.on.clipboard")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.glass)
            .keyboardShortcut("v", modifiers: .command)

            if queryJPEGData != nil {
                Button { startSearch() } label: {
                    Label(l10n("search_again", fallback: "重新搜图"), systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glassProminent)
                .disabled(isSearching)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    // MARK: - Left Query Dropzone Pane

    private var leftQueryPane: some View {
        VStack(spacing: 14) {
            dropZoneCard

            if !sourceCaption.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "photo").font(.caption).foregroundStyle(.secondary)
                    Text(sourceCaption).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(l10n("clear", fallback: "清空")) { clearQuery() }
                        .font(.caption.weight(.medium)).foregroundStyle(.red).buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
            }

            engineInfoCard
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxHeight: .infinity)
        .background(canvasBackground)
    }

    private var dropZoneCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isDropTargeted ? Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10) : cardSurface)

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.12),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1.2, dash: previewImage == nil ? [6, 5] : [])
                )

            if let previewImage {
                Image(nsImage: previewImage)
                    .resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(10)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "photo.badge.magnifyingglass")
                        .font(.system(size: 36, weight: .medium))
                        .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                    Text(l10n("reverse_search_drop_title", fallback: "拖入图片开始搜图")).font(.headline)
                    Text(l10n("reverse_search_drop_subtitle", fallback: "支持从访达拖放、点击选择文件或按 ⌘V 粘贴剪贴板图片"))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 14)
                    HStack(spacing: 8) {
                        Button(l10n("choose_image", fallback: "选择图片")) { chooseImageFromFilePanel() }
                            .buttonStyle(.glassProminent).controlSize(.small)
                        Button("⌘V \(l10n("paste", fallback: "粘贴"))") { pasteImageFromClipboard() }
                            .buttonStyle(.glass).controlSize(.small)
                    }
                    .padding(.top, 4)
                }
                .padding(18)
            }
        }
        .frame(height: 296)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onDrop(of: [.fileURL, .image, .png, .jpeg, .tiff], isTargeted: $isDropTargeted) { handleDroppedProviders($0) }
    }

    private var engineInfoCard: some View {
        _ = appState.settingsRevision
        let currentKey = appState.runtime.settings.sauceNaoApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasKey = !currentKey.isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "info.circle").font(.caption).foregroundStyle(Color.accentColor)
                Text(selectedEngine.displayName).font(.caption.weight(.semibold))
                Spacer()
                if selectedEngine == .sauceNao {
                    Button {
                        sauceNaoKeyDraft = currentKey
                        showSauceNaoKeyPopover = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "key.fill").font(.system(size: 9.5, weight: .semibold))
                            Text(hasKey ? l10n("saucenao_key_configured", fallback: "已配置个人 Key") : l10n("saucenao_key_anonymous", fallback: "匿名模式"))
                                .font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(hasKey ? Color.green : Color.accentColor)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((hasKey ? Color.green : Color.accentColor).opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(l10n("saucenao_configure_key", fallback: "配置 SauceNAO API Key"))
                    .popover(isPresented: $showSauceNaoKeyPopover, arrowEdge: .bottom) {
                        sauceNaoKeyPopoverContent
                    }
                }
            }
            Text(engineDescription(selectedEngine))
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.75))
    }

    private var sauceNaoKeyPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "key.fill").foregroundStyle(Color.accentColor)
                Text("SauceNAO API Key").font(.headline)
                Spacer()
                Button {
                    if let url = URL(string: "https://saucenao.com/user.php?page=search-api") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label(l10n("get_api_key", fallback: "获取 Key"), systemImage: "arrow.up.right.square")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }

            Text(l10n("saucenao_key_hint", fallback: "留空将使用匿名限额模式；填入个人 Key 可大幅提升日配额。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField(
                "",
                text: $sauceNaoKeyDraft,
                prompt: Text(l10n("saucenao_api_key_placeholder", fallback: "输入个人 SauceNAO API Key"))
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .onSubmit { saveSauceNaoApiKey() }

            HStack {
                if !appState.runtime.settings.sauceNaoApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(role: .destructive) {
                        sauceNaoKeyDraft = ""
                        saveSauceNaoApiKey()
                    } label: {
                        Text(l10n("clear", fallback: "清空"))
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                Button(l10n("cancel", fallback: "取消")) {
                    showSauceNaoKeyPopover = false
                }
                .buttonStyle(.bordered)
                Button(l10n("save", fallback: "保存")) {
                    saveSauceNaoApiKey()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private func saveSauceNaoApiKey() {
        let trimmed = sauceNaoKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        appState.runtime.settings.sauceNaoApiKey = trimmed
        appState.settingsRevision &+= 1
        showSauceNaoKeyPopover = false
        appState.showToast(
            trimmed.isEmpty
                ? l10n("saucenao_key_cleared", fallback: "已清空 SauceNAO API Key")
                : l10n("saucenao_key_saved", fallback: "已保存 SauceNAO API Key")
        )
    }

    // MARK: - Right Results Pane

    private var rightResultsPane: some View {
        ZStack {
            canvasBackground
            if isSearching {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(String(format: l10n("reverse_searching_engine", fallback: "正在通过 %@ 搜索原图…"), selectedEngine.displayName))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } else if let errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 32)).foregroundStyle(.orange)
                    Text(errorMessage).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                    HStack(spacing: 10) {
                        Button(l10n("retry", fallback: "重试")) { startSearch() }.buttonStyle(.glassProminent)
                        if selectedEngine == .sauceNao {
                            Button(l10n("switch_to_ascii2d", fallback: "切换 Ascii2D")) { selectedEngine = .ascii2d }.buttonStyle(.glass)
                        }
                    }
                }.padding(24)
            } else if !hasSearched {
                VStack(spacing: 10) {
                    Image(systemName: "sparkle.magnifyingglass").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
                    Text(l10n("reverse_search_ready_hint", fallback: "选择、拖入或粘贴图片后将自动匹配画作来源"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }.padding(24)
            } else if results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 32, weight: .light)).foregroundStyle(.secondary)
                    Text(l10n("empty_state_meow", fallback: "这里什么也没有喵")).font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(results.enumerated()), id: \.offset) { idx, item in resultCard(item, index: idx) }
                    }
                    .padding(18)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func resultCard(_ item: ReverseSearchResultItem, index: Int) -> some View {
        let thumbURL = item.illust?.imageUrls.medium ?? item.thumbnailURL ?? ""
        return HStack(alignment: .top, spacing: 14) {
            MacReverseThumbnailView(urlString: thumbURL, isPixiv: item.illust != nil)
                .frame(width: 92, height: 92)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if let simValue = item.similarityValue {
                        similarityBadge(value: simValue, text: item.similarity)
                    } else {
                        Text(item.engine.displayName)
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    if let pixivId = item.pixivIllustId, pixivId > 0 {
                        Text("Pixiv #\(pixivId)").font(.caption2.monospaced().weight(.medium)).foregroundStyle(Color.accentColor)
                    }
                    Spacer(minLength: 4)
                }

                MacTranslatedText(item.title, priority: .normal, debounceMs: 30)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)

                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }

                HStack(spacing: 8) {
                    if let pixivId = item.pixivIllustId, pixivId > 0 {
                        Button {
                            appState.openIllust(id: pixivId, title: item.title, forceNewWindow: NSEvent.modifierFlags.contains(.command))
                        } label: {
                            Label(l10n("open_in_pixap", fallback: "在 PixAP 中打开"), systemImage: "arrow.up.right.square")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.glassProminent).controlSize(.small)
                    }
                    if let rawURL = item.externalURL, let url = URL(string: rawURL) {
                        Button { NSWorkspace.shared.open(url) } label: {
                            Label(l10n("open_external_link", fallback: "打开来源链接"), systemImage: "safari")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.glass).controlSize(.small)
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            if let pixivId = item.pixivIllustId, pixivId > 0 {
                appState.openIllust(id: pixivId, title: item.title, forceNewWindow: NSEvent.modifierFlags.contains(.command))
            } else if let rawURL = item.externalURL, let url = URL(string: rawURL) {
                NSWorkspace.shared.open(url)
            }
        }
        .contextMenu {
            if let pixivId = item.pixivIllustId, pixivId > 0 {
                Button {
                    appState.openIllust(id: pixivId, title: item.title, forceNewWindow: false)
                } label: {
                    Label(l10n("open_in_pixap", fallback: "在 PixAP 中打开"), systemImage: "photo")
                }
                Button {
                    appState.openIllust(id: pixivId, title: item.title, forceNewWindow: true)
                } label: {
                    Label(l10n("mac_open_in_new_window", fallback: "在新窗口中打开"), systemImage: "macwindow.badge.plus")
                }
                if let illust = item.illust, illust.user.id > 0 {
                    Button {
                        appState.openArtist(userId: illust.user.id, name: illust.user.name, sourceMode: .illust)
                    } label: {
                        Label(l10n("view_artist", fallback: "查看画师主页"), systemImage: "person.crop.circle")
                    }
                }
                Button {
                    let link = "https://www.pixiv.net/artworks/\(pixivId)"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link, forType: .string)
                    appState.showToast(l10n("copied", fallback: "已复制链接"))
                } label: {
                    Label(l10n("copy_link", fallback: "复制作品链接"), systemImage: "link")
                }
            }
            if let rawURL = item.externalURL, let url = URL(string: rawURL) {
                if item.pixivIllustId != nil { Divider() }
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label(l10n("open_external_link", fallback: "打开来源链接"), systemImage: "safari")
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rawURL, forType: .string)
                    appState.showToast(l10n("copied", fallback: "已复制链接"))
                } label: {
                    Label(l10n("copy_external_link", fallback: "复制来源链接"), systemImage: "doc.on.doc")
                }
            }
        }
    }

    private func similarityBadge(value: Double, text: String?) -> some View {
        let clamped = min(max(value, 0), 100)
        let color: Color = clamped >= 80 ? .green : (clamped >= 60 ? .accentColor : .orange)
        return HStack(spacing: 6) {
            ProgressView(value: clamped / 100.0).tint(color).frame(width: 44)
            Text(text ?? String(format: "%.1f%%", clamped))
                .font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(color)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
    }

    // MARK: - Image Ingestion (Drop / File Panel / Clipboard / Pending URL)

    private func chooseImageFromFilePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]; panel.prompt = l10n("choose", fallback: "选择")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadLocalFile(url)
    }

    private func pasteImageFromClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let first = urls.first {
            loadLocalFile(first); return
        }
        if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) ?? NSImage(pasteboard: pb)?.tiffRepresentation {
            ingestRawImageData(data, caption: l10n("clipboard_image", fallback: "剪贴板图片")); return
        }
        appState.showToast(l10n("clipboard_no_image", fallback: "剪贴板中没有可用图片"), isError: true)
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? (item as? URL)
                guard let fileURL = url else { return }
                Task { @MainActor in loadLocalFile(fileURL) }
            }
            return true
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data, !data.isEmpty else { return }
                Task { @MainActor in ingestRawImageData(data, caption: l10n("dropped_image", fallback: "拖入的图片")) }
            }
            return true
        }
        return false
    }

    private func consumePendingImageURLIfNeeded() {
        guard let pendingURL = appState.pendingReverseSearchImageURL else { return }
        appState.pendingReverseSearchImageURL = nil
        if pendingURL.isFileURL { loadLocalFile(pendingURL); return }

        let rt = appState.runtime; let urlString = pendingURL.absoluteString
        sourceCaption = pendingURL.lastPathComponent.isEmpty ? urlString : pendingURL.lastPathComponent
        isSearching = true; errorMessage = nil
        searchTask?.cancel(); searchGen &+= 1; let gen = searchGen

        searchTask = Task {
            do {
                let data: Data
                if let fetched = try? await rt.imagePipeline.fetchImageData(for: urlString), !fetched.isEmpty {
                    data = fetched
                } else {
                    data = try await URLSession.shared.data(from: pendingURL).0
                }
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard searchGen == gen else { return }
                    ingestRawImageData(data, caption: sourceCaption)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard searchGen == gen else { return }
                    isSearching = false; errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func loadLocalFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            appState.showToast(l10n("image_read_failed", fallback: "无法读取该图片文件"), isError: true); return
        }
        ingestRawImageData(data, caption: url.lastPathComponent)
    }

    private func ingestRawImageData(_ data: Data, caption: String) {
        guard let image = NSImage(data: data) else {
            appState.showToast(l10n("invalid_image_format", fallback: "不支持的图片格式"), isError: true); return
        }
        previewImage = image; sourceCaption = caption; errorMessage = nil; results = []
        searchTask?.cancel(); searchGen &+= 1; let gen = searchGen; isSearching = true

        searchTask = Task {
            let encoded = await Task.detached(priority: .userInitiated) {
                Self.encodeBoundedJPEG(from: data, maxDimension: 1280, quality: 0.85)
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard searchGen == gen else { return }
                guard let encoded, !encoded.isEmpty else {
                    isSearching = false; errorMessage = l10n("image_encode_failed", fallback: "图片编码失败，请更换其他图片"); return
                }
                queryJPEGData = encoded
                startSearch()
            }
        }
    }

    // MARK: - Search Execution

    private func startSearch() {
        guard let jpegData = queryJPEGData, !jpegData.isEmpty else { return }
        searchTask?.cancel(); searchGen &+= 1; let gen = searchGen
        let engine = selectedEngine; let rt = appState.runtime
        let apiKey = rt.settings.sauceNaoApiKey; let isDemo = rt.isDemoMode

        isSearching = true; hasSearched = true; errorMessage = nil
        searchTask = Task {
            do {
                let items = try await SauceNaoClient.searchReverseImage(
                    jpegData: jpegData, engine: engine, apiKey: apiKey, apiClient: rt.api, isDemoMode: isDemo
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard searchGen == gen else { return }
                    isSearching = false; results = items
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard searchGen == gen else { return }
                    isSearching = false; errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func clearQuery() {
        searchTask?.cancel(); previewImage = nil; queryJPEGData = nil
        sourceCaption = ""; results = []; errorMessage = nil; isSearching = false; hasSearched = false
    }

    private nonisolated static func encodeBoundedJPEG(from rawData: Data, maxDimension: Int, quality: CGFloat) -> Data? {
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(256, maxDimension),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }

    private func engineDescription(_ engine: ReverseSearchEngine) -> String {
        switch engine {
        case .sauceNao: return l10n("saucenao_desc", fallback: "高精度匹配 Pixiv 插画与画师来源，支持配置个人 API Key 提升额度。")
        case .ascii2d: return l10n("ascii2d_desc", fallback: "支持色合与特征双阶段检索，适合裁剪或二次编辑后的二次元插画。")
        case .traceMoe: return l10n("tracemoe_desc", fallback: "面向动画截图检索，定位番剧集数与精确时间点。")
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }
}

private struct MacReverseThumbnailView: View {
    @Environment(\.colorScheme) private var colorScheme
    let urlString: String
    let isPixiv: Bool
    @State private var externalImage: NSImage?

    var body: some View {
        if isPixiv || urlString.contains("pximg.net") || urlString.hasPrefix("demo://") {
            MacAsyncImageView(urlString: urlString, maxPixelSize: 320, contentMode: .fill)
        } else {
            ZStack {
                Rectangle().fill(colorScheme == .dark ? Color(white: 0.11) : Color.primary.opacity(0.06))
                if let externalImage {
                    Image(nsImage: externalImage).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").font(.title3).foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .task(id: urlString) {
                guard let url = URL(string: urlString), !urlString.isEmpty else { return }
                guard let (data, _) = try? await URLSession.shared.data(from: url),
                      !Task.isCancelled, let img = NSImage(data: data) else { return }
                externalImage = img
            }
        }
    }
}
