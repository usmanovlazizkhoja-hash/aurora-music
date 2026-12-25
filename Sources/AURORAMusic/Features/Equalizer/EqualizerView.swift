import SwiftUI

/// Presets, ten bands, preamp and balance. Every change is heard immediately.
struct EqualizerView: View {
    @Environment(AudioSettingsStore.self) private var store
    @Environment(ProAccess.self) private var pro

    var body: some View {
        @Bindable var store = store
        List {
            Section {
                Toggle("Equalizer", isOn: $store.settings.isEqualizerEnabled)
            }
            .listRowBackground(AuroraTheme.surface)

            Section {
                presets
                    .listRowSeparator(.hidden)
                HStack(spacing: 0) {
                    ForEach(AudioSettings.bandFrequencies.indices, id: \.self) { index in
                        BandSlider(
                            gain: $store.settings.bandGains[index],
                            frequency: AudioSettings.bandFrequencies[index]
                        )
                    }
                }
                .frame(height: 230)
                .padding(.vertical, 6)
                slider("Preamp", value: $store.settings.preamp, in: AudioSettings.gainRange, step: 0.5) {
                    Text(verbatim: Self.decibels(store.settings.preamp))
                }
            } footer: {
                Text("If boosted sound becomes distorted, lower the preamp.")
            }
            .listRowBackground(AuroraTheme.surface)
            .disabled(!store.settings.isEqualizerEnabled)
            .opacity(store.settings.isEqualizerEnabled ? 1 : 0.5)

            Section {
                NavigationLink { ProGate { PreciseEqualizerView() } } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent {
                            if !pro.isOn { ProBadge() }
                        } label: {
                            Label("Headphones and exact bands", systemImage: "headphones")
                        }
                        if pro.isOn, store.settings.precise.isEnabled {
                            Group {
                                if let name = store.settings.precise.headphones { Text(verbatim: name) } else { Text("On") }
                            }
                            .font(.subheadline)
                            .foregroundStyle(AuroraTheme.secondaryText)
                        }
                    }
                }
            }
            .listRowBackground(AuroraTheme.surface)

            Section {
                slider("Balance", value: $store.settings.balance, in: -1...1, step: 0.1) {
                    balanceText
                }
            }
            .listRowBackground(AuroraTheme.surface)
        }
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle("Equalizer")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var presets: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(EqualizerPreset.allCases) { preset in
                    let isSelected = EqualizerPreset.matching(store.settings.bandGains) == preset
                    Button(preset.title) { store.settings.bandGains = preset.bandGains }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(isSelected ? AuroraTheme.violet : AuroraTheme.elevated, in: Capsule())
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var balanceText: Text {
        let percent = Int((abs(store.settings.balance) * 100).rounded())
        if percent == 0 { return Text("Centre") }
        return store.settings.balance < 0 ? Text("Left \(percent)%") : Text("Right \(percent)%")
    }

    private func slider(
        _ title: LocalizedStringKey,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double,
        @ViewBuilder valueLabel: () -> some View
    ) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(title, content: valueLabel)
            Slider(value: value, in: range, step: step) { Text(title) }
        }
    }

    static func decibels(_ gain: Double) -> String {
        let value = gain.formatted(
            .number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false))
        )
        return String(localized: "\(value) dB")
    }
}

/// A vertical slider for one band. Double-tap returns it to zero.
private struct BandSlider: View {
    @Binding var gain: Double
    let frequency: Double

    private var label: String {
        frequency < 1_000 ? "\(Int(frequency))" : "\(Int(frequency / 1_000))k"
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(verbatim: gain.formatted(.number.precision(.fractionLength(0...1))))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(gain == 0 ? AuroraTheme.secondaryText : .white)
            GeometryReader { proxy in
                let height = proxy.size.height
                let range = AudioSettings.gainRange
                let position = (range.upperBound - gain) / (range.upperBound - range.lowerBound) * height
                ZStack(alignment: .top) {
                    Capsule()
                        .fill(AuroraTheme.elevated)
                        .frame(width: 5)
                    Capsule()
                        .fill(AuroraTheme.violet)
                        .frame(width: 5, height: abs(position - height / 2))
                        .offset(y: min(position, height / 2))
                    Circle()
                        .fill(.white)
                        .frame(width: 20, height: 20)
                        .offset(y: position - 10)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                // High priority: otherwise the list scrolls instead.
                .highPriorityGesture(
                    DragGesture(minimumDistance: 4).onChanged { drag in
                        let fraction = min(max(drag.location.y / height, 0), 1)
                        let value = range.upperBound - fraction * (range.upperBound - range.lowerBound)
                        gain = (value * 2).rounded() / 2
                    }
                )
                .onTapGesture(count: 2) { gain = 0 }
            }
            Text(verbatim: label)
                .font(.caption2)
                .foregroundStyle(AuroraTheme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(Int(frequency)) hertz"))
        .accessibilityValue(EqualizerView.decibels(gain))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1.0 : -1.0
            gain = min(max(gain + step, AudioSettings.gainRange.lowerBound), AudioSettings.gainRange.upperBound)
        }
    }
}
