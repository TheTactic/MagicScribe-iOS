import SwiftUI

/// Thought bubble that floats beside the save caption while dictating:
/// shows the words being heard right now (LivePreviewTranscriber), turns
/// to shimmering gold with twinkling sparkles while the server deciphers
/// the chunk, then bursts into sparkles the moment the polished text lands
/// in the document.
struct DreamBubbleView: View {
    enum Phase: Equatable {
        case listening, deciphering
    }

    let text: String
    let phase: Phase
    /// Bumped by the editor each time a chunk lands — fires the burst.
    let burstTrigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Three lines of callout, scaled with Dynamic Type. Longer speech
    /// keeps its newest lines in view, teleprompter-style — earlier lines
    /// slide up and out the top of the cloud as the words keep coming.
    @ScaledMetric(relativeTo: .callout) private var visibleTextHeight: CGFloat = 64

    var body: some View {
        HStack(alignment: .top, spacing: 3) {
            // Thought trail, rising from the save caption to the cloud.
            Circle().fill(Self.trailFill).frame(width: 6, height: 6).padding(.top, 13)
            Circle().fill(Self.trailFill).frame(width: 10, height: 10).padding(.top, 6)
            cloud
        }
        .compositingGroup()
        .shadow(color: Color.magicBlue.opacity(0.3), radius: 8, y: 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var cloud: some View {
        NewestLinesLayout(maxWidth: 250, maxHeight: visibleTextHeight) {
            bubbleText
                .font(.callout.italic())
                .multilineTextAlignment(.leading)
        }
        .clipped()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: text)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background { CloudShape().fill(Self.cloudFill) }
            .overlay { if phase == .deciphering { twinklingSparkles } }
            .overlay { burstSparkles }
            .animation(.easeInOut(duration: 0.25), value: phase)
    }

    @ViewBuilder
    private var bubbleText: some View {
        let label = Text(displayText)
        if phase == .deciphering && !reduceMotion {
            // Gold light sweeping across the words while they're decoded.
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                label.foregroundStyle(
                    LinearGradient(
                        colors: [Color.magicNavy, Color.magicGoldOnLight, Color.magicNavy],
                        startPoint: UnitPoint(x: t * 2 - 1, y: 0.5),
                        endPoint: UnitPoint(x: t * 2, y: 0.5)
                    )
                )
            }
        } else {
            label.foregroundStyle(phase == .deciphering ? Color.magicGoldOnLight : Color.magicNavy)
        }
    }

    private var displayText: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return phase == .deciphering ? "Deciphering…" : "Listening…"
        }
        return trimmed
    }

    private var accessibilityText: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch phase {
        case .listening: return trimmed.isEmpty ? "Listening" : "Hearing: \(trimmed)"
        case .deciphering: return trimmed.isEmpty ? "Deciphering" : "Deciphering: \(trimmed)"
        }
    }

    // MARK: - Sparkles

    /// Small gold sparkles at the cloud's edges, twinkling out of step.
    private var twinklingSparkles: some View {
        GeometryReader { geo in
            let spots: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [
                (0.06, 0.05, 11), (0.5, -0.12, 9), (0.95, 0.15, 12), (0.88, 1.0, 9), (0.2, 1.05, 8),
            ]
            ForEach(spots.indices, id: \.self) { index in
                let spot = spots[index]
                Image(systemName: "sparkle")
                    .font(.system(size: spot.size, weight: .bold))
                    .foregroundStyle(Color.magicGold)
                    .shadow(color: Color.magicGold.opacity(0.8), radius: 3)
                    .phaseAnimator(reduceMotion ? [1.0] : [0.25, 1.0]) { content, value in
                        content.opacity(value).scaleEffect(0.6 + value * 0.5)
                    } animation: { _ in
                        .easeInOut(duration: 0.5).delay(Double(index) * 0.12)
                    }
                    .position(x: geo.size.width * spot.x, y: geo.size.height * spot.y)
            }
        }
        .transition(.opacity)
        .accessibilityHidden(true)
    }

    /// A ring of sparkles flying outward from the cloud as text lands.
    private var burstSparkles: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { index in
                let angle = Angle.degrees(Double(index) * 45)
                Image(systemName: index.isMultiple(of: 2) ? "sparkle" : "star.fill")
                    .font(.system(size: index.isMultiple(of: 2) ? 12 : 7))
                    .foregroundStyle(index.isMultiple(of: 2) ? Color.magicGold : Color.magicBlue)
                    .offset(x: cos(angle.radians) * 70, y: sin(angle.radians) * 26)
            }
        }
        .keyframeAnimator(initialValue: BurstValues(), trigger: burstTrigger) { content, value in
            content
                .scaleEffect(value.spread)
                .opacity(value.opacity)
        } keyframes: { _ in
            KeyframeTrack(\.spread) {
                LinearKeyframe(0.3, duration: 0.01)
                SpringKeyframe(reduceMotion ? 1.0 : 1.5, duration: 0.6, spring: .bouncy)
            }
            KeyframeTrack(\.opacity) {
                LinearKeyframe(1, duration: 0.05)
                LinearKeyframe(1, duration: 0.25)
                LinearKeyframe(0, duration: 0.35)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct BurstValues {
        var spread: CGFloat = 0.3
        var opacity: Double = 0
    }

    // White fading to a faint brand-blue haze — light in both color
    // schemes on purpose, so the navy text keeps its contrast.
    private static let cloudFill = LinearGradient(
        colors: [Color.white, Color(red: 0.90, green: 0.94, blue: 1.0)],
        startPoint: .top,
        endPoint: .bottom
    )
    /// A touch bluer than the cloud so the small trail dots don't vanish
    /// against the white editor background.
    private static let trailFill = Color(red: 0.84, green: 0.90, blue: 1.0)
}

/// Sizes the bubble text like a growing thought: hugs short text (so
/// "Listening…" gets a small cloud), wraps at `maxWidth`, and grows in
/// height up to `maxHeight`. Past that it stays put and pins the text's
/// *bottom* edge, so the newest line is always the one in view and older
/// lines move up out of the top (the caller clips).
private struct NewestLinesLayout: Layout {
    let maxWidth: CGFloat
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let width = min(proposal.width ?? maxWidth, maxWidth)
        let full = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: full.width, height: min(full.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let full = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        subview.place(
            at: CGPoint(x: bounds.minX, y: bounds.maxY - full.height),
            proposal: ProposedViewSize(width: bounds.width, height: full.height)
        )
    }
}

/// A pill-shaped body with soft, overlapping puffs along the top and bottom.
/// Puffs scale with the bubble's height so one- and two-line clouds both
/// read as clouds.
private struct CloudShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: min(22, rect.height / 2), style: .continuous)
        let h = min(rect.height, 56)
        let puffs: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
            (0.18, 0.12, h * 0.40), (0.42, 0.02, h * 0.52), (0.68, 0.08, h * 0.44), (0.86, 0.2, h * 0.34),
            (0.30, 0.92, h * 0.34), (0.62, 0.95, h * 0.38),
        ]
        for puff in puffs {
            let center = CGPoint(x: rect.minX + rect.width * puff.x, y: rect.minY + rect.height * puff.y)
            // A true union, not addEllipse — overlapping subpaths with
            // opposite winding would punch holes where they cross.
            path = path.union(Path(ellipseIn: CGRect(x: center.x - puff.r, y: center.y - puff.r, width: puff.r * 2, height: puff.r * 2)))
        }
        return path
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 60) {
        DreamBubbleView(text: "", phase: .listening, burstTrigger: 0)
        DreamBubbleView(text: "Team, quick update on the product launch. We finished testing on Friday and everything passed. The app goes live next Tuesday, and marketing is ready.", phase: .listening, burstTrigger: 0)
        DreamBubbleView(text: "The app goes live next Tuesday.", phase: .deciphering, burstTrigger: 0)
    }
    .padding()
}
