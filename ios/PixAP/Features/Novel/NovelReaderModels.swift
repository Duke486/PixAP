import CoreText
import PixAPCore
import SwiftUI
import UIKit

func novelReaderL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

func novelReaderL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    String(format: novelReaderL10n(key, fallback: fallback), arguments: args)
}

/// Runs a CPU-heavy synchronous computation off-main while forwarding structured cancellation
/// immediately to the detached worker task so superseded pagination/parsing aborts at once.
nonisolated func runCancellableDetached<T: Sendable>(
    priority: TaskPriority = .userInitiated,
    _ operation: @escaping @Sendable () -> T
) async -> T {
    let detached = Task.detached(priority: priority) {
        operation()
    }
    return await withTaskCancellationHandler {
        await detached.value
    } onCancel: {
        detached.cancel()
    }
}

// MARK: - Novel Reader Render Blocks

enum NovelRenderBlock: Identifiable, Equatable, Sendable {
    case chapter(id: Int, title: String, pageIndex: Int)
    case pageBreak(id: Int, pageNumber: Int)
    case prose(id: Int, segments: [NovelParsedSegment], plainText: String)
    case pixivImage(id: Int, illustId: Int, pageIndex: Int, previewURL: String?)
    case uploadedImage(id: Int, imageId: String, url: String)

    var id: Int {
        switch self {
        case let .chapter(id, _, _),
             let .pageBreak(id, _),
             let .prose(id, _, _),
             let .pixivImage(id, _, _, _),
             let .uploadedImage(id, _, _):
            return id
        }
    }
}

struct NovelBilingualPair: Identifiable, Equatable, @unchecked Sendable {
    let id: Int
    let translated: String
    let original: String
    let isContinuation: Bool
    let translatedAttributed: NSAttributedString?
    let originalAttributed: NSAttributedString?
    let translatedHeight: CGFloat
    let originalHeight: CGFloat
}

// 用户决策：小说翻页模式必须按真实屏幕高度与字体排版精确分页（取消 Pixiv [newpage] 强制断页），段落按行精确跨页切分，单页铺满且无页内垂直滚动。
// 用户决策：翻页模式采用 CoreText 测量与绘制完全同源渲染，杜绝段落截断省略号与上下半行裁剪。
enum NovelPageSlice: Identifiable, Equatable, @unchecked Sendable {
    case chapter(
        id: String,
        sourceBlockID: Int,
        title: String,
        translatedTitle: String?,
        pageIndex: Int
    )
    case proseSlice(
        id: String,
        sourceBlockID: Int,
        text: String,
        originalText: String,
        translatedText: String?,
        isShowingTranslation: Bool,
        isContinuation: Bool,
        relativeOffset: Double,
        segments: [NovelParsedSegment],
        attributedSlice: NSAttributedString?,
        measuredHeight: CGFloat
    )
    case bilingualProseSlice(
        id: String,
        sourceBlockID: Int,
        pairs: [NovelBilingualPair],
        originalText: String,
        translatedText: String,
        relativeOffset: Double
    )
    case pixivImage(
        id: String,
        sourceBlockID: Int,
        illustId: Int,
        pageIndex: Int,
        previewURL: String?
    )
    case uploadedImage(
        id: String,
        sourceBlockID: Int,
        imageId: String,
        url: String
    )

    var id: String {
        switch self {
        case let .chapter(id, _, _, _, _),
             let .proseSlice(id, _, _, _, _, _, _, _, _, _, _),
             let .bilingualProseSlice(id, _, _, _, _, _),
             let .pixivImage(id, _, _, _, _),
             let .uploadedImage(id, _, _, _):
            return id
        }
    }

    var sourceBlockID: Int {
        switch self {
        case let .chapter(_, sourceBlockID, _, _, _),
             let .proseSlice(_, sourceBlockID, _, _, _, _, _, _, _, _, _),
             let .bilingualProseSlice(_, sourceBlockID, _, _, _, _),
             let .pixivImage(_, sourceBlockID, _, _, _),
             let .uploadedImage(_, sourceBlockID, _, _):
            return sourceBlockID
        }
    }

    var relativeOffset: Double {
        switch self {
        case let .proseSlice(_, _, _, _, _, _, _, relativeOffset, _, _, _),
             let .bilingualProseSlice(_, _, _, _, _, relativeOffset):
            return relativeOffset
        default:
            return 0.0
        }
    }
}

struct NovelRenderedPage: Identifiable, Equatable, @unchecked Sendable {
    let id: Int
    let pixivPageNumber: Int
    let maxPixivPageNumber: Int
    let slices: [NovelPageSlice]
    let estimatedUsedHeight: CGFloat
    let hasImage: Bool

    var firstSourceBlockID: Int? {
        slices.first?.sourceBlockID
    }

    var sourceBlockIDs: [Int] {
        var seen = Set<Int>()
        var result: [Int] = []
        result.reserveCapacity(slices.count)
        for slice in slices {
            if seen.insert(slice.sourceBlockID).inserted {
                result.append(slice.sourceBlockID)
            }
        }
        return result
    }
}

struct NovelScrollAppendedEpisode: Identifiable {
    let id: Int // novelId
    let idOffset: Int
    let prevTitle: String?
    var novel: PixivNovel
    let webData: PixivNovelWebResponse
    let episodeOrder: Int?
    let blocks: [NovelRenderBlock]
}

struct NovelScrollBlockLocation {
    let novelId: Int
    let localBlockID: Int
    let episode: NovelScrollAppendedEpisode?
}

struct NovelJumpOrigin: Equatable {
    let pageIndex: Int
    let blockID: Int
    let relativeOffset: Double
    let label: String
}
