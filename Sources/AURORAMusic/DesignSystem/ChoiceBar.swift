import SwiftUI

/// A row of buttons of which one is chosen.
struct ChoiceBar<Value: Hashable>: View {
    /// The title of the first button, which removes the choice; `nil` when one must be chosen.
    var everything: LocalizedStringKey? = nil
    let values: [Value]
    let name: (Value) -> String
    /// Choices that need AURORA Pro. They have a lock, and the owner of `selection` decides what a tap does.
    var isLocked: (Value?) -> Bool = { _ in false }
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
        let isLocked = self.isLocked(value)
        let isSelected = selection == value && !isLocked
        return Button { selection = value } label: {
            HStack(spacing: 6) {
                title
                if isLocked { Image(systemName: "lock.fill").font(.caption2).accessibilityLabel(Text(verbatim: "Pro")) }
            }
        }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isLocked ? AuroraTheme.secondaryText : .white)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(isSelected ? AuroraTheme.violet : AuroraTheme.elevated, in: Capsule())
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
