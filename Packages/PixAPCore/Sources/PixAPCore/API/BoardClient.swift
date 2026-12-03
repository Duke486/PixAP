import Foundation

// MARK: - Board Notices Client

public struct BoardNotice: Codable, Equatable, Sendable {
    public let title: String
    public let content: String
    public let startDate: String?
    public let endDate: String?

    public init(title: String, content: String, startDate: String? = nil, endDate: String? = nil) {
        self.title = title
        self.content = content
        self.startDate = startDate
        self.endDate = endDate
    }
}

public actor BoardClient {
    private static let boardURL = URL(string: "https://raw.githubusercontent.com/Notsfsssf/pixez-flutter/refs/heads/master/.github/board/ios.json")!
    private var cached: [BoardNotice]?
    private let settings: AppSettingsStore

    public init(settings: AppSettingsStore) {
        self.settings = settings
    }

    public func fetchNotices(forceRefresh: Bool = false) async -> (failed: Bool, items: [BoardNotice]) {
        if settings.isDemoMode {
            return (false, [BoardNotice(title: "演示公告", content: "本地演示画廊已就绪。", startDate: "2026-04-18", endDate: nil)])
        }
        if !forceRefresh, let cached {
            return (false, cached)
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: Self.boardURL)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return (true, [])
            }
            let items = try JSONDecoder().decode([BoardNotice].self, from: data)
            cached = items
            return (false, items)
        } catch {
            return (true, [])
        }
    }
}
