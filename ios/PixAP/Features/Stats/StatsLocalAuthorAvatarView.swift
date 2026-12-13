import PixAPCore
import SwiftUI
import UIKit

// MARK: - Zero-Network Local Author Avatar

/// Observable revision notifier so already-mounted `StatsLocalAuthorAvatarView` instances
/// immediately re-check local disk cache when caches are invalidated (account change, clear, memory warning).
@MainActor
private final class StatsLocalAuthorAvatarCacheSignal: ObservableObject {
    static let shared = StatsLocalAuthorAvatarCacheSignal()
    @Published private(set) var revision: Int = 0
    func bump() { revision &+= 1 }
}

/// Strictly offline author avatar view for Statistics: uses only bundled demo assets or existing
/// local image cache, and renders a refined glass-monogram fallback when uncached (ZERO network).
struct StatsLocalAuthorAvatarView: View {
    let authorId: Int
    let authorName: String
    let avatarUrl: String
    let size: CGFloat
    var allowSyncDiskLookup: Bool = false

    @ObservedObject private var cacheSignal = StatsLocalAuthorAvatarCacheSignal.shared
    @State private var loadedAvatar: (key: String, image: UIImage?) = ("", nil)

    @MainActor private static var resolvedAvatarCache: [String: UIImage] = [:]
    @MainActor private static var missingAvatarTimestamps: [String: CFAbsoluteTime] = [:]
    private static let missingAvatarTTLSeconds: CFAbsoluteTime = 60.0

    @MainActor
    static func invalidateCache(clearResolvedImages: Bool = false) {
        missingAvatarTimestamps.removeAll(keepingCapacity: false)
        if clearResolvedImages {
            resolvedAvatarCache.removeAll(keepingCapacity: false)
        }
        StatsLocalAuthorAvatarCacheSignal.shared.bump()
    }

    @MainActor
    private static func isRecentlyMissing(_ key: String) -> Bool {
        guard let ts = missingAvatarTimestamps[key] else { return false }
        if CFAbsoluteTimeGetCurrent() - ts < missingAvatarTTLSeconds {
            return true
        }
        missingAvatarTimestamps.removeValue(forKey: key)
        return false
    }

    @MainActor
    private static func recordMissing(_ key: String) {
        let now = CFAbsoluteTimeGetCurrent()
        if missingAvatarTimestamps.count >= 256 {
            missingAvatarTimestamps = missingAvatarTimestamps.filter { now - $0.value < missingAvatarTTLSeconds }
            if missingAvatarTimestamps.count >= 256 {
                missingAvatarTimestamps.removeAll(keepingCapacity: true)
            }
        }
        missingAvatarTimestamps[key] = now
    }

    private static let palettes: [(Color, Color)] = [
        (Color(red: 0.25, green: 0.56, blue: 0.98), Color(red: 0.42, green: 0.36, blue: 0.96)),
        (Color(red: 0.16, green: 0.72, blue: 0.66), Color(red: 0.22, green: 0.54, blue: 0.88)),
        (Color(red: 0.96, green: 0.52, blue: 0.24), Color(red: 0.92, green: 0.32, blue: 0.46)),
        (Color(red: 0.68, green: 0.40, blue: 0.96), Color(red: 0.92, green: 0.44, blue: 0.72)),
        (Color(red: 0.24, green: 0.68, blue: 0.46), Color(red: 0.18, green: 0.56, blue: 0.72)),
    ]

    private var cacheKey: String {
        "\(avatarUrl)|\(Int(ceil(size * 3)))"
    }

    private nonisolated static func resolveFromDisk(avatarUrl: String, maxPixelDimension: CGFloat) -> UIImage? {
        guard !avatarUrl.isEmpty else { return nil }
        if let localPath = DemoAssetBundle.filePath(for: avatarUrl) {
            return NativeArtworkImageLoader.shared.cachedOrLocalImage(path: localPath, url: nil, maxPixelDimension: maxPixelDimension)
        }
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: nil, url: avatarUrl, maxPixelDimension: maxPixelDimension) {
            return cached
        }
        if let cachedFile = PixAPRuntime.shared.imagePipeline.cachedFileURLIfPresent(for: avatarUrl) {
            return NativeArtworkImageLoader.shared.cachedOrLocalImage(path: cachedFile.path, url: nil, maxPixelDimension: maxPixelDimension)
        }
        if let fallback = DemoGalleryCatalog.fallbackBundledURL(for: avatarUrl) {
            return NativeArtworkImageLoader.shared.cachedOrLocalImage(path: fallback.path, url: nil, maxPixelDimension: maxPixelDimension)
        }
        return nil
    }

    private var displayedImage: UIImage? {
        guard !avatarUrl.isEmpty else { return nil }
        let key = cacheKey
        if loadedAvatar.key == key {
            return loadedAvatar.image
        }
        if let hit = Self.resolvedAvatarCache[key] {
            return hit
        }
        if let ramHit = NativeArtworkImageLoader.shared.cachedImage(path: nil, url: avatarUrl, maxPixelDimension: size * 3) {
            return ramHit
        }
        if allowSyncDiskLookup, !Self.isRecentlyMissing(key) {
            let img = Self.resolveFromDisk(avatarUrl: avatarUrl, maxPixelDimension: size * 3)
            if let img {
                if Self.resolvedAvatarCache.count >= 128 { Self.resolvedAvatarCache.removeAll(keepingCapacity: true) }
                Self.resolvedAvatarCache[key] = img
                Self.missingAvatarTimestamps.removeValue(forKey: key)
            } else {
                Self.recordMissing(key)
            }
            return img
        }
        return nil
    }

    private var monogram: String {
        let trimmed = authorName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    var body: some View {
        let palette = Self.palettes[abs(authorId) % Self.palettes.count]
        Group {
            if let image = displayedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [palette.0, palette.1],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Text(monogram)
                        .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
        )
        .task(id: "\(cacheKey)|\(cacheSignal.revision)") {
            guard !avatarUrl.isEmpty else {
                loadedAvatar = ("", nil)
                return
            }
            let key = cacheKey
            if let hit = Self.resolvedAvatarCache[key] {
                loadedAvatar = (key, hit)
                return
            }
            if Self.isRecentlyMissing(key) {
                loadedAvatar = (key, nil)
                return
            }
            if loadedAvatar.key != key {
                loadedAvatar = (key, nil)
            }
            let url = avatarUrl
            let maxPx = size * 3
            let decodeTask = Task.detached(priority: .utility) {
                Self.resolveFromDisk(avatarUrl: url, maxPixelDimension: maxPx)
            }
            let decoded: UIImage? = await withTaskCancellationHandler {
                await decodeTask.value
            } onCancel: {
                decodeTask.cancel()
            }
            guard !Task.isCancelled else { return }
            if let decoded {
                if Self.resolvedAvatarCache.count >= 128 { Self.resolvedAvatarCache.removeAll(keepingCapacity: true) }
                Self.resolvedAvatarCache[key] = decoded
                Self.missingAvatarTimestamps.removeValue(forKey: key)
                loadedAvatar = (key, decoded)
            } else {
                Self.recordMissing(key)
                loadedAvatar = (key, nil)
            }
        }
    }
}
