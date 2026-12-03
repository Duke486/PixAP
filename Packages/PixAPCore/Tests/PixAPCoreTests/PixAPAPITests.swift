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
        <article class="am__article-body-container">
        <header class="am__header"><span class="_category-label large spotlight">插画</span><h1 class="am__title">Test &amp; Feature</h1><time datetime="2026-11-30">2026.11.30</time></header>
        <div class="am__description">Hello<br />World</div>
        <a class="tls__list-item-tag">#風景</a>
        <div class="am__body"><div class="_feature-article-body">
        <div class="article-item _feature-article-body__pixiv_illust">
          <div class="am__work">
            <div class="am__work__info">
              <a href="https://www.pixiv.net/users/4321" class="am__work__user-icon-container">
                <img src="https://i.pximg.net/user-profile/img/2025/06/16/4321_170.jpg" class="am__work__uesr-icon">
              </a>
              <h3 class="am__work__title"><a href="https://www.pixiv.net/artworks/98765">Work Title</a></h3>
              <p class="am__work__user-name">by <a href="https://www.pixiv.net/users/4321">Artist X</a></p>
            </div>
            <div class="am__work__main">
              <a href="https://www.pixiv.net/artworks/98765">
                <img src="https://i.pximg.net/c/768x1200_80/img-master/img/98765_p0_master1200.jpg" class="am__work__illust">
              </a>
            </div>
          </div>
        </div>
        </div></div>
        </article>
        </body></html>
        """
        let parsed = PixivisionClient.parseHTML(featureHtml, url: "https://www.pixivision.net/zh/a/11863", nsfwMode: "mask")
        XCTAssertEqual(parsed.title, "Test & Feature")
        XCTAssertEqual(parsed.category, "插画")
        XCTAssertEqual(parsed.publishDate, "2026-11-30")
        XCTAssertEqual(parsed.description, "Hello\nWorld")
        XCTAssertEqual(parsed.tags, ["風景"])
        XCTAssertFalse(parsed.isInterview)
        XCTAssertEqual(parsed.works.count, 1)
        XCTAssertEqual(parsed.works[0].id, 98765)
        XCTAssertEqual(parsed.works[0].authorId, 4321)
        XCTAssertEqual(parsed.works[0].authorName, "Artist X")
        // CRITICAL BUGFIX #1: Artwork image MUST NEVER be the author's `/user-profile/` avatar!
        XCTAssertEqual(parsed.works[0].imageUrl, "https://i.pximg.net/c/768x1200_80/img-master/img/98765_p0_master1200.jpg")
        XCTAssertEqual(parsed.works[0].avatarUrl, "https://i.pximg.net/user-profile/img/2025/06/16/4321_170.jpg")

        // Real Pixivision Interview HTML (nested divs, zero-space attrs, Q&A, profile, YouTube, article_card)
        let interviewHtml = """
        <html><body><article class="am__article-body-container">
        <header class="am__header"><span class="_category-label large inspiration">专访</span><h1 class="am__title">Artist Interview</h1></header>
        <div class="am__body"><div class="_feature-article-body">
          <div class="article-item _feature-article-body__paragraph"><div class="fab__paragraph"><p>Intro lead paragraph.</p></div></div>
          <div class="article-item _feature-article-body__profile"><div class="making-profile"><div class="profile-wrapper"><img src="https://i.pximg.net/imgaz/p.png" alt="Mmiacchi_"><div class="profile-contents"><ul><li>Mmiacchi_</li><li class="_medium-editor-text"><p>Illustrator bio.</p></li><li><div><a href="https://www.pixiv.net/users/123018145">pixiv</a><a href="https://x.com/m">X</a></div></li></ul></div></div></div></div>
          <div class="article-item _feature-article-body__heading"><h3>Section One</h3></div>
          <div class="article-item _feature-article-body__question"><div class="fab__paragraph question"><p>── Tell us about yourself.</p></div></div>
          <div class="article-item _feature-article-body__answer"><div class="answer fab__paragraph"><img src="https://i.pximg.net/imgaz/p.png" class="half left"><div class="answer-text"><p>Hello everyone!</p><p>Second paragraph.</p></div></div></div>
          <div class="article-item _feature-article-body__image"><div class="fab__image-block__image"><img src="https://i.pximg.net/imgaz/draft.jpg"></div></div>
          <div class="article-item _feature-article-body__caption"><div class="fab__caption"><p>Color draft</p></div></div>
          <div class="article-item _feature-article-body__movie"><div class="youtube"><iframe src="https://www.youtube.com/embed/YGj21miWVGs"frameborder="0" allowfullscreen></iframe></div></div>
          <div class="article-item _feature-article-body__article_card"><article class="_article-card inspiration"><div class="arc__thumbnail-container"><a href="https://www.pixivision.net/zh/a/12013"data-gtm-action="ClickImage"><div class="_thumbnail" style="background-image: url(https://i.pximg.net/imgaz/t.jpg)"></div></a><span class="arc__thumbnail-label _category-label inspiration">专访</span></div><h2 class="arc__title"><a href="https://www.pixivision.net/zh/a/12013">Past Interview</a></h2></article></div>
        </div></div></article></body></html>
        """
        let interview = PixivisionClient.parseHTML(interviewHtml, url: "https://www.pixivision.net/zh/a/12176", nsfwMode: "mask")
        XCTAssertTrue(interview.isInterview)
        XCTAssertEqual(interview.category, "专访")
        XCTAssertEqual(interview.description, "Intro lead paragraph.")
        XCTAssertEqual(interview.interviewBlocks.map(\.type), ["profile", "heading", "question", "answer", "image", "movie", "article_card"])
        XCTAssertEqual(interview.interviewBlocks[0].speakerName, "Mmiacchi_")
        XCTAssertEqual(interview.interviewBlocks[0].userId, 123018145)
        XCTAssertEqual(interview.interviewBlocks[2].text, "Tell us about yourself.")
        XCTAssertEqual(interview.interviewBlocks[3].speakerName, "Mmiacchi_")
        XCTAssertEqual(interview.interviewBlocks[3].avatarUrl, "https://i.pximg.net/imgaz/p.png")
        XCTAssertEqual(interview.interviewBlocks[4].caption, "Color draft")
        XCTAssertEqual(interview.interviewBlocks[5].videoUrl, "https://www.youtube.com/watch?v=YGj21miWVGs")
        XCTAssertEqual(interview.interviewBlocks[6].articleId, 12013)
        XCTAssertEqual(interview.interviewBlocks[6].subcategoryLabel, "专访")

        // Real Pixivision Column & News HTML (credit, unclosed <p> callout, quote with source, CTA button with SVG)
        let columnNewsHtml = """
        <html><body><article class="am__article-body-container">
        <header class="am__header"><span class="_category-label large inspiration">专栏</span><h1 class="am__title">Column &amp; News</h1></header>
        <div class="am__body"><div class="_feature-article-body">
          <div class="article-item _feature-article-body__credit"><p class="fab__credit">文／咖喱泽薰</p></div>
          <div class="article-item _feature-article-body__link"><div class="comment-content"><p class="comment-title">来信<p><div class="fab__paragraph"><div>老师您好。</div><div>咨询内容。</div></div></div></div>
          <div class="article-item _feature-article-body__quote"><blockquote class="fab__paragraph fab__quote"><img src="https://s.pximg.net/q.svg" class="fab__quote__mark"><div class="fab__quote__body"><p>Quote body text.</p></div><div class="fab__quote__source"><p>摘自pixiv百科全书</p></div></blockquote></div>
          <div class="article-item _feature-article-body__button"><a href="https://dic.pixiv.net/news/abc" class="fab__button"><svg><path d="M0 0"/></svg>查看百科新闻</a></div>
        </div></div></article></body></html>
        """
        let colNews = PixivisionClient.parseHTML(columnNewsHtml, url: "https://www.pixivision.net/zh/a/12231", nsfwMode: "mask")
        XCTAssertTrue(colNews.isInterview)
        XCTAssertEqual(colNews.category, "专栏")
        XCTAssertEqual(colNews.interviewBlocks.map(\.type), ["credit", "callout", "quote", "button"])
        XCTAssertEqual(colNews.interviewBlocks[0].text, "文／咖喱泽薰")
        XCTAssertTrue(colNews.interviewBlocks[1].text?.contains("老师您好。") == true)
        XCTAssertEqual(colNews.interviewBlocks[2].text, "Quote body text.")
        XCTAssertEqual(colNews.interviewBlocks[2].caption, "摘自pixiv百科全书")
        XCTAssertEqual(colNews.interviewBlocks[3].title, "查看百科新闻")
        XCTAssertEqual(colNews.interviewBlocks[3].links?.first?.url, "https://dic.pixiv.net/news/abc")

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

    func testNovelWebExtractorMarkupParserAndDemoCatalog() async throws {
        // 1) Balanced JSON extraction from Pixiv /webview/v2/novel HTML
        let sampleHTML = """
        <!doctype html><html><head><script>
        window.__INITIAL__ = {
          novel: {
            "id": "8888",
            "title": "Harbor Diary",
            "seriesId": 201,
            "seriesTitle": "Seasons",
            "userId": "42",
            "coverUrl": "https://i.pximg.net/cover.jpg",
            "tags": ["風景", "日常"],
            "caption": "Hello {braces} inside string",
            "cdate": "2026-04-18",
            "rating": {"like": 10, "bookmark": 20, "view": 300},
            "text": "[chapter:Prologue]\\n[[rb:星空 > ほしぞら]]\\n[pixivimage:12345-2]\\n[uploadedimage:img1]\\n[newpage]\\n[chapter:Ch2]\\n[[jumpuri:Pixiv > https://www.pixiv.net]] [jump:1]",
            "images": {"img1": {"novelImageId": "img1", "urls": {"1200x1200": "https://i.pximg.net/up1.jpg"}}},
            "illusts": {"12345-2": {"illust": {"images": {"medium": "https://i.pximg.net/p2.jpg"}}}},
            "seriesNavigation": {"prevNovel": {"id": 8887, "viewable": true, "contentOrder": "1", "title": "Prev"}}
          }
        };
        </script></head></html>
        """
        let extracted = try XCTUnwrap(NovelMarkupParser.extractNovelWebJSON(fromHTML: sampleHTML))
        let webResp = try JSONDecoder().decode(PixivNovelWebResponse.self, from: Data(extracted.utf8))
        XCTAssertEqual(webResp.id, "8888")
        XCTAssertEqual(webResp.seriesId, 201)
        XCTAssertEqual(webResp.seriesNavigation?.prevNovel?.id, 8887)

        let segments = NovelMarkupParser.parseSegments(from: webResp)
        XCTAssertTrue(segments.contains(.chapter(title: "Prologue")))
        XCTAssertTrue(segments.contains(.ruby(base: "星空", reading: "ほしぞら")))
        XCTAssertTrue(segments.contains(.pixivImage(illustId: 12345, pageIndex: 1, previewURL: "https://i.pximg.net/p2.jpg")))
        XCTAssertTrue(segments.contains(.uploadedImage(imageId: "img1", url: "https://i.pximg.net/up1.jpg")))
        XCTAssertTrue(segments.contains(.newPage))
        XCTAssertTrue(segments.contains(.link(title: "Pixiv", url: "https://www.pixiv.net")))
        XCTAssertTrue(segments.contains(.pageJump(pageNumber: 1)))

        let pages = NovelMarkupParser.splitPages(from: segments)
        XCTAssertEqual(pages.count, 2)

        let chapters = NovelMarkupParser.extractChapters(from: segments)
        XCTAssertEqual(chapters.count, 2)
        XCTAssertEqual(chapters[0].title, "Prologue")
        XCTAssertEqual(chapters[0].pageIndex, 0)
        XCTAssertEqual(chapters[1].title, "Ch2")
        XCTAssertEqual(chapters[1].pageIndex, 1)

        // 2) Tolerant decoding when Pixiv sends empty arrays for `images`/`illusts` & `{}` for `series`
        let phpArrayJSON = """
        {"id": 99, "title": "EmptyMaps", "userId": 1, "coverUrl": "", "tags": [], "caption": "", "cdate": "", "rating": {"like": 0, "bookmark": 0, "view": 0}, "text": "Plain text", "images": [], "illusts": []}
        """
        let phpResp = try JSONDecoder().decode(PixivNovelWebResponse.self, from: Data(phpArrayJSON.utf8))
        XCTAssertEqual(phpResp.id, "99")
        XCTAssertTrue(phpResp.images.isEmpty)
        XCTAssertTrue(phpResp.illusts.isEmpty)

        // 3) Demo catalog novel flows
        let demo = DemoCatalog()
        let recom = await demo.recommendedNovels()
        XCTAssertEqual(recom.novels.count, 18)
        let demoWeb = await demo.novelWebData(id: 101)
        let demoSegs = NovelMarkupParser.parseSegments(from: demoWeb)
        XCTAssertEqual(NovelMarkupParser.splitPages(from: demoSegs).count, 3)
        XCTAssertEqual(NovelMarkupParser.extractChapters(from: demoSegs).count, 3)
        let series = await demo.novelSeries(seriesId: 201)
        XCTAssertFalse(series.novels.isEmpty)
    }

    func testLivePixivisionAllCategoriesIfEnabled() async throws {
        guard ProcessInfo.processInfo.environment["PIXAP_LIVE_PIXIVISION_TEST"] == "1" else {
            return
        }
        let samples: [(label: String, url: String, expectEditorial: Bool)] = [
            ("插画", "https://www.pixivision.net/zh/a/11863", false),
            ("漫画", "https://www.pixivision.net/zh/a/11634", true),
            ("小说", "https://www.pixivision.net/zh/a/539", true),
            ("画法教程", "https://www.pixivision.net/zh/a/9567", false),
            ("创作过程", "https://www.pixivision.net/zh/a/9502", false),
            ("素材", "https://www.pixivision.net/zh/a/9599", false),
            ("专访1", "https://www.pixivision.net/zh/a/12176", true),
            ("专访2", "https://www.pixivision.net/zh/a/12013", true),
            ("专栏", "https://www.pixivision.net/zh/a/12231", true),
            ("趣闻", "https://www.pixivision.net/zh/a/12259", true),
            ("合集", "https://www.pixivision.net/zh/a/12288", false),
        ]
        let defaults = UserDefaults(suiteName: "test.live.pixivision.\(UUID().uuidString)")!
        defaults.set(false, forKey: "flutter.demo_mode_enabled")
        let settings = AppSettingsStore(defaults: defaults)
        settings.languageNum = 1
        let demo = DemoCatalog()

        for item in samples {
            let detail = await PixivisionClient.fetchArticle(urlString: item.url, settings: settings, demo: demo)
            print("LIVE [\(item.label)] cat=\(detail.category ?? "nil") editorial=\(detail.isInterview) works=\(detail.works.count) blocks=\(detail.interviewBlocks.count) coll=\(detail.collectionArticles.count) tags=\(detail.tags.count) descLen=\(detail.description.count)")
            XCTAssertFalse(detail.loadFailed, "Failed to load \(item.label): \(item.url)")
            XCTAssertNotNil(detail.title, "Missing title for \(item.label)")
            XCTAssertEqual(detail.isInterview, item.expectEditorial, "Unexpected layout mode for \(item.label)")
            // Verify ZERO artworks ever got a user-profile avatar URL!
            for w in detail.works {
                XCTAssertFalse(w.imageUrl?.contains("/user-profile/") == true, "BUG: avatar used as artwork in \(item.label) work #\(w.id)")
                XCTAssertNotNil(w.imageUrl, "Missing imageUrl in \(item.label) work #\(w.id)")
            }
            for b in detail.interviewBlocks where b.type == "pixiv_illust" {
                XCTAssertFalse(b.imageUrl?.contains("/user-profile/") == true, "BUG: avatar used as editorial illust in \(item.label)")
                XCTAssertNotNil(b.imageUrl, "Missing imageUrl in editorial illust in \(item.label)")
            }
            if item.expectEditorial {
                XCTAssertFalse(detail.interviewBlocks.isEmpty, "Expected blocks for \(item.label)")
            } else if item.label == "合集" {
                XCTAssertFalse(detail.collectionArticles.isEmpty, "Expected collection cards for \(item.label)")
            } else {
                XCTAssertFalse(detail.works.isEmpty, "Expected works for \(item.label)")
            }
        }
    }
}
