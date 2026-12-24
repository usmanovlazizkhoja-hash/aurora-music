import SwiftUI

/// Plays everything collected for a mood, in a new order each time.
struct MixButton: View {
    @Environment(OnlinePlayer.self) private var player
    let mood: MusicMood
    let songs: [OnlineTrack]

    var body: some View {
        Button { player.play(songs.shuffled()) } label: {
            HStack(spacing: 10) {
                Image(systemName: "play.fill").accessibilityHidden(true)
                Text("Play the mix: \(mood.title)").lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                LinearGradient(colors: [AuroraTheme.violet, AuroraTheme.blue], startPoint: .leading, endPoint: .trailing),
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(songs.isEmpty)
        .opacity(songs.isEmpty ? 0.5 : 1)
    }
}
