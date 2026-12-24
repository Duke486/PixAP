import SwiftUI

/// Independent secondary macOS 26 window wrapper hosting `MacArtworkWorkspaceView`.
struct MacArtworkWindowView: View {
    let request: MacArtworkWindowRequest

    var body: some View {
        MacSecondaryWindowHost {
            MacArtworkWorkspaceView(
                illustId: request.illustId,
                initialTitle: request.title,
                initialPageIndex: request.initialPageIndex,
                isStandaloneWindow: true
            )
        }
    }
}
