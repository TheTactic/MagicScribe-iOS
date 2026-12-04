import SwiftUI

nonisolated enum DocVoiceEditMatch {
    case undo
    case redo
}

/// Faithful port of assets/js/docs.js's EDIT_UNDO_PHRASES/EDIT_REDO_PHRASES
/// + matchEditUndoRedo() (lines 147-155), plus the executeEditOperations()
/// side (lines 1905-1921) adapted to AttributedString instead of DOM
/// elements/execCommand.
///
/// Web addresses edits by `.dictated-chunk` element — a real per-session
/// DOM node. That doesn't exist in this single-page iOS model, so chunks
/// here are just the "\n"-delimited paragraphs already present in the
/// document, numbered 1-based to match the same "Line N" prompt framing
/// api/edit.php expects — no separate chunk-tracking state needed.
nonisolated enum DocVoiceEditExecutor {
    private static let undoPhrases: Set<String> = [
        "undo", "undo that", "undo this", "undo it",
        "undo the last change", "undo the last edit", "undo that last edit", "undo that change",
    ]
    private static let redoPhrases: Set<String> = [
        "redo", "redo that", "redo this", "redo it",
        "redo the last change", "redo that change", "redo the last undo",
    ]

    static func matchUndoRedo(_ instruction: String) -> DocVoiceEditMatch? {
        var normalized = instruction.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("please ") {
            normalized.removeFirst("please ".count)
        }
        while let last = normalized.last, ".!?".contains(last) {
            normalized.removeLast()
        }
        if undoPhrases.contains(normalized) { return .undo }
        if redoPhrases.contains(normalized) { return .redo }
        return nil
    }

    /// Splits on "\n" — the same paragraph-break character DocHTMLBridge
    /// already uses, so chunk boundaries here line up with real block/
    /// paragraph boundaries in the rendered document.
    static func paragraphRanges(in text: AttributedString) -> [Range<AttributedString.Index>] {
        var ranges: [Range<AttributedString.Index>] = []
        var start = text.startIndex
        var idx = text.startIndex
        while idx < text.endIndex {
            if text.characters[idx] == "\n" {
                ranges.append(start..<idx)
                idx = text.index(afterCharacter: idx)
                start = idx
            } else {
                idx = text.index(afterCharacter: idx)
            }
        }
        ranges.append(start..<text.endIndex)
        return ranges
    }

    /// Built from the marker-free text so Claude never sees (or targets)
    /// the editor's display-only list markers. Stripping removes characters
    /// only within paragraphs, so chunk N still lines up with paragraph N
    /// of the real text that the operations are applied to.
    static func chunks(from text: AttributedString) -> [EditChunk] {
        let text = DocListMarkers.stripped(text)
        return paragraphRanges(in: text).enumerated().map { index, range in
            EditChunk(id: index + 1, text: String(text[range].characters))
        }
    }

    /// Applies Claude's returned operations in order, returning how many
    /// actually matched something in the document (a target string Claude
    /// invented that isn't really there is silently skipped, same as web
    /// doing nothing when `selectInElement` can't find the target).
    ///
    /// Paragraph ranges are recomputed before each operation rather than
    /// cached up front — a prior op in this same batch (a delete or
    /// replace) shifts every index after it, so a stale range would either
    /// miss or corrupt the wrong text. Same reasoning as web re-querying
    /// `.dictated-chunk` elements live instead of reusing a stale NodeList.
    @discardableResult
    static func apply(_ operations: [EditOperation], to text: inout AttributedString) -> Int {
        var appliedCount = 0

        for op in operations {
            guard let chunkNumber = op.chunk else { continue }
            let ranges = paragraphRanges(in: text)
            guard chunkNumber >= 1, chunkNumber <= ranges.count else { continue }
            let chunkRange = ranges[chunkNumber - 1]

            switch op.type {
            case "delete_chunk":
                var removeRange = chunkRange
                if removeRange.upperBound < text.endIndex {
                    // Swallow the trailing "\n" too, so removing a whole
                    // paragraph doesn't leave a blank line behind.
                    removeRange = removeRange.lowerBound..<text.index(afterCharacter: removeRange.upperBound)
                } else if removeRange.lowerBound > text.startIndex {
                    removeRange = text.index(beforeCharacter: removeRange.lowerBound)..<removeRange.upperBound
                }
                text.removeSubrange(removeRange)
                appliedCount += 1

            case "format":
                guard let target = op.target, !target.isEmpty, let format = op.format,
                      let targetRange = text[chunkRange].range(of: target, options: .caseInsensitive)
                else { continue }
                switch format {
                case "bold":
                    var intent = text[targetRange].inlinePresentationIntent ?? []
                    intent.insert(.stronglyEmphasized)
                    text[targetRange].inlinePresentationIntent = intent
                case "italic":
                    var intent = text[targetRange].inlinePresentationIntent ?? []
                    intent.insert(.emphasized)
                    text[targetRange].inlinePresentationIntent = intent
                case "underline":
                    text[targetRange].underlineStyle = .single
                default:
                    continue
                }
                appliedCount += 1

            case "delete_text":
                guard let target = op.target, !target.isEmpty,
                      let targetRange = text[chunkRange].range(of: target, options: .caseInsensitive)
                else { continue }
                text.removeSubrange(targetRange)
                appliedCount += 1

            case "replace_text":
                guard let target = op.target, !target.isEmpty,
                      let targetRange = text[chunkRange].range(of: target, options: .caseInsensitive)
                else { continue }
                text.replaceSubrange(targetRange, with: AttributedString(op.replacement ?? ""))
                appliedCount += 1

            case "set_block_role":
                guard let role = op.role, !chunkRange.isEmpty, applyBlockRole(role, to: chunkRange, in: &text) else { continue }
                appliedCount += 1

            default:
                continue
            }
        }

        return appliedCount
    }

    /// set_block_role: changes what a whole line *is* — heading1–3, a bullet
    /// or numbered list item, or a plain paragraph — the native counterpart
    /// of web's applyBlockRole() in docs.js. One line at a time, never a
    /// multi-line regroup (out of scope on both platforms).
    ///
    /// Heading and list are mutually exclusive, so every role first clears
    /// the other kind: making a list item a heading drops `listKind` (its
    /// marker disappears on the next DocListMarkers.sync), and making a
    /// heading a list item drops `headingLevel`. Inline formatting
    /// (bold/italic/underline, colour) is never touched, so it survives any
    /// number of role changes. Returns false for an unknown role.
    static func applyBlockRole(_ role: String, to range: Range<AttributedString.Index>, in text: inout AttributedString) -> Bool {
        switch role {
        case "heading1", "heading2", "heading3":
            let level = Int(role.suffix(1)) ?? 1
            text[range].listKind = nil
            text[range].headingLevel = level
            text[range].font = DocHTMLBridge.headingFont(for: level)
        case "bullet_item", "numbered_item":
            clearHeading(in: range, of: &text)
            text[range].listKind = role == "bullet_item" ? .bullet : .numbered
        case "paragraph":
            clearHeading(in: range, of: &text)
            text[range].listKind = nil
        default:
            return false
        }
        return true
    }

    /// Drops a heading without losing a run's own font family/size: those
    /// live in their own attributes (see DocsFontFamilyAttribute), so the
    /// visual font is rebuilt from them rather than simply cleared.
    private static func clearHeading(in range: Range<AttributedString.Index>, of text: inout AttributedString) {
        text[range].headingLevel = nil
        let runs = text[range].runs.map { ($0.range, $0.fontFamily, $0.fontSizePx) }
        for (runRange, family, size) in runs {
            text[runRange].font = (family != nil || size != nil) ? .custom(family ?? "Georgia", size: size ?? 14) : nil
        }
    }
}
