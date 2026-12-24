import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 3-state Bookmark Tag Filter popover matching mobile `BookmarkTagFilterSheetView` 1:1.
///
/// Tap cycle per tag chip:
/// 1. Include (theme-colored tinted fill + border + leading `checkmark`)
/// 2. Exclude (soft-red tinted fill + border + leading `xmark`, always ANDed)
/// 3. Clear (neutral capsule)
///
/// In `满足全部` (Match All) mode, 0-match unselected tags hide immediately and remaining tag counts
/// recompute live; contradictory included tags auto-uncheck & hide via `BookmarkTagFilterEngine.reconcile`.
// 用户决策：收藏页标签筛选支持三态点击（主题色对勾包含 → 淡红色叉号排除 → 恢复）；多选匹配栏始终显示；流式标签气泡布局；满足全部模式下动态重算作品数并立即隐藏 0 匹配标签；排除始终为与关系且清空按钮为红字。
struct MacBookmarkTagFilterPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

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

    private func displayedTags(from current: BookmarkTagFilterSnapshot) -> [VisibleBookmarkTag] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return current.visibleTags }
        return current.visibleTags.filter { entry in
            entry.tag.jp.localizedCaseInsensitiveContains(query)
                || (entry.tag.translated?.localizedCaseInsensitiveContains(query) == true)
                || (MacTranslatedText.cachedSync(entry.tag.jp)?.localizedCaseInsensitiveContains(query) == true)
        }
    }

    private var softRed: Color {
        colorScheme == .dark
            ? Color(red: 1.0, green: 0.44, blue: 0.46)
            : Color(red: 0.88, green: 0.24, blue: 0.26)
    }

    var body: some View {
        let current = snapshot
        let visibleList = displayedTags(from: current)
        let activeCount = current.includedTags.count + current.excludedTags.count

        VStack(alignment: .leading, spacing: 10) {
            headerRow(matchingCount: current.matchingWorkCount, activeCount: activeCount)

            if !allTags.isEmpty {
                searchBar
                matchModeRow
            }

            if allTags.isEmpty {
                emptyIndexNotice
            } else if visibleList.isEmpty {
                emptySearchNotice
            } else {
                ScrollView {
                    MacFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(visibleList) { item in
                            tagChip(item)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider().opacity(0.45)

            footerLegend
        }
        .padding(14)
        .frame(width: 390)
        .frame(minHeight: 260, idealHeight: 420, maxHeight: 460)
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

    // MARK: - Header & Controls

    private func headerRow(matchingCount: Int, activeCount: Int) -> some View {
        HStack(spacing: 8) {
            Text(l10n("bookmark_tag_filter_sheet_title", fallback: "标签筛选"))
                .font(.headline)

            if !workTagSets.isEmpty {
                Text("\(matchingCount)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                        in: Capsule()
                    )
            }

            Spacer(minLength: 8)

            if activeCount > 0 {
                Button {
                    withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
                        includedTags.removeAll()
                        excludedTags.removeAll()
                    }
                    onSelectionChanged?()
                } label: {
                    Text(l10n("clear", fallback: "清空"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.red)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }

            let doneBase = l10n("done", fallback: "完成")
            let doneTitle = activeCount == 0 ? doneBase : "\(doneBase) (\(activeCount))"
            Button(doneTitle) {
                reconcileAndSync()
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .focusEffectDisabled()
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(
                l10n("bookmark_tag_search_placeholder", fallback: "搜索标签..."),
                text: $searchText
            )
            .textFieldStyle(.plain)
            .font(.subheadline)

            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(.horizontal, MacLayoutTokens.searchFieldHorizontalPadding)
        .padding(.vertical, MacLayoutTokens.searchFieldVerticalPadding)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: MacLayoutTokens.searchFieldCornerRadius, style: .continuous)
        )
    }

    private var matchModeRow: some View {
        HStack(spacing: 8) {
            Text(l10n("bookmark_tag_match_mode", fallback: "多选匹配"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            matchModePill(
                title: l10n("bookmark_tag_match_any", fallback: "满足任一"),
                active: !matchAll
            ) {
                guard matchAll else { return }
                withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
                    matchAll = false
                    reconcileAndSync()
                }
            }

            matchModePill(
                title: l10n("bookmark_tag_match_all", fallback: "满足全部"),
                active: matchAll
            ) {
                guard !matchAll else { return }
                withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
                    matchAll = true
                    reconcileAndSync()
                }
            }
        }
    }

    private func matchModePill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : Color.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    active
                        ? AnyShapeStyle(Color.accentColor)
                        : AnyShapeStyle(colorScheme == .dark ? Color.white.opacity(0.09) : Color.primary.opacity(0.06)),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    // MARK: - Tactile Tag Chip

    private func tagChip(_ entry: VisibleBookmarkTag) -> some View {
        let tag = entry.tag
        let translated = normalizedTranslation(for: tag)

        let fgColor: Color = {
            switch entry.state {
            case .include: return Color.accentColor
            case .exclude: return softRed
            case .none: return Color.primary
            }
        }()

        let fillColor: Color = {
            switch entry.state {
            case .include: return Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14)
            case .exclude: return softRed.opacity(colorScheme == .dark ? 0.22 : 0.13)
            case .none: return colorScheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.04)
            }
        }()

        let borderColor: Color = {
            switch entry.state {
            case .include: return Color.accentColor.opacity(0.60)
            case .exclude: return softRed.opacity(0.55)
            case .none: return Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.09)
            }
        }()

        let badgeFg: Color = {
            switch entry.state {
            case .include: return Color.accentColor
            case .exclude: return softRed.opacity(0.92)
            case .none: return Color.secondary
            }
        }()

        let badgeBg: Color = {
            switch entry.state {
            case .include: return Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.15)
            case .exclude: return softRed.opacity(colorScheme == .dark ? 0.20 : 0.14)
            case .none: return Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)
            }
        }()

        return Button {
            handleTagTap(tag.jp)
        } label: {
            HStack(spacing: 4) {
                if entry.state == .include {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                } else if entry.state == .exclude {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                }

                Group {
                    if let translated {
                        Text("#\(translated)")
                    } else {
                        MacTranslatedText(tag.jp, prefix: "#", priority: .high, debounceMs: 20)
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)

                Text("\(entry.dynamicWorkCount)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(badgeFg)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(badgeBg, in: Capsule())
            }
            .foregroundStyle(fgColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(fillColor, in: Capsule())
            .overlay(
                Capsule().strokeBorder(borderColor, lineWidth: entry.state == .none ? 0.6 : 1.0)
            )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("#\(tag.jp)")
    }

    // MARK: - Empty States & Footer

    private var emptyIndexNotice: some View {
        VStack(spacing: 10) {
            Image(systemName: "tag")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(l10n("bookmark_tag_empty_hint", fallback: "浏览或收藏作品后，标签将自动索引至此"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var emptySearchNotice: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(l10n("empty_state_meow", fallback: "这里什么也没有喵"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var footerLegend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text(l10n("bookmark_tag_state_include", fallback: "包含"))
            }
            HStack(spacing: 4) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(softRed)
                Text(l10n("bookmark_tag_state_exclude", fallback: "排除（与）"))
            }
            Spacer()
            Text(l10n("bookmark_tag_tap_hint", fallback: "点击切换三态"))
                .foregroundStyle(.tertiary)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    // MARK: - Engine Actions

    private func handleTagTap(_ tagJP: String) {
        let next = BookmarkTagFilterEngine.cycleTap(
            tagJP: tagJP,
            allTags: allTags,
            workTagSets: workTagSets,
            included: includedTags,
            excluded: excludedTags,
            matchAll: matchAll
        )
        withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
            includedTags = next.includedTags
            excludedTags = next.excludedTags
        }
        onSelectionChanged?()
    }

    private func reconcileAndSync() {
        let next = BookmarkTagFilterEngine.reconcile(
            allTags: allTags,
            workTagSets: workTagSets,
            included: includedTags,
            excluded: excludedTags,
            matchAll: matchAll
        )
        includedTags = next.includedTags
        excludedTags = next.excludedTags
        onSelectionChanged?()
    }

    private func normalizedTranslation(for tag: IndexedBookmarkTag) -> String? {
        guard let tr = tag.translated?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tr.isEmpty,
              tr.caseInsensitiveCompare(tag.jp) != .orderedSame else {
            return nil
        }
        return tr
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }
}
