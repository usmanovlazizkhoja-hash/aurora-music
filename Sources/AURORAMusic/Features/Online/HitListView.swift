import SwiftUI

/// Well-known songs of one country, or of the world.
struct HitListView: View {
    let list: HitList
    @Environment(OnlineBrowser.self) private var browser
    @State private var attempt = 0
    @State private var handledAttempt = 0

    var body: some View {
        List {
            VStack(spacing: 14) {
                HitListCover(list: list).frame(width: 160, height: 160)
                Text(verbatim: list.title).font(.title2.bold()).foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            ContentRows(content: browser.hits(of: list), onRetry: { attempt += 1 }) { song, songs in
                ChartRow(place: (songs.firstIndex(of: song) ?? 0) + 1, song: song)
            }
            NoteRow("Tap a song to hear half a minute; Whole song opens YouTube. These songs cannot be downloaded: their authors have not allowed it.")
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle(Text(verbatim: list.title))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            let force = attempt != handledAttempt
            handledAttempt = attempt
            await browser.loadHits(of: list, force: force)
        }
    }
}

struct HitListCover: View {
    let list: HitList

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(alignment: .topTrailing) {
                Group {
                    if let flag = list.flag {
                        Text(verbatim: flag)
                    } else {
                        Image(systemName: "globe").foregroundStyle(.white.opacity(0.9))
                    }
                }
                .font(.title)
                .padding(12)
                .accessibilityHidden(true)
            }
    }

    private var colors: [Color] {
        let hue = switch list {
        case .uzbek: 0.42
        case .russian: 0.62
        case .kazakh: 0.52
        case .turkish: 0.98
        case .world: 0.76
        }
        return [Color(hue: hue, saturation: 0.7, brightness: 0.7), Color(hue: hue, saturation: 0.85, brightness: 0.3)]
    }
}
