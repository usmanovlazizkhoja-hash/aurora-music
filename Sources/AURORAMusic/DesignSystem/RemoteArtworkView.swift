import SwiftUI

/// A square cover loaded from the internet, or the AURORA gradient until it arrives.
struct RemoteArtworkView: View {
    let url: URL?
    var cornerRadius: CGFloat = 10
    var placeholderSymbol: String? = "music.note"

    var body: some View {
        ArtworkView(url: nil, cornerRadius: cornerRadius, placeholderSymbol: placeholderSymbol)
            .overlay {
                if let url {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }
}
