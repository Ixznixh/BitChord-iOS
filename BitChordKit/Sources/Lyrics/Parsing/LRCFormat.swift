import Foundation

/// Plain and "enhanced" (A2) LRC: the reader every line-synced source shares (Android:
/// `LrcLib.parseLrc`) and the writer the download path embeds with (Android: `LrcWriter.kt`).
public enum LRCFormat {

    // MARK: Reading

    /// `[mm:ss.xx] words`. Metadata tags carry no timestamp and fall out on their own. A
    /// stamp with no words marks an instrumental break; those are kept, but only where the
    /// silence is long enough to be worth showing — otherwise the line would blink out
    /// between two sung phrases. A stamp with nothing after it closes the final line, so it
    /// always survives.
    ///
    /// `[00:12.00][00:45.00]Chorus` is one line sung at each of its stamps: the compressed
    /// form many files use for a repeated chorus. Some writers put a space between the
    /// stamps, so only words end the run. Word stamps on such a line are sung at each
    /// stamp too (`wordShiftMs`).
    ///
    /// Lines written by `enhancedLRC` come back word-synced, with their duet side.
    public static func parse(_ lrc: String) -> [LyricLine] {
        let voiced = vocalRows(lrc).flatMap { row -> [(singer: String?, line: LyricLine)] in
            let line = row.line
            let stamps = stamp.allMatches(in: line)
            guard let first = stamps.first else { return [] }
            // Multiple stamps at the start of a row repeat the same sung words.
            var leading = [first]
            for next in stamps.dropFirst() {
                guard let previous = leading.last,
                      line.kSubstring(previous.end, next.start).kIsBlank else { break }
                leading.append(next)
            }
            let body = line.kSubstring(from: leading.last!.end)
            let (marked, alignment) = strippingAlignmentMarker(body)
            let voice = voiceTag.firstMatch(in: marked)
            let text = voice.map { marked.kSubstring(from: $0.end) } ?? marked
            let singer = voice?.groupValues[1].lowercased()
            let times = leading.map { milliseconds($0.groupValues[1], $0.groupValues[2], $0.groupValues[3]) }
            let words = wordRuns(text)
            return leading.map { match in
                let time = milliseconds(match.groupValues[1], match.groupValues[2], match.groupValues[3])
                let shift = words.first.map { wordShiftMs(copy: time, of: times, firstWordMs: $0.startMs) } ?? 0
                var lead = LyricLine(
                    timeMs: milliseconds(match.groupValues[1], match.groupValues[2], match.groupValues[3]),
                    text: EnhancedLRC.decodeEntities(wordStamp.replacing(in: text, with: "")).kTrimmed,
                    words: words.map { LyricWord(startMs: $0.startMs + shift, endMs: $0.endMs + shift, text: $0.text) },
                    alignment: alignment
                )
                let nextRepeat = leading.first(where: { $0.start > match.start }).map {
                    milliseconds($0.groupValues[1], $0.groupValues[2], $0.groupValues[3])
                }
                let backing = row.backgrounds.filter { raw in
                    let timedStart = wordRuns(raw).first?.startMs
                    guard leading.count > 1, let timedStart else { return true }
                    return timedStart >= lead.timeMs && (nextRepeat.map { timedStart < $0 } ?? true)
                }
                attachBackground(backing, to: &lead)
                return (singer, lead)
            }
        }.sorted { $0.line.timeMs < $1.line.timeMs }
        let sides = lineAlignments(singers: voiced.map(\.singer), types: [:])
        let all = voiced.enumerated().map { index, row -> LyricLine in
            var line = row.line
            if row.singer != nil { line.alignment = sides[index] }
            return line
        }

        let kept = all.enumerated().filter { index, line in
            if !line.isGap { return true }
            // A trailing stamp closes off the last line — that's the outro.
            guard let next = all.kGet(index + 1) else { return true }
            return next.timeMs - line.timeMs >= lyricMinGapMs
        }.map(\.element)

        // Nothing stands for the intro — LRC files start at the first sung word — so give
        // the run-up its own break when it's long enough.
        guard let first = kept.first else { return kept }
        if !first.isGap && first.timeMs >= lyricMinGapMs {
            return [LyricLine(timeMs: 0, text: "")] + kept
        }
        return kept
    }

    /// The stamps that follow a line's first one, as times, and the body after them: the
    /// rest of a `[00:12.00][00:45.00]Chorus` run.
    static func furtherStamps(_ rest: String) -> (times: [Int], body: String) {
        var times = [Int]()
        var body = rest
        while let next = stamp.firstMatch(in: body), body.kSubstring(0, next.start).kIsBlank {
            times.append(milliseconds(next.groupValues[1], next.groupValues[2], next.groupValues[3]))
            body = body.kSubstring(from: next.end)
        }
        return (times, body)
    }

    /// How far the word stamps of one copy of a compressed line move. A writer stamps the
    /// words once, against one of the line's stamps: the latest that has come by the first
    /// word, or the earliest when that word is stamped a hair before its line. Every other
    /// copy is sung that much earlier or later; left alone, it would show already lit.
    static func wordShiftMs(copy: Int, of stamps: [Int], firstWordMs: Int) -> Int {
        copy - (stamps.filter { $0 <= firstWordMs }.max() ?? stamps.min() ?? copy)
    }

    /// Strip the alignment marker written by `enhancedLRC` and return the clean body with
    /// the recovered alignment. The marker is `<R>` — a word-stamp-looking token that never
    /// appears in genuine A2 output — at the very start of the body.
    private static func strippingAlignmentMarker(_ body: String) -> (String, LyricAlignment) {
        if body.hasPrefix(alignmentMarker) {
            return (body.kSubstringAfter(alignmentMarker), .end)
        }
        return (body, .start)
    }

    /// The `<mm:ss.xx>` runs of an "enhanced" A2 line, as words.
    ///
    /// Each run ends where the next one starts, which is why a line written by
    /// `enhancedLRC` closes with a bare stamp: that last one names no word, it just states
    /// where the previous one stopped. A run with no text is therefore a terminator rather
    /// than a word, here and in the files other A2 writers produce.
    ///
    /// Empty for a plain line, which is what keeps `isWordSynced` honest — a line-synced
    /// source stays line-synced through this.
    static func wordRuns(_ body: String, finalEnd: Int? = nil, shiftMs: Int = 0) -> [LyricWord] {
        let body = body.kTrimmedEnd
        let marks = wordStamp.allMatches(in: body)
        if marks.isEmpty { return [] }
        let runs = marks.enumerated().map { index, mark -> (Int, String) in
            let until = marks.kGet(index + 1)?.start ?? body.kLength
            return (
                milliseconds(mark.groupValues[1], mark.groupValues[2], mark.groupValues[3]) + shiftMs,
                body.kSubstring(mark.end, until)
            )
        }
        // Paired stamps close a syllable and open the next one. Join only that paired
        // representation, preserving normal A2 providers that omit spaces between words.
        let paired = runs.dropLast().dropFirst().contains { $0.1.isEmpty }
        // The common format declares boundaries by whitespace. The paired format has empty
        // close/open stamps between syllables, so it needs the explicit handling below.
        if !paired {
            return gluedWords(runs.enumerated().map { index, run in
                TimedRun(startMs: run.0, endMs: runs.kGet(index + 1)?.0 ?? finalEnd ?? run.0,
                         raw: EnhancedLRC.decodeEntities(run.1))
            })
        }
        var words: [LyricWord] = []
        var previousSeparated = true
        for (index, run) in runs.enumerated() {
            let (startMs, raw) = run
            let decoded = EnhancedLRC.decodeEntities(raw)
            if decoded.kIsBlank {
                if !decoded.isEmpty { previousSeparated = true }
                continue
            }
            let endMs = max(runs.kGet(index + 1)?.0 ?? finalEnd ?? startMs, startMs)
            let text = decoded.kTrimmed
            if paired, !previousSeparated, decoded.first?.isWhitespace == false, !words.isEmpty {
                words[words.count - 1].text += text
                words[words.count - 1].endMs = max(words[words.count - 1].endMs, endMs)
            } else {
                words.append(LyricWord(startMs: startMs, endMs: endMs, text: text))
            }
            previousSeparated = decoded.last?.isWhitespace ?? true
        }
        return words
    }

    struct VocalRow {
        let line: String
        var backgrounds: [String] = []
    }

    // Explicit backing vocals belong to the preceding lead, not a new cursor stop.
    static func vocalRows(_ lrc: String) -> [VocalRow] {
        var rows: [VocalRow] = []
        var leadIndex: Int?
        for raw in lrc.kLines {
            let line = raw.kTrimmed
            if let bg = backgroundTag.matchEntire(line) {
                if let index = leadIndex { rows[index].backgrounds.append(bg.groupValues[1]) }
                continue
            }
            guard let match = stamp.firstMatch(in: line), match.start == 0 else { continue }
            rows.append(VocalRow(line: line))
            let body = line.kSubstring(from: match.end)
            leadIndex = body.kIsBlank ? nil : rows.count - 1
        }
        return rows
    }

    static func attachBackground(_ backgrounds: [String], to lead: inout LyricLine) {
        guard !lead.isGap else { return }
        for raw in backgrounds {
            let words = wordRuns(raw)
            let text = words.isEmpty
                ? EnhancedLRC.decodeEntities(wordStamp.replacing(in: stamp.replacing(in: raw, with: ""), with: "")).kTrimmed
                : words.map(\.text).joined(separator: " ")
            guard !text.isEmpty else { continue }
            let start = words.first?.startMs ?? stamp.firstMatch(in: raw).map {
                milliseconds($0.groupValues[1], $0.groupValues[2], $0.groupValues[3])
            } ?? lead.timeMs
            var background = LyricLine(timeMs: start, text: text, words: words)
            if let previous = lead.background {
                background.timeMs = min(previous.timeMs, start)
                background.text = previous.text + " " + text
                background.words = previous.words.isEmpty || words.isEmpty ? [] : previous.words + words
            }
            lead.background = background
        }
    }

    /// Two digits mean centiseconds, three mean milliseconds.
    static func milliseconds(_ minutes: String, _ seconds: String, _ fraction: String) -> Int {
        let fractionMs: Int = switch fraction.count {
        case 2: (Int(fraction) ?? 0) * 10
        case 3: Int(fraction) ?? 0
        default: 0
        }
        return (Int(minutes) ?? 0) * 60_000 + (Int(seconds) ?? 0) * 1_000 + fractionMs
    }

    // Three minute digits, not two: `stampText` writes `[100:00.00]` for a line past 99 minutes
    // rather than wrapping it, and a reader that couldn't take that back would lose the line.
    private static let stamp = LyricsRegex(#"\[([0-9]{1,3}):([0-9]{2})[.:]([0-9]{2,3})\]"#)
    private static let backgroundTag = LyricsRegex(#"^\[bg:(.*)\]$"#, caseInsensitive: true)
    private static let voiceTag = LyricsRegex(#"^\s*(v[0-9]+):\s*"#, caseInsensitive: true)
    private static let wordStamp = LyricsRegex(#"<([0-9]{1,3}):([0-9]{2})[.:]([0-9]{2,3})>"#)

    /// Marker that survives round-trip through file tags and signals RTL (`.end`) alignment.
    static let alignmentMarker = "<R>"

    // MARK: Writing

    /// The name of the container field the word-timed form is written to (MP4 freeform
    /// item, Vorbis comment, Matroska SimpleTag): this app's own, which other players ignore.
    public static let wordLyricsField = "BITCHORD_LYRICS"

    /// Parsed lines back into the text of an LRC file.
    ///
    /// **Word timings are deliberately dropped.** The way to keep them in a file is the
    /// "enhanced" A2 extension, and a reader that doesn't implement it does not ignore those
    /// stamps, it *shows* them. Line stamps degrade to plain text in the same reader; word
    /// stamps corrupt it. The file is for other players, so it gets the syntax they all read.
    ///
    /// Nothing writes the `[ti:]`/`[ar:]`/`[al:]` header tags either — the container's own
    /// title, artist and album fields already say all three.
    public static func lrc(from lines: [LyricLine]) -> String {
        if lines.isEmpty { return "" }
        // Plain unsynced lyrics have no timestamps — emit clean text rows.
        if !lines.contains(where: { $0.timeMs > 0 }) {
            return lines.map(\.flattenedText).joined(separator: "\n")
        }
        // Sorted here rather than assumed: one line of insurance against a file whose
        // stamps run backwards, which every reader renders as lyrics that jump about.
        return lines.kSortedBy(\.timeMs).map { stampText($0.timeMs) + $0.flattenedText }.joined(separator: "\n")
    }

    /// The same lines as `lrc`, with the word timings kept — the "enhanced" A2 extension.
    ///
    /// This does **not** replace `lrc`: a reader without A2 does not ignore a word stamp, it
    /// shows it. The two are written to different fields — plain LRC to the container's own
    /// lyrics field, where every other player looks, and this to `wordLyricsField`. That is
    /// what lets a downloaded song light up word by word offline.
    ///
    /// Empty when nothing here is word-synced. Each line closes with a bare `<stamp>` at its
    /// end, which is what carries `LyricLine.endMs` across.
    public static func enhancedLRC(from lines: [LyricLine]) -> String {
        if lines.isEmpty { return "" }
        if !lines.contains(where: { $0.isWordSynced || $0.background != nil }) { return "" }
        return lines.kSortedBy(\.timeMs).map { line in
            var lead = line
            lead.background = nil
            let backing = line.background.map { "\n[bg:" + $0.enhancedBody + "]" } ?? ""
            return stampText(line.timeMs) + lead.enhancedBody + backing
        }.joined(separator: "\n")
    }

    /// `[mm:ss.xx]`, in centiseconds — the two-digit fraction, which has the widest support.
    ///
    /// Built from integers rather than `String(format:)`, which is not a style preference:
    /// the output has to be ASCII digits wherever the device is. Minutes are not wrapped at
    /// 99 — truncating would silently move the line.
    static func stampText(_ timeMs: Int) -> String { "[" + clock(timeMs) + "]" }

    /// The same clock inside angle brackets — one word's start, in A2.
    static func wordStampText(_ timeMs: Int) -> String { "<" + clock(timeMs) + ">" }

    private static func clock(_ timeMs: Int) -> String {
        // A negative stamp is not something to sort or write.
        let total = max(timeMs, 0)
        return pad(total / 60_000) + ":" + pad(total % 60_000 / 1_000) + "." + pad(total % 1_000 / 10)
    }

    private static func pad(_ value: Int) -> String {
        let digits = String(value)
        return digits.count < 2 ? String(repeating: "0", count: 2 - digits.count) + digits : digits
    }
}

extension LyricLine {
    /// The line as one row of text, answering vocal and all. `background` is a display
    /// split and LRC has no way to say that; a stamp of its own would put a second line into
    /// the file where the song has one, so it goes back on the end of the lead.
    fileprivate var flattenedText: String {
        guard let background else { return text }
        return (text + " " + background.text).kTrimmed
    }

    /// One line as stamped word runs, or its plain text when it has none. The answering
    /// vocal rides along on the end, keeping its own stamps.
    fileprivate var enhancedBody: String {
        let runs = timedRuns
        if runs.isEmpty { return flattenedText }
        var out = ""
        // Emit an RTL marker so the offline reader can restore vocal alignment.
        if alignment == .end { out += LRCFormat.alignmentMarker }
        // Clamped to run forwards. A background vocal legitimately starts partway through
        // the lead it answers, so concatenating the two can hand us a stamp earlier than the
        // one before it — and a reader taking each run's end from the next one's start would
        // read that as a negative-length word.
        var previous = timeMs
        for (index, word) in runs.enumerated() {
            let start = max(word.startMs, previous)
            out += LRCFormat.wordStampText(start) + word.text
            if index != runs.count - 1 { out += " " }
            previous = start
        }
        out += LRCFormat.wordStampText(max(runs.map(\.endMs).max() ?? previous, previous))
        return out
    }

    /// The line's words, the answering vocal's after them — or nothing, when the lead has no
    /// timings to anchor them to.
    private var timedRuns: [LyricWord] {
        if words.isEmpty { return [] }
        var answer = [LyricWord]()
        if let background {
            if !background.words.isEmpty {
                answer = background.words
            } else if !background.text.kIsBlank {
                answer = [LyricWord(startMs: background.timeMs, endMs: background.endMs, text: background.text)]
            }
        }
        return words + answer
    }
}
