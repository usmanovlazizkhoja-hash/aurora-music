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
    private enum Field { case email, password }

    @Environment(AuroraAccount.self) private var account
    @State private var isNew = true
    @State private var email = ""
    @State private var password = ""
    @State private var isPasswordVisible = false
    @State private var wasResetSent = false
    @FocusState private var field: Field?

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                welcome
                VStack(spacing: 16) {
                    if account.canUseGoogle {
                        googleButton
                        HStack(spacing: 12) {
                            line
                            Text("or with email").font(.footnote).foregroundStyle(AuroraTheme.secondaryText).fixedSize()
                            line
                        }
                    }
                    form
                }
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(alignment: .top) { AuroraGlow() }
        .onChange(of: isNew) {
            account.problem = nil
            wasResetSent = false
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Image(.logo)
                .resizable()
                .frame(width: 88, height: 88)
                .clipShape(.rect(cornerRadius: 22, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.18)) }
                .shadow(color: AuroraTheme.violet.opacity(0.7), radius: 28)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Group { if isNew { Text("Your music stays with you") } else { Text("Welcome back") } }
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("One free AURORA account for all your devices")
                    .font(.subheadline)
                    .foregroundStyle(AuroraTheme.secondaryText)
            }
            .multilineTextAlignment(.center)
            HStack(alignment: .top, spacing: 8) {
                Benefit(symbol: "music.note.list", text: "Playlists are kept safe")
                Benefit(symbol: "heart.fill", text: "Favorites are not lost")
                Benefit(symbol: "iphone.and.arrow.forward", text: "Moves to a new iPhone")
            }
        }
    }

    private var googleButton: some View {
        Button {
            field = nil
            Task { await account.signInWithGoogle() }
        } label: {
            HStack(spacing: 12) {
                Image(.googleLogo).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                Text("Continue with Google").font(.headline)
            }
            .foregroundStyle(Color(white: 0.12))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(.white, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(account.isBusy)
    }

    private var form: some View {
        VStack(spacing: 12) {
            entry("envelope.fill", isActive: field == .email) {
                TextField("Email", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($field, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { field = .password }
            }
            entry("lock.fill", isActive: field == .password) {
                Group {
                    if isPasswordVisible {
                        TextField("Password", text: $password).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        SecureField("Password", text: $password)
                    }
                }
                .textContentType(isNew ? .newPassword : .password)
                .focused($field, equals: .password)
                .submitLabel(.go)
                .onSubmit(submit)
                Button { isPasswordVisible.toggle() } label: {
                    Image(systemName: isPasswordVisible ? "eye.slash" : "eye")
                        .foregroundStyle(AuroraTheme.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPasswordVisible ? "Hide the password" : "Show the password")
            }
            if let problem = account.problem {
                Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.circle.fill") }
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if wasResetSent {
                Text("If this address has an account, a message with a link to a new password is on its way.")
                    .font(.footnote)
                    .foregroundStyle(AuroraTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: submit) {
                Group {
                    if account.isBusy {
                        ProgressView().tint(.white)
                    } else if isNew {
                        Text("Create an account")
                    } else {
                        Text("Sign in")
                    }
                }
                .font(.headline)
                .foregroundStyle(.white.opacity(canSubmit || account.isBusy ? 1 : 0.8))
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(
                    LinearGradient(colors: [AuroraTheme.violet, AuroraTheme.blue], startPoint: .leading, endPoint: .trailing)
                        .opacity(canSubmit || account.isBusy ? 1 : 0.65),
                    in: .rect(cornerRadius: 16, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(!canSubmit)
            if !isNew {
                Button("Forgot the password?") {
                    Task { wasResetSent = await account.sendPasswordReset(to: email) }
                }
                .font(.subheadline)
                .frame(minHeight: 32)
                .disabled(account.isBusy || email.isEmpty)
            }
            Button { withAnimation { isNew.toggle() } } label: {
                HStack(spacing: 6) {
                    if isNew {
                        Text("Already have an account?").foregroundStyle(AuroraTheme.secondaryText)
                        Text("Sign in").fontWeight(.semibold)
                    } else {
                        Text("No account yet?").foregroundStyle(AuroraTheme.secondaryText)
                        Text("Create an account").fontWeight(.semibold)
                    }
                }
                .font(.subheadline)
                .frame(minHeight: 44)
            }
            .disabled(account.isBusy)
            if isNew {
                Text("At least 8 characters. Google's Firebase service keeps your email and checks the password; AURORA does not see it again.")
                    .font(.caption)
                    .foregroundStyle(AuroraTheme.secondaryText)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var canSubmit: Bool { !account.isBusy && !email.isEmpty && !password.isEmpty }

    private var line: some View { Rectangle().fill(.white.opacity(0.14)).frame(height: 1) }

    private func entry(_ symbol: String, isActive: Bool, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(isActive ? AuroraTheme.violet : AuroraTheme.secondaryText).frame(width: 22).accessibilityHidden(true)
            content()
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(minHeight: 52)
        .background(AuroraTheme.surface, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isActive ? AuroraTheme.violet : .white.opacity(0.10))
        }
    }

    private func submit() {
        guard canSubmit else { return }
        field = nil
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

/// One thing that an account is good for.
private struct Benefit: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(AuroraTheme.violet.opacity(0.28), in: .circle)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Northern lights behind the top of the account pages.
private struct AuroraGlow: View {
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

private struct SignedInView: View {
    @Environment(AuroraAccount.self) private var account
    @Environment(LibrarySync.self) private var sync
    @State private var isAskingToDelete = false

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Group {
                        if let letter = account.email.first { Text(verbatim: letter.uppercased()) } else { Image(systemName: "person.fill") }
                    }
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                    .frame(width: 84, height: 84)
                    .background(
                        LinearGradient(colors: [AuroraTheme.violet, AuroraTheme.blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: .circle
                    )
                    .shadow(color: AuroraTheme.violet.opacity(0.6), radius: 24)
                    .accessibilityHidden(true)
                    if !account.email.isEmpty { Text(verbatim: account.email).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.7) }
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                        Text("You are signed in").foregroundStyle(AuroraTheme.secondaryText)
                    }
                    .font(.subheadline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)
            if sync.isAvailable { SyncSection() }
            Section { Button("Sign out") { account.signOut() } }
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
        .background(alignment: .top) { AuroraGlow() }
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
