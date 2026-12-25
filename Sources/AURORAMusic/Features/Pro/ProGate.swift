import SwiftUI

/// Shows a function of AURORA Pro, or the page of Pro while it is off.
struct ProGate<Content: View>: View {
    @Environment(ProAccess.self) private var pro
    @ViewBuilder let content: () -> Content

    var body: some View {
        if pro.isOn { content() } else { ProView() }
    }
}

/// The page of AURORA Pro as a sheet, or the function itself once Pro is on.
struct ProSheet<Content: View>: View {
    @Environment(ProAccess.self) private var pro
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: () -> Content

    var body: some View {
        if pro.isOn {
            content()
        } else {
            NavigationStack {
                ProView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                }
            }
        }
    }
}

struct ProBadge: View {
    var body: some View {
        Text(verbatim: "PRO")
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(ProBadge.gradient, in: .capsule)
    }

    static let gradient = LinearGradient(
        colors: [AuroraTheme.violet, AuroraTheme.blue], startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

/// A row in place of a setting that needs Pro.
struct ProLockedRow: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        NavigationLink { ProView() } label: {
            LabeledContent { ProBadge() } label: { Text(title) }
        }
    }
}
