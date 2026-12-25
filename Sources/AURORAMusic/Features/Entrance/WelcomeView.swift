import SwiftUI

/// Shown once: what AURORA does, and the choice between the free version and Pro.
struct WelcomeView: View {
    let onFinish: () -> Void

    @Environment(ProAccess.self) private var pro

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    Image(.logo)
                        .resizable()
                        .frame(width: 84, height: 84)
                        .clipShape(.rect(cornerRadius: 21, style: .continuous))
                        .shadow(color: AuroraTheme.violet.opacity(0.7), radius: 28)
                        .accessibilityHidden(true)
                    Text("Welcome to AURORA").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("Choose how to start. You can change this later in Settings.")
                        .foregroundStyle(AuroraTheme.secondaryText)
                }
                .multilineTextAlignment(.center)
                card(title: Text("Free"), lines: [
                    ("magnifyingglass", "Search by name and by sound"),
                    ("arrow.down.circle.fill", "Listening, downloads, radio of your region"),
                    ("music.note.list", "Playlists and the equalizer")
                ], isPro: false)
                card(title: Text(verbatim: "AURORA Pro"), lines: [
                    ("checkmark.circle.fill", "Everything in the free version"),
                    ("headphones", "Sound for your headphones"),
                    ("globe", "Radio of the whole world"),
                    ("arrow.triangle.merge", "Smooth transitions and even volume"),
                    ("chart.bar.fill", "Statistics, own covers, no duplicates")
                ], isPro: true)
            }
            .frame(maxWidth: 480)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button { choose(pro: true) } label: { Text("Turn on Pro for free") }
                    .buttonStyle(ProButtonStyle())
                Button { choose(pro: false) } label: {
                    Text("Continue with the free version").frame(maxWidth: .infinity, minHeight: 44)
                }
                .foregroundStyle(.white)
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(AuroraTheme.background)
        }
        .background(alignment: .top) { AuroraGlow() }
        .background(AuroraTheme.background)
    }

    private func choose(pro isPro: Bool) {
        pro.isOn = isPro
        onFinish()
    }

    private func card(title: Text, lines: [(symbol: String, text: LocalizedStringKey)], isPro: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                title.font(.title3.bold())
                Spacer()
                if isPro { ProBadge() }
            }
            ForEach(lines.indices, id: \.self) { index in
                Label {
                    Text(lines[index].text)
                } icon: {
                    Image(systemName: lines[index].symbol).foregroundStyle(isPro ? AuroraTheme.violet : AuroraTheme.blue)
                }
                .font(.subheadline)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AuroraTheme.surface, in: .rect(cornerRadius: 20, style: .continuous))
        .overlay {
            if isPro {
                RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ProBadge.gradient, lineWidth: 1.5)
            }
        }
    }
}

/// The wide button that switches Pro on.
struct ProButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(ProBadge.gradient, in: .rect(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
