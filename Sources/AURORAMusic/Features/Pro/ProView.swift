import SwiftUI

/// Leads from the settings to AURORA Pro.
struct ProRow: View {
    @Environment(ProAccess.self) private var pro

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(
                    LinearGradient(colors: [AuroraTheme.violet, AuroraTheme.blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: 10, style: .continuous)
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "AURORA Pro").font(.headline)
                Group {
                    if pro.isOn { Text("Pro is on") } else { Text("Turn on Pro for free") }
                }
                .font(.subheadline)
                .foregroundStyle(AuroraTheme.secondaryText)
            }
        }
    }
}

/// What AURORA Pro is, and the switch for it. There is no purchase yet.
struct ProView: View {
    @Environment(ProAccess.self) private var pro

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    Image(.logo)
                        .resizable()
                        .frame(width: 88, height: 88)
                        .clipShape(.rect(cornerRadius: 22, style: .continuous))
                        .shadow(color: AuroraTheme.violet.opacity(0.7), radius: 28)
                        .accessibilityHidden(true)
                    Text(verbatim: "AURORA Pro").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("Better sound and care for your library").foregroundStyle(AuroraTheme.secondaryText)
                }
                .multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    if pro.isOn {
                        Label("Pro is on", systemImage: "checkmark.seal.fill").font(.headline)
                        Button("Return to the free version") { pro.isOn = false }
                            .frame(minHeight: 44)
                    } else {
                        Button { pro.isOn = true } label: { Text("Turn on Pro for free") }
                            .buttonStyle(ProButtonStyle())
                    }
                    Text("Pro costs nothing while it is being tested.")
                        .font(.footnote)
                        .foregroundStyle(AuroraTheme.secondaryText)
                }
                VStack(spacing: 0) {
                    feature("headphones", "Sound for your headphones", "Corrections for thousands of models and ten exact bands.")
                    feature("globe", "Radio of the whole world", "Stations of every country. The free version has those of your region.")
                    feature("arrow.triangle.merge", "Smooth transitions", "One song flows into the next, for up to 12 seconds.")
                    feature("speaker.wave.2.fill", "Even volume", "Quiet and loud songs play equally loud.")
                    feature("chart.bar.fill", "Your statistics", "Hours, favorite songs and artists for a week, a month or a year.")
                    feature("square.on.square", "Library without duplicates", "Finds copies and keeps their playlists and favorites.")
                    feature("photo.fill", "Your own covers", "Change the cover, name, artist and album of any song.")
                }
                .padding(.vertical, 6)
                .background(AuroraTheme.surface, in: .rect(cornerRadius: 20, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Text("Always free").font(.headline)
                    Text("Search by name and by sound, listening, radio of your region, downloads, playlists, the equalizer and your account.")
                    Text("Pro adds functions of the app. Songs are never sold.")
                }
                .font(.subheadline)
                .foregroundStyle(AuroraTheme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 520)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .playerBarSpace()
        .background(alignment: .top) { AuroraGlow() }
        .background(AuroraTheme.background)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func feature(_ symbol: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(AuroraTheme.violet.opacity(0.35), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
