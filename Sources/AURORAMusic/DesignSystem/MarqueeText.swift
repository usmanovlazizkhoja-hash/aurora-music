import SwiftUI

/// One line of text. When it does not fit, it moves slowly to the left, so that all of it can be read.
struct MarqueeText: View {
    let text: String

    init(_ text: String) { self.text = text }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var space: CGFloat = 0
    @State private var length: CGFloat = 0
    @State private var offset: CGFloat = 0

    private static let gap: CGFloat = 44
    private static let pointsPerSecond: CGFloat = 32

    private struct Journey: Equatable {
        let text: String
        let distance: CGFloat
    }

    /// `nil` when the text fits.
    private var journey: Journey? {
        !reduceMotion && space > 0 && length > space + 1 ? Journey(text: text, distance: length + Self.gap) : nil
    }

    var body: some View {
        // Gives the line its place in the layout and is all there is when the text fits.
        Text(verbatim: text)
            .lineLimit(reduceMotion ? 2 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(journey == nil ? 1 : 0)
            .background { width($space) }
            .background(alignment: .leading) {
                Text(verbatim: text).lineLimit(1).fixedSize().hidden().background { width($length) }
            }
            .overlay(alignment: .leading) {
                if journey != nil {
                    HStack(spacing: Self.gap) {
                        Text(verbatim: text)
                        Text(verbatim: text)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .offset(x: offset)
                }
            }
            .clipped()
            .task(id: journey) { await move() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
    }

    private func width(_ value: Binding<CGFloat>) -> some View {
        GeometryReader { proxy in
            Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in value.wrappedValue = width }
        }
    }

    private func move() async {
        offset = 0
        guard let journey else { return }
        let seconds = Double(journey.distance / Self.pointsPerSecond)
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(2))
                withAnimation(.linear(duration: seconds)) { offset = -journey.distance }
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                return
            }
            // The second copy now stands exactly where the first one began.
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { offset = 0 }
        }
    }
}
