import SwiftUI

/// Independent secondary macOS 26 window wrapper hosting `MacNovelDetailView`.
struct MacNovelWindowView: View {
    let request: MacNovelWindowRequest

    var body: some View {
        MacSecondaryWindowHost {
            MacNovelDetailView(
                novelId: request.novelId,
                initialTitle: request.title,
                isStandaloneWindow: true
            )
        }
    }
}
