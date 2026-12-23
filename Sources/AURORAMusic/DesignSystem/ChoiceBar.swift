import SwiftUI

/// A row of buttons of which one is chosen.
struct ChoiceBar<Value: Hashable>: View {
    /// The title of the first button, which removes the choice; `nil` when one must be chosen.
    var everything: LocalizedStringKey? = nil
    let values: [Value]
    let name: (Value) -> String
    @Binding var selection: Value?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let everything { button(Text(everything), value: nil) }
                ForEach(values, id: \.self) { button(Text(verbatim: name($0)), value: $0) }
            }
        }
        .scrollClipDisabled()
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func button(_ title: Text, value: Value?) -> some View {
        Button { selection = value } label: { title }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(selection == value ? AuroraTheme.violet : AuroraTheme.elevated, in: Capsule())
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection == value ? .isSelected : [])
    }
}
