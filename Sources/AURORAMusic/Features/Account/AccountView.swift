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
    @State private var isAskingToDelete = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Email") { Text(verbatim: account.email).lineLimit(1) }
                Button("Sign out") { account.signOut() }
            }
            Section {
                Button("Delete the account", role: .destructive) { isAskingToDelete = true }
                    .disabled(account.isBusy)
                    .confirmationDialog("Delete the account?", isPresented: $isAskingToDelete, titleVisibility: .visible) {
                        Button("Delete the account", role: .destructive) { Task { await account.deleteAccount() } }
                    } message: {
                        Text("Your account is removed for good. The music on this iPhone stays.")
                    }
            } footer: {
                if let problem = account.problem { Text(verbatim: problem).foregroundStyle(.orange) }
            }
        }
    }
}
