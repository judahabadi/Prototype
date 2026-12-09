import SwiftUI

/// Lays a screen out at full height when it fits, scrolls when it doesn't
/// (small iPhones, landscape, large text), and caps the width so content stays
/// a readable column on wide screens (iPad, foldables).
struct FitScroll<Content: View>: View {
    var maxWidth: CGFloat = 560
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                content
                    .frame(maxWidth: maxWidth)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
