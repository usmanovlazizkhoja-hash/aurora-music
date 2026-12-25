import SwiftUI

/// A correction for the user's headphones, or filters set by hand.
struct PreciseEqualizerView: View {
    @Environment(AudioSettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let precise = store.settings.precise
        List {
            Section {
                NavigationLink { HeadphonePickerView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "headphones")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(AuroraTheme.violet.opacity(0.35), in: .circle)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            if let name = precise.headphones {
                                Text(verbatim: name).font(.headline)
                                if let source = precise.source {
                                    Text("Measured by \(source)").font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                                }
                            } else {
                                Text("Choose your headphones").font(.headline)
                                Text("AURORA evens out their sound").font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                            }
                        }
                    }
                }
                Toggle("Correction is on", isOn: $store.settings.precise.isEnabled)
                    .disabled(precise.filters.isEmpty)
            }
            .listRowBackground(AuroraTheme.surface)

            if !precise.filters.isEmpty {
                Section {
                    ResponseCurve(equalizer: precise)
                        .frame(height: 170)
                        .opacity(precise.isEnabled ? 1 : 0.4)
                    VStack(alignment: .leading) {
                        LabeledContent("Preamp") { Text(verbatim: EqualizerView.decibels(precise.preamp)) }
                        Slider(value: $store.settings.precise.preamp, in: PreciseEqualizer.preampRange, step: 0.5) { Text("Preamp") }
                    }
                } footer: {
                    Text("If boosted sound becomes distorted, lower the preamp.")
                }
                .listRowBackground(AuroraTheme.surface)
            }

            Section("Exact bands") {
                ForEach($store.settings.precise.filters) { $filter in
                    NavigationLink { FilterEditor(filter: $filter) } label: { FilterRow(filter: filter) }
                }
                .onDelete { store.settings.precise.filters.remove(atOffsets: $0) }
                if precise.canAddFilter {
                    Button("Add a band", systemImage: "plus") {
                        store.settings.precise.filters.append(PreciseEqualizer.Filter())
                        store.settings.precise.isEnabled = true
                    }
                }
                if !precise.filters.isEmpty {
                    Button("Remove everything", role: .destructive) { store.settings.precise = PreciseEqualizer() }
                }
            }
            .listRowBackground(AuroraTheme.surface)
        }
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle("Headphones and exact bands")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FilterRow: View {
    let filter: PreciseEqualizer.Filter

    var body: some View {
        LabeledContent {
            Text(verbatim: EqualizerView.decibels(filter.gain)).monospacedDigit()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Int(filter.frequency.rounded())) Hz").monospacedDigit()
                Text(filter.kind.title).font(.caption).foregroundStyle(AuroraTheme.secondaryText)
            }
        }
    }
}

private struct FilterEditor: View {
    @Binding var filter: PreciseEqualizer.Filter

    /// Hearing is logarithmic, so the slider is too.
    private var octave: Binding<Double> {
        Binding(get: { log2(filter.frequency) }, set: { filter.frequency = pow(2, $0).rounded() })
    }

    var body: some View {
        List {
            Picker("Kind", selection: $filter.kind) {
                ForEach(PreciseEqualizer.Filter.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .listRowBackground(AuroraTheme.surface)
            VStack(alignment: .leading) {
                LabeledContent("Frequency") { Text("\(Int(filter.frequency.rounded())) Hz") }
                Slider(value: octave, in: log2(PreciseEqualizer.frequencyRange.lowerBound)...log2(PreciseEqualizer.frequencyRange.upperBound)) { Text("Frequency") }
            }
            .listRowBackground(AuroraTheme.surface)
            VStack(alignment: .leading) {
                LabeledContent("Gain") { Text(verbatim: EqualizerView.decibels(filter.gain)) }
                Slider(value: $filter.gain, in: PreciseEqualizer.gainRange, step: 0.5) { Text("Gain") }
            }
            .listRowBackground(AuroraTheme.surface)
            VStack(alignment: .leading) {
                LabeledContent("Sharpness (Q)") { Text(verbatim: filter.q.formatted(.number.precision(.fractionLength(1)))) }
                Slider(value: $filter.q, in: PreciseEqualizer.qRange, step: 0.1) { Text("Sharpness (Q)") }
            }
            .listRowBackground(AuroraTheme.surface)
        }
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle("\(Int(filter.frequency.rounded())) Hz")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension PreciseEqualizer.Filter.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .peak: "Peak"
        case .lowShelf: "Low shelf"
        case .highShelf: "High shelf"
        }
    }
}

/// The level at every frequency, from 20 Hz to 20 kHz.
private struct ResponseCurve: View {
    let equalizer: PreciseEqualizer
    private let span = 18.0

    var body: some View {
        Canvas { context, size in
            func y(_ level: Double) -> Double { size.height / 2 * (1 - min(max(level / span, -1), 1)) }
            func x(_ frequency: Double) -> Double { size.width * log10(frequency / 20) / 3 }
            var grid = Path()
            for level in stride(from: -12.0, through: 12, by: 6) {
                grid.move(to: CGPoint(x: 0, y: y(level)))
                grid.addLine(to: CGPoint(x: size.width, y: y(level)))
            }
            for frequency in [100.0, 1_000, 10_000] {
                grid.move(to: CGPoint(x: x(frequency), y: 0))
                grid.addLine(to: CGPoint(x: x(frequency), y: size.height))
                context.draw(
                    Text(verbatim: frequency < 1_000 ? "100" : "\(Int(frequency / 1_000))k").font(.caption2).foregroundStyle(AuroraTheme.secondaryText),
                    at: CGPoint(x: x(frequency) + 4, y: size.height), anchor: .bottomLeading
                )
            }
            context.stroke(grid, with: .color(.white.opacity(0.10)))
            var curve = Path()
            for step in 0...120 {
                let frequency = 20 * pow(1_000, Double(step) / 120)
                let point = CGPoint(x: x(frequency), y: y(equalizer.level(at: frequency)))
                if step == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
            }
            context.stroke(
                curve,
                with: .linearGradient(
                    Gradient(colors: [AuroraTheme.violet, AuroraTheme.blue]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
                ),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
            )
        }
        .accessibilityHidden(true)
    }
}
