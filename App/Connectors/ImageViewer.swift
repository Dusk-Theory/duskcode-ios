// An image full screen: pinch or double-tap to zoom, drag to pan, share with ShareLink.
import SwiftUI
import UIKit

struct ImageViewer: View {
    let image: UIImage
    let title: String
    let host: String?

    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        NavigationStack {
            GeometryReader { _ in
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale * pinch)
                    .offset(x: offset.width + drag.width, y: offset.height + drag.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(zoom.simultaneously(with: pan))
                    .onTapGesture(count: 2) {
                        withAnimation(.snappy) {
                            scale = scale > 1 ? 1 : 2.5
                            if scale == 1 { offset = .zero }
                        }
                    }
                    .accessibilityLabel(title)
                    .accessibilityHint(uiString("viewer_zoom_hint", table: .connectors))
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(uiString("close", table: .common)) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview(title, image: Image(uiImage: image))) {
                        Glyph(symbol: "square.and.arrow.up", size: 18, color: Dusk.amber)
                    }
                    .accessibilityLabel(uiString("share_link", table: .connectors))
                }
                if let host {
                    ToolbarItem(placement: .bottomBar) {
                        Text(uiString("from_host", table: .connectors, host)).font(Dusk.text(13)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var zoom: some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { value in
                scale = min(max(scale * value.magnification, 1), 6)
                if scale == 1 { offset = .zero }
            }
    }

    private var pan: some Gesture {
        DragGesture()
            .updating($drag) { value, state, _ in if scale > 1 { state = value.translation } }
            .onEnded { value in
                guard scale > 1 else { return }
                offset.width += value.translation.width
                offset.height += value.translation.height
            }
    }
}
