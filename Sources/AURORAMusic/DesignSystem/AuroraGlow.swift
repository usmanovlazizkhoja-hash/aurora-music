import SwiftUI

/// Northern lights behind the top of a page.
struct AuroraGlow: View {
    var body: some View {
        ZStack {
            Ellipse().fill(AuroraTheme.violet.opacity(0.50)).frame(width: 340, height: 230).offset(x: -90, y: -40)
            Ellipse().fill(AuroraTheme.blue.opacity(0.38)).frame(width: 300, height: 200).offset(x: 120, y: 10)
        }
        .blur(radius: 70)
        .frame(maxWidth: .infinity)
        .frame(height: 300)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
