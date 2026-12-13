import Combine
import PixAPCore
import SwiftUI
import UIKit

/// Backing state for the Novel tab inside `HistoryViewController`, keeping novel browsing
/// history strictly locked & wiped from memory whenever History re-locks or enters background.
@MainActor
final class HistoryNovelListModel: ObservableObject {
    @Published var records: [NovelHistoryRecord] = []
    @Published var topInset: CGFloat = 98
    @Published var searchQuery: String = ""
    @Published var isUnlocked: Bool = false
    @Published var language: AppLanguage = PixAPRuntime.shared.settings.language
}

/// Pure-Swift novel browsing history list embedded in the unified History screen
/// (`插画 / 小说` switcher), reusing `NovelHistoryEditorialRowView` from the Novel module.
struct HistoryNovelListView: View {
    @ObservedObject var model: HistoryNovelListModel
    let onOpenNovel: (Int) -> Void
    let onDeleteNovel: (Int) -> Void
    let onScrollOffsetChanged: (CGFloat) -> Void

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: model.language, fallback: fallback)
    }

    var body: some View {
        Group {
            if !model.isUnlocked {
                Color.clear
            } else if model.records.isEmpty {
                if model.searchQuery.isEmpty {
                    ContentUnavailableView(
                        l10n("novel_empty_history", fallback: "暂无小说阅读记录"),
                        systemImage: "clock"
                    )
                } else {
                    ContentUnavailableView {
                        Label(
                            l10n("history_search_empty_title", fallback: "未找到匹配的历史记录"),
                            systemImage: "magnifyingglass"
                        )
                    } description: {
                        Text(l10n("history_search_empty_subtitle", fallback: "请尝试更换关键词搜索"))
                    }
                }
            } else {
                List {
                    ForEach(model.records) { rec in
                        NovelHistoryEditorialRowView(record: rec) {
                            onOpenNovel(rec.novelId)
                        }
                        .listRowBackground(Color.pixapCardBackground)
                        .swipeActions {
                            Button(l10n("delete", fallback: "删除"), role: .destructive) {
                                onDeleteNovel(rec.novelId)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .contentMargins(.top, model.topInset, for: .scrollContent)
                .contentMargins(.top, model.topInset, for: .scrollIndicators)
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    geo.contentOffset.y + geo.contentInsets.top
                } action: { _, newY in
                    onScrollOffsetChanged(newY)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
    }
}

// MARK: - History Clear Actions, Scroll Capsule & Novel History Integration

extension HistoryViewController {
    func resetCategoryCapsuleVisibility() {
        scrollTrackingY = 0
        scrollDirectionAnchorY = 0
        setCategoryCapsuleHidden(false, animated: false)
    }

    func handleContentScroll(normalizedY: CGFloat) {
        guard isUnlocked else { return }
        let clamped = max(0, normalizedY)
        if clamped <= 16 {
            scrollTrackingY = clamped
            scrollDirectionAnchorY = clamped
            if isCategoryCapsuleHidden {
                setCategoryCapsuleHidden(false, animated: true)
            }
            return
        }
        let step = clamped - scrollTrackingY
        scrollTrackingY = clamped
        if step > 0 {
            if clamped - scrollDirectionAnchorY > 22 && !isCategoryCapsuleHidden {
                setCategoryCapsuleHidden(true, animated: true)
                scrollDirectionAnchorY = clamped
            } else if isCategoryCapsuleHidden {
                scrollDirectionAnchorY = clamped
            }
        } else if step < 0 {
            if scrollDirectionAnchorY - clamped > 4 && isCategoryCapsuleHidden {
                setCategoryCapsuleHidden(false, animated: true)
                scrollDirectionAnchorY = clamped
            } else if !isCategoryCapsuleHidden {
                scrollDirectionAnchorY = clamped
            }
        }
    }

    func setCategoryCapsuleHidden(_ hidden: Bool, animated: Bool) {
        isCategoryCapsuleHidden = hidden
        categorySegmented.isUserInteractionEnabled = !hidden
        let changes = {
            self.categorySegmented.alpha = hidden ? 0 : 1
            self.categorySegmented.transform = hidden
                ? CGAffineTransform(translationX: 0, y: -12).scaledBy(x: 0.94, y: 0.94)
                : .identity
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: hidden ? 0.22 : 0.20,
                delay: 0,
                options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState],
                animations: changes
            )
        } else {
            changes()
        }
    }

    // 用户决策：历史记录右上角清空提供三项（清空插画 / 清空小说 / 清空全部历史），事务成功后再提示并刷新。
    func confirmClearAll() {
        guard canClearHistory else { return }
        let sheet = UIAlertController(
            title: l10n("history_clear_title", fallback: "清空历史记录"),
            message: l10n("history_clear_message", fallback: "请选择要清空的历史记录范围，此操作无法撤销。"),
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: l10n("history_clear_illusts", fallback: "清空插画"), style: .destructive) { [weak self] _ in
            self?.performClearIllustHistory()
        })
        sheet.addAction(UIAlertAction(title: l10n("history_clear_novels", fallback: "清空小说"), style: .destructive) { [weak self] _ in
            self?.performClearNovelHistory()
        })
        sheet.addAction(UIAlertAction(title: l10n("history_clear_all_option", fallback: "清空全部历史"), style: .destructive) { [weak self] _ in
            self?.performClearAllHistory()
        })
        sheet.addAction(UIAlertAction(title: l10n("cancel", fallback: "取消"), style: .cancel))
        if let pop = sheet.popoverPresentationController {
            let navBarInWindow = navigationController?.navigationBar.window != nil
            if navBarInWindow,
               let trailingBarItem = parent?.navigationItem.rightBarButtonItems?.first
                   ?? navigationItem.rightBarButtonItems?.first {
                pop.barButtonItem = trailingBarItem
            } else {
                pop.sourceView = view
                let navBarMaxY = navigationController?.navigationBar.frame.maxY ?? view.safeAreaInsets.top
                let anchorY = max(16, min(navBarMaxY, max(view.safeAreaInsets.top, 44)))
                let anchorX = max(16, view.bounds.width - view.safeAreaInsets.right - 32)
                pop.sourceRect = CGRect(x: anchorX, y: anchorY, width: 1, height: 1)
                pop.permittedArrowDirections = [.up]
            }
        }
        present(sheet, animated: true)
    }

    private func performClearIllustHistory() {
        do {
            try NativeCoreService.shared.clearHistory()
            PixAPHaptics.notification(.success)
            fetchHistory(word: searchQuery)
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func performClearNovelHistory() {
        do {
            try PixAPRuntime.shared.novelHistoryStore.deleteAll()
            NovelSeriesLastReadStore.clearAllForCurrentAccount()
            PixAPHaptics.notification(.success)
            fetchHistory(word: searchQuery)
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func performClearAllHistory() {
        var firstError: Error?
        do {
            try NativeCoreService.shared.clearHistory()
        } catch {
            firstError = error
        }
        do {
            try PixAPRuntime.shared.novelHistoryStore.deleteAll()
            NovelSeriesLastReadStore.clearAllForCurrentAccount()
        } catch {
            if firstError == nil { firstError = error }
        }
        if let firstError {
            NativeHUD.showError(firstError.localizedDescription)
        } else {
            PixAPHaptics.notification(.success)
        }
        fetchHistory(word: searchQuery)
    }

    func openNovelHistoryItem(novelId: Int) {
        let vc = NovelReaderViewController(novelId: novelId, preloadedNovel: nil)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    func deleteNovelHistoryItem(novelId: Int) {
        do {
            try PixAPRuntime.shared.novelHistoryStore.delete(novelId: novelId)
            NovelSeriesLastReadStore.removeNovel(novelId: novelId)
            PixAPHaptics.notification(.success)
            fetchHistory(word: searchQuery)
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func loadFilteredNovelHistory(word: String) async -> (allRecords: [NovelHistoryRecord], filteredRecords: [NovelHistoryRecord]) {
        let records = (try? PixAPRuntime.shared.novelHistoryStore.all()) ?? []
        let settings = PixAPRuntime.shared.settings
        let hideSpoilerNovels = settings.filterHistoryEnabled && settings.spoilerFilterRule == .hide
        let baseRecords = hideSpoilerNovels ? records.filter { !HistoryEntry.hasSpoilerKeyword($0.title) } : records
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (records, baseRecords)
        }
        let needle = trimmed.lowercased()
        let translatedByTitle = await TranslationService.shared.lookupCachedTranslationsBatch(
            for: baseRecords.map(\.title)
        )
        let filtered = baseRecords.filter { rec in
            if rec.title.lowercased().contains(needle) { return true }
            let cleanTitle = rec.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let translated = translatedByTitle[cleanTitle], translated.lowercased().contains(needle) {
                return true
            }
            if rec.userName.lowercased().contains(needle) { return true }
            if String(rec.novelId).contains(needle) { return true }
            return false
        }
        return (records, filtered)
    }
}

extension NativeCoreService {
    /// Filters illustration browsing history by original title, locally cached translated title,
    /// author name, or artwork ID without triggering any network requests.
    static func filteredIllustHistoryRecords(query: String, store: IllustHistoryStore) async -> [IllustHistoryRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let allRecords = (try? store.all(newestFirst: true)) ?? []
        guard !trimmed.isEmpty else { return allRecords }
        let needle = trimmed.lowercased()
        let translatedByTitle = await TranslationService.shared.lookupCachedTranslationsBatch(
            for: allRecords.compactMap(\.title)
        )
        return allRecords.filter { rec in
            if let rawTitle = rec.title {
                if rawTitle.lowercased().contains(needle) { return true }
                let clean = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if let translated = translatedByTitle[clean], translated.lowercased().contains(needle) {
                    return true
                }
            }
            if let author = rec.userName, author.lowercased().contains(needle) { return true }
            if String(rec.illustId).contains(needle) { return true }
            return false
        }
    }
}

extension HistoryEntry {
    static func hasSpoilerKeyword(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("ネタバレ")
            || lower.contains("spoiler")
            || lower.contains("剧透")
            || lower.contains("劇透")
            || lower.contains("스포일러")
    }

    var asCardItem: ArtworkCardItem {
        asCardItem(isBookmarked: false, maskMode: "show")
    }

    func asCardItem(isBookmarked: Bool, maskMode: String = "show") -> ArtworkCardItem {
        let isNsfw = xRestrict > 0
        let isR18G = xRestrict >= 2
        let isAI = illustAIType == 2
        return ArtworkCardItem(
            id: id,
            title: title.isEmpty ? "#\(id)" : title,
            authorName: authorName,
            authorId: authorId,
            imagePath: imagePath,
            imageUrl: imageUrl.isEmpty ? nil : imageUrl,
            width: 1000,
            height: 1080,
            pageCount: 1,
            isBookmarked: isBookmarked,
            isAI: isAI,
            isUgoira: false,
            isMuted: false,
            isNsfw: isNsfw,
            tags: [],
            maskMode: maskMode,
            isR18G: isR18G
        )
    }
}

final class HistorySectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "HistorySectionHeaderView"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String) {
        label.text = title
    }
}

/// SwiftUI wrapper so `HistoryViewController` mounts natively inside
/// `MoreRootView`'s `NavigationStack` (on iPhone) and `NavigationSplitView`
/// secondary column (on iPad) with a clean toolbar Clear button.
struct NativeHistoryContainerView: View {
    let title: String
    @State private var controllerRef = WeakBox<HistoryViewController>()
    @State private var language: AppLanguage = PixAPRuntime.shared.settings.language
    @State private var canClearHistory: Bool = false

    var body: some View {
        HistoryControllerRepresentable(box: controllerRef, canClearHistory: $canClearHistory)
            .ignoresSafeArea()
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        controllerRef.value?.confirmClearAll()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(!canClearHistory)
                    .accessibilityLabel(
                        PixAPL10n.text("history_clear_title", language: language, fallback: "清空历史记录")
                    )
                }
            }
            .onAppear {
                language = PixAPRuntime.shared.settings.language
                canClearHistory = controllerRef.value?.canClearHistory ?? false
            }
            .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { _ in
                language = PixAPRuntime.shared.settings.language
            }
            .environment(\.locale, Locale(identifier: language.localeIdentifier))
    }
}

private final class WeakBox<T: AnyObject> {
    weak var value: T?
}

private struct HistoryControllerRepresentable: UIViewControllerRepresentable {
    let box: WeakBox<HistoryViewController>
    @Binding var canClearHistory: Bool

    func makeUIViewController(context: Context) -> HistoryViewController {
        let vc = HistoryViewController()
        box.value = vc
        vc.onCanClearChanged = { canClear in
            DispatchQueue.main.async {
                if canClearHistory != canClear {
                    canClearHistory = canClear
                }
            }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: HistoryViewController, context: Context) {
        box.value = uiViewController
        uiViewController.onCanClearChanged = { canClear in
            DispatchQueue.main.async {
                if canClearHistory != canClear {
                    canClearHistory = canClear
                }
            }
        }
    }
}
