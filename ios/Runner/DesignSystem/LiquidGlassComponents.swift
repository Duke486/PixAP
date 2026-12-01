import SwiftUI

extension View {
    func railGlass<S: Shape>(in shape: S) -> some View {
        glassEffect(.regular.interactive(), in: shape)
    }
}
