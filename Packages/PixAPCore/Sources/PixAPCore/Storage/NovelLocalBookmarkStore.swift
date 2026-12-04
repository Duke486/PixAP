import Foundation
import os

// 用户决策：小说阅读器支持本地多书签持久化。
public struct NovelLocalBookmark: Identifiable, Codable, Equatable, Sendable {
    public let id: Int
    public let novelId: Int
    public let blockId: Int
    public let relativeOffset: Double
    public let pageHint: Int
    public let chapterTitle: String
    public let excerpt: String
    public let createdAt: Int64

    public init(
        id: Int = 0,
        novelId: Int,
        blockId: Int,
        relativeOffset: Double = 0,
        pageHint: Int = 1,
        chapterTitle: String = "",
        excerpt: String = "",
        createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.novelId = novelId
        self.blockId = blockId
        self.relativeOffset = relativeOffset
        self.pageHint = pageHint
        self.chapterTitle = chapterTitle
        self.excerpt = excerpt
        self.createdAt = createdAt
    }
}

// 用户决策：小说阅读器支持本地多书签持久化。
public final class NovelLocalBookmarkStore: Sendable {
    public static let filename = "NovelLocalBookmarks.db"
    private let path: String
    private let connLock = OSAllocatedUnfairLock<SQLiteConnection?>(initialState: nil)

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock { conn in
            if let conn { return conn }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 1) { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS novel_local_bookmarks (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    novel_id INTEGER NOT NULL,
                    block_id INTEGER NOT NULL,
                    relative_offset REAL NOT NULL DEFAULT 0,
                    page_hint INTEGER NOT NULL DEFAULT 1,
                    chapter_title TEXT NOT NULL DEFAULT '',
                    excerpt TEXT NOT NULL DEFAULT '',
                    created_at INTEGER NOT NULL
                );
                """)
                try db.execute("""
                CREATE INDEX IF NOT EXISTS idx_novel_local_bookmarks_novel_created
                ON novel_local_bookmarks (novel_id, created_at DESC);
                """)
            }
            conn = c
            return c
        }
    }

    public func bookmarks(forNovelId novelId: Int) throws -> [NovelLocalBookmark] {
        let rows = try db().query(
            """
            SELECT id, novel_id, block_id, relative_offset, page_hint, chapter_title, excerpt, created_at
            FROM novel_local_bookmarks
            WHERE novel_id = ?
            ORDER BY created_at DESC, id DESC;
            """,
            params: [.int(novelId)]
        )
        return rows.map {
            NovelLocalBookmark(
                id: $0.int("id") ?? 0,
                novelId: $0.int("novel_id") ?? novelId,
                blockId: $0.int("block_id") ?? 0,
                relativeOffset: $0.double("relative_offset") ?? 0,
                pageHint: $0.int("page_hint") ?? 1,
                chapterTitle: $0.string("chapter_title") ?? "",
                excerpt: $0.string("excerpt") ?? "",
                createdAt: $0.int64("created_at") ?? 0
            )
        }
    }

    @discardableResult
    public func addBookmark(
        novelId: Int,
        blockId: Int,
        relativeOffset: Double = 0,
        pageHint: Int = 1,
        chapterTitle: String = "",
        excerpt: String = "",
        createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> NovelLocalBookmark {
        let rowId = try db().execute(
            """
            INSERT INTO novel_local_bookmarks
                (novel_id, block_id, relative_offset, page_hint, chapter_title, excerpt, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """,
            params: [
                .int(novelId),
                .int(blockId),
                .double(relativeOffset),
                .int(pageHint),
                .text(chapterTitle),
                .text(excerpt),
                .int(createdAt),
            ]
        )
        return NovelLocalBookmark(
            id: Int(rowId),
            novelId: novelId,
            blockId: blockId,
            relativeOffset: relativeOffset,
            pageHint: pageHint,
            chapterTitle: chapterTitle,
            excerpt: excerpt,
            createdAt: createdAt
        )
    }

    public func deleteBookmark(id: Int) throws {
        try db().execute("DELETE FROM novel_local_bookmarks WHERE id = ?;", params: [.int(id)])
    }

    public func deleteAll(forNovelId novelId: Int) throws {
        try db().execute("DELETE FROM novel_local_bookmarks WHERE novel_id = ?;", params: [.int(novelId)])
    }

    public func close() {
        let old = connLock.withLock { conn -> SQLiteConnection? in
            let existing = conn
            conn = nil
            return existing
        }
        old?.close()
    }
}
