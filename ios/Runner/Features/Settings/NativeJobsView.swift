import Flutter
import SwiftUI

struct NativeDownloadJobItem: Decodable, Identifiable, Hashable {
    let id: Int
    let illustId: Int
    let userId: Int
    let title: String
    let userName: String
    let fileName: String
    let url: String
    let status: Int // 0=seed/pending, 1=running, 2=complete, 3=failed
    let progress: Double?

    var stableKey: String {
        "\(id)_\(illustId)_\(fileName)"
    }
}

/// Pure SwiftUI Download Task Manager replacing Flutter `JobPage` on both iPhone & iPad.
struct NativeJobsView: View {
    let messenger: FlutterBinaryMessenger
    let title: String

    @State private var filterIndex = 0 // 0=all, 1=running, 2=complete, 3=failed
    @State private var ascending = false
    @State private var jobs: [NativeDownloadJobItem] = []
    @State private var loading = false
    @State private var showClearAllConfirm = false

    private var channel: FlutterMethodChannel {
        FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
    }

    private var rootChannel: FlutterMethodChannel {
        FlutterMethodChannel(name: "pixez/rootShell", binaryMessenger: messenger)
    }

    private var statusParam: Int {
        switch filterIndex {
        case 1: return 1
        case 2: return 2
        case 3: return 3
        default: return 10
        }
    }

    var body: some View {
        List {
            Section {
                LiquidGlassSegmentBar(
                    titles: ["全部", "进行中", "已完成", "失败"],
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
                        Text("暂无下载任务")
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
                                    if job.status == 1, let p = job.progress, p > 0, p < 1 {
                                        ProgressView(value: p)
                                            .progressViewStyle(.linear)
                                            .padding(.top, 2)
                                    }
                                }
                                Spacer(minLength: 4)
                                if job.status == 3 {
                                    Button {
                                        retry(job)
                                    } label: {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.footnote.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            if job.id > 0 {
                                Button(role: .destructive) {
                                    delete(job)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            if job.status == 3 {
                                Button {
                                    retry(job)
                                } label: {
                                    Label("重试", systemImage: "arrow.clockwise")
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
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        ascending.toggle()
                        loadJobs()
                    } label: {
                        Label(ascending ? "改为最新优先" : "改为最早优先", systemImage: "arrow.up.arrow.down")
                    }
                    Button {
                        retryAllFailed()
                    } label: {
                        Label("重试全部失败任务", systemImage: "arrow.clockwise")
                    }
                    Button {
                        clearJobs(onlyCompleted: true)
                    } label: {
                        Label("清除已完成记录", systemImage: "checkmark.circle")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showClearAllConfirm = true
                    } label: {
                        Label("清除全部记录", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("清除全部下载记录", isPresented: $showClearAllConfirm) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                clearJobs(onlyCompleted: false)
            }
        } message: {
            Text("仅清除任务历史记录，不会删除已保存到相册的图片。")
        }
        .refreshable {
            await loadJobsAsync()
        }
        .task(id: "\(filterIndex)_\(ascending)") {
            await loadJobsAsync()
            while !Task.isCancelled && filterIndex == 1 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !Task.isCancelled && filterIndex == 1 {
                    await loadJobsAsync(silent: true)
                }
            }
        }
    }

    @ViewBuilder
    private func statusIcon(for job: NativeDownloadJobItem) -> some View {
        switch job.status {
        case 2:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .frame(width: 24)
        case 3:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .frame(width: 24)
        case 1:
            ProgressView()
                .controlSize(.small)
                .frame(width: 24)
        default:
            Image(systemName: "clock")
                .foregroundStyle(.orange)
                .frame(width: 24)
        }
    }

    private func loadJobs() {
        Task { await loadJobsAsync() }
    }

    @MainActor
    private func loadJobsAsync(silent: Bool = false) async {
        if !silent { loading = true }
        let args: [String: Any] = ["status": statusParam, "asc": ascending]
        await withCheckedContinuation { continuation in
            channel.invokeMethod("fetchDownloadJobs", arguments: args) { raw in
                Task { @MainActor in
                    self.loading = false
                    if let list = raw as? [[String: Any]],
                       JSONSerialization.isValidJSONObject(list),
                       let data = try? JSONSerialization.data(withJSONObject: list),
                       let decoded = try? JSONDecoder().decode([NativeDownloadJobItem].self, from: data) {
                        self.jobs = decoded
                    }
                    continuation.resume()
                }
            }
        }
    }

    private func openArtwork(_ job: NativeDownloadJobItem) {
        guard job.illustId > 0 else { return }
        rootChannel.invokeMethod("openArtworkById", arguments: [
            "id": job.illustId,
            "title": job.title,
            "authorName": job.userName,
            "authorId": job.userId,
        ])
    }

    private func retry(_ job: NativeDownloadJobItem) {
        channel.invokeMethod("retryDownloadJob", arguments: ["id": job.id, "url": job.url]) { _ in
            loadJobs()
        }
    }

    private func retryAllFailed() {
        channel.invokeMethod("retryFailedDownloadJobs", arguments: nil) { _ in
            loadJobs()
        }
    }

    private func delete(_ job: NativeDownloadJobItem) {
        jobs.removeAll { $0.stableKey == job.stableKey }
        channel.invokeMethod("deleteDownloadJob", arguments: ["id": job.id]) { _ in
            loadJobs()
        }
    }

    private func clearJobs(onlyCompleted: Bool) {
        channel.invokeMethod("clearDownloadJobs", arguments: ["onlyCompleted": onlyCompleted]) { _ in
            loadJobs()
        }
    }
}

// MARK: - Native Bulletin Board View

struct NativeBoardItem: Decodable, Identifiable, Hashable {
    let title: String
    let content: String
    let startDate: String?
    let endDate: String?

    var id: String { "\(title)_\(startDate ?? "")" }
}

/// Pure SwiftUI Bulletin Board replacing Flutter `BoardPage`.
struct NativeBoardView: View {
    let messenger: FlutterBinaryMessenger
    let title: String

    @State private var items: [NativeBoardItem] = []
    @State private var loading = false
    @State private var failed = false

    private var channel: FlutterMethodChannel {
        FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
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
                        Text("加载失败")
                            .foregroundStyle(.secondary)
                        Button("重试") {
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
                    Text("暂无公告")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .listRowBackground(Color.clear)
                }
            } else {
                ForEach(items) { item in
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
                            Text(renderedAttributedText(from: item.content))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await load(refresh: true)
        }
        .task {
            await load(refresh: false)
        }
    }

    @MainActor
    private func load(refresh: Bool) async {
        loading = true
        failed = false
        await withCheckedContinuation { continuation in
            channel.invokeMethod("fetchBoardNotices", arguments: ["refresh": refresh]) { raw in
                Task { @MainActor in
                    self.loading = false
                    if let dict = raw as? [String: Any],
                       let list = dict["items"] as? [[String: Any]],
                       JSONSerialization.isValidJSONObject(list),
                       let data = try? JSONSerialization.data(withJSONObject: list),
                       let decoded = try? JSONDecoder().decode([NativeBoardItem].self, from: data) {
                        self.items = decoded
                        self.failed = (dict["failed"] as? Bool) ?? false
                    } else {
                        self.failed = true
                    }
                    continuation.resume()
                }
            }
        }
    }

    /// Pure-Swift HTML-to-AttributedString parser (zero WebKit / zero RunLoop re-entrancy).
    private func renderedAttributedText(from html: String) -> AttributedString {
        var normalized = html
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</p\s*>"#, with: "\n\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<p[^>]*>"#, with: "", options: .regularExpression)

        let linkPattern = #"(?is)<a\s+[^>]*href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#
        var result = AttributedString()
        var cursor = normalized.startIndex

        if let regex = try? NSRegularExpression(pattern: linkPattern) {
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
                if let url = URL(string: href) {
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
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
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
        if uiView.titles != titles {
            uiView.configure(titles: titles, selectedIndex: selectedIndex)
        } else if uiView.selectedSegmentIndex != selectedIndex {
            uiView.setSelectedIndex(selectedIndex, animated: true)
        }
    }

    final class Coordinator: NSObject {
        @Binding var selectedIndex: Int
        init(selectedIndex: Binding<Int>) { _selectedIndex = selectedIndex }
        @objc func changed(_ sender: LiquidGlassSegmentedControl) {
            selectedIndex = sender.selectedSegmentIndex
        }
    }
}
