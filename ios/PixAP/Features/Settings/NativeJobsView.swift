import Combine
import PixAPCore
import SwiftUI

private extension DownloadJobSnapshot {
    var stableKey: String {
        "\(id)_\(illustId)_\(fileName)"
    }
}

private extension BoardNotice {
    var stableId: String {
        "\(title)_\(startDate ?? "")"
    }
}

/// Pure SwiftUI Download Task Manager replacing Flutter `JobPage` on both iPhone & iPad.
struct NativeJobsView: View {
    let title: String

    @State private var filterIndex = 0 // 0=all, 1=running, 2=complete, 3=failed
    @State private var ascending = false
    @State private var jobs: [DownloadJobSnapshot] = []
    @State private var loading = false
    @State private var showClearAllConfirm = false
    @State private var language: AppLanguage = PixAPRuntime.shared.settings.language
    @State private var themeMode: Int = PixAPRuntime.shared.settings.themeMode

    private var preferredColorScheme: ColorScheme? {
        switch themeMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    private func l10n(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var statusParam: Int {
        switch filterIndex {
        case 1: return DownloadTaskStatus.running.rawValue
        case 2: return DownloadTaskStatus.completed.rawValue
        case 3: return DownloadTaskStatus.failed.rawValue
        default: return DownloadTaskStatus.allFilter.rawValue
        }
    }

    private var hasActiveJobs: Bool {
        jobs.contains { job in
            job.status == DownloadTaskStatus.running.rawValue
                || job.status == DownloadTaskStatus.queued.rawValue
        }
    }

    private var shouldPollActiveJobs: Bool {
        (filterIndex == 0 || filterIndex == 1) && hasActiveJobs
    }

    var body: some View {
        List {
            Section {
                LiquidGlassSegmentBar(
                    titles: [
                        l10n("all", fallback: "全部"),
                        l10n("jobs_filter_running", fallback: "进行中"),
                        l10n("jobs_filter_completed", fallback: "已完成"),
                        l10n("failed", fallback: "失败"),
                    ],
                    selectedIndex: $filterIndex
                )
                .frame(height: 38)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if loading && jobs.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 20)
                    .listRowBackground(Color.clear)
                }
            } else if jobs.isEmpty {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary)
                        Text(l10n("jobs_empty", fallback: "暂无下载任务"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(jobs, id: \.stableKey) { job in
                        HStack(spacing: 12) {
                            Button {
                                openArtwork(job)
                            } label: {
                                HStack(spacing: 12) {
                                    statusIcon(for: job)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(job.title.isEmpty ? job.fileName : job.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        if !job.userName.isEmpty {
                                            Text(job.userName)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        if !job.fileName.isEmpty && job.fileName != job.title {
                                            Text(job.fileName)
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                        if job.status == DownloadTaskStatus.running.rawValue,
                                           let p = job.progress, p > 0, p < 1 {
                                            ProgressView(value: p)
                                                .progressViewStyle(.linear)
                                                .padding(.top, 2)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)

                            if job.status == DownloadTaskStatus.failed.rawValue {
                                Button {
                                    retry(job)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            Color.accentColor.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(l10n("retry", fallback: "重试"))
                            }
                        }
                        .listRowBackground(Color.pixapCardBackground)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            if job.id > 0 {
                                Button(role: .destructive) {
                                    delete(job)
                                } label: {
                                    Label(l10n("delete", fallback: "删除"), systemImage: "trash")
                                }
                            }
                            if job.status == DownloadTaskStatus.failed.rawValue {
                                Button {
                                    retry(job)
                                } label: {
                                    Label(l10n("retry", fallback: "重试"), systemImage: "arrow.clockwise")
                                }
                                .tint(.blue)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(l10n("task_progress", fallback: title.isEmpty ? "任务进度" : title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(preferredColorScheme, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        ascending.toggle()
                    } label: {
                        Label(
                            ascending
                                ? l10n("jobs_sort_newest_first", fallback: "改为最新优先")
                                : l10n("jobs_sort_oldest_first", fallback: "改为最早优先"),
                            systemImage: "arrow.up.arrow.down"
                        )
                    }
                    Button {
                        retryAllFailed()
                    } label: {
                        Label(l10n("jobs_retry_all_failed", fallback: "重试全部失败任务"), systemImage: "arrow.clockwise")
                    }
                    Button {
                        clearJobs(onlyCompleted: true)
                    } label: {
                        Label(l10n("jobs_clear_completed", fallback: "清除已完成记录"), systemImage: "checkmark.circle")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showClearAllConfirm = true
                    } label: {
                        Label(l10n("jobs_clear_all", fallback: "清除全部记录"), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert(l10n("jobs_clear_all_title", fallback: "清除全部下载记录"), isPresented: $showClearAllConfirm) {
            Button(l10n("cancel", fallback: "取消"), role: .cancel) {}
            Button(l10n("clear", fallback: "清空"), role: .destructive) {
                clearJobs(onlyCompleted: false)
            }
        } message: {
            Text(l10n("jobs_clear_all_message", fallback: "仅清除任务历史记录，不会删除已保存到相册的图片。"))
        }
        .onAppear {
            language = PixAPRuntime.shared.settings.language
            themeMode = PixAPRuntime.shared.settings.themeMode
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { _ in
            language = PixAPRuntime.shared.settings.language
            themeMode = PixAPRuntime.shared.settings.themeMode
        }
        .environment(\.locale, Locale(identifier: language.localeIdentifier))
        .refreshable {
            await loadJobsAsync()
        }
        .task(id: "\(filterIndex)_\(ascending)") {
            await loadJobsAsync()
        }
        .task(id: "\(filterIndex)_\(ascending)_\(shouldPollActiveJobs)") {
            guard shouldPollActiveJobs else { return }
            while !Task.isCancelled && shouldPollActiveJobs {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled && shouldPollActiveJobs else { break }
                await loadJobsAsync(silent: true)
            }
        }
    }

    @ViewBuilder
    private func statusIcon(for job: DownloadJobSnapshot) -> some View {
        switch job.status {
        case DownloadTaskStatus.completed.rawValue:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .frame(width: 24)
        case DownloadTaskStatus.failed.rawValue:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .frame(width: 24)
        case DownloadTaskStatus.running.rawValue:
            ProgressView()
                .controlSize(.small)
                .frame(width: 24)
        default:
            Image(systemName: "clock")
                .foregroundStyle(.orange)
                .frame(width: 24)
        }
    }

    @MainActor
    private func loadJobsAsync(silent: Bool = false) async {
        if !silent { loading = true }
        let fetched = await NativeCoreService.shared.fetchDownloadJobs(status: statusParam, asc: ascending)
        jobs = fetched
        loading = false
    }

    private func openArtwork(_ job: DownloadJobSnapshot) {
        guard job.illustId > 0 else { return }
        PixAPNavigationBus.navigate(.artwork(
            id: job.illustId,
            title: job.title,
            authorName: job.userName,
            authorId: job.userId
        ))
    }

    private func retry(_ job: DownloadJobSnapshot) {
        Task {
            _ = await NativeCoreService.shared.retryDownloadJob(id: job.id, url: job.url)
            await loadJobsAsync()
        }
    }

    private func retryAllFailed() {
        Task {
            await NativeCoreService.shared.retryFailedDownloadJobs()
            await loadJobsAsync()
        }
    }

    private func delete(_ job: DownloadJobSnapshot) {
        jobs.removeAll { $0.stableKey == job.stableKey }
        Task {
            _ = await NativeCoreService.shared.deleteDownloadJob(id: job.id)
            await loadJobsAsync()
        }
    }

    private func clearJobs(onlyCompleted: Bool) {
        Task {
            await NativeCoreService.shared.clearDownloadJobs(onlyCompleted: onlyCompleted)
            await loadJobsAsync()
        }
    }
}

// MARK: - Native Bulletin Board View

/// Pure SwiftUI Bulletin Board replacing Flutter `BoardPage`.
struct NativeBoardView: View {
    let title: String

    @State private var items: [BoardNotice] = []
    @State private var renderedContents: [String: AttributedString] = [:]
    @State private var loading = false
    @State private var failed = false
    @State private var language: AppLanguage = PixAPRuntime.shared.settings.language
    @State private var themeMode: Int = PixAPRuntime.shared.settings.themeMode

    private var preferredColorScheme: ColorScheme? {
        switch themeMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    private func l10n(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        List {
            if loading && items.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
                }
            } else if failed && items.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Text(l10n("board_load_failed", fallback: "加载失败"))
                            .foregroundStyle(.secondary)
                        Button(l10n("retry", fallback: "重试")) {
                            Task { await load(refresh: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
                }
            } else if items.isEmpty {
                Section {
                    Text(l10n("board_empty", fallback: "暂无公告"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .listRowBackground(Color.clear)
                }
            } else {
                ForEach(items, id: \.stableId) { item in
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            if let start = item.startDate, !start.isEmpty {
                                Text(start)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(renderedContents[item.stableId] ?? renderedAttributedText(from: item.content))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Color.pixapCardBackground)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(l10n("bulletin_board", fallback: title.isEmpty ? "告示板" : title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(preferredColorScheme, for: .navigationBar)
        .refreshable {
            await load(refresh: true)
        }
        .task {
            await load(refresh: false)
        }
        .onAppear {
            language = PixAPRuntime.shared.settings.language
            themeMode = PixAPRuntime.shared.settings.themeMode
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { _ in
            language = PixAPRuntime.shared.settings.language
            themeMode = PixAPRuntime.shared.settings.themeMode
        }
        .environment(\.locale, Locale(identifier: language.localeIdentifier))
    }

    @MainActor
    private func load(refresh: Bool) async {
        loading = true
        failed = false
        let result = await NativeCoreService.shared.fetchBoardNotices(refresh: refresh)
        items = result.items
        var parsed: [String: AttributedString] = [:]
        parsed.reserveCapacity(result.items.count)
        for item in result.items {
            parsed[item.stableId] = renderedAttributedText(from: item.content)
        }
        renderedContents = parsed
        failed = result.failed
        loading = false
    }

    private static let linkRegex = try? NSRegularExpression(
        pattern: #"(?is)<a\s+[^>]*href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#
    )
    private static let hexEntityRegex = try? NSRegularExpression(pattern: #"&#x([0-9a-fA-F]+);"#)
    private static let decimalEntityRegex = try? NSRegularExpression(pattern: #"&#(\d+);"#)

    /// Pure-Swift HTML-to-AttributedString parser (zero WebKit / zero RunLoop re-entrancy).
    private func renderedAttributedText(from html: String) -> AttributedString {
        let normalized = html
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</p\s*>"#, with: "\n\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<p[^>]*>"#, with: "", options: .regularExpression)

        var result = AttributedString()
        var cursor = normalized.startIndex

        if let regex = Self.linkRegex {
            let nsText = normalized as NSString
            let matches = regex.matches(in: normalized, range: NSRange(location: 0, length: nsText.length))
            for match in matches {
                guard let fullRange = Range(match.range, in: normalized),
                      let hrefRange = Range(match.range(at: 1), in: normalized),
                      let labelRange = Range(match.range(at: 2), in: normalized) else { continue }
                if cursor < fullRange.lowerBound {
                    let prefix = stripHtmlTags(String(normalized[cursor..<fullRange.lowerBound]))
                    result.append(AttributedString(prefix))
                }
                let href = decodeEntities(String(normalized[hrefRange])).trimmingCharacters(in: .whitespacesAndNewlines)
                let label = stripHtmlTags(String(normalized[labelRange]))
                var linkAttr = AttributedString(label.isEmpty ? href : label)
                if let url = URL(string: href),
                   let scheme = url.scheme?.lowercased(),
                   (scheme == "http" || scheme == "https"),
                   let host = url.host, !host.isEmpty {
                    linkAttr.link = url
                    linkAttr.foregroundColor = .accentColor
                }
                result.append(linkAttr)
                cursor = fullRange.upperBound
            }
        }
        if cursor < normalized.endIndex {
            result.append(AttributedString(stripHtmlTags(String(normalized[cursor...]))))
        }
        let plain = String(result.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? AttributedString(stripHtmlTags(html)) : result
    }

    private func stripHtmlTags(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return decodeEntities(stripped)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
    }

    private func decodeEntities(_ text: String) -> String {
        var result = replaceNumericEntities(in: text, regex: Self.hexEntityRegex, radix: 16)
        result = replaceNumericEntities(in: result, regex: Self.decimalEntityRegex, radix: 10)
        // Decode &amp; last so double-encoded entities like &amp;lt; become &lt; instead of <.
        return result
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private func replaceNumericEntities(in text: String, regex: NSRegularExpression?, radix: Int) -> String {
        guard let regex else { return text }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }
        var output = text
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2,
                  let fullRange = Range(match.range(at: 0), in: output),
                  let codeRange = Range(match.range(at: 1), in: output),
                  let codePoint = UInt32(output[codeRange], radix: radix),
                  let scalar = UnicodeScalar(codePoint) else { continue }
            output.replaceSubrange(fullRange, with: String(scalar))
        }
        return output
    }
}

/// SwiftUI wrapper around `LiquidGlassSegmentedControl` so SwiftUI tool pages also obey
/// the single-layer true Liquid Glass rule (never flat gray `.segmented` Picker).
struct LiquidGlassSegmentBar: UIViewRepresentable {
    let titles: [String]
    @Binding var selectedIndex: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(selectedIndex: $selectedIndex)
    }

    func makeUIView(context: Context) -> LiquidGlassSegmentedControl {
        let control = LiquidGlassSegmentedControl(items: titles)
        control.apportionsSegmentWidthsByContent = false
        control.preferredControlHeight = 38
        control.selectedSegmentIndex = selectedIndex
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ uiView: LiquidGlassSegmentedControl, context: Context) {
        context.coordinator.selectedIndex = $selectedIndex
        if uiView.titles != titles {
            uiView.configure(titles: titles, selectedIndex: selectedIndex)
        } else if uiView.selectedSegmentIndex != selectedIndex {
            uiView.setSelectedIndex(selectedIndex, animated: true)
        }
    }

    final class Coordinator: NSObject {
        var selectedIndex: Binding<Int>
        init(selectedIndex: Binding<Int>) { self.selectedIndex = selectedIndex }
        @objc func changed(_ sender: LiquidGlassSegmentedControl) {
            selectedIndex.wrappedValue = sender.selectedSegmentIndex
        }
    }
}
