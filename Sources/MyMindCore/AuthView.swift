import ComposableArchitecture
import SwiftUI

public struct AuthView: View {
    @Bindable var store: StoreOf<AuthReducer>

    @Environment(\.theme) private var theme

    public init(store: StoreOf<AuthReducer>) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 6) {
                Text(store.mode == .signIn ? "Welcome back" : "Make a mind")
                    .font(.largeTitle.weight(.semibold))
                Text("Everything you save, in one place.")
                    .font(.callout)
                    .foregroundStyle(theme.textSecondary)
            }

            // The package also builds for macOS so the reducers can be tested without a
            // simulator; the keyboard modifiers below exist only on iOS.
            VStack(spacing: 12) {
                TextField("Email", text: $store.email)
                    .autocorrectionDisabled()
                    #if os(iOS)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                    #endif

                SecureField("Password", text: $store.password)
                    #if os(iOS)
                        .textContentType(store.mode == .signIn ? .password : .newPassword)
                    #endif
            }
            .textFieldStyle(.roundedBorder)

            if let failure = store.failure {
                FailureBanner(failure: failure, retry: { store.send(.submitTapped) })
            }

            Button {
                store.send(.submitTapped)
            } label: {
                // The label carries the in-flight state so the button never looks
                // idle while a request is out.
                Group {
                    if store.isInFlight {
                        ProgressView()
                    } else {
                        Text(store.mode == .signIn ? "Sign in" : "Create account")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!store.canSubmit)

            Button(store.mode == .signIn ? "Create an account" : "I already have an account") {
                store.send(.modeToggled)
            }
            .font(.footnote)
            .disabled(store.isInFlight)

            // The door for someone who wants to look before they commit. It asks for
            // nothing — no email, no password — so it is never gated on the form, and it
            // stays reachable even while a sign-in attempt is out.
            Button("Browse as guest") {
                store.send(.browseAsGuestTapped)
            }
            .font(.footnote.weight(.medium))
            .accessibilityIdentifier(AccessibilityID.browseAsGuest)
        }
        .padding(28)
        .motion(Motion.reveal, value: store.status)
    }
}

private struct FailureBanner: View {
    let failure: AuthReducer.Failure
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
            Text(message)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Only a failure the user can do nothing about earns a retry button.
            // Offering "retry" on a wrong password would be telling them to guess again.
            if failure == .unreachable || failure == .unexpected {
                Button("Retry", action: retry).font(.footnote.weight(.medium))
            }
        }
        .padding(12)
        .background(.red.opacity(0.1), in: .rect(cornerRadius: 10))
        .foregroundStyle(.red)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var icon: String {
        failure == .unreachable ? "wifi.exclamationmark" : "exclamationmark.triangle"
    }

    private var message: String {
        switch failure {
        case .invalidCredentials: "That email and password don't match."
        case .emailTaken: "That email already has a mind. Sign in instead."
        case .unreachable: "Couldn't reach the server. Check it's running and try again."
        case .unexpected: "Something went wrong on our side."
        }
    }
}
