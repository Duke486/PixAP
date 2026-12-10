//
//  Tinker.swift
//  Tinker
//
//  Created by Perol Notsf on 2024/7/8.
//

import AppIntents
import ImageIO
import SwiftUI
import WidgetKit

struct Provider: TimelineProvider {
    var placeHolderEntry: SimpleEntry {
        return SimpleEntry(date: .now, uiImage: nil, id: 1, illustId: 1, userId: 1, pictureUrl: "https://pixiv.net//", title: nil, userName: nil, time: 0, type: "empty")
    }

    func placeholder(in context: Context) -> SimpleEntry {
        placeHolderEntry
    }

    func getSnapshot(in context: Context, completion: @escaping (SimpleEntry) -> ()) {
        Task.detached(priority: .utility) {
            completion(cachedEntry(from: AppWidgetDBManager.fetch()) ?? placeHolderEntry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> ()) {
        Task.detached(priority: .utility) {
            let illusts = AppWidgetDBManager.fetch()
            var entry = cachedEntry(from: illusts)
            if entry == nil {
                entry = await downloadedEntry(from: illusts)
            }
            let refreshDate = Date.now.addingTimeInterval(entry == nil ? 15 * 60 : 30 * 60)
            completion(Timeline(entries: [entry ?? placeHolderEntry], policy: .after(refreshDate)))
        }
    }

    private func cachedEntry(from illusts: [AppWidgetIllust]) -> SimpleEntry? {
        for illust in illusts {
            if let data = illust.thumbnail, let image = UIImage(data: data) {
                return illust.toSimple(uiImage: image)
            }
        }
        guard let folder = AppWidgetDBManager.illustFolder() else { return nil }
        for illust in illusts {
            let url = illust.largeUrl ?? illust.pictureUrl
            let suffix = url.split(separator: ".").last ?? "png"
            let path = folder.appendingPathComponent("\(illust.id).\(suffix)")
            if let source = CGImageSourceCreateWithURL(path as CFURL, nil),
               let image = thumbnail(from: source) {
                return illust.toSimple(uiImage: image)
            }
        }
        return nil
    }

    private func downloadedEntry(from illusts: [AppWidgetIllust]) async -> SimpleEntry? {
        // Compatible with databases written before the app began sharing thumbnails.
        for illust in illusts.prefix(2) {
            guard let url = URL(string: illust.pictureUrl) else { continue }
            var request = URLRequest(url: url, timeoutInterval: 4)
            request.setValue("https://app-api.pixiv.net/", forHTTPHeaderField: "Referer")
            request.setValue("PixivIOSApp/5.8.0", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = thumbnail(from: source)
            else { continue }
            return illust.toSimple(uiImage: image)
        }
        return nil
    }

    private func thumbnail(from source: CGImageSource) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024,
            kCGImageSourceShouldCache: false,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: image)
    }
}

extension AppWidgetIllust {
    func toSimple(uiImage: UIImage) -> SimpleEntry {
        SimpleEntry(date: .now, uiImage: uiImage, id: id, illustId: illustId, userId: userId, pictureUrl: pictureUrl, title: title, userName: userName, time: time, type: type)
    }
}

struct SimpleEntry: TimelineEntry {
    let date: Date
    let uiImage: UIImage?
    let id: Int
    let illustId: Int
    let userId: Int
    let pictureUrl: String
    let title: String?
    let userName: String?
    let time: Int
    let type: String
}

struct SuperCharge: AppIntent {
    static var title: LocalizedStringResource = "Refresh recommend illust"
    static var description = IntentDescription("Refresh recommend illust")

    func perform() async throws -> some IntentResult {
        WidgetCenter.shared.reloadTimelines(ofKind: "Tinker")
        return .result()
    }
}

private struct TinkerModernEntryView: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: Provider.Entry

    private var isAccented: Bool {
        renderingMode == .accented
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // In iOS 18/26 transparent/tinted/Liquid Glass Home Screen (`.accented`) mode,
                // WidgetKit strips `.containerBackground`, so draw the artwork full-bleed inside
                // the content layer with `.widgetAccentedRenderingMode(.fullColor)`.
                if isAccented, let image = entry.uiImage {
                    accentedBackgroundImage(image)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    Color.clear
                }

                // 用户决策：仅在全彩模式（fullColor）下叠加底部深色过渡幕布与深底圆徽；
                // 在透明/色调（accented）模式下严禁绘制 Color.black 渐变/圆底/阴影，防止 WidgetKit 按透明度将其染成与文字同色的白底/黑底。
                if !isAccented, entry.uiImage != nil {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.38),
                            .init(color: .black.opacity(0.24), location: 0.58),
                            .init(color: .black.opacity(0.62), location: 0.82),
                            .init(color: .black.opacity(0.80), location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

                VStack {
                    HStack(alignment: .top) {
                        Spacer()
                        Button(intent: SuperCharge()) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background {
                                    if !isAccented {
                                        Circle()
                                            .fill(Color.black.opacity(0.42))
                                    }
                                }
                                .overlay {
                                    if !isAccented {
                                        Circle()
                                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
                                    }
                                }
                                .shadow(color: isAccented ? .clear : .black.opacity(0.35), radius: 2, x: 0, y: 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Refresh artwork")
                    }
                    Spacer()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title ?? String(localized: "Open PixAP to load artworks"))
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .shadow(color: isAccented ? .clear : .black.opacity(0.82), radius: 2, x: 0, y: 1)
                            if let userName = entry.userName, !userName.isEmpty {
                                Text("@" + userName)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .lineLimit(1)
                                    .shadow(color: isAccented ? .clear : .black.opacity(0.82), radius: 2, x: 0, y: 1)
                            }
                        }
                        Spacer()
                    }
                }
                .padding(14)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .widgetURL(URL(string: entry.type == "empty" ? "pixez://pixiv.net" : "pixez://pixiv.net/artworks/\(entry.illustId)"))
        .containerBackground(for: .widget) {
            if isAccented {
                Color.clear
            } else {
                ZStack {
                    Color(white: 0.18)
                    if let image = entry.uiImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func accentedBackgroundImage(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .widgetAccentedRenderingMode(.fullColor)
            .scaledToFill()
    }
}

struct Tinker: Widget {
    let kind: String = "Tinker"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            TinkerModernEntryView(entry: entry)
        }
        .configurationDisplayName("PixAP Artworks")
        .description("Display artwork from your PixAP library.")
        .contentMarginsDisabled()
    }
}

struct Tinker_Previews: PreviewProvider {
    static var previews: some View {
        let entry = SimpleEntry(date: .now, uiImage: nil, id: 1, illustId: 1, userId: 1, pictureUrl: "https://pixiv.net//", title: "Title", userName: "User", time: 0, type: "")
        TinkerModernEntryView(entry: entry)
            .previewContext(WidgetPreviewContext(family: .systemSmall))
    }
}
