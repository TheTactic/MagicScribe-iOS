import SwiftUI

/// App Store Review Guideline 5.1.2(i): personal data may only be shared
/// with a third-party AI after the app clearly says so and the user
/// explicitly agrees. Dictation (OpenAI transcription + Anthropic refine)
/// and Voice Edit (OpenAI transcription + Anthropic edit) both do, so
/// DocsEditorView asks here before the first of either, and My Docs' "•••"
/// menu reopens it so the choice can be reviewed or withdrawn.
enum AIDataConsent {
    /// Per device. Turning it off just means the next Dictate / Voice Edit
    /// asks again.
    static let storageKey = "ms_ai_data_consent_v1"
}

struct AIDataConsentView: View {
    /// Opened from the menu by someone who already allowed it — offers
    /// "Turn Off" instead of "Not Now".
    let isAlreadyAllowed: Bool
    let onAllow: () -> Void
    let onDecline: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(Color.magicBlueButton)
                        .accessibilityHidden(true)
                    Text("How MagicScribe uses AI")
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                    Text("To turn your voice into polished text, MagicScribe shares data with two AI services:")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 16) {
                    disclosureRow(
                        icon: "waveform",
                        title: "OpenAI",
                        detail: "Receives your recorded audio when you Dictate or use Voice Edit, to transcribe it into text."
                    )
                    disclosureRow(
                        icon: "doc.text",
                        title: "Anthropic (Claude)",
                        detail: "Receives your dictated text and your document's text, to fix transcription mistakes and to carry out your Voice Edit instructions."
                    )
                    disclosureRow(
                        icon: "iphone",
                        title: "Stays on your iPhone",
                        detail: "The live words in the dream bubble are recognized on your device and aren't sent anywhere."
                    )
                }

                Text("This data is used only to provide these features. MagicScribe never sells it or uses it for advertising. Details are in our [Privacy Policy](https://magicscribe.tech/legal/privacy).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                VStack(spacing: 10) {
                    Button(action: onAllow) {
                        Text(isAlreadyAllowed ? "Keep Allowing" : "Allow")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(MagicPrimaryButtonStyle())

                    Button(action: onDecline) {
                        Text(isAlreadyAllowed ? "Turn Off" : "Not Now")
                            .font(.body.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .foregroundStyle(isAlreadyAllowed ? Color.red : Color.magicBlueButton)

                    Text(isAlreadyAllowed
                         ? "If you turn this off, Dictate and Voice Edit will ask again before they're used."
                         // Non-breaking spaces keep the menu path from wrapping mid-name.
                         : "Dictate and Voice Edit need this. You can change it anytime in My\u{00A0}Docs\u{00A0}›\u{00A0}•••\u{00A0}›\u{00A0}AI\u{00A0}Data\u{00A0}Sharing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(24)
        }
        .interactiveDismissDisabled(!isAlreadyAllowed)
    }

    private func disclosureRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.magicBlueButton)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    AIDataConsentView(isAlreadyAllowed: false, onAllow: {}, onDecline: {})
}
