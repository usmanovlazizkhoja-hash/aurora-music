import SwiftUI

/// Northern lights rise, the logo appears and the sound bars start to play. Silent, so that
/// music from another app goes on.
struct IntroView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now

    var body: some View {
        Group {
            if reduceMotion {
                IntroFrame(time: IntroFrame.length)
            } else {
                TimelineView(.animation) { context in
                    IntroFrame(time: context.date.timeIntervalSince(start))
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "AURORA Music"))
    }
}

/// The picture at one moment, `time` in seconds.
struct IntroFrame: View {
    static let length = 2.6

    let time: Double

    private struct Ribbon {
        let color: Color
        /// Fractions of the screen's height.
        let level, thickness: Double
        let speed, phase: Double
    }

    private static let ribbons = [
        Ribbon(color: AuroraTheme.blue, level: 0.30, thickness: 0.26, speed: 0.9, phase: 0),
        Ribbon(color: Color(red: 0.20, green: 0.85, blue: 0.70), level: 0.22, thickness: 0.16, speed: 1.3, phase: 2.1),
        Ribbon(color: AuroraTheme.violet, level: 0.40, thickness: 0.30, speed: 1.1, phase: 4.0)
    ]
    private static let letters = Array("AURORA")
    private static let bars = 23

    var body: some View {
        ZStack {
            AuroraTheme.background
            Canvas { context, size in drawLights(in: &context, size: size) }
                .blur(radius: 34)
                .opacity(Self.eased(time / 1.1))
            VStack(spacing: 26) {
                Image(.logo)
                    .resizable()
                    .frame(width: 124, height: 124)
                    .clipShape(.rect(cornerRadius: 30, style: .continuous))
                    .shadow(color: AuroraTheme.violet.opacity(0.8), radius: 36 * logo)
                    .scaleEffect(0.6 + 0.4 * logo)
                    .opacity(logo)
                HStack(spacing: 7) {
                    ForEach(Self.letters.indices, id: \.self) { index in
                        let shown = Self.eased((time - 0.7 - Double(index) * 0.09) / 0.5)
                        Text(String(Self.letters[index]))
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .offset(y: 18 * (1 - shown))
                            .opacity(shown)
                    }
                }
                HStack(spacing: 4) {
                    ForEach(0..<Self.bars, id: \.self) { index in
                        Capsule()
                            .fill(ProBadge.gradient)
                            .frame(width: 4, height: barHeight(index))
                    }
                }
                .frame(height: 44)
                .opacity(Self.eased((time - 1.1) / 0.4))
            }
        }
        .ignoresSafeArea()
    }

    private var logo: Double { Self.eased((time - 0.15) / 0.8) }

    /// From 0 to 1, fast at first and slow at the end.
    static func eased(_ value: Double) -> Double {
        1 - pow(1 - min(max(value, 0), 1), 3)
    }

    private func barHeight(_ index: Int) -> Double {
        let position = Double(index) / Double(Self.bars - 1)
        let envelope = sin(.pi * position)
        let wave = 0.5 + 0.5 * sin(time * 7 + Double(index) * 0.9) * cos(time * 3 + Double(index) * 0.4)
        return 5 + 36 * envelope * wave * Self.eased((time - 1.1) / 0.6)
    }

    private func drawLights(in context: inout GraphicsContext, size: CGSize) {
        let rise = Self.eased(time / 1.6)
        for ribbon in Self.ribbons {
            let level = ribbon.level + 0.25 * (1 - rise)
            func top(_ x: Double) -> Double {
                let wave = sin(x * 5 + time * ribbon.speed + ribbon.phase) + 0.5 * sin(x * 11 - time * ribbon.speed * 1.4)
                return (level + 0.05 * wave) * size.height
            }
            let steps = 40
            var path = Path()
            for step in 0...steps {
                let x = Double(step) / Double(steps)
                let point = CGPoint(x: x * size.width, y: top(x) - ribbon.thickness * size.height * 0.5)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            for step in (0...steps).reversed() {
                let x = Double(step) / Double(steps)
                path.addLine(to: CGPoint(x: x * size.width, y: top(x * 0.9) + ribbon.thickness * size.height * 0.5))
            }
            path.closeSubpath()
            context.fill(path, with: .linearGradient(
                Gradient(colors: [ribbon.color.opacity(0), ribbon.color.opacity(0.55), ribbon.color.opacity(0)]),
                startPoint: CGPoint(x: 0, y: (level - ribbon.thickness * 0.6) * size.height),
                endPoint: CGPoint(x: 0, y: (level + ribbon.thickness * 0.6) * size.height)
            ))
        }
    }
}
