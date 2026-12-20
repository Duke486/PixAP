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
        XCTAssertEqual(artist2?.illusts.count, 3)
        XCTAssertTrue(artist2?.illusts[1].isNsfw == true, "Artist 2 second preview slot must be harmless NSFW test card")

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

    func testPixivisionSauceNaoAndUpdaterParsers() throws {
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
        XCTAssertTrue(UpdateClient.compareSemver("V2.3.0-rc1", isNewerThan: "2.2.1"))
        XCTAssertFalse(UpdateClient.compareSemver("2.0.0", isNewerThan: "2.0.0"))
        XCTAssertFalse(UpdateClient.compareSemver("2.2.0", isNewerThan: "2.2.1"))

        let releaseJSON = """
        {
          "tag_name": "v2.3.0",
          "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.3.0",
          "published_at": "2026-12-04T10:30:00Z",
          "body": "## What's New\\n- **Update Card** in More\\n- Simple `Markdown` support"
        }
        """
        let parsedRelease = try UpdateClient.parseReleasePayload(Data(releaseJSON.utf8), currentVersion: "2.2.1")
        XCTAssertEqual(parsedRelease.tagName, "v2.3.0")
        XCTAssertEqual(parsedRelease.version, "2.3.0")
        XCTAssertEqual(parsedRelease.htmlURL, "https://github.com/Duke486/PixAP/releases/tag/v2.3.0")
        XCTAssertTrue(parsedRelease.hasUpdate)
        XCTAssertNotNil(parsedRelease.publishedAt)
        XCTAssertTrue(parsedRelease.releaseNotes.contains("**Update Card**"))

        let simulated = UpdateClient.simulatedRelease(currentVersion: "2.2.1", language: .zhCN)
        XCTAssertEqual(simulated.version, "2.3.0")
        XCTAssertEqual(simulated.tagName, "v2.3.0")
        XCTAssertTrue(simulated.hasUpdate)
        XCTAssertNotNil(simulated.publishedAt)
        XCTAssertFalse(simulated.releaseNotes.isEmpty)
    }

    func testSauceNaoJSONHTMLFilteringSortingAndRateLimitErrors() throws {
        // 1) Endpoint URL must include db=999, hide=0, numres=16, output_type=2, and optional api_key
        let anonURL = SauceNaoClient.sauceNaoEndpointURL(outputType: 2, apiKey: nil)
        let anonItems = URLComponents(url: anonURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(anonItems.first(where: { $0.name == "db" })?.value, "999")
        XCTAssertEqual(anonItems.first(where: { $0.name == "output_type" })?.value, "2")
        XCTAssertEqual(anonItems.first(where: { $0.name == "numres" })?.value, "16")
        XCTAssertEqual(anonItems.first(where: { $0.name == "hide" })?.value, "0")
        XCTAssertNil(anonItems.first(where: { $0.name == "api_key" }))

        let keyURL = SauceNaoClient.sauceNaoEndpointURL(outputType: 2, apiKey: "  my_secret_key  ")
        let keyItems = URLComponents(url: keyURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(keyItems.first(where: { $0.name == "api_key" })?.value, "my_secret_key")

        // 2) JSON results: sorted by numeric similarity descending, deduplicated keeping best score,
        //    low-similarity (< 50%) junk dropped when >= 50% matches exist
        let jsonPayload = """
        {
          "header": {"status": 0, "short_remaining": 3, "long_remaining": 95},
          "results": [
            {
              "header": {"similarity": "42.50", "thumbnail": "https://img1.saucenao.com/low.jpg", "index_name": "Index #5: Pixiv Images - 1001_p0.jpg"},
              "data": {"pixiv_id": 1001, "title": "Low Match", "member_name": "LowArtist", "member_id": 10}
            },
            {
              "header": {"similarity": "72.40", "thumbnail": "https://img1.saucenao.com/mid.jpg", "index_name": "Index #5: Pixiv Images - 2002_p0.jpg"},
              "data": {"pixiv_id": 2002, "title": "Mid Match", "member_name": "MidArtist", "member_id": 20}
            },
            {
              "header": {"similarity": "96.86", "thumbnail": "https://img1.saucenao.com/top.jpg", "index_name": "Index #5: Pixiv Images - 3003_p0.jpg"},
              "data": {"pixiv_id": 3003, "title": "Exact Original", "member_name": "TopArtist", "member_id": 30}
            },
            {
              "header": {"similarity": "61.00", "thumbnail": "https://img1.saucenao.com/dup.jpg", "index_name": "Index #5: Pixiv Images - 3003_p0.jpg"},
              "data": {"pixiv_id": 3003, "title": "Duplicate Lower Score", "member_name": "TopArtist", "member_id": 30}
            },
            {
              "header": {"similarity": "88.20", "thumbnail": "https://img1.saucenao.com/tw.jpg", "index_name": "Index #41: Twitter"},
              "data": {"ext_urls": ["https://twitter.com/artist/status/123456789"], "twitter_user_handle": "artist", "source": "Twitter Post"}
            }
          ]
        }
        """
        let rawMatches = SauceNaoClient.parseRawMatches(from: Data(jsonPayload.utf8))
        XCTAssertEqual(rawMatches.map(\.illustId), [3003, 2002], "Must sort descending by similarity, dedupe, and drop < 50% junk")
        XCTAssertEqual(rawMatches[0].similarity, "96.9%")
        XCTAssertEqual(rawMatches[1].similarity, "72.4%")

        // Unified parser must also keep high-similarity non-Pixiv matches in sorted order
        let unified = SauceNaoClient.parseSauceNaoUnifiedItems(from: Data(jsonPayload.utf8))
        XCTAssertEqual(unified.count, 3)
        XCTAssertEqual(unified[0].pixivIllustId, 3003)
        XCTAssertNil(unified[1].pixivIllustId)
        XCTAssertEqual(unified[1].externalURL, "https://twitter.com/artist/status/123456789")
        XCTAssertEqual(unified[1].similarity, "88.2%")
        XCTAssertEqual(unified[2].pixivIllustId, 2002)

        // 3) Fallback threshold: when zero matches >= 50%, keep ONLY the single best match >= 35%; drop < 35%
        let borderlineJSON = """
        {
          "header": {"status": 0},
          "results": [
            {"header": {"similarity": "38.6"}, "data": {"pixiv_id": 4004, "title": "Borderline A"}},
            {"header": {"similarity": "44.2"}, "data": {"pixiv_id": 5005, "title": "Borderline Best"}},
            {"header": {"similarity": "22.1"}, "data": {"pixiv_id": 6006, "title": "Noise"}}
          ]
        }
        """
        let borderlineMatches = SauceNaoClient.parseRawMatches(from: Data(borderlineJSON.utf8))
        XCTAssertEqual(borderlineMatches.map(\.illustId), [5005])

        let allNoiseJSON = """
        {
          "header": {"status": 0},
          "results": [
            {"header": {"similarity": "28.9"}, "data": {"pixiv_id": 7007, "title": "Total Noise"}}
          ]
        }
        """
        XCTAssertTrue(SauceNaoClient.parseRawMatches(from: Data(allNoiseJSON.utf8)).isEmpty)

        // 4) HTML parsing MUST strip `<div id="result-hidden">` junk, skip `class="result hidden"`,
        //    and NEVER scrape unrelated sidebar/footer Pixiv links!
        let htmlWithHiddenJunk = """
        <html><body>
          <div class="sidebar"><a href="https://www.pixiv.net/artworks/999999">Unrelated Sidebar Link</a></div>
          <div class="result">
            <div class="resultimage"><img src="https://img1.saucenao.com/visible_mid.jpg" /></div>
            <div class="resultsimilarityinfo">68.5%</div>
            <div class="resulttitle"><strong>Visible Mid</strong></div>
            <a href="https://www.pixiv.net/artworks/111111">pixiv</a>
          </div>
          <div class="result">
            <div class="resultimage"><img src="https://img1.saucenao.com/visible_top.jpg" /></div>
            <div class="resultsimilarityinfo">93.1%</div>
            <div class="resulttitle"><strong>Visible Top</strong></div>
            <a href="https://www.pixiv.net/artworks/222222">pixiv</a>
          </div>
          <div class="result hidden">
            <div class="resultsimilarityinfo">85.0%</div>
            <a href="https://www.pixiv.net/artworks/333333">Hidden Class Junk</a>
          </div>
          <div id="result-hidden-notification">Low similarity results hidden</div>
          <div id="result-hidden">
            <div class="result">
              <div class="resultsimilarityinfo">31.4%</div>
              <a href="https://www.pixiv.net/artworks/444444">Hidden Junk 1</a>
            </div>
            <div class="result">
              <div class="resultsimilarityinfo">77.0%</div>
              <a href="https://www.pixiv.net/artworks/555555">Hidden Junk 2</a>
            </div>
          </div>
        </body></html>
        """
        let htmlMatches = SauceNaoClient.parseRawMatches(from: Data(htmlWithHiddenJunk.utf8))
        XCTAssertEqual(htmlMatches.map(\.illustId), [222222, 111111], "Must exclude hidden section, hidden class, and unrelated sidebar links")
        XCTAssertEqual(htmlMatches[0].similarity, "93.1%")

        let onlyHiddenHTML = """
        <html><body>
          <div class="sidebar"><a href="https://www.pixiv.net/artworks/888888">Sidebar</a></div>
          <div id="result-hidden">
            <div class="result"><div class="resultsimilarityinfo">24.0%</div><a href="https://www.pixiv.net/artworks/777777">Junk</a></div>
          </div>
        </body></html>
        """
        XCTAssertTrue(SauceNaoClient.parseRawMatches(from: Data(onlyHiddenHTML.utf8)).isEmpty)

        // 5) Rate-limit and invalid-key error extraction
        let rateLimit429 = SauceNaoClient.extractSauceNaoError(from: Data(), statusCode: 429, hasApiKey: false)
        if case .rateLimited(let msg) = rateLimit429 {
            XCTAssertTrue(msg.contains("API Key") && msg.contains("Ascii2D"))
        } else {
            XCTFail("Expected .rateLimited for HTTP 429, got \(String(describing: rateLimit429))")
        }

        let jsonQuota = Data(#"{"header":{"status":-2,"message":"Daily Search Limit Exceeded"}}"#.utf8)
        let quotaErr = SauceNaoClient.extractSauceNaoError(from: jsonQuota, statusCode: 200, hasApiKey: false)
        if case .rateLimited(let msg) = quotaErr {
            XCTAssertTrue(msg.contains("配额") || msg.contains("Ascii2D"))
        } else {
            XCTFail("Expected .rateLimited for status -2, got \(String(describing: quotaErr))")
        }

        let jsonBadKey = Data(#"{"header":{"status":-1,"message":"Invalid API Key"}}"#.utf8)
        let keyErr = SauceNaoClient.extractSauceNaoError(from: jsonBadKey, statusCode: 200, hasApiKey: true)
        if case .invalidApiKey(let msg) = keyErr {
            XCTAssertTrue(msg.contains("API Key"))
        } else {
            XCTFail("Expected .invalidApiKey for invalid key, got \(String(describing: keyErr))")
        }

        let htmlRateLimit = Data("<html><body>Search Rate Too High. Daily Search Limit Exceeded.</body></html>".utf8)
        if case .rateLimited = SauceNaoClient.extractSauceNaoError(from: htmlRateLimit, statusCode: 200, hasApiKey: false) {
            // expected
        } else {
            XCTFail("Expected .rateLimited for HTML rate-limit notice")
        }
    }

    func testAscii2DAndTraceMoeParsersAndDemoFixtures() async throws {
        // 1) Ascii2D HTML parser: skips query info box, parses Pixiv & Twitter cards, resolves relative thumbnails
        let ascii2dHTML = """
        <div class="row item-box">
          <div class="image-box"><img src="/thumbnail/query.jpg" /></div>
          <div class="info-box"><small>1200x1600 JPEG</small></div>
        </div>
        <div class="row item-box">
          <div class="image-box"><img loading="lazy" src="/thumbnail/2026/12/01/abc.jpg" /></div>
          <div class="detail-box">
            <h6>
              <small class="text-muted">pixiv</small>
              <a href="https://www.pixiv.net/artworks/12345678">Starlight Harbor</a>
              <a href="https://www.pixiv.net/users/87654">HarborPainter</a>
            </h6>
          </div>
        </div>
        <div class="row item-box">
          <div class="image-box"><img src="https://ascii2d.net/thumbnail/tw.jpg" /></div>
          <div class="detail-box">
            <h6>
              <small class="text-muted">twitter</small>
              <a href="https://x.com/illustrator/status/99887766">Evening Sketch</a>
              <a href="https://x.com/illustrator">@illustrator</a>
            </h6>
          </div>
        </div>
        """
        let asciiItems = SauceNaoClient.parseAscii2DHTML(ascii2dHTML)
        XCTAssertEqual(asciiItems.count, 2)
        XCTAssertEqual(asciiItems[0].engine, .ascii2d)
        XCTAssertEqual(asciiItems[0].pixivIllustId, 12345678)
        XCTAssertEqual(asciiItems[0].title, "Starlight Harbor")
        XCTAssertEqual(asciiItems[0].thumbnailURL, "https://ascii2d.net/thumbnail/2026/12/01/abc.jpg")
        XCTAssertTrue(asciiItems[0].subtitle?.contains("HarborPainter") == true)

        XCTAssertNil(asciiItems[1].pixivIllustId)
        XCTAssertEqual(asciiItems[1].externalURL, "https://x.com/illustrator/status/99887766")
        XCTAssertEqual(asciiItems[1].title, "Evening Sketch")

        // 2) Trace.moe JSON parser: parses AniList title, episode, formatted timestamps, similarity %,
        //    sorts descending, deduplicates close timestamps, and throws on API error
        let traceJSON = """
        {
          "frameCount": 12345,
          "error": "",
          "result": [
            {
              "anilist": {
                "id": 21519,
                "title": {"native": "君の名は。", "romaji": "Kimi no Na wa.", "english": "Your Name."}
              },
              "filename": "movie.mp4",
              "episode": 1,
              "from": 3725.2,
              "to": 3728.8,
              "similarity": 0.8742,
              "image": "https://media.trace.moe/image/21519/frame1.jpg"
            },
            {
              "anilist": {
                "id": 154587,
                "title": {"native": "葬送のフリーレン", "romaji": "Sousou no Frieren", "english": "Frieren"}
              },
              "filename": "frieren_12.mp4",
              "episode": 12,
              "from": 252.4,
              "to": 255.1,
              "similarity": 0.9635,
              "image": "https://media.trace.moe/image/154587/frame2.jpg"
            },
            {
              "anilist": {"id": 99999, "title": {"romaji": "Low Noise"}},
              "episode": 3,
              "from": 10.0,
              "to": 12.0,
              "similarity": 0.41,
              "image": "https://media.trace.moe/image/99999/low.jpg"
            }
          ]
        }
        """
        let traceItems = try SauceNaoClient.parseTraceMoeJSON(Data(traceJSON.utf8))
        XCTAssertEqual(traceItems.count, 2, "Must sort descending and drop < 50% noise when strong matches exist")
        XCTAssertEqual(traceItems[0].engine, .traceMoe)
        XCTAssertEqual(traceItems[0].title, "葬送のフリーレン")
        XCTAssertEqual(traceItems[0].similarity, "96.4%")
        XCTAssertEqual(traceItems[0].subtitle, "第 12 集 · 04:12 - 04:15")
        XCTAssertEqual(traceItems[0].externalURL, "https://anilist.co/anime/154587")

        XCTAssertEqual(traceItems[1].title, "君の名は。")
        XCTAssertEqual(traceItems[1].subtitle, "第 1 集 · 1:02:05 - 1:02:09")

        let traceErrJSON = Data(#"{"error":"Concurrency limit exceeded","result":[]}"#.utf8)
        XCTAssertThrowsError(try SauceNaoClient.parseTraceMoeJSON(traceErrJSON))

        // 3) DemoMode must return offline mock results for all 3 engines
        let demoDefaults = UserDefaults(suiteName: "test.demo.reverse.\(UUID().uuidString)")!
        let settings = AppSettingsStore(defaults: demoDefaults, appGroupDefaults: demoDefaults, isDemoMode: true)
        let hoster = HosterStore(settings: settings)
        let network = PixivNetworkEngine(settings: settings, hoster: hoster)
        let locs = StorageLocations(
            documentsDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("demo_rev_\(UUID().uuidString)"),
            demoMode: true,
            appGroupDirectory: FileManager.default.temporaryDirectory,
            cachesDirectory: FileManager.default.temporaryDirectory
        )
        let auth = AuthSessionManager(accountStore: AccountStore(locations: locs), settings: settings, network: network)
        let api = PixivAPIClient(network: network, auth: auth, settings: settings, demo: DemoCatalog())

        for engine in ReverseSearchEngine.allCases {
            let demoItems = try await SauceNaoClient.searchReverseImage(
                jpegData: Data([0xFF, 0xD8, 0xFF]),
                engine: engine,
                apiClient: api,
                isDemoMode: true
            )
            XCTAssertFalse(demoItems.isEmpty, "DemoMode must return fixtures for \(engine.displayName)")
            XCTAssertTrue(demoItems.allSatisfy { $0.engine == engine })
        }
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

    func testPixivLinkParserAllFormatsAndEdgeCases() {
        // 1) Artwork URLs (standard, locale prefixes, query/trailing slash, touch/short, legacy PHP, custom scheme)
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/artworks/123456"), .artwork(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/en/artworks/123456/"), .artwork(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/ja/artworks/123456?utm_source=share#1"), .artwork(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/zh/artworks/654321"), .artwork(id: 654321))
        XCTAssertEqual(PixivLinkParser.parse("https://touch.pixiv.net/artworks/777888"), .artwork(id: 777888))
        XCTAssertEqual(PixivLinkParser.parse("https://pixiv.net/i/999000"), .artwork(id: 999000))
        XCTAssertEqual(PixivLinkParser.parse("pixiv.net/artworks/112233"), .artwork(id: 112233))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/member_illust.php?mode=medium&illust_id=556677"), .artwork(id: 556677))
        XCTAssertEqual(PixivLinkParser.parse("pixiv://illusts/445566"), .artwork(id: 445566))

        // 2) Share-sheet text with title, author, hashtags, and surrounding punctuation
        XCTAssertEqual(
            PixivLinkParser.parse("星降る夜 | 絵師名 #pixiv https://www.pixiv.net/artworks/123456789"),
            .artwork(id: 123456789)
        )
        XCTAssertEqual(
            PixivLinkParser.parse("推荐作品（https://www.pixiv.net/en/artworks/88776655）超好看！"),
            .artwork(id: 88776655)
        )

        // 3) User profile URLs (standard, locales, tab suffixes, legacy PHP, custom scheme)
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/users/123456"), .user(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/en/users/123456/illustrations"), .user(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/users/123456/manga"), .user(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/users/123456/novels"), .user(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/users/123456/bookmarks/artworks"), .user(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/member.php?id=98765"), .user(id: 98765))
        XCTAssertEqual(PixivLinkParser.parse("pixiv://users/54321"), .user(id: 54321))

        // 4) Novel & Novel Series URLs
        XCTAssertEqual(
            PixivLinkParser.parse("https://www.pixiv.net/novel/show.php?id=223344"),
            .novel(id: 223344, rawURL: "https://www.pixiv.net/novel/show.php?id=223344")
        )
        XCTAssertEqual(
            PixivLinkParser.parse("pixiv://novels/334455"),
            .novel(id: 334455, rawURL: "pixiv://novels/334455")
        )
        XCTAssertEqual(
            PixivLinkParser.parse("https://www.pixiv.net/novel/series/667788"),
            .novelSeries(id: 667788, rawURL: "https://www.pixiv.net/novel/series/667788")
        )

        // 5) Illust / Manga Series URLs (must not be hijacked by `/users/` rule)
        XCTAssertEqual(
            PixivLinkParser.parse("https://www.pixiv.net/user/123456/series/789012"),
            .illustSeries(userId: 123456, seriesId: 789012)
        )
        XCTAssertEqual(
            PixivLinkParser.parse("https://www.pixiv.net/en/user/123456/series/789012?p=2"),
            .illustSeries(userId: 123456, seriesId: 789012)
        )

        // 6) Pixivision Spotlight URLs (any locale)
        XCTAssertEqual(
            PixivLinkParser.parse("https://www.pixivision.net/zh/a/12345"),
            .spotlight(articleId: 12345, rawURL: "https://www.pixivision.net/zh/a/12345")
        )
        XCTAssertEqual(
            PixivLinkParser.parse("https://www.pixivision.net/zh-tw/a/9876"),
            .spotlight(articleId: 9876, rawURL: "https://www.pixivision.net/zh-tw/a/9876")
        )
        XCTAssertEqual(
            PixivLinkParser.parse("精选特辑 https://www.pixivision.net/en/a/11863"),
            .spotlight(articleId: 11863, rawURL: "https://www.pixivision.net/en/a/11863")
        )

        // 7) Tag URLs (raw Unicode, percent-encoded, `/artworks` suffix, encoded slash `%2F`)
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/tags/風景"), .tag(name: "風景"))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/tags/%E9%A2%A8%E6%99%AF/artworks"), .tag(name: "風景"))
        XCTAssertEqual(PixivLinkParser.parse("https://www.pixiv.net/en/tags/Fate%2FGrandOrder/illustrations"), .tag(name: "Fate/GrandOrder"))

        // 8) Plain search keywords, bare numeric IDs, non-Pixiv URLs, and OAuth callbacks MUST return nil
        XCTAssertNil(PixivLinkParser.parse("風景"))
        XCTAssertNil(PixivLinkParser.parse("12345678"))
        XCTAssertNil(PixivLinkParser.parse("pixiv"))
        XCTAssertNil(PixivLinkParser.parse("https://example.com/artworks/123456"))
        XCTAssertNil(PixivLinkParser.parse("pixiv://account/login?code=oauth_code_123"))
        XCTAssertNil(PixivLinkParser.parse("https://www.pixiv.net/artworks/0"))
        XCTAssertNil(PixivLinkParser.parse(""))
    }

    func testLivePixivisionAllCategoriesIfEnabled() async throws {
        guard ProcessInfo.processInfo.environment["PIXAP_LIVE_PIXIVISION_TEST"] == "1" else {
            return
        }
        let samples: [(label: String, url: String, expectEditorial: Bool)] = [
            ("插画", "https://www.pixivision.net/zh/a/11863", false),
            ("插画含注册推广", "https://www.pixivision.net/zh/a/12197", false),
            ("插画含末尾相关卡", "https://www.pixivision.net/zh/a/12342", false),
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
            ("合集含双推广", "https://www.pixivision.net/zh/a/12253", false),
        ]
        let defaults = UserDefaults(suiteName: "test.live.pixivision.\(UUID().uuidString)")!
        defaults.set(false, forKey: AppSettingsStore.demoEnabledKey)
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
            } else if item.label.hasPrefix("合集") {
                XCTAssertFalse(detail.collectionArticles.isEmpty, "Expected collection cards for \(item.label)")
            } else {
                XCTAssertFalse(detail.works.isEmpty, "Expected works for \(item.label)")
            }
        }
    }

    func testPixivisionPromoFooterFilteringAndTwoColumnLayout() {
        let signupHref = "https://accounts.pixiv.net/signup?prompt=select_account&amp;source=pixivision&amp;return_to=https%3A%2F%2Fwww.pixiv.net%2F%3Futm_campaign=article_parts__signup%26utm_medium={article_id}%26utm_source=pixivision"
        let workSnippet = """
        <div class="article-item _feature-article-body__pixiv_illust">
          <div class="am__work">
            <div class="am__work__info">
              <a href="https://www.pixiv.net/users/4321" class="am__work__user-icon-container"><img src="https://i.pximg.net/user-profile/img/4321_170.jpg" class="am__work__uesr-icon"></a>
              <h3 class="am__work__title"><a href="https://www.pixiv.net/artworks/98765">Fox Ears</a></h3>
              <p class="am__work__user-name">by <a href="https://www.pixiv.net/users/4321">Artist X</a></p>
            </div>
            <div class="am__work__main">
              <a href="https://www.pixiv.net/artworks/98765"><img src="https://i.pximg.net/c/768x1200_80/img-master/img/98765_p0_master1200.jpg" class="am__work__illust"></a>
            </div>
          </div>
        </div>
        """

        // 1) Pure illustration spotlight with trailing Pixiv signup promo in all 5 locales (+ unseen rewording) MUST stay 2-column gallery (`isInterview == false`)
        let signupCases: [(lang: String, heading: String, body: String, button: String)] = [
            ("zh", "快来注册pixiv，欣赏更多精彩作品吧！", "pixiv上已有一亿多件的魅力无穷的作品。<br />注册免费。", "立刻注册pixiv"),
            ("zh-tw", "快註冊pixiv帳號，來欣賞更多精彩插畫吧！", "pixiv上已經發布了超過一億件的魅力插畫作品。<br />註冊帳號完全免費。", "馬上註冊pixiv帳號"),
            ("en", "Sign up for pixiv today!", "pixiv is an online community with over 100 million user-submitted illustrations. Registering with pixiv is free.", "Sign up for a pixiv account here"),
            ("ja", "pixivに登録してもっとイラストを見よう！", "魅力的なイラストが1億作品以上も投稿されているpixiv。<br />登録は無料です。", "登録はこちら"),
            ("ko", "pixiv 계정을 만들고 더 많은 일러스트를 감상하세요!", "1억 개 이상의 매력적인 작품이 있는 pixiv에 가입하면...<br />가입은 무료입니다.", "계정 만들기"),
            ("future", "Unseen Future Signup Headline!", "Future reworded signup blurb text.", "Join Now"),
        ]
        for c in signupCases {
            let html = """
            <html><body><article class="am__article-body-container">
            <header class="am__header"><span class="_category-label large spotlight">插画</span><h1 class="am__title">Fox Ears</h1></header>
            <div class="am__body"><div class="_feature-article-body">
              <div class="article-item _feature-article-body__paragraph"><div class="fab__paragraph"><p>Lead intro.</p></div></div>
              \(workSnippet)
              <div class="article-item _feature-article-body__heading"><h3>\(c.heading)</h3></div>
              <div class="article-item _feature-article-body__image"><div class="fab__paragraph"><a href="\(signupHref)" target="_blank"><div class="fab__image-block__image center"><img src="https://i.pximg.net/imgaz/upload/20250131/798978602.png" alt=""></div></a></div></div>
              <div class="article-item _feature-article-body__paragraph"><div class="fab__paragraph"><p>\(c.body)</p></div></div>
              <div class="article-item _feature-article-body__button"><a href="\(signupHref)" class="fab__button"><svg><path d="M0 0"/></svg><span>\(c.button)</span></a></div>
            </div></div></article></body></html>
            """
            let detail = PixivisionClient.parseHTML(html, url: "https://www.pixivision.net/zh/a/12197", nsfwMode: "mask")
            XCTAssertFalse(detail.isInterview, "Locale '\(c.lang)' signup promo must NOT force single-column editorial mode")
            XCTAssertEqual(detail.works.count, 1, "Locale '\(c.lang)' must preserve works")
            XCTAssertTrue(detail.interviewBlocks.isEmpty, "Locale '\(c.lang)' must have zero editorial blocks")
        }

        // 2) Collection roundup with BOTH "前往 pixiv" + "快来注册 pixiv" footers (e.g. /zh/a/12253) MUST stay 2-column collection grid (`isInterview == false`)
        let collectionWithBothPromos = """
        <html><body><article class="am__article-body-container">
        <header class="am__header"><span class="_category-label large spotlight">插画</span><h1 class="am__title">冬日插画特辑合集</h1></header>
        <div class="am__body"><div class="_feature-article-body">
          <div class="article-item _feature-article-body__paragraph"><div class="fab__paragraph"><p>冬日特辑导语。</p></div></div>
          <div class="article-item _feature-article-body__heading"><h3>冬日时尚与配饰</h3></div>
          <div class="article-item _feature-article-body__article_card">
            <article class="_article-card spotlight">
              <div class="arc__thumbnail-container"><a href="https://www.pixivision.net/zh/a/11331"><div class="_thumbnail" style="background-image: url(https://i.pximg.net/imgaz/t.jpg)"></div></a></div>
              <h2 class="arc__title"><a href="https://www.pixivision.net/zh/a/11331">为辉煌时刻锦上添花 - 振袖插画特辑 -</a></h2>
            </article>
          </div>
          <div class="article-item _feature-article-body__paragraph"><div class="fab__paragraph"><p>除了这些，<a href="https://www.pixiv.net/">pixiv</a>上还有更多有趣的标签与惊喜等待你去发掘！想看更多作品的话，别忘了亲自上pixiv挖宝哦！</p></div></div>
          <div class="article-item _feature-article-body__button"><a href="https://www.pixiv.net/" class="fab__button"><svg><path d="M0 0"/></svg><span>前往pixiv</span></a></div>
          <div class="article-item _feature-article-body__heading"><h3>快来注册 pixiv，欣赏更多精彩作品吧！</h3></div>
          <div class="article-item _feature-article-body__image"><div class="fab__paragraph"><a href="\(signupHref)"><div class="fab__image-block__image center"><img src="https://i.pximg.net/imgaz/upload/20250131/798978602.png" alt=""></div></a></div></div>
          <div class="article-item _feature-article-body__paragraph"><div class="fab__paragraph"><p>pixiv上已有一亿多件的魅力无穷的作品。<br />注册免费。</p></div></div>
          <div class="article-item _feature-article-body__button"><a href="\(signupHref)" class="fab__button"><span>立刻注册 pixiv</span></a></div>
        </div></div></article></body></html>
        """
        let roundup = PixivisionClient.parseHTML(collectionWithBothPromos, url: "https://www.pixivision.net/zh/a/12253", nsfwMode: "mask")
        XCTAssertFalse(roundup.isInterview, "Collection roundup with Pixiv promo footers must stay 2-column collection grid")
        XCTAssertEqual(roundup.collectionArticles.count, 1)
        XCTAssertEqual(roundup.collectionArticles[0].id, 11331)
        XCTAssertEqual(roundup.collectionArticles[0].sectionHeading, "冬日时尚与配饰")

        // 3) Pure illustration spotlight with trailing related article_card (e.g. /zh/a/12342) MUST stay 2-column gallery with trailing related card
        let illustWithTrailingCard = """
        <html><body><article class="am__article-body-container">
        <header class="am__header"><span class="_category-label large spotlight">插画</span><h1 class="am__title">Fanart Feature</h1></header>
        <div class="am__body"><div class="_feature-article-body">
          <div class="article-item _feature-article-body__paragraph"><div class="fab__paragraph"><p>Intro text.</p></div></div>
          \(workSnippet)
          <div class="article-item _feature-article-body__article_card">
            <article class="_article-card spotlight">
              <div class="arc__thumbnail-container"><a href="https://www.pixivision.net/zh/a/11800"><div class="_thumbnail" style="background-image: url(https://i.pximg.net/imgaz/rel.jpg)"></div></a></div>
              <h2 class="arc__title"><a href="https://www.pixivision.net/zh/a/11800">Related Fanart Feature</a></h2>
            </article>
          </div>
        </div></div></article></body></html>
        """
        let withTrailing = PixivisionClient.parseHTML(illustWithTrailingCard, url: "https://www.pixivision.net/zh/a/12342", nsfwMode: "mask")
        XCTAssertFalse(withTrailing.isInterview, "Pure illustration spotlight with trailing related card must stay 2-column gallery")
        XCTAssertEqual(withTrailing.works.count, 1)
        XCTAssertEqual(withTrailing.collectionArticles.count, 1)
        XCTAssertEqual(withTrailing.collectionArticles[0].id, 11800)

        // 4) Captioned manga spotlight with trailing cards MUST stay editorial so synopsis caption is never dropped
        let captionedMangaHtml = """
        <html><body><article class="am__article-body-container">
        <header class="am__header"><span class="_category-label large spotlight">漫画</span><h1 class="am__title">Translated Manga</h1></header>
        <div class="am__body"><div class="_feature-article-body">
          <div class="article-item _feature-article-body__paragraph"><div class="fab__paragraph"><p>Intro.</p></div></div>
          <div class="article-item _feature-article-body__pixiv_illust">
            <div class="am__work">
              <h3 class="am__work__title"><a href="https://www.pixiv.net/artworks/98765">Manga Title</a></h3>
              <p class="am__work__user-name">by <a href="https://www.pixiv.net/users/4321">Author</a></p>
              <div class="am__work__main"><a href="https://www.pixiv.net/artworks/98765"><img src="https://i.pximg.net/img-master/img/98765_p0.jpg" class="am__work__illust"></a></div>
              <div class="illust__description">Detailed manga synopsis.<p></p></div>
            </div>
          </div>
          <div class="article-item _feature-article-body__article_card">
            <article class="_article-card spotlight"><h2 class="arc__title"><a href="https://www.pixivision.net/zh/a/11563">Prev Manga</a></h2></article>
          </div>
        </div></div></article></body></html>
        """
        let captionedManga = PixivisionClient.parseHTML(captionedMangaHtml, url: "https://www.pixivision.net/zh/a/11634", nsfwMode: "mask")
        XCTAssertTrue(captionedManga.isInterview, "Captioned manga spotlight must keep editorial mode so synopsis renders")
        XCTAssertEqual(captionedManga.interviewBlocks.first?.caption, "Detailed manga synopsis.")

        // 5) Collection / roundup title recognition across all 5 locales without false positives
        let collectionTitles = [
            "尽情享受寒冷的季节♡ -冬日风情插画特辑【大合集】 -",
            "抢先感受节日的欢乐氛围♡ -「圣诞主题」插画特辑【大合辑】 -",
            "盡情享受寒冷的季節♡ - 冬日風情插畫特輯【大合輯】 -",
            "迎冬之时不容错过的特辑♡ -2026年11月pixivision热门特辑 -",
            "邊準備迎接冬天邊享受精彩特輯♡ -2026年11月pixivision熱門特輯 -",
            "Winter Illustration Feature Roundup - Winter Wonderland",
            "[Featured Articles] Christmas Illustration Feature Roundup - Merry & Bright",
            "pixivision's Most Popular Articles of November 2026 - Winter is Here ♡",
            "寒い季節を楽しみたい♡「冬を感じる」テーマのイラスト特集【まとめ】",
            "冬支度と一緒に楽しむ♡ 2026年11月・pixivision人気記事",
            "추운 계절도 즐겁게♡ ‘겨울을 느낄 수 있는’ 일러스트 특집【모음】",
            "겨울맞이와 함께 즐겨요♡ 2026년 11월 pixivision 인기 기사",
        ]
        for t in collectionTitles {
            XCTAssertTrue(PixivisionClient.isCollectionSpotlightTitle(t), "Expected collection match for: \(t)")
        }
        let nonCollectionTitles = [
            "为辉煌时刻锦上添花 - 振袖插画特辑 -",
            "精选汉化版漫画作品特辑 [11] - 温暖日常短篇 -",
            "まとめ髪を描いたイラスト特集",
            "Spring Fashion Collection - Character Outfit Illustrations",
            "【pixiv百科全书浏览排行榜】2026年11月",
        ]
        for t in nonCollectionTitles {
            XCTAssertFalse(PixivisionClient.isCollectionSpotlightTitle(t), "Unexpected collection match for: \(t)")
        }
    }

    func testSearchAITypeAPIParameterMapping() {
        // Pixiv App API semantics: 1 = include AI works, 0 = hide/exclude AI works.
        // PixAP 3-state searchAIType: 0 = all (含AI), 1 = human only (只看手绘), 2 = AI only (只看AI).
        XCTAssertEqual(PixivAPIClient.apiSearchAITypeValue(for: 0), 1)
        XCTAssertEqual(PixivAPIClient.apiSearchAITypeValue(for: 1), 0)
        XCTAssertEqual(PixivAPIClient.apiSearchAITypeValue(for: 2), 1)

        // Standard /v1/search/illust query parameters
        let allParams = PixivAPIClient.searchIllustQueryParameters(for: SearchIllustQuery(word: "風景", searchAIType: 0))
        let humanParams = PixivAPIClient.searchIllustQueryParameters(for: SearchIllustQuery(word: "風景", searchAIType: 1))
        let aiOnlyParams = PixivAPIClient.searchIllustQueryParameters(for: SearchIllustQuery(word: "風景", searchAIType: 2))
        XCTAssertEqual(allParams["search_ai_type"], "1")
        XCTAssertEqual(humanParams["search_ai_type"], "0")
        XCTAssertEqual(aiOnlyParams["search_ai_type"], "1")

        // Popular preview & estimated popularity query parameters
        let previewHuman = PixivAPIClient.searchIllustQueryParameters(
            for: SearchIllustQuery(word: "風景", searchAIType: 1, popularPreview: true)
        )
        let previewAI = PixivAPIClient.searchIllustQueryParameters(
            for: SearchIllustQuery(word: "風景", searchAIType: 2, popularPreview: true)
        )
        XCTAssertEqual(previewHuman["search_ai_type"], "0")
        XCTAssertEqual(previewAI["search_ai_type"], "1")

        let estimatedAI = PixivAPIClient.searchIllustQueryParameters(
            for: SearchIllustQuery(word: "風景", sort: "estimated", searchAIType: 2),
            sortOverride: "date_desc"
        )
        XCTAssertEqual(estimatedAI["search_ai_type"], "1")
        XCTAssertEqual(estimatedAI["sort"], "date_desc")

        // Novel /v1/search/novel query parameters
        XCTAssertEqual(PixivAPIClient.searchNovelQueryParameters(word: "星空", searchAIType: 0)["search_ai_type"], "1")
        XCTAssertEqual(PixivAPIClient.searchNovelQueryParameters(word: "星空", searchAIType: 1)["search_ai_type"], "0")
        XCTAssertEqual(PixivAPIClient.searchNovelQueryParameters(word: "星空", searchAIType: 2)["search_ai_type"], "1")
    }

    func testMultiSignalAIDetectionAndFalsePositiveGuards() {
        let img = PixivImageUrls(squareMedium: "sq", medium: "m", large: "l")
        let user = PixivUser(id: 1, name: "Creator")

        // 1) Official Pixiv metadata (`illust_ai_type == 2` / `novel_ai_type == 2`)
        let officialAIIllust = PixivIllust(id: 1, title: "A", imageUrls: img, user: user, illustAIType: 2)
        let humanIllust = PixivIllust(id: 2, title: "B", imageUrls: img, user: user, illustAIType: 1)
        let unsetIllust = PixivIllust(id: 3, title: "C", imageUrls: img, user: user, illustAIType: 0)
        XCTAssertTrue(officialAIIllust.isAI)
        XCTAssertFalse(humanIllust.isAI)
        XCTAssertFalse(unsetIllust.isAI)

        let officialAINovel = PixivNovel(id: 10, title: "NA", imageUrls: img, user: user, novelAIType: 2)
        let humanNovel = PixivNovel(id: 11, title: "NB", imageUrls: img, user: user, novelAIType: 1)
        XCTAssertTrue(officialAINovel.isAI)
        XCTAssertFalse(humanNovel.isAI)

        // 2) AI generator tools metadata on illusts (even when `illust_ai_type == 1`)
        let aiTools = [
            "NovelAI", "Stable Diffusion", "Stable Diffusion WebUI", "Midjourney v6",
            "NijiJourney", "DALL-E 3", "ComfyUI", "PixAI", "SeaArt", "Flux", "Flux.1 dev",
        ]
        for tool in aiTools {
            let ill = PixivIllust(id: 20, title: "Tool", imageUrls: img, user: user, tools: [tool], illustAIType: 1)
            XCTAssertTrue(ill.isAI, "Tool '\(tool)' must be detected as AI")
        }

        let humanTools = [
            "CLIP STUDIO PAINT", "PaintTool SAI", "SAI", "ibisPaint", "Photoshop", "Procreate", "相机",
        ]
        for tool in humanTools {
            let ill = PixivIllust(id: 21, title: "HumanTool", imageUrls: img, user: user, tools: [tool], illustAIType: 1)
            XCTAssertFalse(ill.isAI, "Human tool '\(tool)' must NOT trigger false positive")
        }

        // 3) AI tags & translated tags (exact, prefixes, suffixes, fullwidth ASCII, leading `#`)
        let aiTags = [
            "AI", "AI生成", "AIイラスト", "AIイラスト生成", "AI絵", "AIアート", "AI作品", "AIグラビア",
            "AI術師", "AI絵画", "AI绘画", "AI绘图", "AI小説", "AI小说",
            "AI_generated", "ai-generated", "AI Art", "AI Illustration",
            "NovelAI", "StableDiffusion", "Stable Diffusion", "Midjourney", "NijiJourney",
            "DALL-E", "DALL·E", "ComfyUI", "PixAI", "SeaArt", "Civitai", "LoRA", "ControlNet",
            "img2img", "txt2img", "生成AI", "画像生成AI", "文章生成AI",
            "ＡＩ生成", "#AIイラスト", "AIイラスト1000users入り", "美少女AI生成",
        ]
        for tag in aiTags {
            let ill = PixivIllust(
                id: 30,
                title: "Tag",
                imageUrls: img,
                user: user,
                tags: [PixivTag(name: tag)],
                illustAIType: 1
            )
            XCTAssertTrue(ill.isAI, "AI tag '\(tag)' must be detected as AI")
        }

        // Translated tag detection
        let translatedAIIllust = PixivIllust(
            id: 31,
            title: "Translated",
            imageUrls: img,
            user: user,
            tags: [PixivTag(name: "オリジナル", translatedName: "AI-generated")],
            illustAIType: 1
        )
        XCTAssertTrue(translatedAIIllust.isAI)

        // Tag-based AI novel detection
        let tagAINovel = PixivNovel(
            id: 32,
            title: "NovelTagAI",
            imageUrls: img,
            tags: [PixivTag(name: "AI小説", translatedName: "AI小说")],
            user: user,
            novelAIType: 1
        )
        XCTAssertTrue(tagAINovel.isAI)

        // 4) Strict false-positive guards (substrings containing "ai", character names, and anti-AI tags)
        let nonAITags = [
            "maid", "rain", "hair", "paint", "painting", "sailor", "taiwan", "kaiba",
            "airi", "aizawa", "raiden", "kawaii", "isekai", "shikai", "hentai",
            "sekai", "mirai", "fukai", "itai", "アイ", "愛", "星野アイ", "キズナアイ", "Kizuna AI",
            "AI学習禁止", "生成AI禁止", "AI不使用", "NoAI", "no_ai", "anti-ai", "手描き",
        ]
        for tag in nonAITags {
            let ill = PixivIllust(
                id: 40,
                title: "Safe",
                imageUrls: img,
                user: user,
                tags: [PixivTag(name: tag, translatedName: tag)],
                illustAIType: 1
            )
            XCTAssertFalse(ill.isAI, "Non-AI tag '\(tag)' must NOT trigger false positive")
        }

        let safeNovel = PixivNovel(
            id: 41,
            title: "SafeNovel",
            imageUrls: img,
            tags: [PixivTag(name: "isekai"), PixivTag(name: "maid"), PixivTag(name: "アイ")],
            user: user,
            novelAIType: 1
        )
        XCTAssertFalse(safeNovel.isAI)
    }

    func testDemoCatalogThreeStateAISearchFilter() async {
        let demo = DemoCatalog()

        // Illusts: 0 = all (AI + human), 1 = human only, 2 = AI only
        let allIllusts = await demo.searchIllusts(word: "", sort: "date_desc", ugoiraFilter: 0, searchAIType: 0).illusts
        let humanIllusts = await demo.searchIllusts(word: "", sort: "date_desc", ugoiraFilter: 0, searchAIType: 1).illusts
        let aiIllusts = await demo.searchIllusts(word: "", sort: "date_desc", ugoiraFilter: 0, searchAIType: 2).illusts

        XCTAssertFalse(allIllusts.isEmpty)
        XCTAssertFalse(humanIllusts.isEmpty)
        XCTAssertFalse(aiIllusts.isEmpty)
        XCTAssertTrue(allIllusts.contains(where: \.isAI))
        XCTAssertTrue(allIllusts.contains(where: { !$0.isAI }))
        XCTAssertTrue(humanIllusts.allSatisfy { !$0.isAI })
        XCTAssertTrue(aiIllusts.allSatisfy(\.isAI))
        // Verify AI-only includes official metadata (illustAIType == 2) as well as tag-only / tool-only AI works
        XCTAssertTrue(aiIllusts.contains(where: { $0.illustAIType == 2 }))
        XCTAssertTrue(aiIllusts.contains(where: { $0.illustAIType != 2 && $0.isAI }))
        XCTAssertEqual(humanIllusts.count + aiIllusts.count, allIllusts.count)

        // Novels: 0 = all, 1 = human only, 2 = AI only
        let allNovels = await demo.searchNovels(word: "", sort: "date_desc", searchAIType: 0).novels
        let humanNovels = await demo.searchNovels(word: "", sort: "date_desc", searchAIType: 1).novels
        let aiNovels = await demo.searchNovels(word: "", sort: "date_desc", searchAIType: 2).novels

        XCTAssertFalse(allNovels.isEmpty)
        XCTAssertFalse(humanNovels.isEmpty)
        XCTAssertFalse(aiNovels.isEmpty)
        XCTAssertTrue(humanNovels.allSatisfy { !$0.isAI })
        XCTAssertTrue(aiNovels.allSatisfy(\.isAI))
        XCTAssertTrue(aiNovels.contains(where: { $0.novelAIType == 2 }))
        XCTAssertTrue(aiNovels.contains(where: { $0.novelAIType != 2 && $0.isAI }))
        XCTAssertEqual(humanNovels.count + aiNovels.count, allNovels.count)
    }

    func testTinkerWidgetAndPximgAndParenthesesLinkParsing() {
        // 1) Widget (`pixap://`) & search-input custom-scheme deep links (`pixez://`, `pixiv://`)
        XCTAssertEqual(PixivLinkParser.parse("pixap://pixiv.net/artworks/123456"), .artwork(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse(url: URL(string: "pixap://pixiv.net/artworks/123456")!), .artwork(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("pixap://www.pixiv.net/users/42"), .user(id: 42))
        XCTAssertEqual(PixivLinkParser.parse("pixez://pixiv.net/artworks/123456"), .artwork(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse(url: URL(string: "pixez://pixiv.net/artworks/123456")!), .artwork(id: 123456))
        XCTAssertEqual(PixivLinkParser.parse("pixez://www.pixiv.net/users/42"), .user(id: 42))
        XCTAssertEqual(PixivLinkParser.parse("pixiv://illusts/123456"), .artwork(id: 123456))
        XCTAssertEqual(
            PixivLinkParser.parse("pixez://pixivision.net/zh/a/9876"),
            .spotlight(articleId: 9876, rawURL: "https://pixivision.net/zh/a/9876")
        )
        XCTAssertNil(PixivLinkParser.parse("pixap://evil.example.com/artworks/123456"))
        XCTAssertNil(PixivLinkParser.parse("pixez://evil.example.com/artworks/123456"))

        // 2) `i.pximg.net` direct image CDN links
        XCTAssertEqual(
            PixivLinkParser.parse("https://i.pximg.net/img-original/img/2026/01/01/00/00/00/115000000_p0.png"),
            .artwork(id: 115000000)
        )
        XCTAssertEqual(
            PixivLinkParser.parse("https://i.pximg.net/img-original/img/2026/01/01/00/00/00/115000001_p12.jpg"),
            .artwork(id: 115000001)
        )
        XCTAssertEqual(
            PixivLinkParser.parse("i.pximg.net/img-master/img/2026/01/01/00/00/00/115000002_p0_master1200.jpg"),
            .artwork(id: 115000002)
        )
        XCTAssertEqual(
            PixivLinkParser.parse("pixez://i.pximg.net/img-original/img/2026/01/01/00/00/00/115000003_p0.png"),
            .artwork(id: 115000003)
        )
        XCTAssertEqual(
            PixivLinkParser.parse("https://i.pximg.net/img-zip-ugoira/img/2026/01/01/00/00/00/115000004_ugoira600x600.zip"),
            .artwork(id: 115000004)
        )
        XCTAssertEqual(
            PixivLinkParser.parse("https://i.pximg.net/img-original/img/2026/01/01/00/00/00/115000005_ugoira0.jpg"),
            .artwork(id: 115000005)
        )

        // 3) Balanced parentheses inside tag URLs must not be truncated while outer unmatched `)` is trimmed
        XCTAssertEqual(
            PixivLinkParser.parse("https://www.pixiv.net/tags/Fate(Series)/artworks"),
            .tag(name: "Fate(Series)")
        )
        XCTAssertEqual(
            PixivLinkParser.parse("https://www.pixiv.net/tags/Saber(Fate)"),
            .tag(name: "Saber(Fate)")
        )
        XCTAssertEqual(
            PixivLinkParser.parse("(check https://www.pixiv.net/tags/Saber(Fate))"),
            .tag(name: "Saber(Fate)")
        )
        XCTAssertEqual(
            PixivLinkParser.parse("(https://www.pixiv.net/artworks/123456)"),
            .artwork(id: 123456)
        )

        // 4) OAuth callback must remain exempt and return nil
        XCTAssertNil(PixivLinkParser.parse("pixiv://account/login?code=abc"))
        XCTAssertNil(PixivLinkParser.parse(url: URL(string: "pixiv://account/login?code=abc")!))
        XCTAssertNil(PixivLinkParser.parse("pixez://account/login?code=abc"))
    }

    func testWatchlistMangaResponseToleratesNullAndPrimitivesWithoutHanging() throws {
        let mixedJSON = """
        {
          "series": [
            null,
            "bad",
            123,
            [],
            true,
            [null, {"nested": [1, "x"]}],
            {"broken": true},
            {
              "id": 99,
              "title": "Valid Manga Series",
              "url": "https://i.pximg.net/cover99.jpg",
              "published_content_count": 12,
              "last_published_content_timestamp": "2026-12-01",
              "latest_content_id": 9901,
              "user": {
                "id": 42,
                "name": "Mangaka",
                "account": "mangaka",
                "profile_image_urls": {"medium": "https://i.pximg.net/u42.jpg"}
              }
            },
            null
          ],
          "next_url": "https://app-api.pixiv.net/v1/watchlist/manga?offset=30"
        }
        """
        let resp = try JSONDecoder().decode(PixivWatchlistMangaResponse.self, from: Data(mixedJSON.utf8))
        XCTAssertEqual(resp.series.count, 1)
        XCTAssertEqual(resp.series[0].id, 99)
        XCTAssertEqual(resp.series[0].title, "Valid Manga Series")
        XCTAssertEqual(resp.series[0].user.id, 42)
        XCTAssertEqual(resp.series[0].user.profileImageUrls.medium, "https://i.pximg.net/u42.jpg")
        XCTAssertEqual(resp.nextUrl, "https://app-api.pixiv.net/v1/watchlist/manga?offset=30")

        // Array consisting exclusively of nulls and primitives must also terminate cleanly with empty result
        let junkOnlyJSON = #"{"series": [null, "bad", 123, false, [], {}]}"#
        let emptyResp = try JSONDecoder().decode(PixivWatchlistMangaResponse.self, from: Data(junkOnlyJSON.utf8))
        XCTAssertTrue(emptyResp.series.isEmpty)
    }

    func testNovelTextFallbackFiltersEmptySeriesNavObjects() throws {
        // 1) `/v1/novel/text` empty `{}` series_prev / series_next must decode to nil (never id == 0)
        let emptyNavJSON = """
        {
          "novel_text": "Chapter One body.",
          "series_prev": {},
          "series_next": {}
        }
        """
        let emptyNav = try JSONDecoder().decode(PixivNovelTextFallbackResponse.self, from: Data(emptyNavJSON.utf8))
        XCTAssertEqual(emptyNav.novelText, "Chapter One body.")
        XCTAssertNil(emptyNav.seriesPrev)
        XCTAssertNil(emptyNav.seriesNext)

        // 2) Explicit id == 0 is also filtered out while valid id > 0 is preserved
        let mixedNavJSON = """
        {
          "novel_text": "Chapter Two body.",
          "series_prev": {"id": 0, "title": "Phantom Prev"},
          "series_next": {
            "id": 8889,
            "title": "Chapter Three",
            "image_urls": {"square_medium": "", "medium": "https://i.pximg.net/n3.jpg", "large": ""},
            "user": {"id": 10, "name": "Author"}
          }
        }
        """
        let mixedNav = try JSONDecoder().decode(PixivNovelTextFallbackResponse.self, from: Data(mixedNavJSON.utf8))
        XCTAssertNil(mixedNav.seriesPrev)
        XCTAssertEqual(mixedNav.seriesNext?.id, 8889)
        XCTAssertEqual(mixedNav.seriesNext?.title, "Chapter Three")

        // 3) `PixivNovelSeriesNavigation` also rejects `{}` / `id == 0`
        let webNavJSON = #"{"prevNovel": {}, "nextNovel": {"id": 0, "title": "Zero"}}"#
        let webNav = try JSONDecoder().decode(PixivNovelSeriesNavigation.self, from: Data(webNavJSON.utf8))
        XCTAssertNil(webNav.prevNovel)
        XCTAssertNil(webNav.nextNovel)

        let validWebNavJSON = #"{"prevNovel": {"id": 1001, "title": "Ch1"}, "nextNovel": {}}"#
        let validWebNav = try JSONDecoder().decode(PixivNovelSeriesNavigation.self, from: Data(validWebNavJSON.utf8))
        XCTAssertEqual(validWebNav.prevNovel?.id, 1001)
        XCTAssertNil(validWebNav.nextNovel)
    }

    func testUpdateClientURLSanitizationPrereleaseSemverAndAtomSkip() throws {
        // 1) Release URL sanitization rejects `itms-services://`, third-party hosts, non-HTTPS, credentials, and traversal
        XCTAssertEqual(
            UpdateClient.sanitizeReleaseURL("itms-services://?action=download-manifest&url=https://evil.example/app.plist"),
            UpdateClient.latestReleaseWebURL
        )
        XCTAssertEqual(
            UpdateClient.sanitizeReleaseURL("https://evil.example.com/Duke486/PixAP/releases/tag/v2.4.0"),
            UpdateClient.latestReleaseWebURL
        )
        XCTAssertEqual(
            UpdateClient.sanitizeReleaseURL("https://github.com/Attacker/PixAP/releases/tag/v2.4.0"),
            UpdateClient.latestReleaseWebURL
        )
        XCTAssertEqual(
            UpdateClient.sanitizeReleaseURL("http://github.com/Duke486/PixAP/releases/tag/v2.4.0"),
            UpdateClient.latestReleaseWebURL
        )
        XCTAssertEqual(
            UpdateClient.sanitizeReleaseURL("https://user:pass@github.com/Duke486/PixAP/releases/tag/v2.4.0"),
            UpdateClient.latestReleaseWebURL
        )
        XCTAssertEqual(
            UpdateClient.sanitizeReleaseURL("https://github.com/Duke486/PixAP/../../Attacker/Evil"),
            UpdateClient.latestReleaseWebURL
        )
        let officialTagURL = "https://github.com/Duke486/PixAP/releases/tag/v2.4.0"
        XCTAssertEqual(UpdateClient.sanitizeReleaseURL(officialTagURL), officialTagURL)

        let maliciousPayload = """
        {
          "tag_name": "v2.4.0",
          "html_url": "itms-services://?action=download-manifest&url=https://evil.example/a.plist",
          "published_at": "2026-12-08T10:00:00Z",
          "body": "Release notes"
        }
        """
        let sanitizedInfo = try UpdateClient.parseReleasePayload(Data(maliciousPayload.utf8), currentVersion: "2.3.5")
        XCTAssertEqual(sanitizedInfo.htmlURL, UpdateClient.latestReleaseWebURL)
        XCTAssertTrue(sanitizedInfo.hasUpdate)

        // 2) Full SemVer 2.0.0 pre-release precedence
        XCTAssertTrue(UpdateClient.compareSemver("2.4.0", isNewerThan: "2.4.0-beta.1"))
        XCTAssertFalse(UpdateClient.compareSemver("2.4.0-beta.1", isNewerThan: "2.4.0"))
        XCTAssertTrue(UpdateClient.compareSemver("2.4.0-rc.1", isNewerThan: "2.4.0-beta.10"))
        XCTAssertTrue(UpdateClient.compareSemver("2.4.0-beta.10", isNewerThan: "2.4.0-beta.2"))
        XCTAssertTrue(UpdateClient.isPrereleaseTag("v2.4.0-beta.1"))
        XCTAssertTrue(UpdateClient.isPrereleaseTag("v2.4.0-rc.1"))
        XCTAssertFalse(UpdateClient.isPrereleaseTag("v2.4.0"))

        // Stable installation must never be prompted to upgrade to a pre-release build
        let prereleasePayload = #"{"tag_name":"v2.5.0-beta.1","html_url":"https://github.com/Duke486/PixAP/releases/tag/v2.5.0-beta.1","body":"Beta"}"#
        let forStable = try UpdateClient.parseReleasePayload(Data(prereleasePayload.utf8), currentVersion: "2.4.0")
        XCTAssertFalse(forStable.hasUpdate)
        let forBeta = try UpdateClient.parseReleasePayload(Data(maliciousPayload.utf8), currentVersion: "2.4.0-beta.1")
        XCTAssertTrue(forBeta.hasUpdate)

        // 3) Atom feed skips leading pre-release entries and selects first stable release (while sanitizing link)
        let atomXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Release notes from PixAP</title>
          <entry>
            <id>tag:github.com,2008:Repository/12345/v2.5.0-rc.1</id>
            <updated>2026-12-09T12:00:00Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/Duke486/PixAP/releases/tag/v2.5.0-rc.1"/>
            <title>v2.5.0-rc.1</title>
            <content type="html">&lt;p&gt;RC build&lt;/p&gt;</content>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/12345/v2.5.0-beta.2</id>
            <updated>2026-12-08T12:00:00Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/Duke486/PixAP/releases/tag/v2.5.0-beta.2"/>
            <title>v2.5.0-beta.2</title>
            <content type="html">&lt;p&gt;Beta build&lt;/p&gt;</content>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/12345/v2.4.0</id>
            <updated>2026-12-07T12:00:00Z</updated>
            <link rel="alternate" type="text/html" href="https://evil.example.com/Duke486/PixAP/releases/tag/v2.4.0"/>
            <title>v2.4.0</title>
            <content type="html">&lt;p&gt;Stable release&lt;/p&gt;</content>
          </entry>
        </feed>
        """
        let atomInfo = try UpdateClient.parseAtomFeed(Data(atomXML.utf8), currentVersion: "2.3.5")
        XCTAssertEqual(atomInfo.tagName, "v2.4.0")
        XCTAssertEqual(atomInfo.version, "2.4.0")
        XCTAssertEqual(atomInfo.htmlURL, UpdateClient.latestReleaseWebURL)
        XCTAssertTrue(atomInfo.hasUpdate)
        XCTAssertEqual(atomInfo.releaseNotes, "Stable release")

        let onlyPrereleaseAtom = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>tag:github.com,2008:Repository/12345/v2.5.0-alpha.1</id>
            <updated>2026-12-09T12:00:00Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/Duke486/PixAP/releases/tag/v2.5.0-alpha.1"/>
            <title>v2.5.0-alpha.1</title>
          </entry>
        </feed>
        """
        XCTAssertThrowsError(try UpdateClient.parseAtomFeed(Data(onlyPrereleaseAtom.utf8), currentVersion: "2.4.0"))
    }

    func testSimpleHTMLParserSelfClosingSvgAndEntityDecodingOrder() {
        // 1) Self-closing nested `<svg/>` must not increase nesting depth and swallow following DOM nodes
        let svgDoc = SimpleHTMLParser.parse("<svg><svg/></svg><p>Keep</p>")
        XCTAssertEqual(svgDoc.firstByTag("p")?.normalizedText, "Keep")

        let quotedSvgDoc = SimpleHTMLParser.parse(#"<svg><svg data-expr="a>b" /><path d="M0 0"/></svg><p>After</p>"#)
        XCTAssertEqual(quotedSvgDoc.firstByTag("p")?.normalizedText, "After")

        // 2) Short & standard HTML comments must not truncate trailing text
        XCTAssertEqual(SimpleHTMLParser.parse("<!--c-->Hi").normalizedText, "Hi")
        XCTAssertEqual(SimpleHTMLParser.parse("<!--c--><b>Hi</b>").normalizedText, "Hi")
        XCTAssertEqual(SimpleHTMLParser.parse("<!-->Hi").normalizedText, "Hi")
        XCTAssertEqual(SimpleHTMLParser.parse("<!--->Hi").normalizedText, "Hi")

        // 3) Entity decoding order: `&amp;` decoded LAST so `&amp;lt;` -> `&lt;` (never `<`)
        XCTAssertEqual(decodeHTMLEntities("&amp;lt;"), "&lt;")
        XCTAssertEqual(decodeHTMLEntities("&amp;gt;"), "&gt;")
        XCTAssertEqual(decodeHTMLEntities("&amp;#60;"), "&#60;")
        XCTAssertEqual(decodeHTMLEntities("&amp;amp;"), "&amp;")
        XCTAssertEqual(decodeHTMLEntities("&lt;tag&gt; &amp; &quot;ok&quot;"), "<tag> & \"ok\"")

        let entityDoc = SimpleHTMLParser.parse("<p>&amp;lt;script&amp;gt;</p>")
        XCTAssertEqual(entityDoc.firstByTag("p")?.normalizedText, "&lt;script&gt;")
    }

    func testSauceNaoMultipartAPIKeyAndErrorRedaction() {
        // 1) Multipart form fields carry trimmed api_key and omit empty/whitespace keys
        XCTAssertEqual(SauceNaoClient.sauceNaoMultipartFormFields(apiKey: nil), [:])
        XCTAssertEqual(SauceNaoClient.sauceNaoMultipartFormFields(apiKey: "   \n\t "), [:])
        XCTAssertEqual(
            SauceNaoClient.sauceNaoMultipartFormFields(apiKey: "  my_secret_api_key_42  "),
            ["api_key": "my_secret_api_key_42"]
        )

        // 2) Error sanitization redacts `api_key=...` query params (case-insensitive) and explicit raw/percent-encoded secrets
        let queryLeak = "URLSession error for https://saucenao.com/search.php?db=999&api_key=TOP_SECRET_999&output_type=2"
        let redactedQuery = SauceNaoClient.sanitizeErrorText(queryLeak)
        XCTAssertFalse(redactedQuery.contains("TOP_SECRET_999"))
        XCTAssertTrue(redactedQuery.contains("api_key=***"))
        XCTAssertTrue(redactedQuery.contains("output_type=2"))

        let upperQueryLeak = "Upstream error API_KEY=UPPER_SECRET_777 failed"
        let redactedUpper = SauceNaoClient.sanitizeErrorText(upperQueryLeak)
        XCTAssertFalse(redactedUpper.contains("UPPER_SECRET_777"))
        XCTAssertTrue(redactedUpper.contains("API_KEY=***"))

        let secretWithSpecials = "my secret#token"
        let encodedSecret = secretWithSpecials.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        XCTAssertNotEqual(encodedSecret, secretWithSpecials)
        let mixedLeak = "Failed with raw \(secretWithSpecials) and url \(encodedSecret)"
        let redactedMixed = SauceNaoClient.sanitizeErrorText(mixedLeak, secrets: [secretWithSpecials])
        XCTAssertFalse(redactedMixed.contains(secretWithSpecials))
        XCTAssertFalse(redactedMixed.contains(encodedSecret))
        XCTAssertEqual(redactedMixed, "Failed with raw *** and url ***")
    }

    func testGetNextRejectsSSRFAndThirdPartyHosts() async {
        let suite = "test.api.ssrf.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ssrf_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let hoster = HosterStore(settings: settings)
        let network = PixivNetworkEngine(settings: settings, hoster: hoster)
        let locs = StorageLocations(
            documentsDirectory: tempDir,
            demoMode: false,
            appGroupDirectory: tempDir,
            cachesDirectory: tempDir
        )
        let accountStore = AccountStore(locations: locs)
        defer { accountStore.close() }
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: network)
        let api = PixivAPIClient(network: network, auth: auth, settings: settings, demo: DemoCatalog())

        let rejectedURLs = [
            "https://evil.example.com/steal",
            "http://app-api.pixiv.net/v1/illust/recommended?offset=30",
            "https://app-api.pixiv.net.evil.com/v1/illust/recommended",
            "https://user:pass@app-api.pixiv.net/v1/illust/recommended",
            "https://app-api.pixiv.net:8443/v1/illust/recommended",
            "https://app-api.pixiv.net\\@evil.example.com/steal",
        ]

        for badURL in rejectedURLs {
            do {
                let _: PixivIllustsResponse = try await api.getNext(badURL, requiresAuth: false)
                XCTFail("Expected invalidURL error for \(badURL)")
            } catch let transportError as PixAPTransportError {
                if case .invalidURL(let rejected) = transportError {
                    XCTAssertEqual(rejected, badURL)
                } else {
                    XCTFail("Expected .invalidURL for \(badURL), got \(transportError)")
                }
            } catch {
                XCTFail("Expected PixAPTransportError.invalidURL for \(badURL), got \(error)")
            }
        }

        // Valid Pixiv App API HTTPS URL passes validation
        XCTAssertNotNil(PixivAPIClient.validatedNextURL("https://app-api.pixiv.net/v1/illust/recommended?offset=30"))
        XCTAssertNotNil(PixivAPIClient.validatedNextURL("https://app-api.pixiv.net:443/v1/illust/recommended?offset=30"))
    }

    func testWaveN1AIDetectorR18GPrefixAndLossyDecoding() throws {
        let img = PixivImageUrls(squareMedium: "sq", medium: "m", large: "l")
        let user = PixivUser(id: 1, name: "Creator")

        // 1) PixivAIDetector false-positive & anti-AI regressions:
        //    - Character name "アイ" translated as "Ai" / "AI" must NOT be flagged as AI.
        //    - "AIイラスト無断転載禁止" (prohibiting repost of an AI illustration) IS AI.
        //    - "AI学習禁止" / "AI禁止" / "AIイラストではない" (anti-AI tags) must NOT be flagged.
        XCTAssertFalse(
            PixivAIDetector.isAI(officialAIType: 1, tags: [PixivTag(name: "アイ", translatedName: "Ai")]),
            "Character tag アイ translated to 'Ai' must NOT trigger AI detection"
        )
        XCTAssertFalse(
            PixivAIDetector.isAI(officialAIType: 1, tags: [PixivTag(name: "アイ", translatedName: "AI")]),
            "Character tag アイ translated to 'AI' must NOT trigger AI detection"
        )
        XCTAssertTrue(
            PixivAIDetector.isAI(officialAIType: 1, tags: [PixivTag(name: "AIイラスト無断転載禁止")]),
            "AIイラスト無断転載禁止 describes an AI work and MUST be flagged as AI"
        )
        XCTAssertFalse(
            PixivAIDetector.isAI(officialAIType: 1, tags: [PixivTag(name: "AI学習禁止")]),
            "AI学習禁止 is an anti-AI training notice and must NOT be flagged"
        )
        XCTAssertFalse(
            PixivAIDetector.isAI(officialAIType: 1, tags: [PixivTag(name: "AI禁止")]),
            "AI禁止 must NOT be flagged as AI"
        )
        XCTAssertFalse(
            PixivAIDetector.isAI(officialAIType: 1, tags: [PixivTag(name: "AIイラストではない")]),
            "AIイラストではない must NOT be flagged as AI"
        )
        XCTAssertTrue(
            PixivAIDetector.isAI(officialAIType: 1, tags: [PixivTag(name: "AI", translatedName: nil)]),
            "Original tag 'AI' must still be flagged as AI"
        )

        // 2) R-18G prefix bypass (`R-18G1000users入り` / `r18g500users入り`) must classify as R-18G, NOT R-18 only
        let r18gPrefixed = PixivIllust(
            id: 7001,
            title: "R18G Prefix",
            imageUrls: img,
            user: user,
            tags: [PixivTag(name: "R-18G1000users入り")],
            xRestrict: 0
        )
        XCTAssertTrue(r18gPrefixed.isR18G)
        XCTAssertFalse(r18gPrefixed.isR18Only)
        XCTAssertTrue(r18gPrefixed.isNsfw)

        let r18gCompact = PixivIllust(
            id: 7002,
            title: "r18g Compact",
            imageUrls: img,
            user: user,
            tags: [PixivTag(name: "r18g500users入り")],
            xRestrict: 0
        )
        XCTAssertTrue(r18gCompact.isR18G)
        XCTAssertFalse(r18gCompact.isR18Only)

        let r18OnlyPrefixed = PixivIllust(
            id: 7003,
            title: "R18 Prefix",
            imageUrls: img,
            user: user,
            tags: [PixivTag(name: "R-181000users入り")],
            xRestrict: 0
        )
        XCTAssertFalse(r18OnlyPrefixed.isR18G)
        XCTAssertTrue(r18OnlyPrefixed.isR18Only)

        // 3) Lossy decoding on PixivSpotlightResponse, PixivNovelWatchlistResponse & PixivIllustSeriesSummary
        let spotlightJSON = """
        {
          "spotlight_articles": [
            null,
            "broken",
            123,
            {"missing_required": true},
            {
              "id": 12288,
              "title": "Summer Skies Feature",
              "pure_title": "Summer Skies",
              "thumbnail": "https://i.pximg.net/spot.jpg",
              "article_url": "https://www.pixivision.net/en/a/12288",
              "publish_date": "2026-12-01",
              "category": "illustration",
              "subcategory_label": "Illustration"
            }
          ],
          "next_url": "https://app-api.pixiv.net/v1/spotlight/articles?offset=10"
        }
        """
        let spotlightResp = try JSONDecoder().decode(PixivSpotlightResponse.self, from: Data(spotlightJSON.utf8))
        XCTAssertEqual(spotlightResp.spotlightArticles.count, 1)
        XCTAssertEqual(spotlightResp.spotlightArticles[0].id, 12288)
        XCTAssertEqual(spotlightResp.spotlightArticles[0].title, "Summer Skies Feature")
        XCTAssertEqual(spotlightResp.nextUrl, "https://app-api.pixiv.net/v1/spotlight/articles?offset=10")

        let novelWatchlistJSON = """
        {
          "series": [
            null,
            42,
            [],
            {"broken": true},
            {
              "id": 303,
              "title": "Harbor Tales",
              "url": "https://i.pximg.net/novel303.jpg",
              "published_content_count": 8,
              "last_published_content_datetime": "2026-12-05T12:00:00+09:00",
              "latest_content_id": 9903,
              "user": {
                "id": 15,
                "name": "Novelist",
                "account": "novelist15",
                "profile_image_urls": {"medium": "https://i.pximg.net/u15.jpg"}
              }
            }
          ],
          "next_url": "https://app-api.pixiv.net/v1/watchlist/novel?offset=30"
        }
        """
        let novelWatchResp = try JSONDecoder().decode(PixivNovelWatchlistResponse.self, from: Data(novelWatchlistJSON.utf8))
        XCTAssertEqual(novelWatchResp.series.count, 1)
        XCTAssertEqual(novelWatchResp.series[0].id, 303)
        XCTAssertEqual(novelWatchResp.series[0].title, "Harbor Tales")
        XCTAssertEqual(novelWatchResp.series[0].publishedContentCount, 8)
        XCTAssertEqual(novelWatchResp.series[0].user?.id, 15)

        let strIdSeries = try JSONDecoder().decode(
            PixivIllustSeriesSummary.self,
            from: Data(#"{"id": "42", "title": null}"#.utf8)
        )
        XCTAssertEqual(strIdSeries.id, 42)
        XCTAssertEqual(strIdSeries.title, "")

        let emptySeries = try JSONDecoder().decode(PixivIllustSeriesSummary.self, from: Data("{}".utf8))
        XCTAssertEqual(emptySeries.id, 0)
        XCTAssertEqual(emptySeries.title, "")

        // Malformed nested `series` inside PixivIllust must decode to nil without failing the illust
        let malformedSeriesIllustJSON = """
        {
          "id": 9988,
          "title": "Lossy Series Illust",
          "type": "illust",
          "image_urls": {"square_medium": "s", "medium": "m", "large": "l"},
          "user": {"id": 1, "name": "U"},
          "series": "not_an_object"
        }
        """
        let lossyIllust = try JSONDecoder().decode(PixivIllust.self, from: Data(malformedSeriesIllustJSON.utf8))
        XCTAssertEqual(lossyIllust.id, 9988)
        XCTAssertNil(lossyIllust.series)
    }

    func testAIDetectorNormalizesExoticUnicodeWhitespaceAndUppercase() {
        // Exotic Unicode spaces (EN SPACE U+2002, EM SPACE U+2003, THIN SPACE U+2009,
        // NARROW NBSP U+202F, MEDIUM MATH SPACE U+205F, IDEOGRAPHIC SPACE U+3000, NBSP U+00A0, NEL U+0085)
        XCTAssertEqual(PixivAIDetector.normalize("\u{2002}#AI生成\u{2009}"), "ai生成")
        XCTAssertEqual(PixivAIDetector.normalize("stable\u{2003}diffusion"), "stable diffusion")
        XCTAssertEqual(PixivAIDetector.normalize("stable\u{202F}\u{205F}diffusion"), "stable diffusion")
        XCTAssertEqual(PixivAIDetector.normalize("\u{0085}ai\u{2028}art\u{3000}"), "ai art")
        XCTAssertEqual(PixivAIDetector.normalize("ＡＩイラスト"), "aiイラスト")

        // Non-ASCII uppercase letters beyond Latin-1 (Greek, Cyrillic, Latin Extended)
        XCTAssertEqual(PixivAIDetector.normalize("Élan"), "élan")
        XCTAssertEqual(PixivAIDetector.normalize("ΩMEGA"), "ωmega")
        XCTAssertEqual(PixivAIDetector.normalize("ПРИВЕТ"), "привет")

        // Already-normalized strings stay untouched on fast path
        XCTAssertEqual(PixivAIDetector.normalize("ai生成"), "ai生成")
        XCTAssertEqual(PixivAIDetector.normalize("stable diffusion"), "stable diffusion")
        XCTAssertEqual(PixivAIDetector.normalize("女の子"), "女の子")

        // End-to-end AI tag recognition with exotic whitespace + leading #
        XCTAssertTrue(PixivAIDetector.isAITag("\u{2003}#AI\u{2009}generated\u{202F}"))
        XCTAssertTrue(PixivAIDetector.isAITag("Stable\u{2002}Diffusion"))
        XCTAssertFalse(PixivAIDetector.isAITag("\u{2002}no\u{2003}ai\u{2009}"))
    }

    func testPixivAPIClientAbortsCrossAccountNovelWritesBeforeExecution() async throws {
        // 1) Live multi-account session: switching from Account A to Account B must abort stale writes with CancellationError before network I/O.
        let liveSuite = "test.api.writeguard.live.\(UUID().uuidString)"
        let liveDefaults = try XCTUnwrap(UserDefaults(suiteName: liveSuite))
        defer { liveDefaults.removePersistentDomain(forName: liveSuite) }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("writeguard_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let liveSettings = AppSettingsStore(defaults: liveDefaults, appGroupDefaults: liveDefaults, isDemoMode: false)
        let liveNet = PixivNetworkEngine(settings: liveSettings, hoster: HosterStore(settings: liveSettings))
        let liveLocs = StorageLocations(documentsDirectory: tempDir, demoMode: false, appGroupDirectory: tempDir, cachesDirectory: tempDir)
        let accountStore = AccountStore(locations: liveLocs, credentialVault: InMemoryAccountCredentialVault())
        defer { accountStore.close() }

        _ = try accountStore.insert(AccountRecord(
            accessToken: "token_a", refreshToken: "ref_a", deviceToken: "",
            userId: "1001", userImage: "", name: "A", account: "a", mailAddress: "a@example.com",
            isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        _ = try accountStore.insert(AccountRecord(
            accessToken: "token_b", refreshToken: "ref_b", deviceToken: "",
            userId: "2002", userImage: "", name: "B", account: "b", mailAddress: "b@example.com",
            isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let liveAuth = AuthSessionManager(accountStore: accountStore, settings: liveSettings, network: liveNet)
        let liveAPI = PixivAPIClient(network: liveNet, auth: liveAuth, settings: liveSettings, demo: DemoCatalog())

        let staleScopeA = liveAuth.activeScopeSnapshot
        await liveAuth.selectAccount(at: 1) // Active account is now User B ("2002")

        let writeOperations: [@Sendable () async throws -> Void] = [
            { try await liveAPI.setNovelBookmark(novelId: 501, bookmarked: true, expectedScope: staleScopeA) },
            { try await liveAPI.addNovelMarker(novelId: 501, page: 3, expectedScope: staleScopeA) },
            { try await liveAPI.deleteNovelMarker(novelId: 501, expectedScope: staleScopeA) },
            { try await liveAPI.toggleWatchlistNovel(seriesId: 201, add: true, expectedScope: staleScopeA) },
        ]
        for op in writeOperations {
            do {
                try await op()
                XCTFail("Stale account write must throw CancellationError before hitting network")
            } catch is CancellationError {
                // Expected: aborted cleanly before dispatching request under Account B's token.
            }
        }

        // 2) DemoMode verification: stale scope leaves DemoCatalog untouched, whereas matching scope mutates cleanly.
        let demoSuite = "test.api.writeguard.demo.\(UUID().uuidString)"
        let demoDefaults = try XCTUnwrap(UserDefaults(suiteName: demoSuite))
        defer { demoDefaults.removePersistentDomain(forName: demoSuite) }
        let demoSettings = AppSettingsStore(defaults: demoDefaults, appGroupDefaults: demoDefaults, isDemoMode: true)
        let demoNet = PixivNetworkEngine(settings: demoSettings, hoster: HosterStore(settings: demoSettings))
        let demoLocs = StorageLocations(documentsDirectory: tempDir, demoMode: true, appGroupDirectory: tempDir, cachesDirectory: tempDir)
        let demoAccountStore = AccountStore(locations: demoLocs, credentialVault: InMemoryAccountCredentialVault())
        defer { demoAccountStore.close() }
        let demoAuth = AuthSessionManager(accountStore: demoAccountStore, settings: demoSettings, network: demoNet)
        let demoCatalog = DemoCatalog()
        let demoAPI = PixivAPIClient(network: demoNet, auth: demoAuth, settings: demoSettings, demo: demoCatalog)

        do {
            try await demoAPI.addNovelMarker(novelId: 501, page: 7, expectedScope: staleScopeA)
            XCTFail("Mismatched scope in DemoMode must throw CancellationError")
        } catch is CancellationError {}
        let markersBefore = await demoCatalog.novelMarkers().markedNovels
        XCTAssertFalse(markersBefore.contains { $0.novel.id == 501 && $0.novelMarker.page == 7 })

        let validDemoScope = demoAuth.activeScopeSnapshot
        try await demoAPI.addNovelMarker(novelId: 501, page: 7, expectedScope: validDemoScope)
        let markersAfter = await demoCatalog.novelMarkers().markedNovels
        XCTAssertTrue(markersAfter.contains { $0.novel.id == 501 && $0.novelMarker.page == 7 })
    }
}
