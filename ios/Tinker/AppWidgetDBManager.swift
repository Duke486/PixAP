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
    static func fetch() -> [AppWidgetIllust] {
        GlanceIllustStore.fetchForWidget(
            appGroupIdentifier: StorageLocations.appGroupIdentifier,
            limit: 40
        ).map { rec in
            AppWidgetIllust(
                id: rec.id ?? 0,
                illustId: rec.illustId,
                userId: rec.userId,
                pictureUrl: rec.pictureUrl,
                largeUrl: rec.largeUrl,
                thumbnail: rec.thumbnail,
                title: rec.title,
                userName: rec.userName,
                time: Int(rec.time),
                type: rec.type
            )
        }
    }

    static func illustFolder() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: StorageLocations.appGroupIdentifier)?
            .appendingPathComponent("Illusts", isDirectory: true)
    }
}
