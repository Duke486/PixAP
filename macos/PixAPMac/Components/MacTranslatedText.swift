import Foundation
import PixAPCore
import SwiftUI

/// Zero-flicker macOS translation text component backed by `PixAPCore.TranslationService.shared`
/// (L1 O(1) memory LRU -> L2 SQLite persistent cache -> debounced AI/offline translation).
///
/// - Resolves L1 memory hits synchronously in `init` so already-translated titles, tags, and
///   editorial blocks render translated on frame 0 with zero Japanese flicker.
/// - Re-evaluates automatically whenever `.pixapTranslationStateDidChange` fires (e.g. user toggles
///   AI translation, switches target language, or clears cache in Settings).
/// - Cancels in-flight `TranslationHandle` immediately on disappear or text change.
@MainActor
struct MacTranslatedText: View {
    let original: String
    let prefix: String
    let priority: TranslationPriority
    let context: TranslationContext
    let debounceMs: Int
    let isLongText: Bool
    let enabled: Bool

    @State private var translated: String?
    @State private var activeHandle: TranslationHandle?
    @State private var stateGeneration: Int = 0

    init(
        _ original: String,
        prefix: String = "",
        priority: TranslationPriority = .normal,
        context: TranslationContext = .none,
        debounceMs: Int = 0,
        isLongText: Bool = false,
        enabled: Bool = true
    ) {
        self.original = original
        self.prefix = prefix
        self.priority = priority
        self.context = context
        self.debounceMs = debounceMs
        self.isLongText = isLongText
        self.enabled = enabled
        let syncHit = enabled ? Self.cachedSync(original) : nil
        _translated = State(initialValue: syncHit)
    }

    var body: some View {
        let displayText = translated ?? original
        Text(prefix.isEmpty ? displayText : "\(prefix)\(displayText)")
            .onAppear {
                requestTranslationIfNeeded()
            }
            .onChange(of: requestKey) { _, _ in
                requestTranslationIfNeeded()
            }
            .onDisappear {
                activeHandle?.cancel()
                activeHandle = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in
                stateGeneration &+= 1
            }
    }

    private var requestKey: String {
        "\(original)|\(enabled)|\(isLongText)|\(context.isR18)|\(stateGeneration)"
    }

    private func requestTranslationIfNeeded() {
        activeHandle?.cancel()
        activeHandle = nil

        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, !trimmed.isEmpty, TranslationService.shared.canTranslate else {
            if translated != nil {
                translated = nil
            }
            return
        }

        // Fast synchronous L1 hit avoids extra async churn when view re-appears.
        if let syncHit = Self.cachedSync(trimmed) {
            if translated != syncHit {
                translated = syncHit
            }
            return
        }

        // Reset stale translation if original text changed on view reuse.
        if translated != nil {
            translated = nil
        }

        let targetOriginal = original
        if isLongText {
            activeHandle = TranslationService.shared.translateLongText(
                text: trimmed,
                context: context
            ) { output, _, _ in
                guard targetOriginal == original else { return }
                let cleaned = output.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    translated = cleaned
                }
            }
        } else {
            activeHandle = TranslationService.shared.translate(
                text: trimmed,
                priority: priority,
                context: context,
                debounceMs: debounceMs
            ) { result in
                guard targetOriginal == original else { return }
                switch result {
                case .translated(let output, _):
                    let cleaned = output.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        translated = cleaned
                    }
                case .skipped, .fallbackOriginal:
                    break
                }
            }
        }
    }

    /// Synchronous 0ms L1 memory lookup matching `TranslationService.translate` cache keys.
    static func cachedSync(_ text: String) -> String? {
        let config = TranslationService.shared.settings.snapshot
        guard config.canTranslate else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              LocalTextFilter.shouldTranslate(trimmed, targetLanguage: config.targetLanguage) else {
            return nil
        }
        let key = TranslationCacheStore.cacheKey(
            text: trimmed,
            targetLanguage: config.targetLanguage,
            sourceTier: config.preferredSourceTier
        )
        if case let .positive(cached) = TranslationCacheStore.shared.lookupMemorySync(key: key) {
            let cleaned = OpenAICompatibleClient.sanitizeTranslatedOutput(cached, original: trimmed)
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }
}

/// Companion helper for inline secondary-translation badges (e.g. Search suggestions / history
/// where the primary text stays original Japanese and a subtle translated hint appears beside it).
@MainActor
struct MacTranslatedSecondaryHint: View {
    let original: String
    let existingTranslation: String?
    let priority: TranslationPriority
    let context: TranslationContext

    @State private var translated: String?
    @State private var activeHandle: TranslationHandle?
    @State private var stateGeneration: Int = 0

    init(
        _ original: String,
        existingTranslation: String? = nil,
        priority: TranslationPriority = .high,
        context: TranslationContext = .none
    ) {
        self.original = original
        self.existingTranslation = existingTranslation
        self.priority = priority
        self.context = context
        let existing = existingTranslation?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing, !existing.isEmpty {
            _translated = State(initialValue: existing)
        } else {
            _translated = State(initialValue: MacTranslatedText.cachedSync(original))
        }
    }

    var body: some View {
        Group {
            if let display = resolvedHint {
                Text(display)
            }
        }
        .onAppear { requestIfNeeded() }
        .onChange(of: "\(original)|\(existingTranslation ?? "")|\(stateGeneration)") { _, _ in
            requestIfNeeded()
        }
        .onDisappear {
            activeHandle?.cancel()
            activeHandle = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in
            stateGeneration &+= 1
        }
    }

    private var resolvedHint: String? {
        if let existing = existingTranslation?.trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty,
           existing.caseInsensitiveCompare(original) != .orderedSame {
            return existing
        }
        if let translated,
           !translated.isEmpty,
           translated.caseInsensitiveCompare(original) != .orderedSame {
            return translated
        }
        return nil
    }

    private func requestIfNeeded() {
        activeHandle?.cancel()
        activeHandle = nil

        if let existing = existingTranslation?.trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty {
            translated = existing
            return
        }

        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, TranslationService.shared.canTranslate else {
            translated = nil
            return
        }

        if let syncHit = MacTranslatedText.cachedSync(trimmed) {
            translated = syncHit
            return
        }

        translated = nil
        let targetOriginal = original
        activeHandle = TranslationService.shared.translate(
            text: trimmed,
            priority: priority,
            context: context,
            debounceMs: 20
        ) { result in
            guard targetOriginal == original else { return }
            if case let .translated(output, _) = result {
                let cleaned = output.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    translated = cleaned
                }
            }
        }
    }
}
