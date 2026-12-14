import SwiftUI

/// Mask the fitted image itself, before any larger layout frame is applied.
/// Both horizontal and vertical edges dissolve into the surrounding background.
struct BlendedCarArtwork: View {
    let asset: String
    var horizontalFade: CGFloat = 0.10
    var verticalFade: CGFloat = 0.18

    var body: some View {
        Image(asset).resizable().scaledToFit()
            .mask {
                fade(horizontalFade, start: .leading, end: .trailing)
                    .mask(fade(verticalFade, start: .top, end: .bottom))
            }
    }

    private func fade(_ fraction: CGFloat, start: UnitPoint, end: UnitPoint) -> LinearGradient {
        LinearGradient(stops: [.init(color: .clear, location: 0),
                               .init(color: .white, location: fraction),
                               .init(color: .white, location: 1 - fraction),
                               .init(color: .clear, location: 1)], startPoint: start, endPoint: end)
    }
}
