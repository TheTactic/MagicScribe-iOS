import SwiftUI

/// Marks the "• " / "1. " characters this editor inserts at the start of
/// each list paragraph. They're display-only: TextEditor has no native
/// list rendering, so a visible marker has to be real text — but it must
/// never be saved as content (see `DocListMarkers.stripped`).
nonisolated struct DocsListMarkerAttribute: AttributedStringKey {
    typealias Value = Bool
    static let name = "DocsListMarker"
}

/// Keeps visible list markers in sync with each paragraph's `listKind`.
///
/// `listKind` remains the single source of truth (it's what
/// DocHTMLBridge.render() turns into <ul>/<ol>); the marker characters are
/// derived from it and re-synced after every edit:
/// - list paragraphs get a "• " or correctly-numbered "N. " prefix
/// - non-list paragraphs lose any leftover marker
/// - backspacing into a marker (leaving e.g. "•" without its space) takes
///   that paragraph out of the list, the familiar word-processor gesture
/// - characters typed right after a marker inherit its attributes, so
///   they're un-marked here and kept as ordinary content
nonisolated enum DocListMarkers {
    // Extended delimiters: a bare /.../ literal can't end in a space.
    private static let fullMarker = #/^(•|\d+\.) /#
    private static let markerCharacters = Set<Character>("• .0123456789")

    static func marker(for kind: DocsListKind, number: Int) -> String {
        kind == .bullet ? "• " : "\(number). "
    }

    /// The text with every list marker removed — what gets saved and what
    /// Voice Edit's chunks are built from.
    static func stripped(_ text: AttributedString) -> AttributedString {
        var result = text
        let markerRanges = result.runs.filter { $0.listMarker == true }.map(\.range)
        for range in markerRanges.reversed() {
            result.removeSubrange(range)
        }
        return result
    }

    /// Return pressed in a list item. The new line doesn't inherit
    /// `listKind` — TextEditor only carries attributes from its formatting
    /// scope into typed text, and `listKind` is a custom one — so continue
    /// the list explicitly. Return on an *empty* item ends the list instead,
    /// like a word processor. Only acts when the edit was exactly "a newline
    /// added at the end of a list item": found by diffing paragraph text
    /// before/after rather than reading the caret, whose index isn't
    /// reliable yet at the very end of the text during onChange. A
    /// deliberate exit (backspacing into a marker) never matches, so it's
    /// never undone.
    static func continueListIfNeeded(
        previous: AttributedString,
        text: inout AttributedString,
        selection: inout AttributedTextSelection
    ) {
        let paragraphs = DocVoiceEditExecutor.paragraphRanges(in: text)
        let newTexts = paragraphs.map { String(text[$0].characters) }
        let oldTexts = DocVoiceEditExecutor.paragraphRanges(in: previous).map { String(previous[$0].characters) }
        guard newTexts.count == oldTexts.count + 1 else { return }

        // The added paragraph is the first one that differs; everything
        // before it is unchanged, and everything after it is the old
        // remainder shifted down by one.
        let added = oldTexts.indices.first { newTexts[$0] != oldTexts[$0] } ?? oldTexts.count
        guard added > 0,
              Array(newTexts[..<added]) == Array(oldTexts[..<added]),
              Array(newTexts[(added + 1)...]) == Array(oldTexts[added...]) else { return }

        let current = paragraphs[added]
        let above = paragraphs[added - 1]
        guard text[current].runs.allSatisfy({ $0.listKind == nil }),
              let markerRun = text[above].runs.first(where: { $0.listMarker == true }),
              let kind = markerRun.listKind else { return }

        let aboveHasContent = text[above].runs.contains { $0.listMarker != true }
        let markerAttributes = markerRun.attributes
        let aboveStart = text.characters.distance(from: text.startIndex, to: above.lowerBound)
        let aboveEnd = text.characters.distance(from: text.startIndex, to: above.upperBound)

        text.transform(updating: &selection) { text in
            if aboveHasContent {
                var marker = AttributedString(marker(for: kind, number: 1), attributes: markerAttributes)
                marker.listKind = kind
                // Inserted at the caret; sync() renumbers afterwards.
                text.insert(marker, at: text.index(text.startIndex, offsetByCharacters: aboveEnd + 1))
            } else {
                // Empty item: drop the just-typed newline and the empty
                // item's marker, leaving a plain empty line.
                let start = text.index(text.startIndex, offsetByCharacters: aboveStart)
                let end = text.index(text.startIndex, offsetByCharacters: aboveEnd + 1)
                text.removeSubrange(start..<end)
            }
        }
    }

    /// Returns true if `text` would change — cheap enough to run on every
    /// edit, and lets the caller skip a selection-tracking transform (and
    /// another onChange round-trip) when nothing needs fixing.
    static func needsSync(_ text: AttributedString) -> Bool {
        var copy = text
        sync(&copy)
        return copy != text
    }

    static func sync(_ text: inout AttributedString) {
        // Planning pass, front to back (numbering depends on order);
        // edits are expressed as character offsets so they can be applied
        // back to front without invalidating each other.
        struct Plan {
            var paragraphStart: Int
            var paragraphLength: Int
            var unmark: [Range<Int>] = []
            var remove: [Range<Int>] = []
            var insertMarker: (String, AttributeContainer)?
            var exitList = false
            var setKind: DocsListKind?
        }

        var plans: [Plan] = []
        var runningNumber = 0
        var previousKind: DocsListKind?

        for paragraph in DocVoiceEditExecutor.paragraphRanges(in: text) {
            let start = text.characters.distance(from: text.startIndex, to: paragraph.lowerBound)
            let length = text.characters.distance(from: paragraph.lowerBound, to: paragraph.upperBound)
            var plan = Plan(paragraphStart: start, paragraphLength: length)

            // Contiguous marked segments, as paragraph-relative offsets.
            var segments: [(range: Range<Int>, text: String)] = []
            var firstContentKind: DocsListKind??
            var markerKind: DocsListKind?
            var contentAttributes: AttributeContainer?
            for run in text[paragraph].runs {
                let lower = text.characters.distance(from: paragraph.lowerBound, to: run.range.lowerBound)
                let upper = text.characters.distance(from: paragraph.lowerBound, to: run.range.upperBound)
                if run.listMarker == true {
                    let runText = String(text[run.range].characters)
                    if let last = segments.last, last.range.upperBound == lower {
                        segments[segments.count - 1] = (last.range.lowerBound..<upper, last.text + runText)
                    } else {
                        segments.append((lower..<upper, runText))
                    }
                    markerKind = markerKind ?? run.listKind
                } else if firstContentKind == nil {
                    firstContentKind = .some(run.listKind)
                    contentAttributes = run.attributes
                }
            }

            var existingMarker: (length: Int, text: String)?
            for segment in segments {
                if segment.range.lowerBound == 0, let match = segment.text.prefixMatch(of: fullMarker) {
                    let markerLength = match.output.0.count
                    existingMarker = (markerLength, String(match.output.0))
                    if segment.range.count > markerLength {
                        plan.unmark.append(markerLength..<segment.range.upperBound)
                    }
                } else if segment.range.lowerBound == 0 {
                    // A damaged marker at the start: drop its marker-ish
                    // characters and leave the list.
                    let damagedLength = segment.text.prefix { markerCharacters.contains($0) }.count
                    if damagedLength > 0 { plan.remove.append(0..<damagedLength) }
                    if segment.range.count > damagedLength {
                        plan.unmark.append(damagedLength..<segment.range.upperBound)
                    }
                    plan.exitList = true
                } else if segment.text.wholeMatch(of: fullMarker) != nil {
                    plan.remove.append(segment.range) // stray marker mid-paragraph
                } else {
                    plan.unmark.append(segment.range)
                }
            }

            // An intact marker decides its paragraph's kind: text typed
            // after it never carries `listKind` (TextEditor only passes
            // in-scope attributes on to typed text), while the Format
            // sheet's list toggles set `listKind` on the whole paragraph,
            // marker included — so the marker always reflects intent.
            let kind: DocsListKind?
            if plan.exitList {
                kind = nil
            } else if existingMarker != nil {
                kind = markerKind
            } else {
                kind = firstContentKind ?? markerKind
            }
            if let kind, text[paragraph].runs.contains(where: { $0.listMarker != true && $0.listKind != kind }) {
                plan.setKind = kind
            }
            if let kind, length > 0 {
                runningNumber = (kind == previousKind) ? runningNumber + 1 : 1
                let expected = marker(for: kind, number: runningNumber)
                if existingMarker?.text != expected {
                    if let existingMarker { plan.remove.append(0..<existingMarker.length) }
                    var attributes = contentAttributes ?? AttributeContainer()
                    attributes.inlinePresentationIntent = nil
                    attributes.underlineStyle = nil
                    attributes.listKind = kind
                    attributes.listMarker = true
                    plan.insertMarker = (expected, attributes)
                }
                previousKind = kind
            } else {
                if let existingMarker, !plan.exitList { plan.remove.append(0..<existingMarker.length) }
                previousKind = nil
                runningNumber = 0
            }

            if !plan.unmark.isEmpty || !plan.remove.isEmpty || plan.insertMarker != nil || plan.exitList || plan.setKind != nil {
                plans.append(plan)
            }
        }

        func index(_ offset: Int) -> AttributedString.Index {
            text.index(text.startIndex, offsetByCharacters: offset)
        }

        for plan in plans.reversed() {
            let base = plan.paragraphStart
            for range in plan.unmark {
                text[index(base + range.lowerBound)..<index(base + range.upperBound)].listMarker = nil
            }
            var removedCount = 0
            for range in plan.remove.sorted(by: { $0.lowerBound > $1.lowerBound }) {
                text.removeSubrange(index(base + range.lowerBound)..<index(base + range.upperBound))
                removedCount += range.count
            }
            let end = base + plan.paragraphLength - removedCount
            if plan.exitList {
                text[index(base)..<index(end)].listKind = nil
            } else if let kind = plan.setKind {
                text[index(base)..<index(end)].listKind = kind
            }
            if let (markerText, attributes) = plan.insertMarker {
                text.insert(AttributedString(markerText, attributes: attributes), at: index(base))
            }
        }
    }
}
