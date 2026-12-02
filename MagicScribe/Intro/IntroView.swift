import SwiftUI

// MARK: - Tweakables

/// First-launch intro tuning. The words themselves live in Intro/IntroCopy.json
/// (one entry per language); everything about timing and sizing is here.
enum IntroConfig {
    /// How long each rotating word stays before the next — eases from a
    /// lingering first word to a quick flick. Extra words reuse the last value.
    static let wordHolds: [Double] = [0.6, 0.42, 0.3, 0.21, 0.15, 0.11, 0.08, 0.07]
    /// Flat launch-screen colour → full gradient/glow/waves/grain.
    static let backgroundReveal: Double = 0.4
    static let firstWordDelay: Double = 0.15
    /// Slot roll duration for slow words; fast words roll in 75% of their hold.
    static let maxRoll: Double = 0.32
    /// Motion blur on the fastest flicks (points); slow words get none.
    static let maxMotionBlur: CGFloat = 4
    static let finalHold: Double = 0.8
    /// Cross-fade into onboarding (used by the host when it removes the intro).
    static let crossFade: Double = 0.45
    /// Reduce Motion: final line fades in, stays this long, then hands off.
    static let reduceMotionHold: Double = 1.4

    /// Design size; scaled down per language only if the longest phrase
    /// wouldn't otherwise fit the screen width.
    static let baseFontSize: CGFloat = 46
    static let horizontalMargin: CGFloat = 20
    /// Matches the App Store artwork: extra-bold, -0.02em tracking.
    static let fontWeight: Font.Weight = .heavy
    static let tracking: CGFloat = -0.02

    /// Languages the intro is translated into. Anything else falls back to English.
    static let languages = ["en", "es", "fr"]
}

// MARK: - Copy

/// The intro's words in one language, loaded from Intro/IntroCopy.json.
///
/// Deliberately a plain bundled JSON file rather than a String Catalog: any
/// .lproj in the app makes the App Store list that language as supported,
/// and only this intro is translated (dictation itself supports en/es/fr,
/// but the app's UI is English-only).
struct IntroCopy: Equatable {
    let fixed: String
    let words: [String]
    /// Final line after `fixed`, with *starred* words in the brand accent colour.
    let finalTail: AttributedString
    let finalTailPlain: String
    let accessibilityHint: String

    /// The device's first preferred language if the intro has it, else English.
    static func preferredLanguage() -> String {
        let code = Locale.preferredLanguages.first.map { Locale(identifier: $0).language.languageCode?.identifier ?? "en" } ?? "en"
        return IntroConfig.languages.contains(code) ? code : "en"
    }

    static func forPreferredLanguage() -> IntroCopy { load(language: preferredLanguage()) }

    private struct Entry: Decodable {
        let fixed: String
        let words: [String]
        let finalTail: String
        let accessibilityHint: String
    }

    /// One language's entry from IntroCopy.json; falls back to English if the
    /// language is missing, and to built-in English if the file can't be read.
    static func load(language: String) -> IntroCopy {
        let entries = Bundle.main.url(forResource: "IntroCopy", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: stripAbout($0)) } ?? [:]
        let entry = entries[language] ?? entries["en"] ?? Entry(
            fixed: "Dictate",
            words: ["novels", "reports", "essays", "scientific journals", "emails", "meeting notes", "letters", "speeches"],
            finalTail: "*anything*.", accessibilityHint: "Double-tap to skip.")
        return IntroCopy(
            fixed: entry.fixed,
            words: entry.words,
            finalTail: accented(entry.finalTail),
            finalTailPlain: entry.finalTail.replacingOccurrences(of: "*", with: ""),
            accessibilityHint: entry.accessibilityHint
        )
    }

    /// The file's top-level "_about" note isn't a language entry.
    private static func stripAbout(_ data: Data) -> Data {
        guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return data }
        object.removeValue(forKey: "_about")
        return (try? JSONSerialization.data(withJSONObject: object)) ?? data
    }

    /// "*anything*." → "anything" in gold, "." in the default (white) style.
    private static func accented(_ marked: String) -> AttributedString {
        var result = AttributedString()
        for (index, part) in marked.components(separatedBy: "*").enumerated() where !part.isEmpty {
            var run = AttributedString(part)
            if index.isMultiple(of: 2) == false { run.foregroundColor = .magicGold }
            result += run
        }
        return result
    }
}

// MARK: - Intro

/// Animated first-launch intro: "Dictate" stays put while the word after it
/// rolls through the list like a slot machine, accelerating until it lands on
/// "Dictate anything." Tap anywhere to skip. Self-contained — the host only
/// decides when to show it and what to do when it finishes.
struct IntroView: View {
    let copy: IntroCopy
    let onFinished: () -> Void
    /// Previews only: force the Reduce Motion path (the system setting is read-only).
    private let reduceMotionOverride: Bool?

    init(copy: IntroCopy = .forPreferredLanguage(), reduceMotionOverride: Bool? = nil, onFinished: @escaping () -> Void) {
        self.copy = copy
        self.reduceMotionOverride = reduceMotionOverride
        self.onFinished = onFinished
    }

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { reduceMotionOverride ?? systemReduceMotion }
    @State private var revealed = false
    /// nil = nothing shown yet; 0..<words.count = rotating word; words.count = final line.
    @State private var step: Int?
    @State private var motionBlur: CGFloat = 0
    @State private var tick = 0
    @State private var landed = false
    @State private var finished = false
    @State private var widths = MeasuredWidths()

    private var finalStep: Int { copy.words.count }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                IntroBackground(revealed: revealed, animateWaves: !reduceMotion)
                let layout = layout(forWidth: proxy.size.width)
                line(fontSize: layout.fontSize)
                    // Centred on the final line; while words spin, shifted
                    // left just enough for the longest one, then glides to
                    // centre with the landing spring. "Dictate" never moves
                    // while the words change.
                    .offset(x: step == finalStep ? 0 : layout.spinOffset)
                    .opacity(widths.isComplete(wordCount: copy.words.count) ? 1 : 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .background { measurements }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.5), trigger: tick)
        .sensoryFeedback(.impact(weight: .medium), trigger: landed) { _, new in new }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(copy.fixed) \(copy.finalTailPlain)")
        .accessibilityHint(copy.accessibilityHint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { finish() }
        .task { await run() }
    }

    // MARK: Layout

    /// "Dictate" plus the rolling slot. The slot is exactly as wide as the
    /// final tail ("anything."), so the group's own centre is the final line's
    /// centre; longer words overflow to the right without moving "Dictate".
    private func line(fontSize size: CGFloat) -> some View {
        let scale = size / IntroConfig.baseFontSize
        return HStack(alignment: .firstTextBaseline, spacing: wordSpacing * scale) {
            styled(Text(copy.fixed), size: size)
            slot(fontSize: size)
                .frame(width: widths.tail * scale, alignment: .leading)
        }
    }

    private func slot(fontSize size: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            // Invisible stand-in keeps the slot's baseline (and height) stable
            // while words roll in and out.
            styled(Text(copy.finalTail), size: size).hidden()
            if let step {
                Group {
                    if step < copy.words.count {
                        styled(Text(copy.words[step]), size: size)
                    } else {
                        styled(Text(copy.finalTail), size: size)
                    }
                }
                .fixedSize()
                .id(step)
                .transition(SlotRoll(distance: reduceMotion ? 0 : size * 1.05, blur: reduceMotion ? 0 : motionBlur))
            }
        }
        // Vertical-only fade at the slot's top/bottom edges; wide enough that
        // long words overflowing to the right are never clipped.
        .mask(alignment: .leading) {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.28),
                                   .init(color: .black, location: 0.72), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: 4000, height: size * 1.7)
        }
    }

    private func styled(_ text: Text, size: CGFloat) -> some View {
        text
            .font(.system(size: size, weight: IntroConfig.fontWeight))
            .tracking(IntroConfig.tracking * size)
            .foregroundStyle(.white)
            .lineLimit(1)
    }

    private var wordSpacing: CGFloat { IntroConfig.baseFontSize * 0.26 }

    /// Font size and spin-time offset for a screen width. The size is the
    /// largest (≤ base) at which the longest "Dictate <word>" fits between the
    /// margins; the offset slides the group left from final-line centring only
    /// as far as that longest word needs.
    private func layout(forWidth width: CGFloat) -> (fontSize: CGFloat, spinOffset: CGFloat) {
        let fixed = widths.fixed, tail = widths.tail, longest = max(widths.words.values.max() ?? 0, tail)
        guard fixed > 0, tail > 0 else { return (IntroConfig.baseFontSize, 0) }
        let room = width - 2 * IntroConfig.horizontalMargin
        let scale = min(1, room / (fixed + wordSpacing + longest), room / (fixed + wordSpacing + tail))
        let finalWidth = scale * (fixed + wordSpacing + tail)
        let centredLeft = (width - finalWidth) / 2
        let spinLeft = min(centredLeft, width - IntroConfig.horizontalMargin - scale * (fixed + wordSpacing + longest))
        return (IntroConfig.baseFontSize * scale, spinLeft - centredLeft)
    }

    /// Every phrase measured once at the base size (text width scales linearly).
    private var measurements: some View {
        ZStack {
            measure(Text(copy.fixed)) { widths.fixed = $0 }
            measure(Text(copy.finalTail)) { widths.tail = $0 }
            ForEach(Array(copy.words.enumerated()), id: \.offset) { index, word in
                measure(Text(word)) { widths.words[index] = $0 }
            }
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private func measure(_ text: Text, into store: @escaping (CGFloat) -> Void) -> some View {
        styled(text, size: IntroConfig.baseFontSize)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { store($0) }
    }

    // MARK: Sequence

    private func run() async {
        withAnimation(.easeOut(duration: IntroConfig.backgroundReveal)) { revealed = true }

        if reduceMotion {
            withAnimation(.easeOut(duration: 0.45)) { step = finalStep }
            guard await pause(IntroConfig.reduceMotionHold) else { return }
            finish()
            return
        }

        guard await pause(IntroConfig.firstWordDelay) else { return }
        for index in 0..<copy.words.count {
            // The roll into this word is paced by the previous word's hold,
            // so rolls shorten (and blur more) as the sequence accelerates.
            let pace = hold(for: max(index - 1, 0))
            motionBlur = blur(forHold: pace)
            withAnimation(.easeInOut(duration: min(IntroConfig.maxRoll, pace * 0.75))) { step = index }
            tick += 1
            guard await pause(hold(for: index)) else { return }
        }

        motionBlur = 0
        withAnimation(.spring(duration: 0.42, bounce: 0.22)) { step = finalStep }
        landed = true
        guard await pause(IntroConfig.finalHold) else { return }
        finish()
    }

    private func hold(for index: Int) -> Double {
        IntroConfig.wordHolds[min(index, IntroConfig.wordHolds.count - 1)]
    }

    /// No blur while words linger; ramps up to `maxMotionBlur` for the flicks.
    private func blur(forHold hold: Double) -> CGFloat {
        let t = min(1, max(0, (0.2 - hold) / 0.13))
        return IntroConfig.maxMotionBlur * t
    }

    /// Sleeps; false if the intro was skipped or the view went away meanwhile.
    private func pause(_ seconds: Double) async -> Bool {
        do { try await Task.sleep(for: .seconds(seconds)) } catch { return false }
        return !finished
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinished()
    }
}

/// Widths of each phrase at the base font size.
private struct MeasuredWidths: Equatable {
    var fixed: CGFloat = 0
    var tail: CGFloat = 0
    var words: [Int: CGFloat] = [:]

    func isComplete(wordCount: Int) -> Bool { fixed > 0 && tail > 0 && words.count == wordCount }
}

/// Slot-machine roll: the incoming word rises from below, the outgoing one
/// leaves upward, both fading (and blurring when the sequence is fast).
private struct SlotRoll: Transition {
    var distance: CGFloat
    var blur: CGFloat

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .offset(y: phase == .willAppear ? distance : (phase == .didDisappear ? -distance : 0))
            .blur(radius: phase.isIdentity ? 0 : blur)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

// MARK: - Background

/// Native recreation of the App Store artwork's background: brand gradient,
/// soft glows, a faint sound-wave motif and fine grain. Starts as the exact
/// LaunchBackground colour (the static launch screen's colour) and fades the
/// rest in, so there's no flash between launch screen and intro.
struct IntroBackground: View {
    var revealed: Bool
    var animateWaves: Bool

    /// Navy blended toward blue, mid-panorama — same as the artwork's --bg-middle.
    private static let middle = Color(red: 31 / 255, green: 42 / 255, blue: 74 / 255)
    private static let bottomShade = Color(red: 8 / 255, green: 8 / 255, blue: 20 / 255)

    var body: some View {
        ZStack {
            Color(.launchBackground)
            ZStack {
                LinearGradient(stops: [.init(color: .magicNavy, location: 0),
                                       .init(color: Self.middle, location: 0.5),
                                       .init(color: .magicNavy, location: 1)],
                               startPoint: UnitPoint(x: 0, y: 0.42), endPoint: UnitPoint(x: 1, y: 0.58))
                GeometryReader { proxy in
                    let reach = max(proxy.size.width, proxy.size.height)
                    ZStack {
                        RadialGradient(colors: [Color.magicBlue.opacity(0.34), .clear],
                                       center: UnitPoint(x: 0.4, y: 0.4), startRadius: 0, endRadius: reach * 0.55)
                        RadialGradient(colors: [Color.magicGold.opacity(0.14), .clear],
                                       center: UnitPoint(x: 0.72, y: 0.8), startRadius: 0, endRadius: reach * 0.4)
                    }
                }
                LinearGradient(stops: [.init(color: .clear, location: 0.35),
                                       .init(color: Self.bottomShade.opacity(0.45), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                SoundWaves(animate: animateWaves)
                Grain().opacity(0.07).blendMode(.overlay)
            }
            .opacity(revealed ? 1 : 0)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A few faint sine lines whose amplitude swells along the width, drifting
/// slowly — the screenshots' voice motif. One line in gold.
private struct SoundWaves: View {
    var animate: Bool

    var body: some View {
        TimelineView(.animation(paused: !animate)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * 0.35
            Canvas { canvas, size in
                let lines: [(amp: CGFloat, length: CGFloat, offset: Double, gold: Bool)] = [
                    (0.05, 0.62, 0.0, false), (0.035, 0.45, 1.3, false), (0.065, 0.9, 2.6, true), (0.025, 0.35, 4.1, false),
                ]
                let baseline = size.height * 0.66
                for line in lines {
                    var path = Path()
                    for x in stride(from: 0, through: size.width, by: 3) {
                        let u = x / size.width
                        let swell = 0.3 + 0.7 * pow(abs(sin(.pi * u * 1.2 + line.offset * 0.5)), 1.4)
                        let y = baseline + swell * line.amp * size.height
                            * sin(2 * .pi * u / line.length + line.offset + phase)
                        x == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
                    }
                    canvas.stroke(path, with: .color(line.gold ? Color.magicGold.opacity(0.22) : .white.opacity(0.09)),
                                  style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                }
            }
        }
    }
}

/// Static film grain: deterministic speckle drawn once per size.
private struct Grain: View {
    var body: some View {
        Canvas { canvas, size in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func next() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(seed >> 33) / CGFloat(UInt32.max >> 1)
            }
            let count = Int(size.width * size.height / 36)
            for _ in 0..<count {
                let rect = CGRect(x: next() * size.width, y: next() * size.height, width: 1, height: 1)
                canvas.fill(Path(rect), with: .color(next() > 0.5 ? .white : .black))
            }
        }
        .drawingGroup()
    }
}

// MARK: - Previews

#Preview("English") {
    IntroView(copy: .load(language: "en"), onFinished: {})
}

#Preview("Español") {
    IntroView(copy: .load(language: "es"), onFinished: {})
}

#Preview("Français") {
    IntroView(copy: .load(language: "fr"), onFinished: {})
}

#Preview("Reduce Motion") {
    IntroView(copy: .load(language: "en"), reduceMotionOverride: true, onFinished: {})
}
