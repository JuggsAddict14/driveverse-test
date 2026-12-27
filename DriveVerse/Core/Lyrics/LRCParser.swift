import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

struct LRCWord: Equatable, Hashable {
    let timeMs: Int
    let text: String
    /// End of this word's timing window when the source supplies one.
    /// Legacy callers/tests that only pass start + text keep nil.
    let endMs: Int?

    init(timeMs: Int, text: String, endMs: Int? = nil) {
        self.timeMs = timeMs
        self.text = text
        self.endMs = endMs
    }
}

enum LyricSide: String, Equatable, Hashable {
    case left
    case right
}

enum LyricEventKind: String, Equatable, Hashable {
    case line
    case instrumental
}

struct LyricBackground: Equatable, Hashable {
    let text: String
    let words: [LRCWord]
    let startMs: Int
    let endMs: Int
}

struct LRCLine: Equatable, Hashable {
    let timeMs: Int
    let text: String
    /// Word-level timings when the source provides them (enhanced LRC inline
    /// tags, LRCX [tt] tokens, or TTML spans). Empty means the view falls back
    /// to proportional word timing across the line.
    let words: [LRCWord]
    let endMs: Int?
    /// `.instrumental` entries represent timed gaps / marker blocks. Their
    /// `text` is empty and `timeMs`/`endMs` bound the block.
    let kind: LyricEventKind
    /// Background-vocal subline (TTML `ttm:role="x-bg"`), rendered verbatim.
    let background: LyricBackground?
    /// Duet column: TTML odd agents render right-aligned; everything else left.
    let side: LyricSide
    /// True when the line belongs to a multi-agent TTML duet (even/left agents
    /// also get the duet column cap; single-voice lines do not).
    let duet: Bool

    init(
        timeMs: Int,
        text: String,
        words: [LRCWord] = [],
        endMs: Int? = nil,
        kind: LyricEventKind = .line,
        background: LyricBackground? = nil,
        side: LyricSide = .left,
        duet: Bool = false
    ) {
        self.timeMs = timeMs
        self.text = text
        self.words = words
        self.endMs = endMs
        self.kind = kind
        self.background = background
        self.side = side
        self.duet = duet
    }
}

/// Shared word tokenization for karaoke-style highlighting.
/// Tokens contain their trailing space where one is needed, so joining the
/// tokens reproduces the displayed line. CJK text is split per character.
enum LyricTokenizer {
    static func tokens(from text: String) -> [String] {
        var tokens: [String] = []
        var buffer = ""

        func flush() {
            guard !buffer.isEmpty else { return }
            tokens.append(buffer)
            buffer = ""
        }

        for character in text {
            if character.isWhitespace {
                if !buffer.isEmpty {
                    buffer.append(" ")
                    flush()
                } else if let last = tokens.last, last.last?.isWhitespace == false {
                    tokens[tokens.count - 1].append(" ")
                }
            } else if isCJK(character) {
                flush()
                tokens.append(String(character))
            } else {
                buffer.append(character)
            }
        }
        flush()
        return tokens
    }

    /// Count of visible characters, used to distribute an untimed line's
    /// duration across its words. Whitespace doesn't steal time.
    static func visibleLength(_ token: String) -> Int {
        token.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) }
    }

    static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3040...0x30FF,   // Hiragana + Katakana
             0x3400...0x4DBF,   // CJK Extension A
             0x4E00...0x9FFF,   // CJK Unified Ideographs
             0xAC00...0xD7AF,   // Hangul syllables
             0xF900...0xFAFF,   // CJK Compatibility Ideographs
             0x20000...0x2FA1F: // CJK Extensions B–F + Compatibility Supplement
            return true
        default:
            return false
        }
    }

    /// Whether a space should be inserted between two adjacent timed chunks.
    static func needsSpace(between left: Character, and right: Character) -> Bool {
        if left.isWhitespace || right.isWhitespace { return false }
        if isCJK(left) || isCJK(right) { return false }
        if ",.!?;:%)]}…，。！？；：、）」』】》".contains(right) { return false }
        if "([{“‘（「『【《".contains(left) { return false }
        if right == "'" || right == "’" { return false }
        return true
    }

    /// Trims chunks, drops empties, and makes sure the joined tokens read
    /// naturally. Timestamps are left untouched.
    static func spaced(_ tokens: [(timeMs: Int?, text: String)]) -> [(timeMs: Int?, text: String)] {
        var result: [(timeMs: Int?, text: String)] = []
        for token in tokens {
            let trimmed = token.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            result.append((token.timeMs, trimmed))
        }
        guard result.count > 1 else { return result }
        for index in 0..<(result.count - 1) {
            guard let left = result[index].text.last,
                  let right = result[index + 1].text.first else { continue }
            if needsSpace(between: left, and: right) {
                result[index].text.append(" ")
            }
        }
        return result
    }
}

/// Pure LRC parser. No I/O, no state — heavily unit-tested.
enum LRCParser {
    /// Parses LRC text into time-sorted, non-empty lyric lines.
    ///
    /// Supports multiple timestamp tags per line (`[00:10.00][00:45.00]Chorus`),
    /// `[mm:ss]`, `[mm:ss.x]`–`[mm:ss.xxx]`, and `[mm:ss:xx]` timestamps, and the
    /// `[offset:±ms]` tag (positive offset shifts lyrics earlier, per LRC
    /// convention). Metadata tags (`[ar:]`, `[ti:]`, `[al:]`, …) are ignored.
    ///
    /// Enhanced LRC inline word tags (`<mm:ss.xx>`) are extracted into
    /// `LRCLine.words`; plain lines keep `words == []`.
    static func parse(_ raw: String) -> [LRCLine] {
        var offsetMs = 0
        var entries: [LRCLine] = []

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("[") else { continue }

            var times: [Int] = []
            var rest = Substring(line)
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                rest = rest[rest.index(after: close)...]
                if let ms = timestampMs(tag) {
                    times.append(ms)
                } else if let offset = offsetValue(tag) {
                    offsetMs = offset
                }
                // else: metadata tag — ignore
            }

            let body = rest.trimmingCharacters(in: .whitespaces)
            guard !times.isEmpty, !body.isEmpty else { continue }
            let baseLineTime = times[0]
            let parsedWords = inlineWords(in: body, defaultStartMs: baseLineTime)

            if parsedWords.isEmpty {
                for time in times {
                    entries.append(LRCLine(timeMs: max(0, time - offsetMs), text: body))
                }
            } else {
                for time in times {
                    let shift = time - baseLineTime
                    let words = parsedWords.map {
                        LRCWord(timeMs: max(0, $0.timeMs + shift - offsetMs), text: $0.text)
                    }
                    let text = words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty else { continue }
                    entries.append(LRCLine(
                        timeMs: max(0, time - offsetMs),
                        text: text,
                        words: words
                    ))
                }
            }
        }

        return entries.sorted { $0.timeMs < $1.timeMs }
    }

    /// Extracts `<mm:ss.xx>` word timestamps from an enhanced LRC line.
    /// Non-timestamp angle-bracket tags (for example `<b>`) are ignored.
    private static func inlineWords(in body: String, defaultStartMs: Int) -> [LRCWord] {
        guard body.contains("<") else { return [] }

        var raw: [(timeMs: Int?, text: String)] = []
        var currentTime: Int?
        var buffer = ""

        func finishChunk() {
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = ""
            guard !trimmed.isEmpty else { return }
            raw.append((timeMs: Optional(currentTime ?? defaultStartMs), text: trimmed))
        }

        var index = body.startIndex
        while index < body.endIndex {
            if body[index] == "<", let close = body[index...].firstIndex(of: ">") {
                if let time = timestampMs(body[body.index(after: index)..<close]) {
                    finishChunk()
                    currentTime = time
                }
                // Unknown inline markup is dropped without breaking the text.
                index = body.index(after: close)
            } else {
                buffer.append(body[index])
                index = body.index(after: index)
            }
        }
        finishChunk()

        guard !raw.isEmpty else { return [] }
        return LyricTokenizer.spaced(raw).map {
            LRCWord(timeMs: $0.timeMs ?? defaultStartMs, text: $0.text)
        }
    }

    /// `mm:ss`, `mm:ss.frac` (1–3 digits), or `mm:ss:frac`. Returns nil for
    /// anything else, which is how metadata tags are filtered out.
    private static func timestampMs(_ tag: Substring) -> Int? {
        let comps = tag.split(separator: ":")
        guard comps.count == 2 || comps.count == 3, let minutes = Int(comps[0]) else { return nil }

        var secondsPart = comps[1]
        var fracPart: Substring? = comps.count == 3 ? comps[2] : nil
        if fracPart == nil, let dot = secondsPart.firstIndex(of: ".") {
            fracPart = secondsPart[secondsPart.index(after: dot)...]
            secondsPart = secondsPart[..<dot]
        }
        guard let seconds = Int(secondsPart), minutes >= 0, (0..<60).contains(seconds) else { return nil }

        var fracMs = 0
        if let frac = fracPart, !frac.isEmpty {
            let digits = frac.prefix(3)
            guard let value = Int(digits) else { return nil }
            switch digits.count {
            case 1: fracMs = value * 100
            case 2: fracMs = value * 10
            default: fracMs = value
            }
        }
        return (minutes * 60 + seconds) * 1000 + fracMs
    }

    private static func offsetValue(_ tag: Substring) -> Int? {
        let lower = tag.lowercased()
        guard lower.hasPrefix("offset:") else { return nil }
        return Int(lower.dropFirst("offset:".count).trimmingCharacters(in: .whitespaces))
    }
}

/// Small TTML subset parser for local lyric files and providers that expose
/// word-timed lyrics:
///
///     <p begin="00:00:10.000" end="00:00:13.000">
///       <span begin="00:00:10.000">Hello</span>
///       <span begin="00:00:11.000">world</span>
///     </p>
///
/// Paragraphs without spans become line-timed lyrics; spans with `begin`
/// become word-timed lyrics. Clock values may be seconds (`13.5`, `13.5s`),
/// `mm:ss(.fff)`, or `hh:mm:ss(.fff)`.
enum TTMLParser {
    static func parse(_ xml: String) -> [LRCLine] {
        parse(Data(xml.utf8))
    }

    static func parse(_ data: Data) -> [LRCLine] {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.parse()
        // A failed parse never calls parserDidEndDocument, so an unterminated
        // paragraph is dropped instead of being shown as a bogus line.
        return delegate.lines.sorted { $0.timeMs < $1.timeMs }
    }

    static func clockMs(_ raw: String) -> Int? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        value = value.replacingOccurrences(of: ",", with: ".")
        if value.hasSuffix("ms") {
            value.removeLast(2)
            guard let ms = Double(value), ms >= 0 else { return nil }
            return Int(ms.rounded())
        }
        if value.hasSuffix("s") {
            value.removeLast()
        }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        func seconds(_ part: Substring) -> Double? {
            guard let number = Double(part), number >= 0 else { return nil }
            return number
        }
        switch parts.count {
        case 1:
            guard let sec = seconds(parts[0]) else { return nil }
            return Int((sec * 1000).rounded())
        case 2:
            guard let minutes = seconds(parts[0]), let sec = seconds(parts[1]) else { return nil }
            return Int(((minutes * 60 + sec) * 1000).rounded())
        case 3:
            guard let hours = seconds(parts[0]),
                  let minutes = seconds(parts[1]),
                  let sec = seconds(parts[2]) else { return nil }
            return Int(((hours * 3600 + minutes * 60 + sec) * 1000).rounded())
        default:
            return nil
        }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var lines: [LRCLine] = []

        private var inParagraph = false
        private var lineStart: Int?
        private var lineEnd: Int?
        private var lineText = ""
        private var words: [(timeMs: Int?, text: String)] = []
        private var wordStack: [(timeMs: Int?, text: String)] = []
        /// Whether this paragraph contains any `<span>` elements. A plain
        /// paragraph with no spans stays line-timed (`words == []`) so the
        /// karaoke view falls back to proportional timing instead of treating
        /// the whole line as one pre-timed word.
        private var hasSpan = false

        func parserDidEndDocument(_ parser: XMLParser) {
            flushPendingParagraph()
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            switch elementName.lowercased() {
            case "p":
                flushPendingParagraph()
                inParagraph = true
                let begin = attributeDict["begin"].flatMap(TTMLParser.clockMs)
                lineStart = begin
                if let end = attributeDict["end"].flatMap(TTMLParser.clockMs) {
                    lineEnd = end
                } else if let duration = attributeDict["dur"].flatMap(TTMLParser.clockMs) {
                    // TTML `dur` is relative to the paragraph's begin.
                    lineEnd = begin.map { $0 + duration } ?? duration
                } else {
                    lineEnd = nil
                }
                lineText = ""
                words = []
                wordStack = []
                hasSpan = false
            case "span" where inParagraph:
                hasSpan = true
                let time = attributeDict["begin"].flatMap(TTMLParser.clockMs)
                wordStack.append((time, ""))
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            appendText(string)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let string = String(data: CDATABlock, encoding: .utf8) {
                appendText(string)
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            switch elementName.lowercased() {
            case "span" where inParagraph:
                guard let completed = wordStack.popLast() else { return }
                let trimmed = completed.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    words.append((completed.timeMs, trimmed))
                }
            case "p" where inParagraph:
                flushPendingParagraph()
            default:
                break
            }
        }

        private func appendText(_ string: String) {
            guard inParagraph else { return }
            lineText += string
            if !wordStack.isEmpty {
                wordStack[wordStack.count - 1].text += string
            } else if !words.isEmpty, words[words.count - 1].timeMs == nil {
                // Plain text immediately after an untimed chunk stays part of
                // that chunk so words split across parser callbacks rejoin.
                words[words.count - 1].text += string
            } else if string.contains(where: { !$0.isWhitespace }) {
                // Mixed TTML: plain text outside a timed <span> becomes an
                // untimed word (it inherits the paragraph start or the
                // previous word's timestamp).
                words.append((nil, string))
            }
        }


        func flushPendingParagraph() {
            guard inParagraph else { return }
            defer {
                inParagraph = false
                lineStart = nil
                lineEnd = nil
                lineText = ""
                words = []
                wordStack = []
                hasSpan = false
            }
            guard let start = lineStart else { return }
            let startMs = max(0, start)

            if hasSpan, !words.isEmpty {
                let fallbackEnd = max(start + 1, lineEnd ?? (start + 5000))
                var resolved = words
                var previous: Int?
                for index in resolved.indices {
                    if let time = resolved[index].timeMs {
                        resolved[index].timeMs = max(0, time)
                        previous = resolved[index].timeMs
                    } else if let previous {
                        resolved[index].timeMs = previous
                    } else {
                        resolved[index].timeMs = startMs
                        previous = startMs
                    }
                }
                let spaced = LyricTokenizer.spaced(resolved)
                let timed = spaced.map {
                    LRCWord(timeMs: min(max(0, $0.timeMs ?? startMs), max(startMs, fallbackEnd)), text: $0.text)
                }
                let text = timed.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    lines.append(LRCLine(
                        timeMs: startMs,
                        text: text,
                        words: timed,
                        endMs: lineEnd.map { max(startMs, $0) }
                    ))
                }
            } else {
                let collapsed = lineText
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !collapsed.isEmpty {
                    lines.append(LRCLine(
                        timeMs: startMs,
                        text: collapsed,
                        endMs: lineEnd.map { max(startMs, $0) }
                    ))
                }
            }
        }
    }
}

// MARK: - Rich 1.3.0 lyric model & parsers

enum LyricFormat: String, Equatable, Hashable {
    case lrc
    case lrcx
    case ttml
    case txt

    var displayName: String { rawValue.uppercased() }
}

struct LyricsDocument: Equatable {
    let events: [LRCLine]
    let writers: [String]
    let format: LyricFormat
    let durationMs: Int?

    var lines: [LRCLine] { events.filter { $0.kind == .line } }
    var realWordLineCount: Int { lines.filter { !$0.words.isEmpty }.count }
    var hasBackground: Bool { lines.contains { $0.background != nil } }
    var hasInstrumental: Bool { events.contains { $0.kind == .instrumental } }

    /// Header pill text, e.g. "TTML · Word sync" / "LRC · Line sync".
    var timingLabel: String {
        let total = lines.count
        let real = realWordLineCount
        let mode: String
        if total == 0 || real == 0 {
            mode = "Line sync"
        } else if real == total {
            mode = "Word sync"
        } else {
            mode = "Mixed sync"
        }
        return "\(format.displayName) · \(mode)"
    }
}

/// 1.3.0 rich parser: metadata, writers, enhanced LRC, LRCX `[tt]` paired word
/// timings, TTML background vocals / agents / instrumentals, marker lines and
/// instrumental-gap inference. Legacy `LRCParser.parse` / `TTMLParser.parse`
/// stay untouched for 1.2.x callers and tests.
enum RichLyricsParser {
    static let minGapMs = 2500
    static let trailingInstrumentalMinMs = 10_000

    private static let metadataKeys: Set<String> = [
        "ti", "ar", "al", "au", "length", "by", "offset",
        "writer", "writers", "songwriter", "songwriters",
        "composer", "composers", "lyricist", "lyricists", "author",
    ]
    private static let writerKeys = [
        "au", "writer", "writers", "songwriter", "songwriters",
        "composer", "composers", "lyricist", "lyricists", "author",
    ]
    private static let ttmlWriterNames: Set<String> = [
        "author", "writer", "writers", "songwriter", "songwriters",
        "composer", "composers", "lyricist", "lyricists",
    ]

    static func parse(raw: String, filename: String? = nil, fallbackArtist: String? = nil) -> LyricsDocument? {
        guard let format = detectFormat(filename: filename, raw: raw) else { return nil }
        return parse(raw: raw, format: format, fallbackArtist: fallbackArtist)
    }

    static func parse(raw: String, format: LyricFormat, fallbackArtist: String? = nil) -> LyricsDocument? {
        switch format {
        case .lrcx: return parseLRCX(raw, fallbackArtist: fallbackArtist)
        case .ttml: return parseTTML(raw, fallbackArtist: fallbackArtist)
        case .lrc: return parseLRC(raw, fallbackArtist: fallbackArtist)
        case .txt: return nil
        }
    }

    static func detectFormat(filename: String?, raw: String) -> LyricFormat? {
        if let filename {
            let ext = (filename as NSString).pathExtension.lowercased()
            if ext == "ttml" || ext == "xml" { return .ttml }
            if ext == "lrcx" { return .lrcx }
            if ext == "lrc" { return .lrc }
            if ext == "txt" || ext == "text" { return .txt }
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<") && trimmed.lowercased().contains("<tt") { return .ttml }
        if trimmed.contains("[tt]") { return .lrcx }
        if trimmed.range(of: #"\[\d{1,3}:\d{2}([.:]\d{1,3})?\]"#, options: .regularExpression) != nil {
            return .lrc
        }
        return nil
    }

    // MARK: Shared helpers

    static func normalizeSpaces(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func isMarkerText(_ text: String) -> Bool {
        let normalized = normalizeSpaces(text)
        guard !normalized.isEmpty else { return false }
        let markerChars = Set("•·.…♪~*-—–")
        let stripped = normalized.filter { !$0.isWhitespace && !markerChars.contains($0) }
        guard stripped.isEmpty else { return false }
        return normalized.contains { "•·.…♪~".contains($0) }
    }

    static func parseStampMs(_ raw: Substring) -> Int? {
        let comps = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard comps.count == 2 || comps.count == 3,
              let minutes = Int(comps[0]), minutes >= 0 else { return nil }
        var secondsPart = comps[1]
        var fracPart: Substring? = comps.count == 3 ? comps[2] : nil
        if fracPart == nil, let dot = secondsPart.firstIndex(of: ".") {
            fracPart = secondsPart[secondsPart.index(after: dot)...]
            secondsPart = secondsPart[..<dot]
        }
        guard let seconds = Int(secondsPart), (0..<60).contains(seconds) else { return nil }
        var fracMs = 0
        if let frac = fracPart, !frac.isEmpty {
            let digits = frac.prefix(3)
            guard let value = Int(digits), !digits.isEmpty else { return nil }
            switch digits.count {
            case 1: fracMs = value * 100
            case 2: fracMs = value * 10
            default: fracMs = value
            }
        }
        return (minutes * 60 + seconds) * 1000 + fracMs
    }

    static func parseLrcLengthMs(_ raw: String) -> Int? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.contains(":") {
            let parts = value.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 2, let stamp = parseStampMs(Substring(value)) { return stamp }
            if let ms = TTMLParser.clockMs(value) { return ms }
            return nil
        }
        guard let seconds = Double(value), seconds.isFinite, seconds >= 0 else { return nil }
        return Int((seconds * 1000).rounded())
    }

    private static func metadata(from raw: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.first == "[", line.last == "]", let close = line.firstIndex(of: "]") else { continue }
            guard line.index(after: close) == line.endIndex else { continue }
            let inside = line[line.index(after: line.startIndex)..<close]
            guard let colon = inside.firstIndex(of: ":") else { continue }
            let key = String(inside[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            guard let first = key.first, first.isLetter || first == "#" else { continue }
            if metadataKeys.contains(key) {
                result[key] = String(inside[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return result
    }

    private static func splitWriterNames(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ";|\n"))
            .map { normalizeSpaces($0) }
            .filter { !$0.isEmpty }
    }

    private static func writers(metadata: [String: String], fallbackArtist: String?) -> [String] {
        var names: [String] = []
        for key in writerKeys {
            if let value = metadata[key] {
                names.append(contentsOf: splitWriterNames(value))
            }
        }
        var unique: [String] = []
        for name in names where !unique.contains(name) { unique.append(name) }
        if unique.isEmpty, let artist = fallbackArtist.map(normalizeSpaces), !artist.isEmpty, artist != "Unknown Artist" {
            return [artist]
        }
        return unique
    }

    private static func resolveEnds(_ words: [LRCWord], lineEnd: Int) -> [LRCWord] {
        let sorted = words.sorted { $0.timeMs < $1.timeMs }
        guard !sorted.isEmpty else { return [] }
        var result: [LRCWord] = []
        for (index, word) in sorted.enumerated() {
            var end = word.endMs ?? -1
            if end <= word.timeMs {
                if index + 1 < sorted.count, sorted[index + 1].timeMs > word.timeMs {
                    end = sorted[index + 1].timeMs
                } else {
                    end = max(word.timeMs + 50, lineEnd)
                }
            }
            result.append(LRCWord(timeMs: word.timeMs, text: word.text, endMs: max(word.timeMs + 10, end)))
        }
        return result
    }

    private static func fillInstrumentalGaps(
        _ events: [LRCLine],
        durationMs: Int,
        explicitOnly: Bool = false
    ) -> (events: [LRCLine], durationMs: Int) {
        let sorted = events.sorted { $0.timeMs < $1.timeMs }
        var out: [LRCLine] = []
        var cursor = 0
        for event in sorted {
            if !explicitOnly, event.timeMs > cursor, event.timeMs - cursor >= minGapMs {
                out.append(LRCLine(timeMs: cursor, text: "", endMs: event.timeMs, kind: .instrumental))
            }
            out.append(event)
            cursor = max(cursor, event.endMs ?? event.timeMs)
        }
        let finalDuration: Int
        if durationMs > 0 {
            finalDuration = max(durationMs, cursor)
        } else {
            finalDuration = cursor + 1500
        }
        if !explicitOnly, finalDuration - cursor >= trailingInstrumentalMinMs {
            out.append(LRCLine(timeMs: cursor, text: "", endMs: finalDuration, kind: .instrumental))
        }
        return (out, finalDuration)
    }

    // MARK: LRC / enhanced LRC

    static func parseLRC(_ raw: String, fallbackArtist: String? = nil) -> LyricsDocument? {
        let meta = metadata(from: raw)
        let metaLength = meta["length"].flatMap(parseLrcLengthMs)
        let parsed = LRCParser.parse(raw)
        guard !parsed.isEmpty else { return nil }
        var events: [LRCLine] = []

        for (index, line) in parsed.enumerated() {
            let nextStart = index + 1 < parsed.count ? parsed[index + 1].timeMs : nil
            if isMarkerText(line.text) {
                var end = nextStart ?? metaLength ?? (line.timeMs + 3000)
                if end <= line.timeMs { end = line.timeMs + minGapMs }
                events.append(LRCLine(timeMs: line.timeMs, text: "", endMs: end, kind: .instrumental))
                continue
            }
            var lineEnd = nextStart ?? metaLength ?? (line.timeMs + 4000)
            if lineEnd <= line.timeMs { lineEnd = line.timeMs + 3000 }
            let words = line.words.isEmpty ? [] : resolveEnds(line.words, lineEnd: lineEnd)
            events.append(LRCLine(
                timeMs: line.timeMs,
                text: line.text,
                words: words,
                endMs: lineEnd,
                kind: .line
            ))
        }
        guard !events.isEmpty else { return nil }
        let maxEnd = events.map { $0.endMs ?? $0.timeMs }.max() ?? 0
        let duration = metaLength.map { max($0, maxEnd) } ?? (maxEnd + 1500)
        // Synthesize instrumental blocks for intro / trailing gaps so the
        // full-screen dots appear for plain line-sync LRC too (same MIN_GAP
        // rule the LRCX and TTML parsers already use).
        let filled = fillInstrumentalGaps(events, durationMs: duration)
        let writers = writers(metadata: meta, fallbackArtist: fallbackArtist)
        return LyricsDocument(events: filled.events, writers: writers, format: .lrc, durationMs: filled.durationMs)
    }

    // MARK: LRCX

    private struct TTToken {
        let ms: Int
        let charIndex: Int?
    }

    private struct LRCXEntry {
        var startMs: Int
        let text: String
        var tokens: [TTToken]?
    }

    private static func leadingBracket(_ line: String) -> (inside: String, rest: String)? {
        guard line.first == "[", let close = line.firstIndex(of: "]") else { return nil }
        let inside = String(line[line.index(after: line.startIndex)..<close])
        let rest = String(line[line.index(after: close)...])
        return (inside, rest)
    }

    private static func parseTTTokens(_ body: String) -> [TTToken] {
        var tokens: [TTToken] = []
        var index = body.startIndex
        while index < body.endIndex {
            guard body[index] == "<", let close = body[index...].firstIndex(of: ">") else {
                index = body.index(after: index)
                continue
            }
            let inner = body[body.index(after: index)..<close]
            let parts = inner.split(separator: ",", omittingEmptySubsequences: false)
            if let first = parts.first, let ms = Int(String(first).trimmingCharacters(in: .whitespaces)) {
                var ci: Int?
                if parts.count > 1 {
                    ci = Int(String(parts[1]).trimmingCharacters(in: .whitespaces))
                }
                tokens.append(TTToken(ms: ms, charIndex: ci))
            }
            index = body.index(after: close)
        }
        return tokens
    }

    static func parseLRCX(_ raw: String, fallbackArtist: String? = nil) -> LyricsDocument? {
        let meta = metadata(from: raw)
        let metaLength = meta["length"].flatMap(parseLrcLengthMs)
        var entries: [LRCXEntry] = []

        func attach(_ tokens: [TTToken], at stamp: Int?) {
            guard !tokens.isEmpty else { return }
            var targetIndex: Int?
            if let stamp {
                targetIndex = entries.indices.reversed().first { entries[$0].tokens == nil && abs(entries[$0].startMs - stamp) < 2 }
            }
            if targetIndex == nil {
                targetIndex = entries.indices.reversed().first { entries[$0].tokens == nil }
            }
            guard let idx = targetIndex else { return }
            entries[idx].tokens = tokens
            if let stamp, stamp < entries[idx].startMs { entries[idx].startMs = stamp }
        }

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("[tt]") {
                attach(parseTTTokens(String(line.dropFirst(4))), at: nil)
                continue
            }
            guard let bracket = leadingBracket(line) else { continue }
            let inside = bracket.inside
            var rest = bracket.rest
            let first = inside.first ?? " "
            if inside.contains(":"), first.isLetter || first == "#" {
                continue
            }
            guard let stamp = parseStampMs(Substring(inside)) else { continue }
            rest = rest.trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("[tt]") {
                attach(parseTTTokens(String(rest.dropFirst(4))), at: stamp)
                continue
            }
            let text = normalizeSpaces(rest)
            if !text.isEmpty {
                entries.append(LRCXEntry(startMs: stamp, text: text, tokens: nil))
            }
        }
        guard !entries.isEmpty else { return nil }
        entries.sort { $0.startMs < $1.startMs }

        var events: [LRCLine] = []
        for (index, entry) in entries.enumerated() {
            let nextStart = index + 1 < entries.count ? entries[index + 1].startMs : nil
            let chars = Array(entry.text)
            let len = chars.count
            var lineEnd: Int?
            var words: [LRCWord] = []

            if let tokens = entry.tokens, !tokens.isEmpty {
                let sortedTokens = tokens.sorted { $0.ms < $1.ms }
                let endToken = sortedTokens[sortedTokens.count - 1]
                let endMs = endToken.ms
                lineEnd = entry.startMs + endMs
                var seen = Set<Int>()
                let starts = sortedTokens
                    .filter { $0.charIndex != nil && ($0.charIndex ?? 0) < len }
                    .sorted { ($0.charIndex ?? 0) < ($1.charIndex ?? 0) }
                    .filter { token in
                        guard let ci = token.charIndex else { return false }
                        if seen.contains(ci) { return false }
                        seen.insert(ci)
                        return true
                    }
                for (k, cur) in starts.enumerated() {
                    let next = k + 1 < starts.count ? starts[k + 1] : nil
                    let ci = cur.charIndex ?? 0
                    let endCi = next?.charIndex ?? len
                    guard ci < endCi, endCi <= len else { continue }
                    let text = String(chars[ci..<endCi]).trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty else { continue }
                    let ws = entry.startMs + cur.ms
                    let we = entry.startMs + (next?.ms ?? endMs)
                    words.append(LRCWord(timeMs: ws, text: text, endMs: max(ws + 10, we)))
                }
            }

            if isMarkerText(entry.text) {
                var end = lineEnd ?? nextStart ?? metaLength ?? (entry.startMs + minGapMs)
                if end <= entry.startMs {
                    end = nextStart.flatMap { $0 > entry.startMs ? $0 : nil } ?? (entry.startMs + minGapMs)
                }
                events.append(LRCLine(timeMs: entry.startMs, text: "", endMs: end, kind: .instrumental))
                continue
            }

            var resolvedEnd = lineEnd ?? nextStart ?? metaLength ?? (entry.startMs + 3000)
            if resolvedEnd <= entry.startMs { resolvedEnd = entry.startMs + 3000 }
            let resolvedWords = words.isEmpty ? [] : resolveEnds(words, lineEnd: resolvedEnd)
            events.append(LRCLine(
                timeMs: entry.startMs,
                text: entry.text,
                words: resolvedWords,
                endMs: resolvedEnd,
                kind: .line
            ))
        }
        guard !events.isEmpty else { return nil }
        let maxEnd = events.map { $0.endMs ?? $0.timeMs }.max() ?? 0
        let duration = metaLength.map { max($0, maxEnd) } ?? (maxEnd + 1500)
        let filled = fillInstrumentalGaps(events, durationMs: duration)
        let writers = writers(metadata: meta, fallbackArtist: fallbackArtist)
        return LyricsDocument(events: filled.events, writers: writers, format: .lrcx, durationMs: filled.durationMs)
    }

    // MARK: TTML rich

    private final class RichTTMLDelegate: NSObject, XMLParserDelegate {
        struct SpanFrame {
            let begin: Int?
            let end: Int?
            let isBg: Bool
            var text: String
            var hasTimedDescendant: Bool
        }

        struct ParagraphState {
            let begin: Int?
            let end: Int?
            let agent: String?
            let containerBegin: Int?
            var rawText: String = ""
            var frames: [SpanFrame] = []
            var main: [LRCWord] = []
            var bg: [LRCWord] = []
            var outsideText = false
        }

        struct DivState {
            let isTopLevel: Bool
            let isInstrumental: Bool
            let startMs: Int?
            let endMs: Int?
        }

        var events: [LRCLine] = []
        var metaLengthMs: Int?
        private var agentOrder: [String] = []
        private var divStack: [DivState] = []
        private var paragraph: ParagraphState?
        private var writerBuffer: String?
        var writerTexts: [String] = []
        private let writerNames = RichLyricsParser.ttmlWriterNames

        private static func localName(_ name: String) -> String {
            name.split(separator: ":").last.map(String.init)?.lowercased() ?? name.lowercased()
        }

        private static func attribute(_ attrs: [String: String], _ local: String) -> String? {
            let wanted = local.lowercased()
            for (key, value) in attrs {
                let keyLocal = key.split(separator: ":").last.map(String.init)?.lowercased() ?? key.lowercased()
                if keyLocal == wanted { return value }
            }
            return nil
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attrs: [String: String] = [:]) {
            let name = Self.localName(elementName)
            if name == "tt" {
                let dur = Self.attribute(attrs, "dur") ?? Self.attribute(attrs, "duration")
                if let dur, let ms = TTMLParser.clockMs(dur) { metaLengthMs = ms }
                return
            }
            if writerNames.contains(name) {
                writerBuffer = ""
                return
            }
            if name == "agent" {
                if let id = Self.attribute(attrs, "id"), !id.isEmpty, !agentOrder.contains(id) {
                    agentOrder.append(id)
                }
                return
            }
            if name == "div" {
                let isTopLevel = divStack.isEmpty
                let songPart = (Self.attribute(attrs, "song-part") ?? "").lowercased()
                let isInstrumental = isTopLevel && songPart.contains("instrumental")
                let begin = Self.attribute(attrs, "begin").flatMap(TTMLParser.clockMs)
                var end = Self.attribute(attrs, "end").flatMap(TTMLParser.clockMs)
                if end == nil, let dur = Self.attribute(attrs, "dur").flatMap(TTMLParser.clockMs) {
                    end = begin.map { $0 + dur } ?? dur
                }
                divStack.append(DivState(isTopLevel: isTopLevel, isInstrumental: isInstrumental, startMs: begin, endMs: end))
                return
            }
            if name == "p" {
                // Nested divs are ignored, matching the lab's top-level container model.
                guard divStack.count <= 1, !divStack.contains(where: { $0.isInstrumental }) else { return }
                let begin = Self.attribute(attrs, "begin").flatMap(TTMLParser.clockMs)
                var end = Self.attribute(attrs, "end").flatMap(TTMLParser.clockMs)
                if end == nil, let dur = Self.attribute(attrs, "dur").flatMap(TTMLParser.clockMs) {
                    end = begin.map { $0 + dur } ?? dur
                }
                let agent = Self.attribute(attrs, "agent")
                paragraph = ParagraphState(
                    begin: begin, end: end, agent: agent,
                    containerBegin: divStack.last(where: { $0.isTopLevel })?.startMs
                )
                return
            }
            if name == "span", paragraph != nil {
                guard paragraph != nil else { return }
                let begin = Self.attribute(attrs, "begin").flatMap(TTMLParser.clockMs)
                let end = Self.attribute(attrs, "end").flatMap(TTMLParser.clockMs)
                let role = (Self.attribute(attrs, "role") ?? "").lowercased()
                let parentBg = paragraph?.frames.last?.isBg ?? false
                let isBg = parentBg || role == "x-bg"
                // Mirrors the lab's recursive hasTimedDescendant: a timed span
                // nested anywhere below marks every open ancestor as timed so
                // only leaf spans contribute word timings.
                if begin != nil {
                    for i in paragraph!.frames.indices {
                        paragraph!.frames[i].hasTimedDescendant = true
                    }
                }
                paragraph!.frames.append(SpanFrame(
                    begin: begin, end: end, isBg: isBg, text: "",
                    hasTimedDescendant: false
                ))
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            appendCharacters(string)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let string = String(data: CDATABlock, encoding: .utf8) {
                appendCharacters(string)
            }
        }

        private func appendCharacters(_ string: String) {
            if writerBuffer != nil { writerBuffer! += string }
            guard paragraph != nil else { return }
            paragraph!.rawText += string
            if paragraph!.frames.isEmpty == false {
                let last = paragraph!.frames.count - 1
                paragraph!.frames[last].text += string
                let insideTimed = paragraph!.frames.contains { $0.begin != nil || $0.isBg }
                if !insideTimed, string.contains(where: { !$0.isWhitespace }) {
                    paragraph!.outsideText = true
                }
            } else if string.contains(where: { !$0.isWhitespace }) {
                paragraph!.outsideText = true
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            let name = Self.localName(elementName)
            if writerNames.contains(name) {
                if let buffer = writerBuffer {
                    let text = RichLyricsParser.normalizeSpaces(buffer)
                    if !text.isEmpty { writerTexts.append(text) }
                }
                writerBuffer = nil
                return
            }
            if name == "span", paragraph != nil {
                guard paragraph!.frames.isEmpty == false,
                      let frame = paragraph!.frames.popLast() else { return }
                // Bubble this span's text up so a timed parent with untimed
                // children still sees its full text (lab textContent parity).
                if !paragraph!.frames.isEmpty {
                    let parent = paragraph!.frames.count - 1
                    paragraph!.frames[parent].text += frame.text
                }
                if let begin = frame.begin, !frame.hasTimedDescendant {
                    addTimedText(frame.text, startMs: begin, endMs: frame.end, isBg: frame.isBg)
                }
                return
            }
            if name == "p", paragraph != nil {
                flushParagraph()
                return
            }
            if name == "div" {
                guard let state = divStack.popLast() else { return }
                if state.isTopLevel, state.isInstrumental, let start = state.startMs {
                    let end = (state.endMs ?? start + RichLyricsParser.minGapMs)
                    events.append(LRCLine(
                        timeMs: max(0, start), text: "",
                        endMs: max(max(0, start) + 1, end),
                        kind: .instrumental
                    ))
                }
            }
        }

        private func addTimedText(_ text: String, startMs: Int, endMs: Int?, isBg: Bool) {
            let clean = RichLyricsParser.normalizeSpaces(text)
            guard !clean.isEmpty else { return }
            let parts = clean.split(separator: " ").map(String.init)
            guard !parts.isEmpty else { return }
            var words: [LRCWord] = []
            let start = max(0, startMs)
            let validEnd = endMs.flatMap { $0 > startMs ? $0 : nil }
            if parts.count == 1 {
                words.append(LRCWord(timeMs: start, text: parts[0], endMs: validEnd))
            } else if let validEnd {
                let span = Double(validEnd - start) / Double(parts.count)
                for (i, part) in parts.enumerated() {
                    let ws = start + Int((span * Double(i)).rounded())
                    let we = start + Int((span * Double(i + 1)).rounded())
                    words.append(LRCWord(timeMs: ws, text: part, endMs: max(ws + 10, we)))
                }
            } else {
                for part in parts {
                    words.append(LRCWord(timeMs: start, text: part, endMs: nil))
                }
            }
            if isBg {
                paragraph!.bg.append(contentsOf: words)
            } else {
                paragraph!.main.append(contentsOf: words)
            }
        }

        private func flushParagraph() {
            guard let state = paragraph else { return }
            paragraph = nil
            let fullText = RichLyricsParser.normalizeSpaces(state.rawText)
            guard !fullText.isEmpty else { return }

            if RichLyricsParser.isMarkerText(fullText) {
                guard let start = state.begin ?? state.containerBegin else { return }
                var end = state.end ?? (start + RichLyricsParser.minGapMs)
                if end <= start { end = start + RichLyricsParser.minGapMs }
                events.append(LRCLine(timeMs: max(0, start), text: "", endMs: end, kind: .instrumental))
                return
            }

            var mainWords = state.main
            var bgWords = state.bg
            let real = !mainWords.isEmpty && !state.outsideText
            if !real {
                mainWords = []
                bgWords = []
            }

            var start: Int?
            if let pBegin = state.begin {
                start = pBegin
            } else if real, let minStart = mainWords.map(\.timeMs).min() {
                start = minStart
            } else {
                start = state.containerBegin
            }
            guard var startMs = start else { return }
            startMs = max(0, startMs)

            var end = state.end
            if end == nil {
                let ends = (mainWords + bgWords).compactMap(\.endMs)
                if let maxEnd = ends.max() {
                    end = maxEnd
                } else if state.begin != nil {
                    end = startMs + RichLyricsParser.minGapMs
                }
            }
            var endMs = end ?? (startMs + RichLyricsParser.minGapMs)
            if endMs <= startMs { endMs = startMs + RichLyricsParser.minGapMs }

            var text = fullText
            var words: [LRCWord] = []
            if real {
                mainWords = RichLyricsParser.resolveEnds(mainWords, lineEnd: endMs)
                words = mainWords
                text = RichLyricsParser.normalizeSpaces(mainWords.map(\.text).joined(separator: " "))
            }

            var background: LyricBackground?
            if !bgWords.isEmpty {
                bgWords = RichLyricsParser.resolveEnds(bgWords, lineEnd: endMs)
                let bgText = RichLyricsParser.normalizeSpaces(bgWords.map(\.text).joined(separator: " "))
                if !bgText.isEmpty {
                    let bgStart = bgWords.map(\.timeMs).min() ?? startMs
                    let bgEnd = max(bgStart, bgWords.compactMap(\.endMs).max() ?? endMs)
                    background = LyricBackground(text: bgText, words: bgWords, startMs: bgStart, endMs: bgEnd)
                }
            }

            var side: LyricSide = .left
            var duet = false
            if let agent = state.agent, agentOrder.count > 1,
               let index = agentOrder.firstIndex(of: agent) {
                side = index % 2 == 1 ? .right : .left
                duet = true
            }

            events.append(LRCLine(
                timeMs: startMs, text: text, words: words, endMs: endMs,
                kind: .line, background: background, side: side, duet: duet
            ))
        }
    }

    static func parseTTML(_ raw: String, fallbackArtist: String? = nil) -> LyricsDocument? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let delegate = RichTTMLDelegate()
        let parser = XMLParser(data: Data(trimmed.utf8))
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { return nil }
        guard !delegate.events.isEmpty else { return nil }

        let sorted = delegate.events.sorted { $0.timeMs < $1.timeMs }
        let maxEnd = sorted.map { event in
            max(event.endMs ?? event.timeMs, event.background?.endMs ?? 0)
        }.max() ?? 0
        let metaLength = delegate.metaLengthMs
        let duration = (metaLength ?? 0) > 0 ? max(metaLength ?? 0, maxEnd) : maxEnd + 1500
        let filled = fillInstrumentalGaps(sorted, durationMs: duration)

        var writers: [String] = []
        for text in delegate.writerTexts {
            for name in splitWriterNames(text) where !writers.contains(name) {
                writers.append(name)
            }
        }
        if writers.isEmpty, let artist = fallbackArtist.map(normalizeSpaces), !artist.isEmpty, artist != "Unknown Artist" {
            writers = [artist]
        }
        return LyricsDocument(
            events: filled.events, writers: writers,
            format: .ttml, durationMs: filled.durationMs
        )
    }
}
