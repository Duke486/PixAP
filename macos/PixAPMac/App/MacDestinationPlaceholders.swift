import PixAPCore
import SwiftUI

/// Temporary Phase M2 navigation shells replaced by full native workspaces in Phase M3 & M4.
struct MacArtworkDestinationPlaceholderView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    let illustId: Int
    let title: String?
    let initialPageIndex: Int

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.artframe")
                .font(.system(size: 38, weight: .medium))
                .foregroundStyle(Color.accentColor)
            Text(title?.isEmpty == false ? title! : "Artwork #\(illustId)")
                .font(.title2.weight(.semibold))
            Text("ID \(illustId) · P\(initialPageIndex + 1)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                appState.pendingArtworkRequest = MacArtworkWindowRequest(
                    illustId: illustId,
                    title: title,
                    initialPageIndex: initialPageIndex
                )
            } label: {
                Label(
                    appState.l10n("mac_open_in_new_window", fallback: "在新窗口中打开"),
                    systemImage: "macwindow.badge.plus"
                )
            }
            .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        .navigationTitle(title ?? "Artwork #\(illustId)")
    }
}

struct MacNovelDestinationPlaceholderView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    let novelId: Int
    let title: String?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "book.pages")
                .font(.system(size: 38, weight: .medium))
                .foregroundStyle(Color.accentColor)
            Text(title?.isEmpty == false ? title! : "Novel #\(novelId)")
                .font(.title2.weight(.semibold))
            Text("ID \(novelId)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                appState.pendingNovelRequest = MacNovelWindowRequest(novelId: novelId, title: title)
            } label: {
                Label(
                    appState.l10n("mac_open_in_new_window", fallback: "在新窗口中打开"),
                    systemImage: "macwindow.badge.plus"
                )
            }
            .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        .navigationTitle(title ?? "Novel #\(novelId)")
    }
}

struct MacGenericDestinationPlaceholderView: View {
    @Environment(\.colorScheme) private var colorScheme
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(Color.accentColor)
            Text(title).font(.title2.weight(.semibold))
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        .navigationTitle(title)
    }
}
