import SwiftUI

struct SignInSheet: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.signInNeedsCode ? Strings.codeField : Strings.signIn)
                .font(.title3.bold())

            if model.signInNeedsCode {
                Text(Strings.signInHint).font(.callout).foregroundStyle(.secondary)
                TextField(Strings.codeField, text: $model.signInCode)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await model.submitSignInCode() } }
            } else {
                TextField(Strings.appleIDField, text: $model.signInEmail)
                    .textFieldStyle(.roundedBorder)
                SecureField(Strings.passwordField, text: $model.signInPassword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await model.beginSignIn() } }
            }

            if let error = model.signInError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if model.signInInProgress {
                    ProgressView().controlSize(.small)
                    Text(Strings.signInInProgress).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(Strings.cancel) { model.dismissSignIn() }
                    .keyboardShortcut(.cancelAction)
                Button(model.signInNeedsCode ? Strings.confirm : Strings.signInShort) {
                    Task {
                        if model.signInNeedsCode {
                            await model.submitSignInCode()
                        } else {
                            await model.beginSignIn()
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(model.signInInProgress)
            }
        }
        .padding(24)
        .frame(width: 400)
    }
}
