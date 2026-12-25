import SwiftUI

/// The way into the app: a short moving picture, then, only once, the choice between the free
/// version and Pro.
struct AppEntrance<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("aurora.welcome.seen") private var hasSeenWelcome = false
    @State private var isIntroShown = true

    var body: some View {
        ZStack {
            content().accessibilityHidden(isIntroShown || !hasSeenWelcome)
            if !hasSeenWelcome {
                WelcomeView { withAnimation(.easeInOut(duration: 0.35)) { hasSeenWelcome = true } }
                    .accessibilityHidden(isIntroShown)
                    .transition(.opacity)
                    .zIndex(1)
            }
            if isIntroShown {
                IntroView()
                    .transition(.opacity)
                    .zIndex(2)
                    .onTapGesture(perform: endIntro)
                    .task {
                        try? await Task.sleep(for: .seconds(reduceMotion ? 0.8 : IntroFrame.length))
                        endIntro()
                    }
            }
        }
    }

    private func endIntro() {
        withAnimation(.easeOut(duration: 0.45)) { isIntroShown = false }
    }
}
