import Foundation

// MARK: - DemoCatalog 3.0 Unified Novel & Artist Discovery Fixtures

extension DemoCatalog {
    public func newNovels() -> PixivNovelListResponse {
        PixivNovelListResponse(novels: (101...118).reversed().map { buildNovel(id: $0) }, nextUrl: nil)
    }

    public func myPixivNovels() -> PixivNovelListResponse {
        let items = (101...118).map { buildNovel(id: $0) }.filter { $0.user.id == 1 || $0.user.id == 3 }
        return PixivNovelListResponse(novels: items, nextUrl: nil)
    }
}
