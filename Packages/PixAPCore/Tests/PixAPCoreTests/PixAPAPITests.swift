import Foundation
import XCTest
@testable import PixAPCore

final class PixAPAPITests: XCTestCase {
    func testPixivModelsDecodingAndRules() throws {
        let json = """
        {
          "illust": {
            "id": 123456,
            "title": "Tall Sunset",
            "type": "illust",
            "image_urls": {"square_medium": "https://i.pximg.net/sq.jpg", "medium": "https://i.pximg.net/m.jpg", "large": "https://i.pximg.net/l.jpg"},
            "caption": "hello",
            "restrict": 0,
            "user": {"id": 99, "name": "Painter", "account": "painter", "profile_image_urls": {"medium": "https://i.pximg.net/av.jpg"}, "is_followed": true},
            "tags": [{"name": "R-18", "translated_name": "R-18"}],
            "tools": [],
            "create_date": "2026-12-01T10:00:00+09:00",
            "page_count": 1,
            "width": 500,
            "height": 2000,
            "sanity_level": 6,
            "x_restrict": 0,
            "meta_single_page": {"original_image_url": "https://i.pximg.net/orig.png"},
            "meta_pages": [],
            "total_view": 100,
            "total_bookmarks": 50,
            "is_bookmarked": false,
            "visible": true,
            "is_muted": false,
            "illust_ai_type": 2
          }
        }
        """
        let resp = try JSONDecoder().decode(PixivIllustDetailResponse.self, from: Data(json.utf8))
        let ill = resp.illust
        XCTAssertTrue(ill.isNsfw, "R-18 tag must mark isNsfw true even if x_restrict == 0")
        XCTAssertTrue(ill.isAI)
        XCTAssertEqual(ill.cardPreviewURL(feedPreviewQuality: 1), "https://i.pximg.net/sq.jpg", "Ultra-tall (>3:1) must use square_medium")
        XCTAssertEqual(ill.detailURL(pageIndex: 0, quality: 2), "https://i.pximg.net/orig.png")
        XCTAssertEqual(ill.shortCreateDate, "2026-12-01")

        // Verify fixed WatchlistMangaSeries `profile_image_urls` decoding + tolerant skip of malformed entries
        let watchJson = """
        {
          "series": [
            {"broken": true},
            {
              "id": 77,
              "title": "Series A",
              "url": "https://i.pximg.net/cover.jpg",
              "published_content_count": 5,
              "last_published_content_timestamp": "2026-11-01",
              "latest_content_id": 555,
              "user": {"id": 8, "name": "Author", "account": "auth", "profile_image_urls": {"medium": "https://i.pximg.net/u8.jpg"}}
            }
          ]
        }
        """
        let watchResp = try JSONDecoder().decode(PixivWatchlistMangaResponse.self, from: Data(watchJson.utf8))
        XCTAssertEqual(watchResp.series.count, 1)
        XCTAssertEqual(watchResp.series[0].user.profileImageUrls.medium, "https://i.pximg.net/u8.jpg")
    }

    func testDemoCatalogAndBundledAssets() async {
        // Verify all 36 demo PNGs are present in Bundle.module
        for i in 0..<36 {
            let url = DemoAssetBundle.urlForIndex(i)
            XCTAssertNotNil(url, "Missing bundled demo asset landscape-\(i).png")
            if let url {
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            }
        }
        XCTAssertNotNil(DemoAssetBundle.fileURL(for: "http://127.0.0.1:54321/demo/12.png"))

        let demo = DemoCatalog()
        let previews = await demo.userPreviews(onlyFollowing: false)
        XCTAssertEqual(previews.userPreviews.count, 8)
        let artist2 = previews.userPreviews.first { $0.user.id == 2 }
        XCTAssertTrue(artist2?.illusts.contains(where: { $0.id == 10 && $0.isNsfw }) == true, "Artist 2 work 10 must be harmless NSFW test card")

        await demo.setBookmark(illustId: 2, bookmarked: true)
        let isBookmarked = await demo.isBookmarked(2)
        XCTAssertTrue(isBookmarked)

        await demo.postComment(illustId: 1, text: "Great artwork!")
        let comments = await demo.comments(for: 1)
        XCTAssertEqual(comments.first?.comment, "Great artwork!")
        XCTAssertEqual(comments.count, 6)

        let spotlights = await demo.spotlightArticles()
        XCTAssertEqual(spotlights.spotlightArticles.count, 19)
    }

    func testPixivisionSauceNaoAndUpdaterParsers() {
        XCTAssertEqual(
            PixivisionClient.localizeArticleURL("https://www.pixivision.net/en/a/12176", language: .zhTW),
            "https://www.pixivision.net/zh-tw/a/12176"
        )

        let featureHtml = """
        <html><head><meta property="og:title" content="Test &amp; Feature" /><meta property="og:image" content="https://i.pximg.net/cov.jpg" /></head>
        <body>
        <div class="am__description">Hello<br />World</div>
        <a class="tls__list-item-tag">#風景</a>
        <div class="am__work">
          <h3 class="am__work__title"><a href="https://www.pixiv.net/artworks/98765">Work Title</a></h3>
          <p class="am__work__user-name"><a href="https://www.pixiv.net/users/4321">Artist X</a></p>
          <img class="am__work__illust" src="https://i.pximg.net/work.jpg" />
        </div>
        </body></html>
        """
        let parsed = PixivisionClient.parseHTML(featureHtml, nsfwMode: "mask")
        XCTAssertEqual(parsed.title, "Test & Feature")
        XCTAssertEqual(parsed.description, "Hello\nWorld")
        XCTAssertEqual(parsed.tags, ["風景"])
        XCTAssertEqual(parsed.works.count, 1)
        XCTAssertEqual(parsed.works[0].id, 98765)
        XCTAssertEqual(parsed.works[0].authorId, 4321)

        // SauceNAO HTML fallback
        let snHtml = """
        <div class="result"><div class="resultimage"><img src="https://img.example/1.jpg" /></div>
        <div class="resultsimilarityinfo">94.2%</div>
        <div class="resulttitle"><strong>Found Art</strong></div>
        <a href="https://www.pixiv.net/member_illust.php?mode=medium&illust_id=556677">pixiv</a>
        <a href="https://www.pixiv.net/member.php?id=8899">user</a></div>
        """
        let snMatches = SauceNaoClient.parseRawMatches(from: Data(snHtml.utf8))
        XCTAssertEqual(snMatches.count, 1)
        XCTAssertEqual(snMatches[0].illustId, 556677)
        XCTAssertEqual(snMatches[0].similarity, "94.2%")

        XCTAssertTrue(UpdateClient.compareSemver("v2.1.0", isNewerThan: "2.0.5"))
        XCTAssertFalse(UpdateClient.compareSemver("2.0.0", isNewerThan: "2.0.0"))
    }
}
