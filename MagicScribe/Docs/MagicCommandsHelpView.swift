import SwiftUI

/// Quick-reference list of the spoken "magic" commands, shown from the
/// sparkles dropdown next to Dictate / Voice Edit. Curated (one entry per
/// command, not every alias) — keep in sync with MagicCommandParser's
/// phrase table when commands are added there.
struct MagicCommandsHelpView: View {
    private struct Command: Identifiable {
        let phrase: String
        let effect: String
        var id: String { phrase }
    }

    private struct Section: Identifiable {
        let title: String
        let commands: [Command]
        var id: String { title }
    }

    private let sections: [Section] = [
        Section(title: "Style", commands: [
            Command(phrase: "Magic bold on / off", effect: "Bold text"),
            Command(phrase: "Magic italic on / off", effect: "Italic text"),
            Command(phrase: "Magic underline on / off", effect: "Underlined text"),
            Command(phrase: "Magic caps on / off", effect: "ALL CAPS"),
        ]),
        Section(title: "Headings", commands: [
            Command(phrase: "Magic heading one / two / three", effect: "Start a heading"),
            Command(phrase: "Magic heading off", effect: "Back to normal text"),
        ]),
        Section(title: "Layout", commands: [
            Command(phrase: "Magic new paragraph", effect: "Start a new paragraph"),
            Command(phrase: "Magic new line", effect: "Line break"),
        ]),
        Section(title: "Editing", commands: [
            Command(phrase: "Magic undo", effect: "Undo the last change"),
            Command(phrase: "Magic redo", effect: "Redo it"),
            Command(phrase: "Magic stop", effect: "Stop dictating"),
        ]),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label("Magic commands", systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("Say these anytime while dictating — they format your text and are never typed into the document.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(section.title.uppercased())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.magicGoldOnLight)
                        ForEach(section.commands) { command in
                            VStack(alignment: .leading, spacing: 1) {
                                Text("“\(command.phrase)”")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(command.effect)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .frame(idealWidth: 320, idealHeight: 560)
    }
}

#Preview {
    MagicCommandsHelpView()
}
