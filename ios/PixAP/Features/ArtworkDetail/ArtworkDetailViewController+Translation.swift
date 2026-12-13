import PixAPCore
import UIKit

// MARK: - AI Translation

extension ArtworkDetailViewController {
    var currentTranslationContext: TranslationContext {
        let isR18 = detail.isNsfw || detail.tags.contains {
            let low = $0.name.lowercased()
            return low == "r-18" || low == "r-18g" || low.contains("r-18")
        }
        let knownTags = detail.tags.prefix(6).map { tag -> String in
            if let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines), !official.isEmpty {
                return official
            }
            if let ai = aiTranslatedTags[tag.name], !ai.isEmpty {
                return ai
            }
            return tag.name
        }
        return TranslationContext(artworkTitle: detail.title, knownTags: knownTags, isR18: isR18)
    }

    func cancelTranslations() {
        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        seriesTitleTranslationHandle?.cancel()
        seriesTitleTranslationHandle = nil
        captionTranslationHandle?.cancel()
        captionTranslationHandle = nil
        tagTranslationHandles.forEach { $0.cancel() }
        tagTranslationHandles.removeAll()
        // Allow `viewDidAppear` -> `triggerDetailTranslationsIfNeeded()` to retry any field
        // whose translation was still in flight when the view disappeared.
        if translatedTitle == nil {
            lastTranslatedTitleSource = ""
        }
        if translatedSeriesTitle == nil {
            lastTranslatedSeriesTitleSource = ""
        }
        if translatedCaption == nil {
            lastTranslatedCaptionSource = ""
        }
        if aiTranslatedTags.isEmpty {
            lastTranslatedTagKey = ""
        }
    }

    func handleTranslationStateChanged() {
        lastTranslatedTitleSource = ""
        lastTranslatedSeriesTitleSource = ""
        lastTranslatedCaptionSource = ""
        lastTranslatedTagKey = ""
        if !TranslationService.shared.canTranslate {
            cancelTranslations()
            translatedTitle = nil
            translatedSeriesTitle = nil
            translatedCaption = nil
            aiTranslatedTags.removeAll()
            showingOriginalTranslation = false
        }
        renderDetails()
    }

    @objc func handleToggleTranslation() {
        showingOriginalTranslation.toggle()
        TranslationRevealAnimator.updateToggleButton(translationToggleButton, showingOriginal: showingOriginalTranslation)
        applyCurrentSeriesPresentation()
        applyCurrentTitlePresentation(animated: true)
        applyCurrentCaptionPresentation(originalCaption: plainCaptionText(from: detail.caption), animated: true)
        tagsContainer.configure(
            tags: detail.tags,
            aiTranslations: aiTranslatedTags,
            preferTranslatedOnly: TranslationService.shared.isFeatureAvailable && !showingOriginalTranslation,
            palette: currentPalette,
            traitCollection: traitCollection
        )
    }

    func updateTranslationToggleVisibility() {
        let hasAnyTranslatedContent = (translatedTitle != nil)
            || (translatedSeriesTitle != nil)
            || (translatedCaption != nil)
            || !aiTranslatedTags.isEmpty
            || detail.tags.contains { !($0.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
        let shouldShow = TranslationService.shared.isFeatureAvailable && hasAnyTranslatedContent
        translationToggleButton.isHidden = !shouldShow
        TranslationRevealAnimator.updateToggleButton(translationToggleButton, showingOriginal: showingOriginalTranslation)
    }

    func applyCurrentSeriesPresentation() {
        guard let sid = detail.seriesId, sid > 0,
              let rawSeries = detail.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawSeries.isEmpty else {
            seriesBannerView.isHidden = true
            return
        }
        let displayTitle: String
        if !showingOriginalTranslation,
           TranslationService.shared.isFeatureAvailable,
           let translated = translatedSeriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !translated.isEmpty {
            displayTitle = translated
        } else {
            displayTitle = rawSeries
        }
        seriesBannerView.configure(title: displayTitle, palette: currentPalette, traitCollection: traitCollection)
        seriesBannerView.isHidden = false
    }

    func applyCurrentTitlePresentation(animated: Bool) {
        titleLabel.isHidden = detail.title.isEmpty
        guard !detail.title.isEmpty else {
            originalTitleLabel.isHidden = true
            return
        }
        if let translated = translatedTitle, TranslationService.shared.isFeatureAvailable {
            TranslationRevealAnimator.applyDetailTitleShift(
                primaryLabel: titleLabel,
                originalSubtitleLabel: originalTitleLabel,
                translatedText: translated,
                originalText: detail.title,
                showingOriginal: showingOriginalTranslation,
                animated: animated,
                layoutContainer: detailsStack
            )
        } else {
            titleLabel.text = detail.title
            originalTitleLabel.text = nil
            originalTitleLabel.isHidden = true
        }
    }

    func updateCaptionLinkColors() {
        let linkColor = currentPalette.tagForeground.resolvedColor(with: traitCollection)
        captionTextView.linkTextAttributes = [
            .foregroundColor: linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
    }

    func applyCurrentCaptionPresentation(originalCaption: String, animated: Bool) {
        guard !originalCaption.isEmpty else {
            lastCaptionRenderedKey = ""
            captionTextView.attributedText = nil
            return
        }
        let useTranslation = !showingOriginalTranslation
            && TranslationService.shared.isFeatureAvailable
            && (translatedCaption?.isEmpty == false)
        let renderKey: String
        if useTranslation, let translated = translatedCaption {
            renderKey = "tr|\(translated)"
        } else {
            renderKey = "orig|\(detail.caption)"
        }
        guard renderKey != lastCaptionRenderedKey else { return }
        lastCaptionRenderedKey = renderKey

        let attributed: NSAttributedString
        if useTranslation, let translated = translatedCaption {
            attributed = buildPlainTextCaptionAttributedString(from: translated)
        } else {
            attributed = buildRichCaptionAttributedString(fromHTML: detail.caption)
        }

        let applyBlock = {
            self.captionTextView.attributedText = attributed
            self.captionTextView.invalidateIntrinsicContentSize()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled && captionTextView.window != nil {
            UIView.transition(
                with: captionTextView,
                duration: 0.22,
                options: [.transitionCrossDissolve, .allowUserInteraction],
                animations: applyBlock
            )
        } else {
            applyBlock()
        }
    }

    func triggerDetailTranslationsIfNeeded() {
        guard TranslationService.shared.canTranslate else { return }
        let context = currentTranslationContext

        // 1) Artwork Title (P0 Critical — instant dispatch)
        let rawTitle = detail.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawTitle.isEmpty && rawTitle != lastTranslatedTitleSource {
            lastTranslatedTitleSource = rawTitle
            titleTranslationHandle?.cancel()
            titleTranslationHandle = TranslationService.shared.translate(
                text: rawTitle,
                priority: .critical,
                context: TranslationContext(artworkTitle: nil, knownTags: context.knownTags, isR18: context.isR18)
            ) { [weak self] result in
                guard let self, self.detail.title.trimmingCharacters(in: .whitespacesAndNewlines) == rawTitle else { return }
                if case .translated(let translated, let fromCache) = result, translated != rawTitle {
                    self.translatedTitle = translated
                    self.updateTranslationToggleVisibility()
                    if !self.showingOriginalTranslation {
                        self.applyCurrentTitlePresentation(animated: !fromCache)
                    }
                }
            }
        }

        // 1b) Manga / Illustration Series Title (High priority)
        let rawSeriesTitle = detail.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let sid = detail.seriesId, sid > 0, !rawSeriesTitle.isEmpty, rawSeriesTitle != lastTranslatedSeriesTitleSource {
            lastTranslatedSeriesTitleSource = rawSeriesTitle
            seriesTitleTranslationHandle?.cancel()
            seriesTitleTranslationHandle = TranslationService.shared.translate(
                text: rawSeriesTitle,
                priority: .high,
                context: context
            ) { [weak self] result in
                guard let self,
                      self.detail.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines) == rawSeriesTitle else {
                    return
                }
                if case .translated(let translated, _) = result, !translated.isEmpty, translated != rawSeriesTitle {
                    self.translatedSeriesTitle = translated
                    self.updateTranslationToggleVisibility()
                    if !self.showingOriginalTranslation {
                        self.applyCurrentSeriesPresentation()
                    }
                }
            }
        }

        // 2) Artwork Caption (Progressive P0 chunk 0 + P1 concurrent chunks)
        let cleanCaption = plainCaptionText(from: detail.caption)
        if !cleanCaption.isEmpty && cleanCaption != lastTranslatedCaptionSource {
            lastTranslatedCaptionSource = cleanCaption
            captionTranslationHandle?.cancel()
            captionTranslationHandle = TranslationService.shared.translateLongText(
                text: cleanCaption,
                context: context
            ) { [weak self] translated, fromCache, _ in
                guard let self, self.plainCaptionText(from: self.detail.caption) == cleanCaption else { return }
                self.translatedCaption = translated
                self.updateTranslationToggleVisibility()
                if !self.showingOriginalTranslation {
                    self.applyCurrentCaptionPresentation(originalCaption: cleanCaption, animated: !fromCache)
                }
            }
        }

        // 3) Missing Tag Translations (P1 micro-batch; only for tags lacking official `translatedName`)
        let tagKey = detail.tags.map(\.name).joined(separator: "|")
        if !detail.tags.isEmpty && tagKey != lastTranslatedTagKey {
            lastTranslatedTagKey = tagKey
            tagTranslationHandles.forEach { $0.cancel() }
            tagTranslationHandles.removeAll()

            for tag in detail.tags {
                let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard official.isEmpty else { continue }
                let handle = TranslationService.shared.translate(
                    text: tag.name,
                    priority: .high,
                    context: TranslationContext(artworkTitle: detail.title, knownTags: [], isR18: context.isR18)
                ) { [weak self] result in
                    guard let self else { return }
                    if case .translated(let translated, _) = result, !translated.isEmpty {
                        self.aiTranslatedTags[tag.name] = translated
                        self.updateTranslationToggleVisibility()
                        if !self.showingOriginalTranslation {
                            self.tagsContainer.updateAITranslation(
                                forTag: tag.name,
                                translated: translated,
                                preferTranslatedOnly: true,
                                palette: self.currentPalette,
                                traitCollection: self.traitCollection
                            )
                        }
                    }
                }
                tagTranslationHandles.append(handle)
            }
        }
    }
}
