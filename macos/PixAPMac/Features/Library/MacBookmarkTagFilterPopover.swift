import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 3-state Bookmark Tag Filter popover backed by `BookmarkTagFilterEngine`.
///
/// Tap cycle per tag:
/// 1. Include (theme accent checkmark `✓`)
/// 2. Exclude (soft red cross `✕`, always ANDed)
/// 3. Clear (unselected)
///
/// In `满足全部` (Match All) mode, 0-match unselected tags hide immediately and remaining tag counts
/// recompute live; if an exclusion drives an included tag's remaining works to 0, it is automatically
/// unchecked and hidden by `BookmarkTagFilterEngine.reconcile`.
// 用户决策：收藏标签筛选支持三态点击（主题色对勾包含 → 淡红色叉号排除 → 恢复）；排除始终为与关系；满足全部模式下动态重算作品数并立即隐藏 0 匹配标签；排除导致某已选包含标签剩余作品为 0 时自动取消勾选并隐藏。
struct MacBookmarkTagFilterPopover: View {
    @Environment(\.colorScheme) private var colorScheme

    let allTags: [IndexedBookmarkTag]
    let workTagSets: [Int: Set<String>]
    @Binding var includedTags: Set<String>
    @Binding var excludedTags: Set<String>
    @Binding var matchAll: Bool
    let language: AppLanguage
    var onSelectionChanged: (() -> Void)? = nil

    @State private var searchText: String = ""

    private var snapshot: BookmarkTagFilterSnapshot {
        BookmarkTagFilterEngine.reconcile(
            allTags: allTags,
            workTagSets: workTagSets,
            included: includedTags,
            excluded: excludedTags,
            matchAll: matchAll
        )
    }

    private var filteredVisibleTags: [VisibleBookmarkTag] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return snapshot.visibleTags }
        return snapshot.visibleTags.filter { entry in
            entry.tag.jp.localizedCaseInsensitiveContains(query)
                || (entry.tag.translated?.localizedCaseInsensitiveContains(query) == true)
        }
    }

    private var hasActiveSelection: Bool {
        !includedTags.isEmpty || !excludedTags.isEmpty
    }

    private var softRedForeground: Color {
        colorScheme == .dark
            ? Color(red: 1.0, green: 0.45, blue: 0.45)
            : Color(red: 0.86, green: 0.22, blue: 0.22)
    }

    private var softRedFill: Color {
        Color.red.opacity(colorScheme == .dark ? 0.22 : 0.12)
    }

    var body: some View {
        let current = snapshot
        let visibleList = filteredVisibleTags

        VStack(alignment: .leading, spacing: 12) {
            headerRow(matchingCount: current.matchingWorkCount)
            matchModeRow
            searchBar

            if allTags.isEmpty {
                emptyIndexNotice
            } else if visibleList.isEmpty {
                emptySearchNotice
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(visibleList) { item in
                            tagRow(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 320)
            }

            Divider().opacity(0.45)

            footerLegend
        }
        .padding(14)
        .frame(width: 340)
        .onChange(of: matchAll) { _, newValue in
            let reconciled = BookmarkTagFilterEngine.reconcile(
                allTags: allTags,
                workTagSets: workTagSets,
                included: includedTags,
                excluded: excludedTags,
                matchAll: newValue
            )
            includedTags = reconciled.includedTags
            excludedTags = reconciled.excludedTags
            onSelectionChanged?()
        }
    }

    // MARK: - Subviews

    private func headerRow(matchingCount: Int) -> some View {
        HStack(spacing: 8) {
            Text(l10n("bookmark_tag_filter_title", fallback: "标签筛选"))
                .font(.headline)

            if !workTagSets.isEmpty {
                Text("\(matchingCount)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                        in: Capsule()
                    )
            }

            Spacer(minLength: 8)

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    includedTags.removeAll()
                    excludedTags.removeAll()
                }
                onSelectionChanged?()
            } label: {
                Text(l10n("clear", fallback: "清空"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(hasActiveSelection ? Color.red : Color.secondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .disabled(!hasActiveSelection)
        }
    }

    private var matchModeRow: some View {
        HStack(spacing: 8) {
            Text(l10n("bookmark_tag_match_mode", fallback: "包含规则"))
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Picker("", selection: $matchAll) {
                Text(l10n("bookmark_tag_match_any", fallback: "满足任意")).tag(false)
                Text(l10n("bookmark_tag_match_all", fallback: "满足全部")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 176)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField(
                l10n("bookmark_tag_search_placeholder", fallback: "搜索已索引标签…"),
                text: $searchText
            )
            .textFieldStyle(.plain)
            .font(.subheadline)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func tagRow(_ item: VisibleBookmarkTag) -> some View {
        let rowBg: Color = {
            switch item.state {
            case .include:
                return Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.13)
            case .exclude:
                return softRedFill
            case .none:
                return Color.clear
            }
        }()

        let borderColor: Color = {
            switch item.state {
            case .include:
                return Color.accentColor.opacity(0.45)
            case .exclude:
                return softRedForeground.opacity(0.45)
            case .none:
                return Color.clear
            }
        }()

        return Button {
            handleTagTap(item.tag.jp)
        } label: {
            HStack(spacing: 10) {
                stateIndicator(for: item.state)

                VStack(alignment: .leading, spacing: 1) {
                    Text(primaryTitle(for: item.tag))
                        .font(.subheadline.weight(item.state == .none ? .regular : .semibold))
                        .foregroundStyle(item.state == .exclude ? softRedForeground : .primary)
                        .lineLimit(1)

                    if let secondary = secondarySubtitle(for: item.tag) {
                        Text(secondary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                Text("\(item.dynamicWorkCount)")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(item.state == .exclude ? softRedForeground.opacity(0.85) : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(rowBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func stateIndicator(for state: BookmarkTagSelectionState) -> some View {
        switch state {
        case .include:
            ZStack {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 18, height: 18)
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
            }
        case .exclude:
            ZStack {
                Circle()
                    .fill(softRedForeground.opacity(0.22))
                    .frame(width: 18, height: 18)
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(softRedForeground)
            }
        case .none:
            Circle()
                .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1.2)
                .frame(width: 18, height: 18)
        }
    }

    private var emptyIndexNotice: some View {
        VStack(spacing: 8) {
            Image(systemName: "tag.slash")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(l10n("bookmark_tag_index_empty_hint", fallback: "浏览或收藏作品后将自动建立本地标签索引"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private var emptySearchNotice: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(l10n("empty_state_meow", fallback: "这里什么也没有喵"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private var footerLegend: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text(l10n("bookmark_tag_state_include", fallback: "包含"))
            }
            HStack(spacing: 4) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(softRedForeground)
                Text(l10n("bookmark_tag_state_exclude", fallback: "排除（与）"))
            }
            Spacer()
            Text(l10n("bookmark_tag_tap_hint", fallback: "点击切换三态"))
                .foregroundStyle(.tertiary)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    // MARK: - Helpers

    private func handleTagTap(_ tagJP: String) {
        let next = BookmarkTagFilterEngine.cycleTap(
            tagJP: tagJP,
            allTags: allTags,
            workTagSets: workTagSets,
            included: includedTags,
            excluded: excludedTags,
            matchAll: matchAll
        )
        withAnimation(.easeInOut(duration: 0.14)) {
            includedTags = next.includedTags
            excludedTags = next.excludedTags
        }
        onSelectionChanged?()
    }

    private func primaryTitle(for tag: IndexedBookmarkTag) -> String {
        if let translated = tag.translated?.trimmingCharacters(in: .whitespacesAndNewlines),
           !translated.isEmpty,
           translated.caseInsensitiveCompare(tag.jp) != .orderedSame {
            return translated
        }
        return tag.jp
    }

    private func secondarySubtitle(for tag: IndexedBookmarkTag) -> String? {
        if let translated = tag.translated?.trimmingCharacters(in: .whitespacesAndNewlines),
           !translated.isEmpty,
           translated.caseInsensitiveCompare(tag.jp) != .orderedSame {
            return tag.jp
        }
        return nil
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }
}
