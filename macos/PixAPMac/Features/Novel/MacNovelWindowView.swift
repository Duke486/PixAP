import AppKit
import PixAPCore
import SwiftUI

// MARK: - Standalone Multi-Window Novel Reader Host

/// Independent secondary macOS 26 window wrapper hosting `MacNovelDetailView` inside its own
/// `NavigationStack` so navigating to the reader, series, artists, following, embedded artworks,
/// or related spotlights stays seamlessly scoped to this window without disturbing the main window.
struct MacNovelWindowView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let request: MacNovelWindowRequest

    @State private var navigationPath = NavigationPath()

    init(request: MacNovelWindowRequest) {
        self.request = request
    }

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationStack(path: $navigationPath) {
                MacNovelDetailView(
                    novelId: request.novelId,
                    initialTitle: request.title,
                    isStandaloneWindow: true
                )
                .navigationDestination(for: MacNavigationDestination.self) { destination in
                    destinationView(for: destination)
                }
            }
            .environment(\.macWindowNavigator) { destination in
                navigationPath.append(destination)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvasBackground)

            if let toast = appState.toast {
                toastBanner(toast)
                    .padding(20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        .environment(\.locale, Locale(identifier: lang.localeIdentifier))
    }

    @ViewBuilder
    private func destinationView(for destination: MacNavigationDestination) -> some View {
        switch destination {
        case let .novel(id, title):
            MacNovelDetailView(novelId: id, initialTitle: title, isStandaloneWindow: true)
        case let .novelReader(id, title):
            MacNovelReaderView(novelId: id, initialTitle: title, isStandaloneWindow: true)
        case let .illust(id, title, initialPageIndex):
            MacArtworkWorkspaceView(
                illustId: id,
                initialTitle: title,
                initialPageIndex: initialPageIndex,
                isStandaloneWindow: true
            )
        case let .artist(userId, name):
            MacUserProfileView(userId: userId, initialName: name)
        case .following:
            MacFollowingView()
        case let .userFollowing(userId, name):
            MacFollowingView(targetUserId: userId, targetUserName: name)
        case let .mangaSeries(id, title):
            MacSeriesDetailView(kind: .manga, seriesId: id, initialTitle: title)
        case let .novelSeries(id, title):
            MacSeriesDetailView(kind: .novel, seriesId: id, initialTitle: title)
        case let .spotlight(articleId, title):
            MacSpotlightArticleView(articleId: articleId, initialTitle: title)
        case .spotlightList:
            MacSpotlightListView()
        }
    }

    private func toastBanner(_ item: MacToastItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(item.isError ? .red : Color.accentColor)
            Text(item.message)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}
