#if targetEnvironment(simulator)
import PixAPCore
import SwiftUI
import UIKit

extension PhoneTabShellController {
    func runSimulatorDemoPreviewIfNeeded() {
        guard !reportedStartup, view.window?.rootViewController === self else { return }
        reportedStartup = true
        NSLog("PixAP pure-native shell ready (zero FlutterEngine): %@, %ld destinations", String(describing: type(of: self)), tabs.count)

        guard PixAPRuntime.shared.isDemoMode,
              let preview = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] else {
            return
        }

        if UIDevice.current.userInterfaceIdiom == .pad,
           ProcessInfo.processInfo.environment["PIXAP_DEMO_LANDSCAPE"] == "1",
           let ws = view.window?.windowScene {
            ws.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        }

        if ProcessInfo.processInfo.environment["PIXAP_DEMO_LOGGED_OUT"] == "1" {
            Task {
                try? await PixAPRuntime.shared.auth.logoutAll()
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            if ["home", "ranking", "quick", "search", "more", "quality", "theme", "shield", "history", "history_locked", "stats", "stats_locked", "stats_paused", "stats_empty_off", "stats_replay", "stats_poster", "data", "about", "translation"].contains(preview) {
                let targetIndex: Int
                switch preview {
                case "home": targetIndex = 0
                case "ranking": targetIndex = 1
                case "quick": targetIndex = 2
                case "search": targetIndex = 3
                default: targetIndex = 4
                }
                if ["stats", "stats_locked", "stats_paused", "stats_empty_off", "stats_replay", "stats_poster"].contains(preview) {
                    if preview == "stats_empty_off" {
                        PixAPRuntime.shared.settings.debugMockBrowsingStatsEnabled = false
                        PixAPRuntime.shared.settings.browsingStatsEnabled = false
                        try? PixAPRuntime.shared.browsingStatsStore.clearAll()
                    } else {
                        if ProcessInfo.processInfo.environment["PIXAP_DEMO_RESET_STATS"] == "1" {
                            try? PixAPRuntime.shared.browsingStatsStore.clearAll()
                        }
                        PixAPRuntime.shared.browsingStatsStore.seedDemoStatsIfNeeded()
                        if preview == "stats_paused" || ProcessInfo.processInfo.environment["PIXAP_DEMO_STATS_PAUSED"] == "1" {
                            PixAPRuntime.shared.settings.browsingStatsEnabled = false
                        } else {
                            PixAPRuntime.shared.settings.browsingStatsEnabled = true
                        }
                    }
                    self.moreModel.selected = SettingsDestination.stats.rawValue
                    self.moreModel.path = [SettingsDestination.stats.rawValue]
                } else if preview == "history" || preview == "history_locked" {
                    self.moreModel.selected = SettingsDestination.history.rawValue
                    self.moreModel.path = [SettingsDestination.history.rawValue]
                } else if targetIndex == 4 && preview != "more" {
                    self.moreModel.selected = preview
                    self.moreModel.path = [preview]
                }
                if preview == "translation",
                   ProcessInfo.processInfo.environment["PIXAP_DEMO_TRANSLATION_FILLED"] == "1" {
                    let ts = TranslationSettingsStore.shared
                    ts.isEnabled = true
                    ts.appleNativeFallbackEnabled = true
                    ts.model = "deepseek-chat"
                    ts.updateAPIKey("")
                    ts.circuitBrokenMessage = nil
                    ts.translateComments = true
                    ts.translateImages = true
                    ts.autoTranslateImagesOnSwipe = true
                    ts.novelAdvancedTranslationEnabled = true
                    Task { await ts.refreshAppleOfflineAvailability() }
                }
                self.select(targetIndex)
                if preview == "home",
                   let scrollYStr = ProcessInfo.processInfo.environment["PIXAP_DEMO_SCROLL"],
                   let scrollY = Double(scrollYStr) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        func findScrollView(in view: UIView) -> UIScrollView? {
                            if let cv = view as? UICollectionView, !cv.isHidden, cv.bounds.height > 200 { return cv }
                            for sub in view.subviews {
                                if let found = findScrollView(in: sub) { return found }
                            }
                            return nil
                        }
                        if let cv = findScrollView(in: self.homeFeed.view) {
                            cv.setContentOffset(CGPoint(x: 0, y: scrollY), animated: false)
                        }
                    }
                }
                if preview == "search", ProcessInfo.processInfo.environment["PIXAP_DEMO_FOCUS"] == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        self.searchFeed.triggerEditingForDemo()
                    }
                }
            } else if preview == "spotlight_list" {
                let listVC = SpotlightListViewController(initialArticles: [])
                let nav = UINavigationController(rootViewController: listVC)
                nav.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(nav, animated: false)
            } else if ["spotlight", "spotlight_interview", "spotlight_column", "spotlight_news"].contains(preview) {
                let item: SpotlightItem
                switch preview {
                case "spotlight_interview":
                    item = SpotlightItem(
                        id: 12176,
                        title: "【Artist's Spotlight】凪咲ハル专访：描绘青空与海风的透明感秘诀",
                        pureTitle: "凪咲ハル专访",
                        publishDate: "2026-11-30",
                        category: "inspiration",
                        subcategoryLabel: "专访",
                        thumbnailPath: nil,
                        thumbnailUrl: (DemoGalleryCatalog.item(named: "art-08.jpg") ?? DemoGalleryCatalog.artworks[7]).primaryURLString,
                        articleUrl: "https://www.pixivision.net/zh/a/12176"
                    )
                case "spotlight_column":
                    item = SpotlightItem(
                        id: 12231,
                        title: "「担心冷门题材没人看？」保持热爱与节奏的创作随笔",
                        pureTitle: "创作者咨询专栏",
                        publishDate: "2026-11-29",
                        category: "inspiration",
                        subcategoryLabel: "专栏",
                        thumbnailPath: nil,
                        thumbnailUrl: (DemoGalleryCatalog.item(named: "banner-03.jpg") ?? DemoGalleryCatalog.artworks[9]).primaryURLString,
                        articleUrl: "https://www.pixivision.net/zh/a/12231"
                    )
                case "spotlight_news":
                    item = SpotlightItem(
                        id: 12259,
                        title: "【pixiv百科全书 浏览排行榜】2026年11月 - 像素风与波普插画热词上榜！",
                        pureTitle: "11月百科浏览排行榜",
                        publishDate: "2026-11-29",
                        category: "inspiration",
                        subcategoryLabel: "趣闻",
                        thumbnailPath: nil,
                        thumbnailUrl: (DemoGalleryCatalog.item(named: "banner-04.jpg") ?? DemoGalleryCatalog.artworks[17]).primaryURLString,
                        articleUrl: "https://www.pixivision.net/zh/a/12259"
                    )
                default:
                    item = SpotlightItem(
                        id: 1,
                        title: "青空与夏日微光 - 原创插画特辑 -",
                        pureTitle: "原创插画特辑",
                        publishDate: "2026-12-01",
                        category: "spotlight",
                        subcategoryLabel: "插画",
                        thumbnailPath: nil,
                        thumbnailUrl: (DemoGalleryCatalog.item(named: "banner-02.jpg") ?? DemoGalleryCatalog.artworks[0]).primaryURLString,
                        articleUrl: "https://www.pixivision.net/zh/a/1"
                    )
                }
                let reader = SpotlightArticleViewController(spotlight: item)
                reader.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(reader, animated: false)
            } else if preview == "detail" || preview == "detail_tall" || preview == "detail_series" || preview == "detail_multipage" || preview == "detail_with_comments" {
                let isTall = preview == "detail_tall"
                let isSeries = preview == "detail_series"
                let isMultiPage = preview == "detail_multipage"
                let openComments = preview == "detail_with_comments"
                if isMultiPage, ProcessInfo.processInfo.environment["PIXAP_DEMO_RESET_MULTIPAGE_GUIDE"] == "1" {
                    PixAPRuntime.shared.settings.didShowMultiPageJumpGuide = false
                }
                let targetArtworkFile = ProcessInfo.processInfo.environment["PIXAP_DEMO_ARTWORK_FILE"]
                let fallbackId = Int(ProcessInfo.processInfo.environment["PIXAP_DEMO_ILLUST_ID"] ?? "")
                    ?? (isMultiPage ? 10 : (isSeries ? 9 : (isTall ? 3 : 1)))
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let ill: PixivIllust
                    if let targetArtworkFile, !targetArtworkFile.isEmpty {
                        ill = await PixAPRuntime.shared.demo.illust(forArtworkFile: targetArtworkFile)
                    } else {
                        ill = await PixAPRuntime.shared.demo.buildIllust(id: fallbackId)
                    }
                    let card = ArtworkCardItem(
                        id: ill.id,
                        title: ill.title,
                        authorName: ill.user.name,
                        authorId: ill.user.id,
                        imagePath: ill.imageUrls.large,
                        imageUrl: ill.imageUrls.large,
                        width: ill.width,
                        height: ill.height,
                        pageCount: ill.pageCount,
                        isBookmarked: ill.isBookmarked,
                        isAI: ill.isAI,
                        isUgoira: ill.isUgoira,
                        isMuted: false,
                        isNsfw: false,
                        tags: ill.tags.map(\.name)
                    )
                    let pager = ArtworkPagerViewController(
                        items: [card],
                        initialIndex: 0,
                        nsfwMode: "show",
                        zoomSource: nil
                    )
                    pager.modalPresentationStyle = .fullScreen
                    self.topMostPresenter().present(pager, animated: false)
                    if openComments {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                            guard let self else { return }
                            let commentsVC = ArtworkCommentsSheetController(
                                artworkID: ill.id,
                                translationContext: .none
                            )
                            let nav = UINavigationController(rootViewController: commentsVC)
                            nav.view.backgroundColor = .clear
                            if UIDevice.current.isPadOrMac {
                                let transition = PadBottomGlassSheetTransition(preferredWidth: 500)
                                self.demoCommentsTransition = transition
                                nav.modalPresentationStyle = .custom
                                nav.transitioningDelegate = transition
                            } else {
                                nav.modalPresentationStyle = .pageSheet
                                if let sheet = nav.sheetPresentationController {
                                    sheet.detents = [.medium(), .large()]
                                    sheet.prefersGrabberVisible = true
                                }
                            }
                            self.topMostPresenter().present(nav, animated: false)
                        }
                    }
                    if let scrollYStr = ProcessInfo.processInfo.environment["PIXAP_DEMO_SCROLL"],
                       let scrollY = Double(scrollYStr) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            if let detailVC = (pager.children.first as? UIPageViewController)?.viewControllers?.first {
                                for sub in detailVC.view.subviews {
                                    if let sv = sub as? UIScrollView, !sv.isHidden {
                                        sv.setContentOffset(CGPoint(x: 0, y: scrollY), animated: false)
                                        detailVC.view.setNeedsLayout()
                                        detailVC.view.layoutIfNeeded()
                                    }
                                }
                            }
                        }
                    }
                }
            } else if preview == "datepicker" {
                self.select(1)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.rankingFeed.presentDatePicker()
                }
            } else if preview == "search_detail" {
                self.select(3)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    self.searchFeed.selectTagForDemo("日常")
                }
            } else if preview == "reverse_search" || preview == "reverse_search_results" {
                let vc = ReverseImageSearchViewController(initialSource: .none)
                let nav = UINavigationController(rootViewController: vc)
                if UIDevice.current.isPadOrMac {
                    nav.modalPresentationStyle = .formSheet
                    nav.preferredContentSize = CGSize(width: 860, height: 680)
                } else {
                    nav.modalPresentationStyle = .pageSheet
                    if let sheet = nav.sheetPresentationController {
                        sheet.detents = [.large()]
                        sheet.prefersGrabberVisible = true
                    }
                }
                self.topMostPresenter().present(nav, animated: false)
                if preview == "reverse_search_results" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        vc.triggerDemoPreviewSearch()
                    }
                }
            } else if preview == "history" || preview == "jobs" || preview == "board" || preview == "bookmarks" || preview == "translation" {
                self.moreModel.selected = preview
                self.select(4)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.moreModel.path = [preview]
                }
            } else if preview == "me" {
                self.select(4)
            } else if preview == "manga" || preview == "home_manga" {
                self.select(0)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    self.homeFeed.selectCategory(.manga, animated: false)
                }
            } else if preview == "home_novel" {
                self.select(0)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    self.homeFeed.selectCategory(.novel, animated: false)
                }
            } else if preview == "home_artists" {
                self.select(0)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    self.homeFeed.selectCategory(.artists, animated: false)
                }
            } else if preview == "ranking_spoiler" {
                PixAPRuntime.shared.settings.r18FilterRule = .mask
                self.select(1)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.rankingFeed.selectDemoModeKey("day_r18")
                }
            } else if preview == "ranking_manga" || preview == "ranking_novel" {
                self.select(1)
                let idx = preview == "ranking_novel" ? 2 : 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                    self.rankingFeed.selectDemoMedia(idx)
                }
            } else if preview == "feed_novel" || preview == "feed_watchlist" {
                self.select(2)
                let subIdx = preview == "feed_watchlist" ? 2 : 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                    self.quickViewFeed.selectDemoSubTab(subIdx)
                }
            } else if preview == "search_novel_tab" {
                self.select(3)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                    self.searchFeed.selectDemoDomain(2)
                }
            } else if preview == "search_result" || preview == "search_artists" || preview == "search_novels" {
                let vc = SearchResultViewController(word: "風景")
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(nav, animated: false)
                if preview == "search_artists" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        vc.selectDemoTab(3)
                    }
                } else if preview == "search_novels" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        vc.selectDemoTab(2)
                    }
                }
                if let scrollYStr = ProcessInfo.processInfo.environment["PIXAP_DEMO_SCROLL"],
                   let scrollY = Double(scrollYStr) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                        vc.scrollDemo(by: CGFloat(scrollY))
                    }
                }
            } else if preview == "quick_following" || preview == "quick_watchlist" {
                self.select(2)
                let subIndex = preview == "quick_watchlist" ? 2 : 3
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.quickViewFeed.selectDemoSubTab(subIndex)
                }
            } else if preview == "comments" {
                let commentsVC = ArtworkCommentsSheetController(
                    artworkID: 1,
                    translationContext: .none
                )
                let nav = UINavigationController(rootViewController: commentsVC)
                nav.view.backgroundColor = .clear
                if UIDevice.current.isPadOrMac {
                    let transition = PadBottomGlassSheetTransition(preferredWidth: 520)
                    self.demoCommentsTransition = transition
                    nav.modalPresentationStyle = .custom
                    nav.transitioningDelegate = transition
                } else {
                    nav.modalPresentationStyle = .pageSheet
                    if let sheet = nav.sheetPresentationController {
                        sheet.detents = [.medium(), .large()]
                        sheet.prefersGrabberVisible = true
                        sheet.prefersScrollingExpandsWhenScrolledToEdge = true
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.topMostPresenter().present(nav, animated: false)
                }
            } else if preview == "profile" {
                let uid = Int(ProcessInfo.processInfo.environment["PIXAP_DEMO_PROFILE_USER_ID"] ?? "") ?? 2
                let vc = UserProfileViewController(userId: uid)
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .overFullScreen
                self.topMostPresenter().present(nav, animated: false)
                if let tabStr = ProcessInfo.processInfo.environment["PIXAP_DEMO_PROFILE_TAB"],
                   let tabIdx = Int(tabStr) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        vc.selectDemoTab(tabIdx)
                    }
                }
                if ProcessInfo.processInfo.environment["PIXAP_DEMO_PROFILE_DETAIL"] == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                        vc.openDemoDetailSheet()
                    }
                }
                if let scrollStr = ProcessInfo.processInfo.environment["PIXAP_DEMO_SCROLL"],
                   let scrollY = Double(scrollStr) {
                    let revStep = Double(ProcessInfo.processInfo.environment["PIXAP_DEMO_SCROLL_REVERSE"] ?? "")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) {
                        vc.scrollDemo(to: CGFloat(scrollY), reverseStep: revStep.map { CGFloat($0) })
                    }
                }
            } else if preview == "login" {
                self.presentNativeLogin()
            } else if preview == "oobe" {
                self.presentNativeOOBE()
            } else if preview == "novel" {
                NovelPresenter.shared.present(from: self.topMostPresenter())
            } else if preview == "novel_reader" {
                NovelPresenter.shared.presentReader(novelId: 101, preloadedNovel: nil, from: self.topMostPresenter())
            } else if preview == "novel_reader_spread" || preview == "novel_reader_settings" || preview == "novel_reader_curl" {
                if preview == "novel_reader_spread" {
                    PixAPRuntime.shared.settings.novelReadingMode = "paged_two_col"
                } else {
                    PixAPRuntime.shared.settings.novelReadingMode = "paged"
                }
                if let styleEnv = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE_TURN_STYLE"], !styleEnv.isEmpty {
                    PixAPRuntime.shared.settings.novelPageTurnStyle = styleEnv
                } else if preview == "novel_reader_curl" {
                    PixAPRuntime.shared.settings.novelPageTurnStyle = "curl"
                }
                if ProcessInfo.processInfo.environment["PIXAP_DEMO_NOVEL_BILINGUAL"] == "1" {
                    PixAPRuntime.shared.settings.novelBilingualMode = true
                }
                if let themeEnv = ProcessInfo.processInfo.environment["PIXAP_DEMO_NOVEL_THEME"], !themeEnv.isEmpty {
                    PixAPRuntime.shared.settings.novelReaderTheme = themeEnv
                }
                if let fontEnv = ProcessInfo.processInfo.environment["PIXAP_DEMO_NOVEL_FONT"], !fontEnv.isEmpty {
                    PixAPRuntime.shared.settings.novelReaderFontFamily = fontEnv
                }
                let hideChrome = ProcessInfo.processInfo.environment["PIXAP_DEMO_HIDE_CHROME"] == "1"
                let useAlice = ProcessInfo.processInfo.environment["PIXAP_DEMO_NOVEL_ALICE"] == "1"
                let aliceSample = useAlice ? DebugNovelSamples.aliceInWonderlandJapanese() : nil
                let vc = NovelReaderViewController(
                    novelId: aliceSample?.novel.id ?? 101,
                    preloadedNovel: aliceSample?.novel,
                    startInReader: true,
                    startWithSettingsSheet: preview == "novel_reader_settings",
                    startWithChromeHidden: hideChrome,
                    ephemeralSample: aliceSample
                )
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(nav, animated: false)
            } else if preview == "novel_reading_settings" {
                PixAPRuntime.shared.settings.novelReadingMode = "paged"
                if let styleEnv = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE_TURN_STYLE"], !styleEnv.isEmpty {
                    PixAPRuntime.shared.settings.novelPageTurnStyle = styleEnv
                }
                if let themeEnv = ProcessInfo.processInfo.environment["PIXAP_DEMO_NOVEL_THEME"], !themeEnv.isEmpty {
                    PixAPRuntime.shared.settings.novelReaderTheme = themeEnv
                }
                self.moreModel.selected = SettingsDestination.novelReader.rawValue
                self.moreModel.path = [SettingsDestination.quality.rawValue, SettingsDestination.novelReader.rawValue]
                self.select(4)
            } else if preview == "quality_settings" {
                self.moreModel.selected = SettingsDestination.quality.rawValue
                self.moreModel.path = [SettingsDestination.quality.rawValue]
                self.select(4)
            } else if preview == "novel_series" {
                NovelPresenter.shared.presentSeries(seriesId: 201, from: self.topMostPresenter())
            } else if preview == "more_update" || preview == "more_update_detail" {
                UpdateManager.shared.setDebugSimulateUpdate(true)
                self.select(4)
                if preview == "more_update_detail" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        if let info = UpdateManager.shared.bannerUpdateInfo {
                            UpdateManager.shared.openDetails(for: info)
                        }
                    }
                }
            } else if preview == "about_update" || preview == "about_latest" || preview == "about_debug" {
                if preview == "about_update" {
                    UpdateManager.shared.setDebugSimulateUpdate(true)
                } else {
                    UpdateManager.shared.setDebugSimulateUpdate(false)
                }
                self.moreModel.selected = "about"
                self.moreModel.path = ["about"]
                self.select(4)
            } else if preview == "debug_oobe" {
                self.moreModel.presentOOBEPreviewWithoutMutatingData()
                let selectLang = ProcessInfo.processInfo.environment["PIXAP_DEMO_OOBE_SELECT_LANG"].flatMap(Int.init)
                let targetStep = ProcessInfo.processInfo.environment["PIXAP_DEMO_OOBE_STEP"].flatMap(Int.init)
                if selectLang != nil || targetStep != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        if let oobe = AppRootCoordinator.visibleViewController() as? NativeOOBEViewController {
                            if let selectLang {
                                oobe.model.selectLanguage(selectLang)
                            }
                            if let targetStep, oobe.model.steps.indices.contains(targetStep) {
                                oobe.model.step = targetStep
                            }
                        }
                    }
                }
            } else if preview == "debug_alice_novel" {
                self.moreModel.presentAliceNovelSample()
            } else if preview == "zoom_comic_guide" {
                PixAPRuntime.shared.settings.didShowComicTranslationPeekGuide = false
                let variant = ProcessInfo.processInfo.environment["PIXAP_DEMO_COMIC_GUIDE_VARIANT"] ?? "top"
                let bundledRef = DemoAssetBundle.canonicalAssetPath(index: 2)
                let (resolvedPath, resolvedUrl) = NativeCoreService.shared.resolveLocalOrRemote(bundledRef)
                let page = ArtworkDetailPayload.PageImage(
                    lowPreviewPath: resolvedPath,
                    lowPreviewUrl: resolvedUrl,
                    previewPath: resolvedPath,
                    previewUrl: resolvedUrl,
                    originalPath: resolvedPath,
                    originalUrl: resolvedUrl,
                    width: 1080,
                    height: 1520
                )
                let zoomVC = ArtworkZoomViewController(
                    pages: [page],
                    initialIndex: 0,
                    isBookmarked: false,
                    preferOriginal: false,
                    artworkID: 1,
                    isManga: true,
                    callbacks: ArtworkZoomViewController.Callbacks(
                        onSavePage: { _ in },
                        onToggleBookmark: { false },
                        onSharePage: { _, _ in }
                    )
                )
                zoomVC.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(zoomVC, animated: false)
                let blocks: [ImageTranslationBlock]
                switch variant {
                case "bottom":
                    blocks = [
                        ImageTranslationBlock(
                            id: 1,
                            normalizedRect: CGRect(x: 0.12, y: 0.12, width: 0.18, height: 0.12),
                            translatedText: "哇！",
                            originalText: "わっ！",
                            direction: .vertical,
                            kind: .bubble,
                            scale: .normal
                        ),
                        ImageTranslationBlock(
                            id: 2,
                            normalizedRect: CGRect(x: 0.46, y: 0.62, width: 0.36, height: 0.28),
                            translatedText: "今天放学后一起去天台看日落吧，风一定很舒服！",
                            originalText: "今日放課後に屋上で夕日を見ようよ！",
                            direction: .vertical,
                            kind: .bubble,
                            scale: .normal
                        ),
                    ]
                case "tilted":
                    blocks = [
                        ImageTranslationBlock(
                            id: 1,
                            normalizedRect: CGRect(x: 0.10, y: 0.72, width: 0.16, height: 0.10),
                            translatedText: "嗯？",
                            originalText: "ん？",
                            direction: .horizontal,
                            kind: .bubble,
                            scale: .normal
                        ),
                        ImageTranslationBlock(
                            id: 2,
                            normalizedRect: CGRect(x: 0.24, y: 0.20, width: 0.48, height: 0.24),
                            translatedText: "夏日晴空下的微风轻拂而来！",
                            originalText: "夏空の風が吹き抜ける！",
                            direction: .horizontal,
                            kind: .caption,
                            scale: .large,
                            angleDeg: -12
                        ),
                    ]
                case "tiny_only":
                    blocks = [
                        ImageTranslationBlock(
                            id: 1,
                            normalizedRect: CGRect(x: 0.78, y: 0.88, width: 0.05, height: 0.03),
                            translatedText: "1",
                            originalText: "1",
                            direction: .horizontal,
                            kind: .sfx,
                            scale: .small
                        ),
                    ]
                default:
                    blocks = [
                        ImageTranslationBlock(
                            id: 1,
                            normalizedRect: CGRect(x: 0.08, y: 0.74, width: 0.08, height: 0.05),
                            translatedText: "啪",
                            originalText: "パチ",
                            direction: .horizontal,
                            kind: .sfx,
                            scale: .small
                        ),
                        ImageTranslationBlock(
                            id: 2,
                            normalizedRect: CGRect(x: 0.10, y: 0.50, width: 0.22, height: 0.16),
                            translatedText: "真的吗？",
                            originalText: "本当なの？",
                            direction: .vertical,
                            kind: .bubble,
                            scale: .normal
                        ),
                        ImageTranslationBlock(
                            id: 3,
                            normalizedRect: CGRect(x: 0.54, y: 0.14, width: 0.34, height: 0.26),
                            translatedText: "海边的晴空真漂亮，我们再往前走一会儿吧！",
                            originalText: "海辺の青空がきれいだね、もう少し歩こう！",
                            direction: .vertical,
                            kind: .bubble,
                            scale: .normal
                        ),
                    ]
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
                    zoomVC.injectDemoTranslatedBlocksForSpotlightPreview(blocks, targetLanguage: .zhCN)
                }
            } else if ["sub_manager", "sub_empty", "sub_guide", "sub_editor", "sub_tag_picker", "sub_creator_picker", "sub_preview", "sub_dynamic", "sub_dynamic_empty"].contains(preview) {
                let rt = PixAPRuntime.shared
                let lang = rt.settings.language
                let acc = rt.activeAccountKey
                let scheme: ColorScheme? = rt.settings.themeMode == 1 ? .light : (rt.settings.themeMode == 2 ? .dark : nil)
                if preview == "sub_empty" || preview == "sub_dynamic_empty" {
                    try? rt.subscriptionListStore.clearAllLists(forAccountKey: acc)
                    _ = try? rt.subscriptionListStore.lists(forAccountKey: acc, defaultListName: "默认清单")
                } else {
                    try? rt.subscriptionListStore.clearAllLists(forAccountKey: acc)
                    let sampleIllustCovers = (0..<4).map { DemoAssetBundle.canonicalAssetPath(index: $0) }
                    let sampleNovelCover = DemoAssetBundle.canonicalAssetPath(index: 5)
                    let base = (try? rt.subscriptionListStore.lists(forAccountKey: acc, defaultListName: "默认清单"))?.first
                    if var first = base {
                        first.name = "风景与日常"
                        first.mode = .illust
                        first.tags = [
                            SubscriptionTagItem(rawName: "風景", displayName: "风景"),
                            SubscriptionTagItem(rawName: "青空", displayName: "蓝天"),
                        ]
                        first.creators = [
                            SubscriptionCreatorItem(
                                userId: 2,
                                name: "小鳥遊みお",
                                avatarURL: DemoGalleryCatalog.avatar(forArtistId: 2).primaryURLString
                            )
                        ]
                        _ = try? rt.subscriptionListStore.updateList(first, forAccountKey: acc)
                        _ = try? rt.subscriptionListStore.updateCoverURLsIfEligible(
                            listId: first.id,
                            forAccountKey: acc,
                            candidateURLs: sampleIllustCovers,
                            force: true
                        )
                    }
                    if let created = try? rt.subscriptionListStore.createList(
                        forAccountKey: acc,
                        name: "轻小说精选",
                        mode: .novel,
                        initialTags: [SubscriptionTagItem(rawName: "ファンタジー", displayName: "奇幻")]
                    ) {
                        _ = try? rt.subscriptionListStore.updateCoverURLsIfEligible(
                            listId: created.id,
                            forAccountKey: acc,
                            candidateURLs: [sampleNovelCover],
                            force: true
                        )
                    }
                }
                let lists = (try? rt.subscriptionListStore.lists(forAccountKey: acc, defaultListName: "默认清单")) ?? []
                let sampleList = lists.first ?? SubscriptionList(name: "默认清单")

                switch preview {
                case "sub_manager", "sub_empty":
                    self.moreModel.selected = SettingsDestination.subscriptions.rawValue
                    self.moreModel.path = [SettingsDestination.subscriptions.rawValue]
                    self.select(4)
                case "sub_guide":
                    self.moreModel.selected = SettingsDestination.subscriptions.rawValue
                    self.moreModel.path = [SettingsDestination.subscriptions.rawValue]
                    self.select(4)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        let hc = UIHostingController(rootView: SubscriptionGuideSheetView(language: lang, preferredColorScheme: scheme))
                        hc.modalPresentationStyle = UIDevice.current.userInterfaceIdiom == .pad ? .formSheet : .pageSheet
                        if let sheet = hc.sheetPresentationController {
                            sheet.prefersGrabberVisible = true
                        }
                        self.topMostPresenter().present(hc, animated: false)
                    }
                case "sub_editor":
                    let host = SubscriptionModalEditorHost(listId: sampleList.id, language: lang, preferredColorScheme: scheme)
                    let hc = UIHostingController(rootView: host)
                    hc.modalPresentationStyle = .fullScreen
                    self.topMostPresenter().present(hc, animated: false)
                case "sub_tag_picker":
                    let picker = SubscriptionTagPickerSheet(
                        initialTags: sampleList.tags + [
                            SubscriptionTagItem(rawName: "オリジナル", displayName: "原创"),
                            SubscriptionTagItem(rawName: "青空", displayName: "蓝天"),
                            SubscriptionTagItem(rawName: "海辺", displayName: "海边"),
                            SubscriptionTagItem(rawName: "背景", displayName: "背景"),
                            SubscriptionTagItem(rawName: "女の子", displayName: "女孩子"),
                            SubscriptionTagItem(rawName: "夏", displayName: "夏天"),
                        ],
                        excludingListId: sampleList.id,
                        mode: sampleList.mode,
                        accountKey: acc,
                        maxSelectableTags: 20,
                        language: lang,
                        preferredColorScheme: scheme
                    ) { _ in }
                    let hc = UIHostingController(rootView: picker)
                    hc.modalPresentationStyle = .fullScreen
                    self.topMostPresenter().present(hc, animated: false)
                case "sub_creator_picker":
                    let picker = SubscriptionCreatorPickerSheet(
                        initialCreators: sampleList.creators + [
                            SubscriptionCreatorItem(userId: 101, name: "凪咲ハル"),
                            SubscriptionCreatorItem(userId: 102, name: "白雪ミント"),
                            SubscriptionCreatorItem(userId: 103, name: "星野カエデ"),
                            SubscriptionCreatorItem(userId: 104, name: "水瀬アオイ"),
                        ],
                        maxSelectableCreators: 20,
                        language: lang,
                        preferredColorScheme: scheme
                    ) { _ in }
                    let hc = UIHostingController(rootView: picker)
                    hc.modalPresentationStyle = .fullScreen
                    self.topMostPresenter().present(hc, animated: false)
                case "sub_preview":
                    let previewView = NavigationStack {
                        SubscriptionPreviewContainerView(list: sampleList, language: lang, preferredColorScheme: scheme)
                    }
                    let hc = UIHostingController(rootView: previewView)
                    hc.modalPresentationStyle = .fullScreen
                    self.topMostPresenter().present(hc, animated: false)
                case "sub_dynamic", "sub_dynamic_empty":
                    self.select(2)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        self.quickViewFeed.selectSubscriptionsTabForDemo()
                    }
                default:
                    break
                }
            }

            if ProcessInfo.processInfo.environment["PIXAP_DEMO_NARROW"] == "1",
               let limits = self.view.window?.windowScene?.sizeRestrictions {
                limits.minimumSize = CGSize(width: 320, height: 480)
                limits.maximumSize = CGSize(width: 560, height: 1200)
            }
            if let direction = ProcessInfo.processInfo.environment["PIXAP_DEMO_ORIENTATION"] {
                self.view.window?.windowScene?.requestGeometryUpdate(.iOS(
                    interfaceOrientations: direction == "landscape" ? .landscapeRight : .portrait
                ))
            }

        }
    }
}
#endif
