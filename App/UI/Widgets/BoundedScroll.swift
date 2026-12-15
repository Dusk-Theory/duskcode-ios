import SwiftUI

/// A scroll area that is as tall as its content up to `maxHeight`.
/// `flexible` lets a tight parent shrink it further.
struct BoundedScroll<Content: View>: View {
    let maxHeight: CGFloat
    var axes: Axis.Set = .vertical
    var bottom = false
    var flexible = false
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0

    var body: some View {
        let limit = min(max(height, 1), maxHeight)
        ScrollView(axes) {
            content()
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: ContentHeight.self, value: geometry.size.height)
                })
        }
        .defaultScrollAnchor(bottom ? .bottom : .top)
        .onPreferenceChange(ContentHeight.self) { height = $0 }
        .frame(minHeight: flexible ? 0 : limit, maxHeight: limit)
    }
}

private struct ContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
