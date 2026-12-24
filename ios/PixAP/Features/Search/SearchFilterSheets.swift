import PixAPCore
import SwiftUI

// MARK: - SwiftUI Native Filter & Custom Date Sheets

// 用户决策：搜索结果页筛选菜单移除已在顶部胶囊筛选栏提供的选项（AI、排序、最低收藏、users入り、投稿时间），避免重复，仅保留匹配范围、动图筛选（仅插画）、记住条件与恢复默认。
struct SearchResultFilterSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NativeSearchFilterState
    let showsUgoiraFilter: Bool
    let isNovelDomain: Bool
    let onApply: (NativeSearchFilterState) -> Void

    init(
        initial: NativeSearchFilterState,
        showsUgoiraFilter: Bool,
        isNovelDomain: Bool,
        onApply: @escaping (NativeSearchFilterState) -> Void
    ) {
        _draft = State(initialValue: initial)
        self.showsUgoiraFilter = showsUgoiraFilter
        self.isNovelDomain = isNovelDomain
        self.onApply = onApply
    }

    var body: some View {
        let lang = PixAPRuntime.shared.settings.language
        NavigationStack {
            Form {
                Section(PixAPL10n.text("search_match_scope", language: lang, fallback: "匹配范围")) {
                    Picker(PixAPL10n.text("search_match_scope", language: lang, fallback: "匹配范围"), selection: $draft.searchTarget) {
                        Text(PixAPL10n.text("search_match_partial_tags", language: lang, fallback: "标签部分一致"))
                            .tag("partial_match_for_tags")
                        Text(PixAPL10n.text("search_match_exact_tags", language: lang, fallback: "标签完全一致"))
                            .tag("exact_match_for_tags")
                        Text(
                            isNovelDomain
                                ? PixAPL10n.text("search_match_title_caption_body", language: lang, fallback: "标题、简介与正文")
                                : PixAPL10n.text("search_match_title_caption", language: lang, fallback: "标题与简介")
                        ).tag("title_and_caption")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .listRowBackground(Color.pixapCardBackground)

                if showsUgoiraFilter {
                    Section(PixAPL10n.text("search_ugoira_filter", language: lang, fallback: "动图筛选")) {
                        // 用户决策：所有分段切换器统一采用单层真液态玻璃 `LiquidGlassSegmentedControl`（此处复用 `LiquidGlassSegmentedBar` 桥接），严禁使用裸 SwiftUI 分段样式 Picker。
                        LiquidGlassSegmentedBar(
                            titles: [
                                PixAPL10n.text("all", language: lang, fallback: "全部"),
                                PixAPL10n.text("search_ugoira_only", language: lang, fallback: "仅动图"),
                                PixAPL10n.text("search_ugoira_exclude", language: lang, fallback: "排除动图"),
                            ],
                            selectedIndex: $draft.ugoiraFilter,
                            height: PixAPLayoutTokens.segmentHeightStandalone,
                            apportionsByContent: false,
                            fillsProposedWidth: true
                        )
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }

                Section(PixAPL10n.text("quality_setting", language: lang, fallback: "偏好设置")) {
                    Toggle(
                        PixAPL10n.text("search_remember_filters", language: lang, fallback: "记住当前筛选条件"),
                        isOn: $draft.rememberSelection
                    )
                }
                .listRowBackground(Color.pixapCardBackground)

                Section {
                    Button(
                        PixAPL10n.text("search_reset_default_filters", language: lang, fallback: "恢复默认筛选"),
                        role: .destructive
                    ) {
                        draft.reset()
                    }
                    .macPlainButtonIfNeeded()
                }
                .listRowBackground(Color.pixapCardBackground)
            }
            .listSectionSpacing(PixAPLayoutTokens.settingsSectionSpacing)
            .macSettingsPolish()
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(PixAPL10n.text("filter", language: lang, fallback: "筛选"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(PixAPL10n.text("cancel", language: lang, fallback: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(PixAPL10n.text("apply", language: lang, fallback: "应用")) {
                        dismiss()
                        onApply(draft)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

struct SearchCustomDateSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    let onApply: (Date, Date) -> Void

    init(start: Date, end: Date, onApply: @escaping (Date, Date) -> Void) {
        _start = State(initialValue: start)
        _end = State(initialValue: end)
        self.onApply = onApply
    }

    var body: some View {
        let lang = PixAPRuntime.shared.settings.language
        NavigationStack {
            Form {
                DatePicker(
                    PixAPL10n.text("search_start_date", language: lang, fallback: "开始日期"),
                    selection: $start,
                    in: ...Date(),
                    displayedComponents: .date
                )
                .listRowBackground(Color.pixapCardBackground)
                DatePicker(
                    PixAPL10n.text("search_end_date", language: lang, fallback: "结束日期"),
                    selection: $end,
                    in: ...Date(),
                    displayedComponents: .date
                )
                .listRowBackground(Color.pixapCardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(PixAPL10n.text("search_custom_date_title", language: lang, fallback: "自定义日期范围"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(PixAPL10n.text("cancel", language: lang, fallback: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(PixAPL10n.text("apply", language: lang, fallback: "应用")) {
                        dismiss()
                        onApply(start, end)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
