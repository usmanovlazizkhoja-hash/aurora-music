import SwiftUI

/// Leads from the settings to the account.
struct AccountRow: View {
    @Environment(AuroraAccount.self) private var account

    var body: some View {
        NavigationLink { AccountView() } label: {
            HStack(spacing: 12) {
                Image(systemName: account.isSignedIn ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle")
                    .font(.title)
                    .foregroundStyle(AuroraTheme.violet)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if account.isSignedIn {
                        if account.email.isEmpty { Text("Signed in").font(.headline) } else { Text(verbatim: account.email).font(.headline).lineLimit(1) }
                        Text("AURORA account").font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                    } else {
                        Text("Sign in or create an account").font(.headline)
                        Text("Music plays without an account too").font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                    }
                }
            }
        }
    }
}

struct AccountView: View {
    @Environment(AuroraAccount.self) private var account

    var body: some View {
        Group {
            if account.isSignedIn { SignedInView() } else { SignInView() }
        }
        .scrollContentBackground(.hidden)
        .background(AuroraTheme.background)
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { account.problem = nil }
    }
}

private struct SignInView: View {
    @Environment(AuroraAccount.self) private var account
    @State private var isNew = true
    @State private var email = ""
    @State private var password = ""
    @State private var wasResetSent = false

    var body: some View {
        Form {
            if account.canUseGoogle {
                Section {
                    Button { Task { await account.signInWithGoogle() } } label: {
                        Text("Continue with Google").font(.headline).frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .disabled(account.isBusy)
                }
            }
            Section {
                Picker("Account", selection: $isNew) {
                    Text("Create an account").tag(true)
                    Text("Sign in").tag(false)
                }
                .pickerStyle(.segmented)
                TextField("Email", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(isNew ? .newPassword : .password)
                Button(action: submit) {
                    HStack {
                        if isNew { Text("Create an account") } else { Text("Sign in") }
                        Spacer()
                        if account.isBusy { ProgressView() }
                    }
                }
                .disabled(account.isBusy || email.isEmpty || password.isEmpty)
                if !isNew {
                    Button("Forgot the password?") {
                        Task { wasResetSent = await account.sendPasswordReset(to: email) }
                    }
                    .disabled(account.isBusy || email.isEmpty)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let problem = account.problem { Text(verbatim: problem).foregroundStyle(.orange) }
                    if wasResetSent { Text("If this address has an account, a message with a link to a new password is on its way.") }
                    if isNew { Text("At least 8 characters. Google's Firebase service keeps your email and checks the password; AURORA does not see it again.") }
                }
            }
        }
        .onChange(of: isNew) {
            account.problem = nil
            wasResetSent = false
        }
    }

    private func submit() {
        wasResetSent = false
        Task {
            if isNew {
                await account.createAccount(email: email, password: password)
            } else {
                await account.signIn(email: email, password: password)
            }
        }
    }
}

private struct SignedInView: View {
    @Environment(AuroraAccount.self) private var account
    @Environment(LibrarySync.self) private var sync
    @State private var isAskingToDelete = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Email") { Text(verbatim: account.email).lineLimit(1) }
                Button("Sign out") { account.signOut() }
            }
            if sync.isAvailable { SyncSection() }
            Section {
                Button("Delete the account", role: .destructive) { isAskingToDelete = true }
                    .disabled(account.isBusy)
                    .confirmationDialog("Delete the account?", isPresented: $isAskingToDelete, titleVisibility: .visible) {
                        Button("Delete the account", role: .destructive) { Task { await account.deleteAccount() } }
                    } message: {
                        Text("Your account and the playlists kept in it are removed for good. The music on this iPhone stays.")
                    }
            } footer: {
                if let problem = account.problem { Text(verbatim: problem).foregroundStyle(.orange) }
            }
        }
    }
}

/// What the account keeps, and what to do with it on this iPhone.
private struct SyncSection: View {
    @Environment(LibrarySync.self) private var sync
    @State private var isAskingToReplace = false

    var body: some View {
        Section {
            if let stored = sync.stored {
                LabeledContent("Songs", value: stored.songs.count.formatted())
                LabeledContent("Playlists", value: stored.playlists.count.formatted())
                if let date = sync.savedAt {
                    LabeledContent("Saved", value: date.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if sync.isLinked {
                Button("Save now") { Task { await sync.save() } }.disabled(sync.isBusy)
                if !sync.awaited.isEmpty {
                    Button("Download the missing songs: \(sync.awaited.count)") { Task { await sync.restore() } }.disabled(sync.isBusy)
                }
            } else if sync.stored != nil {
                Button("Download to this iPhone") { Task { await sync.restore() } }.disabled(sync.isBusy)
                Button("Replace with this iPhone's songs", role: .destructive) { isAskingToReplace = true }
                    .disabled(sync.isBusy)
                    .confirmationDialog("Replace what the account keeps?", isPresented: $isAskingToReplace, titleVisibility: .visible) {
                        Button("Replace", role: .destructive) { Task { await sync.save() } }
                    } message: {
                        Text("The playlists kept in the account until now will be lost.")
                    }
            } else if !sync.isBusy {
                Button("Try again") { Task { await sync.refresh() } }
            }
            if sync.isBusy { ProgressView().frame(maxWidth: .infinity) }
        } header: {
            Text("In your account")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if let problem = sync.problem { Text(verbatim: problem).foregroundStyle(.orange) }
                Text("Your account keeps the list of songs from the Online tab, favorites, playlists and radio stations. On a new iPhone they are downloaded again. Files you imported yourself are not included.")
            }
        }
        .task { if sync.stored == nil { await sync.refresh() } }
    }
}
