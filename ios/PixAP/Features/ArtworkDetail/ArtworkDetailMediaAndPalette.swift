import ImageIO
import PixAPCore
import UIKit

extension ArtworkDetailViewController {

    // MARK: - Media Pages, Dynamic Per-Page Aspect Ratios, Progressive Tiers & Ugoira

    func hasReadyMediaPages(count: Int) -> Bool {
        guard count > 0 else { return false }
        if let host = virtualizedPagesHost {
            return host.pageCount == count
        }
        return pageImageViews.count == count
    }

    func mediaPageImageView(at index: Int) -> UIImageView? {
        if let host = virtualizedPagesHost {
            return host.mountedSlots[index]?.imageView
        }
        return pageImageViews.indices.contains(index) ? pageImageViews[index] : nil
    }

    private func cachedSeedForPage(
        _ page: ArtworkDetailPayload.PageImage,
        at index: Int,
        preserved: [Int: UIImage]
    ) -> (img: UIImage, tier: Int)? {
        let isPlaceholderOrCropped = !didCompleteDetailFetch
            || ArtworkDetailPayload.isCroppedSquareThumbnail(path: page.previewPath, url: page.previewUrl)
        let pageMaxPx = detailMaxPixelDimension(for: page, at: index)
        if let target = NativeArtworkImageLoader.shared.cachedImage(
            path: page.previewPath, url: page.previewUrl, blurred: false, maxPixelDimension: pageMaxPx
        ) {
            return (target, isPlaceholderOrCropped ? 1 : 3)
        }
        let hasLower = (page.lowPreviewPath?.isEmpty == false) || (page.lowPreviewUrl?.isEmpty == false)
        if hasLower, let lower = NativeArtworkImageLoader.shared.cachedImage(
            path: page.lowPreviewPath, url: page.lowPreviewUrl, blurred: false, maxPixelDimension: 1024
        ) {
            return (lower, isPlaceholderOrCropped ? 1 : 2)
        }
        // Preserved bitmap belongs to a previous page signature (e.g. card thumb before full detail arrived):
        // always seed at Tier 1 so `ensurePageLoaded` still fetches the full detail tier.
        if let prev = preserved[index] {
            return (prev, 1)
        }
        if index == 0, let thumb = NativeArtworkImageLoader.shared.cachedBestAvailableImage(
            path: initialCard.imagePath, url: initialCard.imageUrl
        ) {
            return (thumb, 1)
        }
        return nil
    }

    private func pagesSignature(for pages: [ArtworkDetailPayload.PageImage]) -> String {
        pages.map { "\($0.lowPreviewUrl ?? $0.lowPreviewPath ?? "")|\($0.previewUrl ?? $0.previewPath ?? "")" }
            .joined(separator: ";")
    }

    func renderMediaPages() {
        let pages = detail.pages.isEmpty
            ? [ArtworkDetailPayload.PageImage(previewPath: nil, previewUrl: nil, originalPath: nil, originalUrl: nil, width: detail.width, height: detail.height)]
            : detail.pages

        let newSig = pagesSignature(for: pages)
            + (detail.isUgoira ? "|u1" : "|u0")
            + (didCompleteDetailFetch ? "|f1" : "|f0")
        if newSig == renderedPagesKey && renderedPages.count == pages.count && hasReadyMediaPages(count: pages.count) {
            return
        }
        renderedPagesKey = newSig
        isPrimaryMediaIdle = false

        pauseUgoiraForLifecycle()
        var preservedImages: [Int: UIImage] = [:]
        if let oldHost = virtualizedPagesHost {
            for (i, slot) in oldHost.mountedSlots {
                if let img = slot.imageView.image {
                    preservedImages[i] = img
                }
            }
            oldHost.clearAllMountedSlots()
            virtualizedPagesHost = nil
        } else {
            for (i, iv) in pageImageViews.enumerated() {
                if let img = iv.image {
                    preservedImages[i] = img
                }
            }
        }

        mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        mediaImageTokens.removeAll()
        pageLoadTokens.values.flatMap { $0 }.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        pageLoadTokens.removeAll()
        pageFailedIndices.removeAll()
        pageRetryButtons.removeAll()
        let previousPages = renderedPages
        renderedPages = pages
        lastViewportWindowY = -.greatestFiniteMagnitude
        wasInDetailsZone = false
        let previousLoadedTiers = pageLoadedTiers
        if didCompleteDetailFetch {
            // Drop any Tier 1 thumbnail-derived ratio (and page 0 ratio if its URL changed from the card
            // placeholder) once server dimensions have arrived so cropped 1:1 seeds never override truth.
            for idx in Array(measuredPageRatios.keys) where (previousLoadedTiers[idx] ?? 0) < 2 {
                measuredPageRatios.removeValue(forKey: idx)
            }
            if previousPages.first?.previewUrl != pages.first?.previewUrl
                || previousPages.first?.previewPath != pages.first?.previewPath {
                measuredPageRatios.removeValue(forKey: 0)
            }
        }
        let isCroppedSquareCardThumb = ArtworkDetailPayload.isCroppedSquareThumbnail(
            path: initialCard.imagePath,
            url: initialCard.imageUrl
        )
        pageImageViews.removeAll()
        pageContainers.removeAll()
        pageAspectConstraints.removeAll()
        pageLoadingBars.removeAll()
        pageLoadedTiers.removeAll()
        bottomEdgeReflectionView = nil
        bottomEdgeVisibleHeightConstraint = nil
        bottomEdgeReflectionAppliedKey = nil
        mediaStack.arrangedSubviews.forEach {
            mediaStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        // Long multi-page manga (> 8 pages): use frame-positioned viewport pooling so opening a
        // 50–200 page manga creates 1 host view instead of 100 containers and ~1500 Auto Layout constraints.
        if pages.count > 8 && !detail.isUgoira {
            let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
            let fallbackW: CGFloat = isTwoColumnActive
                ? max(360, view.bounds.width * 0.56)
                : max(360, view.bounds.width)
            let initialW = activeScroll.bounds.width > 20 ? activeScroll.bounds.width : fallbackW

            var ratios: [CGFloat] = []
            ratios.reserveCapacity(pages.count)
            var page0Seed: (img: UIImage, tier: Int)?
            for (index, page) in pages.enumerated() {
                if index == 0 {
                    if let seed = cachedSeedForPage(page, at: 0, preserved: preservedImages),
                       seed.img.size.width > 1, seed.img.size.height > 1 {
                        if seed.tier >= 2 || (!didCompleteDetailFetch && !isCroppedSquareCardThumb) {
                            measuredPageRatios[0] = min(max(seed.img.size.height / seed.img.size.width, 0.22), 5.0)
                        }
                        page0Seed = seed
                    }
                } else if let prevImg = preservedImages[index], prevImg.size.width > 1, prevImg.size.height > 1 {
                    measuredPageRatios[index] = min(max(prevImg.size.height / prevImg.size.width, 0.22), 5.0)
                }
                ratios.append(resolvedRatioForPage(at: index, page: page))
            }

            let host = VirtualizedMangaPagesHostView()
            host.makeSlotGestures = { [weak self] slot in
                guard let self else { return }
                slot.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.handleImageTap(_:))))
                self.attachDirectDownloadLongPress(to: slot)
                slot.addInteraction(UIContextMenuInteraction(delegate: self))
            }
            host.onLayoutWidthDidChange = { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    self?.updateVisibleMediaPages(force: true)
                }
            }
            host.configure(ratios: ratios, initialWidth: initialW, showsBottomReflection: !isTwoColumnActive)
            virtualizedPagesHost = host
            bottomEdgeReflectionView = host.bottomReflectionView
            mediaStack.addArrangedSubview(host)

            host.syncMountedWindow(
                Set(0..<min(2, pages.count)),
                onWillRecycle: { _ in },
                onDidMount: { [weak self] idx, slot in
                    self?.pageContainers[idx] = slot
                    self?.pageLoadingBars[idx] = slot.loadingBar
                }
            )
            if let seed = page0Seed {
                applyLoadedImage(seed.img, at: 0, tier: seed.tier, tag: "seed", animated: false)
            }
        } else {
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
            let pageSeed = cachedSeedForPage(page, at: index, preserved: preservedImages)
            if let seed = pageSeed, seed.img.size.width > 1, seed.img.size.height > 1 {
                if seed.tier >= 2 || index > 0 || (!didCompleteDetailFetch && !isCroppedSquareCardThumb) {
                    measuredPageRatios[index] = min(max(seed.img.size.height / seed.img.size.width, 0.22), 5.0)
                }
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

            container.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleImageTap(_:))))
            attachDirectDownloadLongPress(to: container)
            container.addInteraction(UIContextMenuInteraction(delegate: self))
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
            if index == 0, let seed = pageSeed {
                applyLoadedImage(seed.img, at: 0, tier: seed.tier, tag: "seed", animated: false)
            }
        }
        }

        if detail.isUgoira {
            if !loadedUgoiraFrames.isEmpty {
                configureUgoiraPlayer(with: loadedUgoiraFrames)
            } else if let frames = detail.ugoiraFrames, !frames.isEmpty {
                loadedUgoiraFrames = frames
                configureUgoiraPlayer(with: frames)
            }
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
                (pageLoadedTiers[idx] ?? 0) >= 2 || pageFailedIndices.contains(idx)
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
        guard hasReadyMediaPages(count: count) else { return }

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
            // Keep currently on-screen pages resident until jump lands to avoid white flash; only fetch last page.
            let lastIdx = count - 1
            desiredLoad.insert(lastIdx); keepResident.insert(lastIdx); visibleNow.insert(lastIdx)
            if let host = virtualizedPagesHost {
                let lo = host.convert(CGPoint(x: 0, y: visMinY), from: activeScroll).y
                let hi = host.convert(CGPoint(x: 0, y: visMaxY), from: activeScroll).y
                if let range = host.visiblePageRange(minY: lo, maxY: hi) { keepResident.formUnion(range) }
            } else {
                for idx in 0..<count {
                    guard let c = pageContainers[idx] else { continue }
                    let f = ((idx == count - 1) ? (c.superview ?? c) : c).frame
                    if f.height > 1 && f.maxY >= visMinY && f.minY <= visMaxY { keepResident.insert(idx) }
                }
            }
        } else {
            var firstVis: Int?
            var lastVis: Int?
            var windowLoadIndices = Set<Int>()
            var windowResidentIndices = Set<Int>()

            if let host = virtualizedPagesHost {
                let localVisMinY = host.convert(CGPoint(x: 0, y: visMinY), from: activeScroll).y
                let localVisMaxY = host.convert(CGPoint(x: 0, y: visMaxY), from: activeScroll).y
                if let range = host.visiblePageRange(minY: localVisMinY, maxY: localVisMaxY) {
                    firstVis = range.lowerBound
                    lastVis = range.upperBound
                    for idx in range { visibleNow.insert(idx) }
                }
                if useLongMangaWindow {
                    let lLo = host.convert(CGPoint(x: 0, y: loadMinY), from: activeScroll).y
                    let lHi = host.convert(CGPoint(x: 0, y: loadMaxY), from: activeScroll).y
                    if let loadRange = host.visiblePageRange(minY: lLo, maxY: lHi) { windowLoadIndices.formUnion(loadRange) }
                    let eLo = host.convert(CGPoint(x: 0, y: evictMinY), from: activeScroll).y
                    let eHi = host.convert(CGPoint(x: 0, y: evictMaxY), from: activeScroll).y
                    if let evictRange = host.visiblePageRange(minY: eLo, maxY: eHi) { windowResidentIndices.formUnion(evictRange) }
                }
            } else {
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
                    // Long multi-page manga (> 8 pages): strict viewport-distance + hard count ceiling
                    // so square/landscape panels never pin 15+ full-resolution bitmaps simultaneously.
                    let clampedLow = max(0, fv - 2)
                    let clampedHigh = min(count - 1, lv + 3)
                    let residentLow = max(0, fv - 2)
                    let residentHigh = min(count - 1, lv + 3)
                    for idx in windowLoadIndices where idx >= clampedLow && idx <= clampedHigh {
                        desiredLoad.insert(idx)
                    }
                    for idx in fv...lv {
                        desiredLoad.insert(idx)
                    }
                    for idx in windowResidentIndices where idx >= residentLow && idx <= residentHigh {
                        keepResident.insert(idx)
                    }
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

        // 1) Cancel in-flight loads outside `desiredLoad`, and evict/recycle bitmaps outside `keepResident`.
        if let host = virtualizedPagesHost {
            for idx in Array(pageLoadTokens.keys) where !desiredLoad.contains(idx) {
                cancelPageLoads(at: idx)
                pageLoadingBars[idx]?.stopAnimating(animated: false)
                pageLoadingBars[idx]?.isHidden = true
            }
            host.syncMountedWindow(
                keepResident,
                onWillRecycle: { [weak self] idx in
                    self?.resetVirtualizedPageStateOnRecycle(at: idx)
                },
                onDidMount: { [weak self] idx, slot in
                    guard let self else { return }
                    self.pageContainers[idx] = slot
                    self.pageLoadingBars[idx] = slot.loadingBar
                }
            )
        } else {
            for idx in 0..<count {
                if !desiredLoad.contains(idx) {
                    cancelPageLoads(at: idx)
                    pageLoadingBars[idx]?.stopAnimating(animated: false)
                    pageLoadingBars[idx]?.isHidden = true
                }
                if !keepResident.contains(idx) {
                    evictNonVirtualizedPageBitmap(at: idx)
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

    /// Unified cleanup whenever a virtualized page slot is recycled (normal scroll OR memory warning).
    /// Always clears `pageFailedIndices` and removes retry buttons so scrolling back never lands on a permanently stuck blank page.
    private func resetVirtualizedPageStateOnRecycle(at index: Int) {
        cancelPageLoads(at: index)
        pageFailedIndices.remove(index)
        pageRetryButtons.removeValue(forKey: index)?.removeFromSuperview()
        pageContainers.removeValue(forKey: index)
        pageLoadingBars.removeValue(forKey: index)
        pageLoadedTiers[index] = 0
    }

    /// Unified cleanup whenever a non-virtualized offscreen page is evicted (normal scroll OR memory warning).
    private func evictNonVirtualizedPageBitmap(at index: Int) {
        cancelPageLoads(at: index)
        pageFailedIndices.remove(index)
        hidePageRetryButton(at: index)
        guard pageImageViews.indices.contains(index) else { return }
        let iv = pageImageViews[index]
        if iv.image != nil {
            iv.image = nil
            iv.alpha = 0
            pageContainers[index]?.backgroundColor = .tertiarySystemFill
            pageLoadedTiers[index] = 0
        }
    }

    func evictOffscreenPageBitmapsForMemoryWarning() {
        let count = renderedPages.count
        guard count > 1, !detail.isUgoira, hasReadyMediaPages(count: count) else { return }
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let visMinY = activeScroll.contentOffset.y
        let visMaxY = visMinY + max(activeScroll.bounds.height, view.bounds.height, 600)
        if let host = virtualizedPagesHost {
            let localMinY = host.convert(CGPoint(x: 0, y: visMinY), from: activeScroll).y
            let localMaxY = host.convert(CGPoint(x: 0, y: visMaxY), from: activeScroll).y
            let visibleSet: Set<Int>
            if let range = host.visiblePageRange(minY: localMinY, maxY: localMaxY) {
                visibleSet = Set(range)
            } else {
                visibleSet = [count - 1]
            }
            host.syncMountedWindow(
                visibleSet,
                onWillRecycle: { [weak self] idx in
                    self?.resetVirtualizedPageStateOnRecycle(at: idx)
                },
                onDidMount: { [weak self] idx, slot in
                    guard let self else { return }
                    self.pageContainers[idx] = slot
                    self.pageLoadingBars[idx] = slot.loadingBar
                }
            )
            return
        }
        for idx in 0..<count {
            guard pageImageViews.indices.contains(idx) else { continue }
            if let container = pageContainers[idx] {
                let hostView = (idx == count - 1) ? (container.superview ?? container) : container
                let frame = hostView.frame
                if frame.height > 1 && frame.maxY >= visMinY && frame.minY <= visMaxY {
                    continue
                }
            } else if idx == 0 {
                continue
            }
            evictNonVirtualizedPageBitmap(at: idx)
        }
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
              let imageView = mediaPageImageView(at: index) else { return }
        let currentTier = pageLoadedTiers[index] ?? 0
        if currentTier >= 3 && imageView.image != nil {
            return
        }
        // Already fetching this page (regardless of whether a preview image is visible yet)
        if !(pageLoadTokens[index]?.isEmpty ?? true) {
            return
        }
        // Wait for explicit user retry tap if target load failed on this page
        if pageFailedIndices.contains(index) {
            return
        }

        let page = renderedPages[index]
        let loadingBar = pageLoadingBars[index]
        let pageMaxPx = detailMaxPixelDimension(for: page, at: index)
        let isPlaceholderOrCropped = !didCompleteDetailFetch
            || ArtworkDetailPayload.isCroppedSquareThumbnail(path: page.previewPath, url: page.previewUrl)
        let resolvedTargetTier = isPlaceholderOrCropped ? 1 : 3
        let resolvedLowerTier = isPlaceholderOrCropped ? 1 : 2

        let targetCached = NativeArtworkImageLoader.shared.cachedImage(
            path: page.previewPath,
            url: page.previewUrl,
            blurred: false,
            maxPixelDimension: pageMaxPx
        )
        if let targetCached {
            cancelPageLoads(at: index)
            pageFailedIndices.remove(index)
            hidePageRetryButton(at: index)
            applyLoadedImage(targetCached, at: index, tier: resolvedTargetTier, tag: "target", animated: false)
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

        if let lowerCached, currentTier < resolvedLowerTier {
            hidePageRetryButton(at: index)
            applyLoadedImage(lowerCached, at: index, tier: resolvedLowerTier, tag: "low", animated: false)
        } else if index == 0, currentTier < 1,
                  let thumb = NativeArtworkImageLoader.shared.cachedBestAvailableImage(
                    path: initialCard.imagePath,
                    url: initialCard.imageUrl
                  ) {
            hidePageRetryButton(at: index)
            applyLoadedImage(thumb, at: index, tier: 1, tag: "thumb", animated: false)
        } else if imageView.image == nil {
            hidePageRetryButton(at: index)
            loadingBar?.isHidden = false
            loadingBar?.startAnimating()
        }

        guard pageLoadTokens[index]?.isEmpty ?? true else { return }
        // In card-placeholder mode (`resolvedTargetTier == 1`), do not re-fetch if Tier 1 is already displayed.
        if resolvedTargetTier <= 1, (pageLoadedTiers[index] ?? 0) >= 1, imageView.image != nil {
            return
        }
        var tokens: [UUID] = []
        var lowTokenRef: UUID?
        var targetCompletedSynchronously = false

        let targetEqualsLower = (page.lowPreviewPath == page.previewPath && page.lowPreviewUrl == page.previewUrl)
        if hasLowerTier && !targetEqualsLower && (pageLoadedTiers[index] ?? 0) < resolvedLowerTier {
            if let lowToken = NativeArtworkImageLoader.shared.loadImage(
                path: page.lowPreviewPath,
                url: page.lowPreviewUrl,
                blurred: false,
                priority: highPriority,
                maxPixelDimension: 1024,
                completion: { [weak self] image in
                    guard let self, let image else { return }
                    guard !(index == 0 && self.ugoiraPlayer?.hasFrames == true) else { return }
                    self.hidePageRetryButton(at: index)
                    self.applyLoadedImage(image, at: index, tier: resolvedLowerTier, tag: "low", animated: true)
                }
            ) {
                lowTokenRef = lowToken
                tokens.append(lowToken)
            }
        }

        var isSyncCall = true
        if let targetToken = NativeArtworkImageLoader.shared.loadImage(
            path: page.previewPath,
            url: page.previewUrl,
            blurred: false,
            priority: highPriority,
            maxPixelDimension: pageMaxPx,
            completion: { [weak self] image in
                if isSyncCall {
                    targetCompletedSynchronously = true
                }
                guard let self else { return }
                guard !(index == 0 && self.ugoiraPlayer?.hasFrames == true) else { return }
                // Cancel any residual lower-tier load token before applying final result.
                self.cancelPageLoads(at: index)
                if let image {
                    self.pageFailedIndices.remove(index)
                    self.hidePageRetryButton(at: index)
                    self.applyLoadedImage(image, at: index, tier: resolvedTargetTier, tag: "target", animated: true)
                } else {
                    self.pageLoadingBars[index]?.stopAnimating(animated: false)
                    self.pageLoadingBars[index]?.isHidden = true
                    self.pageFailedIndices.insert(index)
                    if let iv = self.mediaPageImageView(at: index),
                       iv.image == nil {
                        self.showPageRetryButton(at: index)
                    } else if index == self.renderedPages.count - 1 {
                        self.refreshBottomEdgeReflectionIfNeeded(animated: true)
                    }
                    if self.isTwoColumnActive && index < 2 && self.padLoadStage == .stage1PrimaryPages {
                        self.advancePadLoadStageIfReady()
                    }
                }
                self.evaluatePrimaryMediaIdleIfNeeded()
            }
        ) {
            tokens.append(targetToken)
        }
        isSyncCall = false

        if targetCompletedSynchronously {
            if let lowTokenRef {
                NativeArtworkImageLoader.shared.cancel(lowTokenRef)
            }
            pageLoadTokens.removeValue(forKey: index)
        } else if !tokens.isEmpty {
            isPrimaryMediaIdle = false
            pageLoadTokens[index] = tokens
        }
    }

    private func showPageRetryButton(at index: Int) {
        guard let container = pageContainers[index] else { return }
        if let existing = pageRetryButtons[index] {
            existing.isHidden = false
            container.bringSubviewToFront(existing)
            return
        }
        let button = UIButton(type: .system)
        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        cfg.title = PixAPL10n.text(
            "retry",
            language: PixAPRuntime.shared.settings.language,
            fallback: "重试"
        )
        cfg.imagePadding = 6
        cfg.baseForegroundColor = .label
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .semibold)
            return out
        }
        button.configuration = cfg
        button.tag = index
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleRetryMediaPage(_:)), for: .touchUpInside)
        container.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        pageRetryButtons[index] = button
    }

    private func hidePageRetryButton(at index: Int) {
        pageRetryButtons[index]?.isHidden = true
    }

    @objc private func handleRetryMediaPage(_ sender: UIButton) {
        let index = sender.tag
        guard renderedPages.indices.contains(index) else { return }
        PixAPHaptics.selection()
        pageFailedIndices.remove(index)
        hidePageRetryButton(at: index)
        ensurePageLoaded(at: index, highPriority: true)
    }

    // 用户决策：详情页邻页预取严格让位于本页（尤其多图作品），仅在本页首屏/可见图片加载空闲后轻量预取 1 个邻页的首图预览，禁止过度预载。
    func evaluatePrimaryMediaIdleIfNeeded() {
        let count = renderedPages.count
        let expectedCount = max(1, detail.expectedPageCount ?? count)
        guard count > 0,
              count >= expectedCount,
              hasReadyMediaPages(count: count),
              pageLoadTokens.isEmpty,
              mediaImageTokens.isEmpty,
              !isFetchingUgoiraFrames else {
            isPrimaryMediaIdle = false
            return
        }

        let settled: Bool
        if count == 1 {
            settled = ((pageLoadedTiers[0] ?? 0) >= 3 && mediaPageImageView(at: 0)?.image != nil)
                || pageFailedIndices.contains(0)
        } else {
            let visibleIndices = currentVisibleMediaPageIndices()
            let requiredIndices = visibleIndices.isEmpty ? [count - 1] : visibleIndices
            settled = requiredIndices.allSatisfy { idx in
                guard let iv = mediaPageImageView(at: idx) else { return false }
                return ((pageLoadedTiers[idx] ?? 0) >= 3 && iv.image != nil)
                    || pageFailedIndices.contains(idx)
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

        if let host = virtualizedPagesHost {
            let localMinY = host.convert(CGPoint(x: 0, y: visMinY), from: activeScroll).y
            let localMaxY = host.convert(CGPoint(x: 0, y: visMaxY), from: activeScroll).y
            if let range = host.visiblePageRange(minY: localMinY, maxY: localMaxY) {
                return Array(range)
            }
            return []
        }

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
        guard let imageView = mediaPageImageView(at: index) else { return }
        let currentTier = pageLoadedTiers[index] ?? 0
        guard tier >= currentTier else { return }
        pageLoadedTiers[index] = tier

        let container = pageContainers[index]
        let loadingBar = pageLoadingBars[index]

        loadingBar?.stopAnimating(animated: animated)
        loadingBar?.isHidden = true
        container?.backgroundColor = .clear
        imageView.setArtworkImage(img, animated: animated, duration: 0.20)
        let isCroppedSquareThumb = index == 0 && ArtworkDetailPayload.isCroppedSquareThumbnail(
            path: initialCard.imagePath,
            url: initialCard.imageUrl
        )
        if tier >= 2 || (index == 0 && !didCompleteDetailFetch && !isCroppedSquareThumb) {
            updatePageAspectRatioIfNeeded(at: index, for: img)
        }

        // 用户决策：最后一张图只要有任何已加载图像（含缩略图/预览图）即刻展示底部模糊，无需等待高清版。
        if index == renderedPages.count - 1 {
            refreshBottomEdgeReflectionIfNeeded(animated: animated)
        }
        if index == 0 {
            extractPaletteIfNeeded(from: img)
            updatePadAmbientGlow(from: img, animated: animated)
        }
        if isTwoColumnActive && index < 2 && padLoadStage == .stage1PrimaryPages {
            advancePadLoadStageIfReady()
        }
    }

    /// 用户决策：最后一张图只要有可用图像即刻渲染底部模糊延伸，不必等到最高清版本。
    /// Tier 1 (thumbnail/seed) uses a temporary key so Tier 2+ can upgrade once if the thumb was cropped,
    /// while Tier 2 and Tier 3 share a single key so final-res swaps never repeat blur work.
    func refreshBottomEdgeReflectionIfNeeded(animated: Bool) {
        guard !isTwoColumnActive,
              let edgeView = bottomEdgeReflectionView,
              let lastIndex = renderedPages.indices.last,
              let lastImageView = mediaPageImageView(at: lastIndex),
              let sourceImage = lastImageView.image else {
            return
        }
        let lastTier = pageLoadedTiers[lastIndex] ?? 0
        let cacheKey = lastTier >= 2
            ? "prog4-\(artworkID)-\(lastIndex)"
            : "prog4-t1-\(artworkID)-\(lastIndex)"
        if bottomEdgeReflectionAppliedKey == cacheKey && edgeView.image != nil {
            return
        }
        bottomEdgeReflectionAppliedKey = cacheKey
        NativeArtworkImageLoader.shared.loadBottomEdgeReflection(
            from: sourceImage,
            cacheIdentifier: cacheKey
        ) { [weak self] reflected in
            guard let self,
                  !self.isTwoColumnActive,
                  self.bottomEdgeReflectionAppliedKey == cacheKey,
                  let currentEdgeView = self.bottomEdgeReflectionView,
                  let reflected else {
                return
            }
            currentEdgeView.setArtworkImage(reflected, animated: animated, duration: 0.20)
        }
    }

    /// Synchronizes the 2-column ambient backdrop glow when rotating or switching
    /// from single-column to two-column layout after page 0 has already loaded.
    func refreshPadAmbientGlowIfNeeded(animated: Bool) {
        guard isTwoColumnActive else { return }
        if padAmbientGlowView.image != nil {
            updatePadAmbientGlowVisibility(animated: animated)
            return
        }
        let page0 = renderedPages.first
        if let source = mediaPageImageView(at: 0)?.image
            ?? NativeArtworkImageLoader.shared.cachedBestAvailableImage(
                path: page0?.previewPath ?? initialCard.imagePath,
                url: page0?.previewUrl ?? initialCard.imageUrl
            ) {
            updatePadAmbientGlow(from: source, animated: animated)
        } else {
            updatePadAmbientGlowVisibility(animated: animated)
        }
    }

    /// Dynamically adapts each page's height constraint to its actual loaded image aspect
    /// ratio WITHOUT causing vertical scroll jumps when pages above/at the top edge settle.
    private func updatePageAspectRatioIfNeeded(at index: Int, for image: UIImage) {
        guard image.size.width > 1, image.size.height > 1 else { return }
        let actualRatio = min(max(image.size.height / image.size.width, 0.22), 5.0)
        let hadMeasuredRatio = measuredPageRatios[index] != nil

        if let host = virtualizedPagesHost {
            let previousRatio = measuredPageRatios[index] ?? host.ratioForPage(at: index) ?? actualRatio
            guard abs(actualRatio - previousRatio) > (hadMeasuredRatio ? 0.025 : 0.01) else { return }
            let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
            measuredPageRatios[index] = actualRatio
            UIView.performWithoutAnimation {
                if let change = host.updateRatio(at: index, to: actualRatio) {
                    let hostMinY = host.convert(CGPoint(x: 0, y: change.oldMinY), to: activeScroll).y
                    if let newY = ArtworkDetailScrollAnchor.applyPageResizeCompensation(
                        in: activeScroll, pageMinYInScroll: hostMinY, oldHeight: change.oldHeight, newHeight: change.newHeight
                    ) {
                        if isTwoColumnActive { lastPadLeftScrollY = newY } else { lastPhoneScrollY = newY }
                    }
                }
            }
        } else {
            guard let container = pageContainers[index] else { return }
            let previousRatio = measuredPageRatios[index] ?? pageAspectConstraints[index]?.multiplier ?? actualRatio
            guard abs(actualRatio - previousRatio) > (hadMeasuredRatio ? 0.025 : 0.01) || pageAspectConstraints[index] == nil else { return }

            let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
            let oldHeight = container.bounds.height
            let hostView = (index == renderedPages.count - 1) ? (container.superview ?? container) : container
            let hostMinY = hostView.convert(CGPoint.zero, to: activeScroll).y

            measuredPageRatios[index] = actualRatio
            UIView.performWithoutAnimation {
                pageAspectConstraints[index]?.isActive = false
                let nextConstraint = container.heightAnchor.constraint(equalTo: container.widthAnchor, multiplier: actualRatio)
                nextConstraint.isActive = true
                pageAspectConstraints[index] = nextConstraint
                if container.bounds.width > 1,
                   let newY = ArtworkDetailScrollAnchor.applyPageResizeCompensation(
                       in: activeScroll, pageMinYInScroll: hostMinY, oldHeight: oldHeight, newHeight: container.bounds.width * actualRatio
                   ) {
                    if isTwoColumnActive { lastPadLeftScrollY = newY } else { lastPhoneScrollY = newY }
                }
            }
        }
        if index == 0 { applyTopSafeInsetIfNeeded() }
        if isTwoColumnActive { updatePadLeftVerticalAlignment() }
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
            self.updateCaptionLinkColors()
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

    // MARK: - Ugoira Async Loading & 60fps Sliding-Window Playback

    var isUgoiraPlaybackAllowed: Bool {
        isViewCurrentlyVisible
            && view.window != nil
            && !hasActiveModalPresentation
            && UIApplication.shared.applicationState == .active
    }

    func ugoiraDetailMaxPixelDimension() -> CGFloat {
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let fallbackColW: CGFloat = isTwoColumnActive
            ? max(360, view.bounds.width * 0.56)
            : max(360, view.bounds.width)
        let colW = activeScroll.bounds.width > 20 ? activeScroll.bounds.width : fallbackColW
        let scale = max(traitCollection.displayScale, 2.0)
        let firstPage = renderedPages.first ?? ArtworkDetailPayload.PageImage(
            previewPath: nil,
            previewUrl: nil,
            originalPath: nil,
            originalUrl: nil,
            width: detail.width,
            height: detail.height
        )
        let ratio = resolvedRatioForPage(at: 0, page: firstPage)
        let maxSidePt = max(colW, colW * min(ratio, 1.5))
        return min(1440, max(720, ceil(maxSidePt * scale)))
    }

    /// Asynchronously fetches Ugoira ZIP frames without blocking initial detail metadata or cover image.
    func fetchUgoiraFramesAsyncIfNeeded() {
        guard detail.isUgoira || initialCard.isUgoira else { return }
        guard loadedUgoiraFrames.isEmpty, ugoiraFetchTask == nil else { return }
        let id = artworkID
        isFetchingUgoiraFrames = true
        ugoiraFetchTask = Task { @MainActor [weak self] in
            let frames = await NativeCoreService.shared.fetchUgoiraFrames(illustId: id)
            guard let self, !Task.isCancelled else { return }
            self.ugoiraFetchTask = nil
            self.isFetchingUgoiraFrames = false
            guard frames.count >= 2 else {
                self.evaluatePrimaryMediaIdleIfNeeded()
                return
            }
            self.loadedUgoiraFrames = frames
            self.configureUgoiraPlayer(with: frames)
            self.evaluatePrimaryMediaIdleIfNeeded()
        }
    }

    func configureUgoiraPlayer(with frames: [ArtworkDetailPayload.UgoiraFrame], forceReload: Bool = false) {
        guard frames.count >= 2 else { return }
        let maxPx = ugoiraDetailMaxPixelDimension()
        let player: UgoiraFramePlayer
        if let existing = ugoiraPlayer {
            player = existing
        } else {
            player = UgoiraFramePlayer(maxPixelDimension: maxPx)
            var didHandleFirstFrame = false
            player.onFrame = { [weak self] image, _, _ in
                guard let self, let firstImageView = self.pageImageViews.first else { return }
                firstImageView.image = image
                firstImageView.alpha = 1
                self.pageContainers[0]?.backgroundColor = .clear
                self.pageLoadingBars[0]?.stopAnimating(animated: false)
                self.pageLoadingBars[0]?.isHidden = true
                self.hidePageRetryButton(at: 0)
                if !didHandleFirstFrame {
                    didHandleFirstFrame = true
                    self.cancelPageLoads(at: 0)
                    self.pageFailedIndices.remove(0)
                    self.pageLoadedTiers[0] = 3
                    self.updatePageAspectRatioIfNeeded(at: 0, for: image)
                    self.extractPaletteIfNeeded(from: image)
                    if self.renderedPages.count == 1 {
                        self.refreshBottomEdgeReflectionIfNeeded(animated: false)
                    }
                    self.updatePadAmbientGlow(from: image, animated: false)
                    if self.isTwoColumnActive && self.padLoadStage == .stage1PrimaryPages {
                        self.advancePadLoadStageIfReady()
                    }
                }
            }
            player.shouldContinuePlaying = { [weak self] in
                guard let self else { return false }
                return self.ugoiraPlaying && self.isUgoiraPlaybackAllowed
            }
            player.onLocalFrameDecodeFailed = { [weak self] in
                self?.repairCorruptedUgoiraCacheOnce()
            }
            ugoiraPlayer = player
        }
        player.configure(frames: frames, maxPixelDimension: maxPx, forceReload: forceReload)
        syncUgoiraPlaybackState()
    }

    /// Non-destructive background cache repair: keeps existing valid frames on disk & playing
    /// while downloading and validating a fresh archive into a staging directory. Only atomically
    /// replaces the cached directory and reloads the player once the complete repair succeeds.
    private func repairCorruptedUgoiraCacheOnce() {
        guard detail.isUgoira, !didAttemptUgoiraAutoRepair, ugoiraFetchTask == nil else { return }
        didAttemptUgoiraAutoRepair = true
        let id = artworkID
        isFetchingUgoiraFrames = true
        ugoiraFetchTask = Task { @MainActor [weak self] in
            let repairedFrames = await NativeCoreService.shared.fetchUgoiraFrames(illustId: id, forceRefresh: true)
            guard let self, !Task.isCancelled else { return }
            self.ugoiraFetchTask = nil
            self.isFetchingUgoiraFrames = false
            guard repairedFrames.count >= 2 else {
                // Offline or download failed: original frames stayed untouched on disk so remaining valid frames keep playing.
                self.evaluatePrimaryMediaIdleIfNeeded()
                return
            }
            self.loadedUgoiraFrames = repairedFrames
            // Force full player reset so identical paths with newly repaired disk contents
            // clear stale `failedIndices`, `frameCache`, and in-flight decode state.
            self.configureUgoiraPlayer(with: repairedFrames, forceReload: true)
            self.evaluatePrimaryMediaIdleIfNeeded()
        }
    }

    // 用户决策：动图默认自动播放（无手动播放偏好开关），退后台、失活或被 .overFullScreen 画师主页遮盖时立即停播，回到前景可见时自动续播。
    func syncUgoiraPlaybackState() {
        guard detail.isUgoira, let player = ugoiraPlayer, player.hasFrames else { return }
        player.updateMaxPixelDimension(ugoiraDetailMaxPixelDimension())
        if ugoiraPlaying && isUgoiraPlaybackAllowed {
            if !player.isPlaying {
                player.play()
            }
        } else {
            player.pause()
        }
    }

    func pauseUgoiraForLifecycle() {
        ugoiraPlayer?.pause()
    }

    func stopAndReleaseUgoira() {
        ugoiraFetchTask?.cancel()
        ugoiraFetchTask = nil
        isFetchingUgoiraFrames = false
        ugoiraPlayer?.stopAndRelease()
        ugoiraPlayer = nil
        loadedUgoiraFrames.removeAll(keepingCapacity: false)
    }

    @objc private func toggleUgoiraPlayback() {
        ugoiraPlaying.toggle()
        var cfg = ugoiraPlayBadge?.configuration
        cfg?.image = UIImage(systemName: ugoiraPlaying ? "pause.fill" : "play.fill")
        ugoiraPlayBadge?.configuration = cfg
        syncUgoiraPlaybackState()
    }
}
