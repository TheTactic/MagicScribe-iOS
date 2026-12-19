import SwiftUI

struct SignupView: View {
    @Bindable var coordinator: OnboardingCoordinator

    private enum Field {
        case fullName, email, password
    }

    @State private var fullName = ""
    @State private var password = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    private let authService = AuthService()

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 44))
                        .foregroundStyle(Color.magicGoldOnLight)
                    Text("Create your account")
                        .font(.largeTitle.bold())
                        .foregroundStyle(Color.magicNavy)
                    Text("Voice-first documents — just speak.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 14) {
                    TextField("Full name", text: $fullName)
                        .textContentType(.name)
                        .inputFieldChrome()
                        .focused($focusedField, equals: .fullName)
                        .submitLabel(.next)

                    TextField("Email", text: $coordinator.draftEmail)
                        .textContentType(.emailAddress)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .inputFieldChrome()
                        .focused($focusedField, equals: .email)
                        .submitLabel(.next)

                    PasswordField(placeholder: "Password", text: $password, isNewPassword: true)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.go)

                    // Footnote + primary at 75% rather than caption + secondary:
                    // the grey caption was hard to read on the material card.
                    Text("At least 8 characters")
                        .font(.footnote)
                        .foregroundStyle(password.isEmpty || password.count >= 8 ? Color.primary.opacity(0.75) : Color.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .onSubmit {
                    switch focusedField {
                    case .fullName: focusedField = .email
                    case .email: focusedField = .password
                    case .password, .none:
                        focusedField = nil
                        if canSubmit { Task { await submit() } }
                    }
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                VStack(spacing: 12) {
                    Button {
                        focusedField = nil
                        Task { await submit() }
                    } label: {
                        if isSubmitting {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .accessibilityLabel("Creating account")
                        } else {
                            Text("Create account")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(MagicPrimaryButtonStyle())
                    .disabled(!canSubmit || isSubmitting)

                    Button("Already have an account? Log In") {
                        coordinator.advance(to: .login)
                    }
                    .font(.footnote)

                    Text("By creating an account, you agree to our [Terms of Service](https://magicscribe.tech/legal/terms) and [Privacy Policy](https://magicscribe.tech/legal/privacy).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, alignment: .leading) {
            OnboardingBackButton { coordinator.advance(to: .welcome) }
        }
        .onAppear { focusedField = .fullName }
    }

    private var email: String { coordinator.draftEmail }

    private var canSubmit: Bool {
        !fullName.trimmingCharacters(in: .whitespaces).isEmpty
            && email.contains("@")
            && password.count >= 8
    }

    private func submit() async {
        errorMessage = nil
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let result = try await authService.register(email: email, password: password, fullName: fullName)
            coordinator.recordSignupAccount(result.user, emailDeliveryFailed: result.emailDeliveryFailed)
        } catch let APIError.server(_, message) {
            // Surface the backend's real reason (rate limit, duplicate email, etc.)
            // instead of a blanket message that makes a correctly-working rejection
            // look identical to a broken backend.
            errorMessage = message ?? "Something went wrong — please try again."
        } catch {
            errorMessage = "Couldn't reach the server — check your connection and try again."
        }
    }
}

#Preview {
    SignupView(coordinator: OnboardingCoordinator())
}
