import GariCore
import SwiftUI

/// Ask for a password only after verifying the bundled helper.
struct AdminSheet: View {
    let model: ScanModel
    @State private var password = ""
    @FocusState private var isPasswordFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.isAdmin {
                Text("Admin Mode Is On")
                    .font(.headline)
                Text("Gari reads and moves what other accounts and macOS own. Each move still asks first, and what moves goes to your Trash.")
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Close", role: .cancel, action: model.closeAdminSheet)
                        .keyboardShortcut(.cancelAction)
                    Button("Leave Admin Mode", action: model.leaveAdmin)
                        .keyboardShortcut(.defaultAction)
                }
            } else if model.adminTrust == .ready {
                Text("Enter Admin Mode?")
                    .font(.headline)
                Label("Gari can then read, and move to your Trash, what other accounts and macOS own. Removing such an item can stop software working for every account on this Mac.",
                      systemImage: "exclamationmark.triangle")
                Text("What macOS privacy protection guards still needs Full Disk Access. Enter the password for “\(NSUserName())”. Gari passes it to macOS once and does not keep it.")
                    .foregroundStyle(.secondary)
                SecureField("Password", text: $password)
                    .focused($isPasswordFocused)
                    .onAppear { isPasswordFocused = true }
                    .disabled(model.isEnteringAdmin)
                    // Return in the field does not reach the default button.
                    .onSubmit(enter)
                if model.isWrongAdminPassword {
                    Label("Wrong password. Try again.", systemImage: "exclamationmark.triangle")
                }
                if let failure = model.adminFailure, !failure.isEmpty {
                    Label("Admin mode could not start: \(sanitized(failure))", systemImage: "exclamationmark.triangle")
                }
                HStack {
                    if model.isEnteringAdmin {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Spacer()
                    Button("Cancel", role: .cancel, action: model.closeAdminSheet)
                        .keyboardShortcut(.cancelAction)
                        .disabled(model.isEnteringAdmin)
                    Button("Enter Admin Mode", action: enter)
                        .keyboardShortcut(.defaultAction)
                        .disabled(password.isEmpty || model.isEnteringAdmin)
                }
            } else {
                verification
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 460)
        .interactiveDismissDisabled(model.isEnteringAdmin)
        .onChange(of: model.isWrongAdminPassword) {
            guard model.isWrongAdminPassword else { return }
            password = ""
            isPasswordFocused = true
        }
    }

    @ViewBuilder private var verification: some View {
        switch model.adminTrust {
        case .unavailable(let reason):
            Label("Admin Mode Unavailable", systemImage: "exclamationmark.triangle").font(.headline)
            Text(reason)
        case nil:
            ProgressView("Checking the admin helper…").controlSize(.small)
        case .ready:
            EmptyView()
        }
        HStack {
            Spacer()
            Button("Cancel", role: .cancel, action: model.closeAdminSheet)
                .keyboardShortcut(.cancelAction)
            if model.adminTrust != nil {
                Button("Check Again", action: model.checkAdminHelper)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func enter() {
        model.enterAdmin(password: password)
        password = ""
    }
}
