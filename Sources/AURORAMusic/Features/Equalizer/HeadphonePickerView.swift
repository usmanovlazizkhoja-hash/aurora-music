import SwiftUI

/// Finds the correction for a headphone model.
struct HeadphonePickerView: View {
    @Environment(AudioSettingsStore.self) private var store
    @Environment(\.headphoneCatalog) private var catalog
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [HeadphoneCatalog.Entry]?
    @State private var query = ""
    @State private var found: [HeadphoneCatalog.Entry] = []
    @State private var loading: HeadphoneCatalog.Entry.ID?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem {
                Text(verbatim: problem).foregroundStyle(.orange).listRowBackground(Color.clear)
                if entries == nil { Button("Try again") { Task { await load() } }.listRowBackground(AuroraTheme.surface) }
            } else if entries == nil {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
            Section {
                ForEach(found) { entry in
                    Button { Task { await choose(entry) } } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: entry.name).foregroundStyle(.white)
                                Text("Measured by \(entry.source)").font(.caption).foregroundStyle(AuroraTheme.secondaryText)
                            }
                            Spacer()
                            if loading == entry.id { ProgressView() }
                        }
                    }
                    .disabled(loading != nil)
                }
                .listRowBackground(AuroraTheme.surface)
                if found.isEmpty, entries != nil, !query.isEmpty {
                    Text("This model was not found. Check the name or try a part of it.")
                        .foregroundStyle(AuroraTheme.secondaryText)
                        .listRowBackground(Color.clear)
                }
            } footer: {
                Text("The corrections come from the open AutoEq project and are loaded from GitHub. When a model has several measurements, try each and keep the one you like.")
            }
        }
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "For example AirPods Pro")
        .autocorrectionDisabled()
        .navigationTitle("Your headphones")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            search()
        }
    }

    private func load() async {
        problem = nil
        do {
            entries = try await catalog?.entries()
            search()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func search() {
        found = Array(HeadphoneCatalog.matches(query, in: entries ?? []).prefix(60))
    }

    private func choose(_ entry: HeadphoneCatalog.Entry) async {
        guard let catalog else { return }
        loading = entry.id
        problem = nil
        defer { loading = nil }
        do {
            store.settings.precise = try await catalog.equalizer(for: entry)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

private struct HeadphoneCatalogKey: EnvironmentKey {
    static let defaultValue: HeadphoneCatalog? = HeadphoneCatalog(client: URLSessionHTTPClient())
}

extension EnvironmentValues {
    /// Where corrections for headphones come from.
    var headphoneCatalog: HeadphoneCatalog? {
        get { self[HeadphoneCatalogKey.self] }
        set { self[HeadphoneCatalogKey.self] = newValue }
    }
}
