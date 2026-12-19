import SwiftUI

extension View {
    /// Shared text-input chrome for the auth screens. Used by plain
    /// TextFields *and* PasswordField so they render identically — mixing
    /// `.roundedBorder` with PasswordField's own padding/stroke made the
    /// password box visibly taller, inset, and differently filled.
    func inputFieldChrome() -> some View {
        self
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.3)))
    }
}

/// "‹ Back" for the onboarding Sign up / Log in screens. The flow is an
/// enum state machine, not a NavigationStack, so there's no system back
/// button — without this, tapping Create Account or Log In on Welcome was
/// a one-way trip.
struct OnboardingBackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Back", systemImage: "chevron.left")
                .font(.body.weight(.medium))
        }
        .foregroundStyle(Color.magicBlueButton)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }
}

/// Full-width primary action button (Create account / Log In). Replaces
/// `.borderedProminent` because its system disabled state is light-grey
/// text on a light-grey fill, which is hard to read. Disabled here keeps
/// the brand hue: magicBlueButton text on a 12% tint of itself (~4.6:1).
struct MagicPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? Color.white : Color.magicBlueButton)
            .tint(isEnabled ? Color.white : Color.magicBlueButton)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(
                Capsule().fill(isEnabled ? Color.magicBlueButton : Color.magicBlueButton.opacity(0.12))
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
