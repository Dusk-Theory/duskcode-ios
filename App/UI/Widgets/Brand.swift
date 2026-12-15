import SwiftUI

/// The mark and the "Duskcode" wordmark.
struct Brand: View {
    var body: some View {
        HStack(spacing: 8) {
            Image("mark")
                .resizable()
                .frame(width: 28, height: 28)
            (Text("Dusk").fontWeight(.bold).foregroundStyle(Dusk.brand) + Text("code").foregroundStyle(Dusk.secondary))
                .font(Dusk.text(21))
                .tracking(-0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Duskcode")
    }
}
