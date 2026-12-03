import UIKit

extension ArtworkDetailViewController {

    // MARK: - Media Pages, Dynamic Per-Page Aspect Ratios, Progressive Tiers & Ugoira

    private func pagesSignature(for pages: [ArtworkDetailPayload.PageImage]) -> String {
        pages.map { "\($0.lowPreviewUrl ?? $0.lowPreviewPath ?? "")|\($0.previewUrl ?? $0.previewPath ?? "")" }
            .joined(separator: ";")
    }

    func renderMediaPages() {
        let pages = detail.pages.isEmpty
            ? [ArtworkDetailPayload.PageImage(previewPath: nil, previewUrl: nil, originalPath: nil, originalUrl: nil, width: detail.width, height: detail.height)]
            : detail.pages

        let newSig = pagesSignature(for: pages) + (detail.isUgoira ? "|u\(detail.ugoiraFrames?.count ?? 0)" : "")
        if newSig == renderedPagesKey && pageImageViews.count == pages.count {
            return
        }
        renderedPagesKey = newSig
        isPrimaryMediaIdle = false

        stopUgoira()
        ugoiraLoadGeneration += 1
        var preservedImages: [Int: UIImage] = [:]
        for (i, iv) in pageImageViews.enumerated() {
            if let img = iv.image {
                preservedImages[i] = img
            }
        }

        mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        mediaImageTokens.removeAll()
        pageLoadTokens.values.flatMap { $0 }.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        pageLoadTokens.removeAll()
        renderedPages = pages
        lastViewportWindowY = -.greatestFiniteMagnitude
        wasInDetailsZone = false
        pageImageViews.removeAll()
        pageContainers.removeAll()
        pageAspectConstraints.removeAll()
        pageLoadingBars.removeAll()
        pageLoadedTiers.removeAll()
        bottomEdgeReflectionView = nil
        bottomEdgeVisibleHeightConstraint = nil
        mediaStack.arrangedSubviews.forEach {
            mediaStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for (index, page) in pages.enumerated() {
            let isLastPage = index == pages.count - 1
            let container = UIView()
            container.backgroundColor = .tertiarySystemFill
            container.clipsToBounds = true
            container.layer.cornerRadius = 0
            container.isUserInteractionEnabled = true
            container.tag = index
            container.translatesAutoresizingMaskIntoConstraints = false

            // Only peek RAM cache for ratio estimation; NEVER trigger eager network loads for all pages!
            let pageMaxPx = detailMaxPixelDimension(for: page, at: index)
            let targetCached = NativeArtworkImageLoader.shared.cachedImage(
                path: page.previewPath,
                url: page.previewUrl,
                blurred: false,
                maxPixelDimension: pageMaxPx
            )
            let hasLowerTier = (page.lowPreviewPath?.isEmpty == false) || (page.lowPreviewUrl?.isEmpty == false)
            let lowerCached = hasLowerTier
                ? NativeArtworkImageLoader.shared.cachedImage(
                    path: page.lowPreviewPath,
                    url: page.lowPreviewUrl,
                    blurred: false,
                    maxPixelDimension: 1024
                )
                : nil
            let cardThumbCached: UIImage? = index == 0
                ? (preservedImages[0] ?? NativeArtworkImageLoader.shared.cachedBestAvailableImage(
                    path: initialCard.imagePath,
                    url: initialCard.imageUrl
                ))
                : preservedImages[index]

            if let immediateImg = targetCached ?? lowerCached ?? cardThumbCached,
               immediateImg.size.width > 1, immediateImg.size.height > 1 {
                let realRatio = min(max(immediateImg.size.height / immediateImg.size.width, 0.22), 5.0)
                measuredPageRatios[index] = realRatio
            }
            let clampedRatio = resolvedRatioForPage(at: index, page: page)

            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFit
            imageView.clipsToBounds = true
            imageView.backgroundColor = .clear
            imageView.isUserInteractionEnabled = false
            imageView.tag = index
            imageView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(imageView)

            let loadingBar = NonLinearHorizontalProgressBar(style: .spotlight)
            loadingBar.translatesAutoresizingMaskIntoConstraints = false
            loadingBar.isHidden = true
            container.addSubview(loadingBar)

            let aspectConstraint = container.heightAnchor.constraint(equalTo: container.widthAnchor, multiplier: clampedRatio)
            NSLayoutConstraint.activate([
                imageView.topAnchor.constraint(equalTo: container.topAnchor),
                imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                aspectConstraint,

                loadingBar.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                loadingBar.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                loadingBar.widthAnchor.constraint(equalToConstant: 96),
                loadingBar.heightAnchor.constraint(equalToConstant: 3.5),
            ])

            pageContainers[index] = container
            pageAspectConstraints[index] = aspectConstraint
            pageLoadingBars[index] = loadingBar

            // Lightweight translucent capsule (avoids 30-50 live UIBlurEffect compositor passes during scroll!)
            if pages.count > 1 {
                let pill = UIView()
                pill.backgroundColor = UIColor.black.withAlphaComponent(0.56)
                pill.translatesAutoresizingMaskIntoConstraints = false
                pill.clipsToBounds = true
                pill.layer.cornerRadius = 11
                pill.layer.cornerCurve = .continuous
                pill.isUserInteractionEnabled = false
                let label = UILabel()
                label.text = "\(index + 1) / \(pages.count)"
                label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
                label.textColor = .white
                label.translatesAutoresizingMaskIntoConstraints = false
                pill.addSubview(label)
                container.addSubview(pill)
                NSLayoutConstraint.activate([
                    pill.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                    pill.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
                    label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
                    label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
                    label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 4),
                    label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -4),
                ])
            }

            if detail.isUgoira && index == 0 {
                let playBtn = UIButton(type: .system)
                var cfg = UIButton.Configuration.glass()
                cfg.cornerStyle = .capsule
                cfg.image = UIImage(systemName: ugoiraPlaying ? "pause.fill" : "play.fill")
                cfg.baseForegroundColor = .white
                playBtn.configuration = cfg
                playBtn.applyLiquidGlassButtonStyle()
                playBtn.translatesAutoresizingMaskIntoConstraints = false
                playBtn.addTarget(self, action: #selector(toggleUgoiraPlayback), for: .touchUpInside)
                container.addSubview(playBtn)
                NSLayoutConstraint.activate([
                    playBtn.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
                    playBtn.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
                    playBtn.widthAnchor.constraint(equalToConstant: 40),
                    playBtn.heightAnchor.constraint(equalToConstant: 40),
                ])
                ugoiraPlayBadge = playBtn
            }

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleImageTap(_:)))
            container.addGestureRecognizer(tap)
            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleMediaPageLongPress(_:)))
            container.addGestureRecognizer(longPress)
            pageImageViews.append(imageView)

            if isLastPage {
                let wrapper = UIView()
                wrapper.backgroundColor = .clear
                wrapper.clipsToBounds = false
                wrapper.translatesAutoresizingMaskIntoConstraints = false

                let reflectionView = UIImageView()
                reflectionView.contentMode = .scaleToFill
                reflectionView.clipsToBounds = false
                reflectionView.isUserInteractionEnabled = false
                reflectionView.isHidden = isTwoColumnActive
                reflectionView.translatesAutoresizingMaskIntoConstraints = false

                wrapper.addSubview(reflectionView)
                wrapper.addSubview(container)

                let visibleHeight = wrapper.bottomAnchor.constraint(
                    equalTo: container.bottomAnchor,
                    constant: isTwoColumnActive ? 0 : 42
                )
                NSLayoutConstraint.activate([
                    container.topAnchor.constraint(equalTo: wrapper.topAnchor),
                    container.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                    container.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),

                    reflectionView.topAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
                    reflectionView.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                    reflectionView.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
                    reflectionView.heightAnchor.constraint(equalToConstant: 44),

                    visibleHeight,
                ])
                bottomEdgeReflectionView = reflectionView
                bottomEdgeVisibleHeightConstraint = visibleHeight
                mediaStack.addArrangedSubview(wrapper)
            } else {
                mediaStack.addArrangedSubview(container)
            }

            // Seed page 0 immediately from RAM cache for 0ms zoom-in frame fidelity.
            if index == 0, let seed = targetCached ?? lowerCached ?? cardThumbCached {
                let seedTier = targetCached != nil ? 3 : (lowerCached != nil ? 2 : 1)
                applyLoadedImage(seed, at: 0, tier: seedTier, tag: "seed", animated: false)
            }
        }

        if detail.isUgoira, let frames = detail.ugoiraFrames, !frames.isEmpty {
            loadUgoiraFrames(frames)
        }
        padLoadStage = isTwoColumnActive ? .stage1PrimaryPages : .stage3FullViewport
        schedulePadStageFallbackIfNeeded()
        updatePadLeftVerticalAlignment()
        updateJumpButtonState(animated: false)
        updateVisibleMediaPages(force: true)
        advancePadLoadStageIfReady()
        evaluatePrimaryMediaIdleIfNeeded()
    }

    /// Schedules a bounded safety transition for iPad's 3-stage pipeline so slow network
    /// on page 1/2 or the first 6 related works never stalls subsequent stages indefinitely.
    private func schedulePadStageFallbackIfNeeded() {
        padStageFallbackWorkItem?.cancel()
        padStageFallbackWorkItem = nil
        guard isTwoColumnActive, padLoadStage != .stage3FullViewport else { return }

        let delay: TimeInterval = padLoadStage == .stage1PrimaryPages ? 0.45 : 0.55
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isTwoColumnActive else { return }
            if self.padLoadStage == .stage1PrimaryPages {
                self.transitionPadLoadStage(to: .stage2LeadRelated)
            } else if self.padLoadStage == .stage2LeadRelated {
                self.transitionPadLoadStage(to: .stage3FullViewport)
            }
        }
        padStageFallbackWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func advancePadLoadStageIfReady() {
        guard isTwoColumnActive else { return }
        switch padLoadStage {
        case .stage1PrimaryPages:
            let primaryCount = min(2, renderedPages.count)
            guard primaryCount > 0 else {
                transitionPadLoadStage(to: .stage2LeadRelated)
                return
            }
            let ready = (0..<primaryCount).allSatisfy { idx in
                (pageLoadedTiers[idx] ?? 0) >= 2
            }
            if ready {
                transitionPadLoadStage(to: .stage2LeadRelated)
            }
        case .stage2LeadRelated:
            if relatedState == .empty {
                transitionPadLoadStage(to: .stage3FullViewport)
            } else if relatedState == .loaded && relatedMasonryView.areLeadCardsSettled(limit: 6) {
                transitionPadLoadStage(to: .stage3FullViewport)
            }
        case .stage3FullViewport:
            break
        }
    }

    private func transitionPadLoadStage(to next: PadLoadStage) {
        guard next.rawValue > padLoadStage.rawValue else { return }
        padLoadStage = next
        schedulePadStageFallbackIfNeeded()
        updateVisibleRelatedCards(force: true)
        if next == .stage3FullViewport {
            updateVisibleMediaPages(force: true)
        } else {
            advancePadLoadStageIfReady()
        }
    }

    /// Viewport-windowed multi-page loader & offscreen memory evictor:
    /// - On iPad Stage 1 & Stage 2: strictly prioritizes ONLY pages `0..<min(2, count)`
    ///   until the first 2 pages and lead 6 related cards settle (or the user actively
    ///   scrolls past page 1, which immediately promotes to Stage 3).
    /// - On iPad Stage 3: strictly loads ONLY `[firstVis ... lastVis + 1]` (plus `firstVis - 1`)
    ///   and evicts bitmaps > 2 pages away so multi-page NSFW browsing stays locked at 120fps.
    /// - On iPhone: loads `[firstVis - 1 ... lastVis + 2]`, cancels intermediate pages on
    ///   jump-to-info, and skips redundant rescans once inside the details/related zone.
    func updateVisibleMediaPages(force: Bool = false, prioritizeLastPage: Bool = false) {
        let count = renderedPages.count
        guard count > 0, pageImageViews.count == count else { return }

        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let offsetY = activeScroll.contentOffset.y

        // Once scrolled completely past all artwork pages into the caption/related zone on
        // single-column layout, keep the last 2 pages resident and skip redundant per-80pt
        // scans/evictions so scrolling inside the details & related area stays locked at 120fps.
        let mediaHeight = mediaStack.bounds.height
        let inDetailsZone = !isTwoColumnActive && !isJumpingToDetails && mediaHeight > 20 && offsetY > mediaHeight + 120
        if inDetailsZone && wasInDetailsZone && !force {
            return
        }
        if !force && abs(offsetY - lastViewportWindowY) < 80 {
            return
        }
        lastViewportWindowY = offsetY
        wasInDetailsZone = inDetailsZone

        let viewportH = max(activeScroll.bounds.height, view.bounds.height, 600)
        let visMinY = offsetY
        let visMaxY = offsetY + viewportH
        let useLongMangaWindow = count > 8
        let loadMinY = visMinY - viewportH * 1.8
        let loadMaxY = visMaxY + viewportH * 1.8
        let evictMinY = visMinY - viewportH * 3.5
        let evictMaxY = visMaxY + viewportH * 3.5

        var desiredLoad = Set<Int>()
        var keepResident = Set<Int>()
        var visibleNow = Set<Int>()

        if isJumpingToDetails {
            // Cancel every intermediate page; keep ONLY last page!
            let lastIdx = count - 1
            desiredLoad.insert(lastIdx)
            keepResident.insert(lastIdx)
            visibleNow.insert(lastIdx)
        } else {
            var firstVis: Int?
            var lastVis: Int?
            var windowLoadIndices = Set<Int>()
            var windowResidentIndices = Set<Int>()

            for idx in 0..<count {
                guard let container = pageContainers[idx] else { continue }
                let hostView = (idx == count - 1) ? (container.superview ?? container) : container
                let frame = hostView.frame
                // Before first layout pass, frames are zero -> default to page 0..1.
                if frame.height <= 1 {
                    if idx <= 1 {
                        firstVis = firstVis ?? 0
                        lastVis = max(lastVis ?? 0, idx)
                        windowLoadIndices.insert(idx)
                        windowResidentIndices.insert(idx)
                    }
                    continue
                }
                if frame.maxY >= visMinY && frame.minY <= visMaxY {
                    firstVis = firstVis ?? idx
                    lastVis = idx
                    visibleNow.insert(idx)
                }
                if useLongMangaWindow {
                    if frame.maxY >= evictMinY && frame.minY <= evictMaxY {
                        windowResidentIndices.insert(idx)
                    }
                    if frame.maxY >= loadMinY && frame.minY <= loadMaxY {
                        windowLoadIndices.insert(idx)
                    }
                }
            }

            // If the user actively scrolls past page 1 on iPad, promote to Stage 3 immediately
            // so scrolling is never starved waiting for related cards.
            if isTwoColumnActive && padLoadStage != .stage3FullViewport, let lv = lastVis, lv >= 2 {
                padLoadStage = .stage3FullViewport
                padStageFallbackWorkItem?.cancel()
                padStageFallbackWorkItem = nil
                updateVisibleRelatedCards(force: true)
            }

            if isTwoColumnActive && padLoadStage != .stage3FullViewport {
                // Stage 1 / Stage 2 on iPad: strictly first 2 artwork pages only!
                let cap = min(count - 1, 1)
                for i in 0...cap {
                    desiredLoad.insert(i)
                    keepResident.insert(i)
                    visibleNow.insert(i)
                }
            } else if let fv = firstVis, let lv = lastVis {
                if useLongMangaWindow {
                    // Long multi-page manga (> 8 pages): strict viewport-distance sliding window.
                    // Load within ±1.8x viewport height (bounded to at most fv-2...lv+3 to prevent
                    // concurrent bursts on tiny panels) and evict bitmaps outside ±3.5x viewport height,
                    // preserving exact measured aspect constraints so scroll position never jumps.
                    let clampedLow = max(0, fv - 2)
                    let clampedHigh = min(count - 1, lv + 3)
                    for idx in windowLoadIndices where idx >= clampedLow && idx <= clampedHigh {
                        desiredLoad.insert(idx)
                    }
                    for idx in fv...lv {
                        desiredLoad.insert(idx)
                    }
                    keepResident.formUnion(windowResidentIndices)
                    keepResident.formUnion(desiredLoad)
                } else {
                    let loadLow = max(0, fv - 1)
                    let loadHigh = min(count - 1, lv + (isTwoColumnActive ? 1 : 2))
                    for i in loadLow...loadHigh { desiredLoad.insert(i) }

                    let evictRadius = isTwoColumnActive ? 2 : 3
                    let residentLow = max(0, fv - evictRadius)
                    let residentHigh = min(count - 1, lv + evictRadius)
                    for i in residentLow...residentHigh { keepResident.insert(i) }
                }
            } else {
                // Scrolled into details/related section below all media pages -> keep last page only!
                let lastIdx = count - 1
                desiredLoad.insert(lastIdx)
                keepResident.insert(lastIdx)
                if lastIdx > 0 { keepResident.insert(lastIdx - 1) }
            }

            if prioritizeLastPage {
                desiredLoad.insert(count - 1)
                keepResident.insert(count - 1)
            }
        }

        // 1) Cancel in-flight loads outside `desiredLoad`, and evict bitmaps outside `keepResident`.
        for idx in 0..<count {
            if !desiredLoad.contains(idx) {
                cancelPageLoads(at: idx)
                pageLoadingBars[idx]?.stopAnimating(animated: false)
                pageLoadingBars[idx]?.isHidden = true
            }
            if !keepResident.contains(idx) {
                let iv = pageImageViews[idx]
                if iv.image != nil {
                    iv.image = nil
                    iv.alpha = 0
                    pageContainers[idx]?.backgroundColor = .tertiarySystemFill
                    pageLoadedTiers[idx] = 0
                }
            }
        }

        // 2) Ensure pages in `desiredLoad` are populated (from RAM cache or network).
        // Load currently visible pages first, then lookahead neighbors.
        let orderedTargets = desiredLoad.sorted { lhs, rhs in
            let lVis = visibleNow.contains(lhs)
            let rVis = visibleNow.contains(rhs)
            if lVis != rVis { return lVis }
            if prioritizeLastPage {
                if lhs == count - 1 { return true }
                if rhs == count - 1 { return false }
            }
            return lhs < rhs
        }

        for idx in orderedTargets {
            ensurePageLoaded(at: idx, highPriority: visibleNow.contains(idx) || (prioritizeLastPage && idx == count - 1))
        }
        evaluatePrimaryMediaIdleIfNeeded()
    }

    private func cancelPageLoads(at index: Int) {
        if let tokens = pageLoadTokens.removeValue(forKey: index) {
            tokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        }
    }

    /// Caps detail-column decoded bitmap dimensions to ~1.5x the column pixel width
    /// (preserving full original resolution for `ArtworkZoomViewController` while keeping
    /// 100-page manga memory footprint bounded). Ultra-tall vertical strips (`ratio > 2.4`)
    /// opt out of downsampling so small horizontal text stays razor sharp.
    private func detailMaxPixelDimension(for page: ArtworkDetailPayload.PageImage, at index: Int) -> CGFloat? {
        let ratio = resolvedRatioForPage(at: index, page: page)
        guard ratio <= 2.4 else { return nil }
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let fallbackColW: CGFloat = isTwoColumnActive
            ? max(360, view.bounds.width * 0.56)
            : max(360, view.bounds.width)
        let columnWidthPt = activeScroll.bounds.width > 20 ? activeScroll.bounds.width : fallbackColW
        let scale = max(traitCollection.displayScale, 2.0)
        let targetWidthPx = columnWidthPt * scale * 1.5
        let targetMaxSide = ceil(targetWidthPx * max(1.0, min(ratio, 1.5)))
        return min(2560, max(1440, targetMaxSide))
    }

    private func ensurePageLoaded(at index: Int, highPriority: Bool) {
        guard renderedPages.indices.contains(index),
              pageImageViews.indices.contains(index) else { return }

        let imageView = pageImageViews[index]
        let currentTier = pageLoadedTiers[index] ?? 0
        if currentTier >= 3 && imageView.image != nil {
            return
        }
        // Already fetching this page
        if !(pageLoadTokens[index]?.isEmpty ?? true) && imageView.image != nil {
            return
        }

        let page = renderedPages[index]
        let loadingBar = pageLoadingBars[index]
        let pageMaxPx = detailMaxPixelDimension(for: page, at: index)

        let targetCached = NativeArtworkImageLoader.shared.cachedImage(
            path: page.previewPath,
            url: page.previewUrl,
            blurred: false,
            maxPixelDimension: pageMaxPx
        )
        if let targetCached {
            cancelPageLoads(at: index)
            applyLoadedImage(targetCached, at: index, tier: 3, tag: "target", animated: false)
            return
        }

        let hasLowerTier = (page.lowPreviewPath?.isEmpty == false) || (page.lowPreviewUrl?.isEmpty == false)
        let lowerCached = hasLowerTier
            ? NativeArtworkImageLoader.shared.cachedImage(
                path: page.lowPreviewPath,
                url: page.lowPreviewUrl,
                blurred: false,
                maxPixelDimension: 1024
            )
            : nil

        if let lowerCached, currentTier < 2 {
            applyLoadedImage(lowerCached, at: index, tier: 2, tag: "low", animated: false)
        } else if index == 0, currentTier < 1,
                  let thumb = NativeArtworkImageLoader.shared.cachedBestAvailableImage(
                    path: initialCard.imagePath,
                    url: initialCard.imageUrl
                  ) {
            applyLoadedImage(thumb, at: index, tier: 1, tag: "thumb", animated: false)
        } else if imageView.image == nil {
            loadingBar?.isHidden = false
            loadingBar?.startAnimating()
        }

        guard pageLoadTokens[index]?.isEmpty ?? true else { return }
        var tokens: [UUID] = []

        let targetEqualsLower = (page.lowPreviewPath == page.previewPath && page.lowPreviewUrl == page.previewUrl)
        if hasLowerTier && !targetEqualsLower && (pageLoadedTiers[index] ?? 0) < 2 {
            if let lowToken = NativeArtworkImageLoader.shared.loadImage(
                path: page.lowPreviewPath,
                url: page.lowPreviewUrl,
                blurred: false,
                priority: highPriority,
                maxPixelDimension: 1024,
                completion: { [weak self] image in
                    guard let self, let image else { return }
                    self.applyLoadedImage(image, at: index, tier: 2, tag: "low", animated: true)
                }
            ) {
                tokens.append(lowToken)
            }
        }

        if let targetToken = NativeArtworkImageLoader.shared.loadImage(
            path: page.previewPath,
            url: page.previewUrl,
            blurred: false,
            priority: highPriority,
            maxPixelDimension: pageMaxPx,
            completion: { [weak self] image in
                guard let self else { return }
                self.pageLoadTokens.removeValue(forKey: index)
                if let image {
                    self.applyLoadedImage(image, at: index, tier: 3, tag: "target", animated: true)
                }
                self.evaluatePrimaryMediaIdleIfNeeded()
            }
        ) {
            tokens.append(targetToken)
        }

        if !tokens.isEmpty {
            isPrimaryMediaIdle = false
            pageLoadTokens[index] = tokens
        }
    }

    // 用户决策：详情页邻页预取严格让位于本页（尤其多图作品），仅在本页首屏/可见图片加载空闲后轻量预取 1 个邻页的首图预览，禁止过度预载。
    func evaluatePrimaryMediaIdleIfNeeded() {
        let count = renderedPages.count
        let expectedCount = max(1, detail.expectedPageCount ?? count)
        guard count > 0,
              count >= expectedCount,
              pageImageViews.count == count,
              pageLoadTokens.isEmpty,
              mediaImageTokens.isEmpty else {
            isPrimaryMediaIdle = false
            return
        }

        let settled: Bool
        if count == 1 {
            settled = (pageLoadedTiers[0] ?? 0) >= 3 && pageImageViews[0].image != nil
        } else {
            let visibleIndices = currentVisibleMediaPageIndices()
            let requiredIndices = visibleIndices.isEmpty ? [count - 1] : visibleIndices
            settled = requiredIndices.allSatisfy { idx in
                guard pageImageViews.indices.contains(idx) else { return false }
                return (pageLoadedTiers[idx] ?? 0) >= 3 && pageImageViews[idx].image != nil
            }
        }

        if settled {
            if !isPrimaryMediaIdle {
                isPrimaryMediaIdle = true
                onPrimaryMediaIdle?()
            }
        } else {
            isPrimaryMediaIdle = false
        }
    }

    private func currentVisibleMediaPageIndices() -> [Int] {
        let count = renderedPages.count
        guard count > 0 else { return [] }
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let offsetY = activeScroll.contentOffset.y
        let viewportH = max(activeScroll.bounds.height, view.bounds.height, 600)
        let visMinY = offsetY
        let visMaxY = offsetY + viewportH

        var visible: [Int] = []
        var anyLaidOut = false
        for idx in 0..<count {
            guard let container = pageContainers[idx] else { continue }
            let hostView = (idx == count - 1) ? (container.superview ?? container) : container
            let frame = hostView.frame
            guard frame.height > 1 else { continue }
            anyLaidOut = true
            if frame.maxY >= visMinY && frame.minY <= visMaxY {
                visible.append(idx)
            }
        }
        if !anyLaidOut {
            let cap = min(count - 1, 1)
            return Array(0...cap)
        }
        return visible
    }

    private func applyLoadedImage(_ img: UIImage, at index: Int, tier: Int, tag: String, animated: Bool) {
        guard pageImageViews.indices.contains(index) else { return }
        let currentTier = pageLoadedTiers[index] ?? 0
        guard tier >= currentTier else { return }
        pageLoadedTiers[index] = tier

        let imageView = pageImageViews[index]
        let container = pageContainers[index]
        let loadingBar = pageLoadingBars[index]

        loadingBar?.stopAnimating(animated: animated)
        loadingBar?.isHidden = true
        container?.backgroundColor = .clear
        imageView.setArtworkImage(img, animated: animated, duration: 0.20)
        updatePageAspectRatioIfNeeded(at: index, for: img)

        if index == renderedPages.count - 1, !isTwoColumnActive, let edgeView = bottomEdgeReflectionView {
            NativeArtworkImageLoader.shared.loadBottomEdgeReflection(
                from: img,
                cacheIdentifier: "prog4-\(artworkID)-\(index)-\(tag)"
            ) { [weak edgeView] reflected in
                guard let edgeView, let reflected else { return }
                edgeView.setArtworkImage(reflected, animated: animated, duration: 0.20)
            }
        }
        if index == 0 {
            extractPaletteIfNeeded(from: img)
            updatePadAmbientGlow(from: img, animated: animated)
        }
        if isTwoColumnActive && index < 2 && padLoadStage == .stage1PrimaryPages {
            advancePadLoadStageIfReady()
        }
    }

    /// Dynamically adapts each page's height constraint to its actual loaded image aspect
    /// ratio WITHOUT causing vertical scroll jumps when pages above/at the top edge settle.
    private func updatePageAspectRatioIfNeeded(at index: Int, for image: UIImage) {
        guard image.size.width > 1, image.size.height > 1,
              let container = pageContainers[index] else { return }

        let actualRatio = min(max(image.size.height / image.size.width, 0.22), 5.0)
        let hadMeasuredRatio = measuredPageRatios[index] != nil
        let previousRatio = measuredPageRatios[index] ?? pageAspectConstraints[index]?.multiplier ?? actualRatio
        let threshold: CGFloat = hadMeasuredRatio ? 0.025 : 0.01
        guard abs(actualRatio - previousRatio) > threshold || pageAspectConstraints[index] == nil else {
            return
        }

        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let oldHeight = container.bounds.height
        let hostView = (index == renderedPages.count - 1) ? (container.superview ?? container) : container
        let hostMinY = hostView.frame.minY
        let shouldCompensateOffset = oldHeight > 1 && hostMinY < activeScroll.contentOffset.y + 4

        measuredPageRatios[index] = actualRatio
        UIView.performWithoutAnimation {
            if let oldConstraint = pageAspectConstraints[index] {
                oldConstraint.isActive = false
            }
            let nextConstraint = container.heightAnchor.constraint(equalTo: container.widthAnchor, multiplier: actualRatio)
            nextConstraint.isActive = true
            pageAspectConstraints[index] = nextConstraint

            if shouldCompensateOffset && container.bounds.width > 1 {
                let newHeight = container.bounds.width * actualRatio
                let delta = newHeight - oldHeight
                if abs(delta) > 0.5 {
                    activeScroll.layoutIfNeeded()
                    activeScroll.contentOffset.y += delta
                }
            }
        }

        if index == 0 {
            applyLandscapeTopSafeInsetIfNeeded()
        }
        if isTwoColumnActive {
            updatePadLeftVerticalAlignment()
        }
        updateJumpButtonState(animated: false)
    }

    // MARK: - Dynamic Theme Palette (Extracted from First Page)

    private func extractPaletteIfNeeded(from image: UIImage) {
        guard !didExtractPalette else { return }
        didExtractPalette = true
        NativeArtworkImageLoader.shared.extractArtworkPalette(
            from: image,
            cacheIdentifier: "\(artworkID)"
        ) { [weak self] palette in
            guard let self else { return }
            guard palette != self.currentPalette else { return }
            self.currentPalette = palette
            self.applyDynamicPalette(animated: true)
        }
    }

    func applyDynamicPalette(animated: Bool) {
        let palette = currentPalette
        let applyBlock = {
            self.infoCardTintView.backgroundColor = palette.infoCardTintOverlay
            self.authorCard.backgroundColor = palette.authorCardBackground
            self.authorCard.layer.borderColor = palette.authorCardBorder.resolvedColor(with: self.traitCollection).cgColor
            self.seriesBannerView.applyPalette(palette, traitCollection: self.traitCollection)
            self.metadataBadgesView.applyPalette(palette, traitCollection: self.traitCollection)
            self.tagsContainer.applyPalette(palette, traitCollection: self.traitCollection)
            self.updateFollowAppearance()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled && view.window != nil {
            UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                applyBlock()
            }
        } else {
            applyBlock()
        }
    }

    private func loadUgoiraFrames(_ frames: [ArtworkDetailPayload.UgoiraFrame]) {
        ugoiraLoadGeneration += 1
        let gen = ugoiraLoadGeneration
        var loaded = Array<UIImage?>(repeating: nil, count: frames.count)
        var remaining = frames.count
        let frameMaxPx: CGFloat = 1440

        for (i, frame) in frames.enumerated() {
            if let token = NativeArtworkImageLoader.shared.loadImage(
                path: frame.path,
                url: frame.url,
                priority: true,
                maxPixelDimension: frameMaxPx,
                completion: { [weak self] image in
                    guard let self, self.ugoiraLoadGeneration == gen else { return }
                    loaded[i] = image
                    remaining -= 1
                    guard remaining == 0 else { return }
                    self.mediaImageTokens.removeAll()
                    let images = loaded.compactMap { $0 }
                    guard images.count >= 2 else {
                        self.evaluatePrimaryMediaIdleIfNeeded()
                        return
                    }
                    self.ugoiraImages = images
                    self.ugoiraDelays = frames.prefix(images.count).map { max(0.03, TimeInterval($0.delayMs) / 1000.0) }
                    self.ugoiraIndex = 0
                    if self.ugoiraPlaying && self.view.window != nil {
                        self.scheduleNextUgoiraFrame()
                    }
                    self.evaluatePrimaryMediaIdleIfNeeded()
                }
            ) {
                mediaImageTokens.append(token)
            }
        }
    }

    func scheduleNextUgoiraFrame() {
        ugoiraTimer?.invalidate()
        guard ugoiraPlaying, !ugoiraImages.isEmpty, let firstImageView = pageImageViews.first else { return }
        firstImageView.image = ugoiraImages[ugoiraIndex]
        let delay = ugoiraDelays.indices.contains(ugoiraIndex) ? ugoiraDelays[ugoiraIndex] : 0.1
        ugoiraIndex = (ugoiraIndex + 1) % ugoiraImages.count
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.scheduleNextUgoiraFrame()
        }
        RunLoop.main.add(timer, forMode: .common)
        ugoiraTimer = timer
    }

    func stopUgoira() {
        ugoiraTimer?.invalidate()
        ugoiraTimer = nil
    }

    @objc private func toggleUgoiraPlayback() {
        ugoiraPlaying.toggle()
        var cfg = ugoiraPlayBadge?.configuration
        cfg?.image = UIImage(systemName: ugoiraPlaying ? "pause.fill" : "play.fill")
        ugoiraPlayBadge?.configuration = cfg
        if ugoiraPlaying {
            scheduleNextUgoiraFrame()
        } else {
            stopUgoira()
        }
    }
}
