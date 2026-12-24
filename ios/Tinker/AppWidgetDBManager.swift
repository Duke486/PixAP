//
//  AppWidgetDBManager.swift
//  Tinker
//
//  Created by Perol Notsf on 2022/9/9.
//  Modified by Duke486 (PixAP), 2026: replaced FMDB with pure libsqlite3 PixAPCore.GlanceIllustStore.
//  Licensed under GNU GPL v3.0.
//

import Foundation
import PixAPCore

struct AppWidgetIllust {
    let id: Int
    let illustId: Int
    let userId: Int
    let pictureUrl: String
    let largeUrl: String?
    let thumbnail: Data?
    let title: String?
    let userName: String?
    let time: Int
    let type: String
}

/// Pure `libsqlite3` widget database reader powered by `PixAPCore.GlanceIllustStore`
/// (replaces `FMDB` with zero third-party dependencies).
enum AppWidgetDBManager {
    /// Reads lightweight metadata candidates, on-demand thumbnails, and the captured account-ownership
    /// commit token within ONE consistent SQLite read transaction so concurrent main-app refreshes or
    /// account switches during async image downloads cannot leak stale personalized entries to WidgetKit.
    static func withReadSession<Result>(
        _ body: ([AppWidgetIllust], (AppWidgetIllust) -> Data?, GlanceIllustStore.WidgetReadCommitToken) -> Result
    ) -> Result {
        GlanceIllustStore.withWidgetReadSessionValidatingCommit(
            appGroupIdentifier: StorageLocations.appGroupIdentifier,
            limit: 40
        ) { records, reader, commitToken in
            let illusts = records.map { rec in
                AppWidgetIllust(
                    id: rec.id ?? 0,
                    illustId: rec.illustId,
                    userId: rec.userId,
                    pictureUrl: rec.pictureUrl,
                    largeUrl: rec.largeUrl,
                    thumbnail: nil,
                    title: rec.title,
                    userName: rec.userName,
                    time: Int(rec.time),
                    type: rec.type
                )
            }
            return body(illusts, { illust in
                illust.thumbnail ?? reader.thumbnail(
                    rowId: illust.id > 0 ? illust.id : nil,
                    illustId: illust.illustId,
                    type: illust.type
                )
            }, commitToken)
        }
    }

    static func isTimelineCommitAuthorized(_ token: GlanceIllustStore.WidgetReadCommitToken) -> Bool {
        GlanceIllustStore.isWidgetTimelineCommitAuthorized(
            token,
            appGroupIdentifier: StorageLocations.appGroupIdentifier
        )
    }

    static func illustFolder() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: StorageLocations.appGroupIdentifier)?
            .appendingPathComponent("Illusts", isDirectory: true)
    }
}
