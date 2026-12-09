import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct SettingsView: View {
    let controller: SessionController
    let draftCount: Int
    let isLibraryBusy: Bool
    let onSignIn: (String) -> Void
    let onSignOut: () -> Void
    @Environment(\.openURL) private var openURL
    @AppStorage("githubOAuthClientID") private var clientID = ""

    var body: some View {
        NavigationStack {
            Form {
                if let error = controller.errorMessage {
                    Section { MessageBanner(text: error, isError: true) { controller.errorMessage = nil } }
                }
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Git2Blog", systemImage: "point.3.connected.trianglepath.dotted").font(.title2.bold())
                        Text("Write here. Publish to your GitHub.").foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
                Section("GitHub account") {
                    if let user = controller.user {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Connected as").font(.caption).foregroundStyle(.secondary)
                            Text("@\(user.login)").textSelection(.enabled)
                        }
                        Button("Sign Out", role: .destructive, action: onSignOut)
                            .disabled(isLibraryBusy || controller.isSigningIn)
                        Text("Signing out keeps drafts on this device. Sign back in to the same account to access them.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Label("GitHub is not connected", systemImage: "person.crop.circle.badge.questionmark")
                    }
                }
                Section {
                    TextField("OAuth Client ID", text: $clientID)
                        .autocorrectionDisabled()
                        #if !os(macOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .disabled(controller.isSigningIn)
                    if let registrationURL = URL(string: "https://github.com/settings/applications/new") {
                        Link("Register a GitHub OAuth App", destination: registrationURL)
                    }
                    Text("Enter the Client ID from your GitHub OAuth app and enable Device Flow in its settings. A client secret is not needed.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !controller.isSigningIn {
                        Button(controller.user == nil ? "Sign In with GitHub" : "Reconnect GitHub") { onSignIn(clientID) }
                            .buttonStyle(.borderedProminent)
                            .disabled(clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLibraryBusy)
                    }
                } header: {
                    Text("GitHub configuration")
                }
                if controller.isSigningIn {
                    Section("Complete sign-in") {
                        if let authorization = controller.deviceAuthorization {
                            Text("Enter this code on GitHub:").foregroundStyle(.secondary)
                            Text(authorization.userCode)
                                .font(.system(.title2, design: .monospaced).weight(.bold))
                                .textSelection(.enabled)
                                .minimumScaleFactor(0.7)
                            Button("Copy Code", systemImage: "doc.on.doc") { copy(authorization.userCode) }
                            Button("Continue on GitHub", systemImage: "arrow.up.right.square") { openURL(authorization.verificationURI) }
                                .buttonStyle(.borderedProminent)
                            ProgressView("Waiting for GitHub approval…")
                        } else {
                            ProgressView("Requesting a sign-in code…")
                        }
                        Button("Cancel Sign-in", role: .cancel) { controller.cancelSignIn() }
                    }
                }
                Section("On this device") {
                    LabeledContent("Saved drafts", value: String(draftCount))
                    Text("Drafts and their papers save automatically as you write.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Settings")
        }
    }

    private func copy(_ value: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        #else
        UIPasteboard.general.string = value
        #endif
    }
}
