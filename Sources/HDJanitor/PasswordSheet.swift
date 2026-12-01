import SwiftUI

/// Asks for the password that `sudo` needs, and says what it allows.
struct PasswordSheet: View {
    let pending: PendingChange
    let model: TimeMachineModel
    @State private var password = ""
    @FocusState private var isPasswordFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(pending.title)
                .font(.headline)
            Text("Enter the password for “\(NSUserName())” to allow this. HD Janitor passes it to macOS and does not keep it.")
                .foregroundStyle(.secondary)
            SecureField("Password", text: $password)
                .focused($isPasswordFocused)
                // Return in the field does not reach the default button.
                .onSubmit(confirm)
            if model.isWrongPassword {
                Label("Wrong password. Try again.", systemImage: "exclamationmark.triangle")
            }
            HStack {
                if model.isApplying {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel, action: model.cancelPending)
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isApplying)
                Button(pending.action, action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || model.isApplying)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled(model.isApplying)
        .onAppear { isPasswordFocused = true }
        .onChange(of: model.isWrongPassword) {
            guard model.isWrongPassword else { return }
            password = ""
            isPasswordFocused = true
        }
    }

    private func confirm() {
        model.confirm(password: password)
    }
}
