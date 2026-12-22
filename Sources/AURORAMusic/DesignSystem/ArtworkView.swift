import SwiftUI
import UIKit

/// A square cover, or the AURORA gradient when the track has none.
struct ArtworkView: View {
    let url: URL?
    var cornerRadius: CGFloat = 10
    var placeholderSymbol: String? = "music.note"

    @State private var image: UIImage?

    var body: some View {
        // The clear square fixes the layout; covers of any proportions fill and crop to it.
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
            .task(id: url) { await loadImage() }
    }

    private var placeholder: some View {
        LinearGradient(
            colors: [AuroraTheme.violet, AuroraTheme.blue],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            if let placeholderSymbol {
                GeometryReader { proxy in
                    Image(systemName: placeholderSymbol)
                        .font(.system(size: proxy.size.width * 0.38, weight: .light))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func loadImage() async {
        guard let url else { image = nil; return }
        if let cached = ArtworkCache.image(for: url) { image = cached; return }
        image = nil
        let loaded = await Task.detached(priority: .userInitiated) {
            UIImage(contentsOfFile: url.path(percentEncoded: false))?.preparingForDisplay()
        }.value
        guard !Task.isCancelled, let loaded else { return }
        ArtworkCache.store(loaded, for: url)
        image = loaded
    }
}

/// Decoded covers, released by the system under memory pressure.
@MainActor
private enum ArtworkCache {
    private static let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 60
        return cache
    }()

    static func image(for url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }
    static func store(_ image: UIImage, for url: URL) { cache.setObject(image, forKey: url as NSURL) }
}
