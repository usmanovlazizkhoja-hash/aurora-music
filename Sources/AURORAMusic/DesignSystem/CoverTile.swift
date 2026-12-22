import SwiftUI

/// A cover with a title and subtitle below it, used in shelves and grids.
struct CoverTile: View {
    let artworkURL: URL?
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ArtworkView(url: artworkURL, cornerRadius: 14)
                .padding(.bottom, 4)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(AuroraTheme.secondaryText)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
