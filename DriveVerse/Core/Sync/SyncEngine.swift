import Foundation
import Combine

/// One upcoming lyric line (skips instrumental gap events), used by the Live
/// Activity rolodex to keep row identities stable across line changes.
struct UpcomingLyricLine: Equatable {
    let index: Int
    let text: String
    let side: LyricSide
    let duet: Bool
}

struct LyricsPosition: Equatable {
    let positionMs: Int
    /// Index into the full event timeline (lyrics + instrumental gaps).
    let lineIndex: Int?
    let currentLine: String?
    let nextLine: String?
    /// 0–1 through the current line's time window.
    let lineProgress: Double
    /// 0–1 through the whole track.
    let trackProgress: Double
    /// Word tokens for the current line, ready for karaoke rendering.
    let words: [String]
    /// Index into `words` for the word currently being sung.
    let activeWordIndex: Int?
    let isPlaying: Bool
    /// Track this snapshot was computed against. Consumers that combine a
    /// position with a separate now-playing state must reject mismatches so
    /// a new track can never display the previous track's lyric/word snapshot.
    let trackKey: String?
    /// 1.3.0 rich fields.
    let isInstrumental: Bool
    let instrumentalProgress: Double
    let lineSide: LyricSide
    let lineStartMs: Int?
    let lineEndMs: Int?
    /// Current-line word timings with end times resolved (real or estimated).
    let wordTimings: [LRCWord]
    let backgroundText: String?
    let backgroundWords: [String]
    let backgroundWordTimings: [LRCWord]
    let activeBackgroundWordIndex: Int?
    let nextLineIndex: Int?
    let nextLineSide: LyricSide
    let nextLineTimeMs: Int?
    let lineDuet: Bool
    let nextLineDuet: Bool
    /// Next few lyric lines after the active event (up to four), used by the
    /// expanded/lock rolodex rows.
    let upcomingLines: [UpcomingLyricLine]
}

/// Extrapolates playback position between source reports (Spotify only polls
/// every ~5 s) and maps the position to the current LRC line index.
/// The clock is injected so every code path is unit-testable.
final class SyncEngine {
    static let seekThresholdMs = 2000
    /// Below this deviation a report is treated as polling jitter and ignored.
    static let jitterThresholdMs = 80
    static let tickInterval: TimeInterval = 0.25

    var now: () -> Date
    private(set) var anchor: NowPlayingState?
    private(set) var lines: [LRCLine] = []
    let positionSubject = CurrentValueSubject<LyricsPosition?, Never>(nil)
    private var timer: AnyCancellable?
    /// Positive values show lyrics later (delay the highlight). Includes the
    /// optional CarPlay-only calibration chosen in Settings.
    var lyricOffsetMs: Int = 0

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func setLyrics(_ lines: [LRCLine]) {
        self.lines = lines
        tick()
    }

    /// Adopts a new source report. Small deviations from the extrapolated
    /// position (≤ 2 s) are treated as polling jitter and ignored so the
    /// display doesn't stutter; anything larger is a seek and snaps.
    func apply(_ state: NowPlayingState?) {
        defer { tick() }
        guard let new = state else {
            anchor = nil
            return
        }
        if let current = anchor,
           current.isSameTrack(as: new),
           current.isPlaying == new.isPlaying,
           new.isPlaying {
            let expected = Self.extrapolatedPositionMs(anchor: current, at: new.capturedAt)
            let delta = new.positionMs - expected
            if abs(delta) <= Self.jitterThresholdMs {
                return // polling jitter — keep the smoother existing anchor
            }
            if abs(delta) < Self.seekThresholdMs {
                // Systematic source latency / drift: move 75 % of the way to
                // the authoritative report without a hard visual jump. This
                // removes the constant "lyrics are late" offset caused by
                // e.g. Spotify's network-latency-stale progress_ms while still
                // smoothing per-poll jitter.
                let corrected = max(0, new.positionMs - Int((Double(delta) * 0.25).rounded()))
                anchor = new.with(positionMs: corrected, capturedAt: new.capturedAt)
                return
            }
        }
        anchor = new // new track, play/pause flip, or a real seek: snap
    }

    func startTicking() {
        timer = Timer.publish(every: Self.tickInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }

    func stopTicking() {
        timer = nil
    }

    func tick() {
        guard let anchor else {
            positionSubject.send(nil)
            return
        }
        let raw = Self.extrapolatedPositionMs(anchor: anchor, at: now())
        let pos = max(0, raw - lyricOffsetMs)
        positionSubject.send(Self.position(
            atMs: pos, lines: lines,
            durationMs: anchor.durationMs, isPlaying: anchor.isPlaying,
            trackKey: anchor.trackKey
        ))
    }

    // MARK: - Pure helpers

    static func extrapolatedPositionMs(anchor: NowPlayingState, at date: Date) -> Int {
        guard anchor.isPlaying else { return anchor.positionMs }
        let elapsedMs = Int((date.timeIntervalSince(anchor.capturedAt) * 1000).rounded())
        let pos = max(0, anchor.positionMs + elapsedMs)
        if let duration = anchor.durationMs {
            return min(pos, duration)
        }
        return pos
    }

    /// Index of the last line with timestamp ≤ position (binary search);
    /// nil before the first line or when there are no lines.
    static func lineIndex(forPositionMs pos: Int, in lines: [LRCLine]) -> Int? {
        guard let first = lines.first, pos >= first.timeMs else { return nil }
        var lo = 0
        var hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].timeMs <= pos {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return lo
    }

    static func position(
        atMs pos: Int,
        lines: [LRCLine],
        durationMs: Int?,
        isPlaying: Bool,
        trackKey: String? = nil
    ) -> LyricsPosition {
        let index = lineIndex(forPositionMs: pos, in: lines)
        let activeEvent: LRCLine? = index.map { lines[$0] }
        let isInstrumental = activeEvent?.kind == .instrumental
        let currentLine: String? = {
            guard let activeEvent, activeEvent.kind == .line else { return nil }
            return activeEvent.text
        }()

        var upcoming: [UpcomingLyricLine] = []
        var scan = (index ?? -1) + 1
        while scan < lines.count && upcoming.count < 4 {
            let candidate = lines[scan]
            if candidate.kind == .line {
                upcoming.append(UpcomingLyricLine(
                    index: scan, text: candidate.text, side: candidate.side, duet: candidate.duet
                ))
            }
            scan += 1
        }
        let nextIndex = upcoming.first?.index
        let nextLine: String? = upcoming.first?.text
        let nextLineSide: LyricSide = upcoming.first?.side ?? .left
        let nextLineTimeMs: Int? = nextIndex.map { lines[$0].timeMs }
        let nextLineDuet: Bool = upcoming.first?.duet ?? false

        var lineProgress = 0.0
        var words: [String] = []
        var activeWordIndex: Int?
        var wordTimings: [LRCWord] = []
        var lineStartMs: Int?
        var lineEndMs: Int?
        var backgroundText: String?
        var backgroundWords: [String] = []
        var backgroundWordTimings: [LRCWord] = []
        var activeBackgroundWordIndex: Int?
        var lineSide: LyricSide = .left
        var lineDuet = false

        if let index, let line = activeEvent {
            lineSide = line.side
            lineDuet = line.duet
            let start = line.timeMs
            let nextStart = index + 1 < lines.count ? lines[index + 1].timeMs : nil
            let end = max(start + 1, nextStart ?? line.endMs ?? durationMs ?? (start + 5000))
            lineStartMs = start
            lineEndMs = end
            if end > start {
                lineProgress = min(1, max(0, Double(pos - start) / Double(end - start)))
            }
            if line.kind == .line {
                let karaoke = karaoke(for: line, positionMs: pos, lineEndMs: end)
                words = karaoke.words
                activeWordIndex = karaoke.activeWordIndex
                wordTimings = timings(for: line, lineEndMs: end)
                if let background = line.background {
                    backgroundText = background.text
                    let bgEnd = max(background.startMs + 1, background.endMs)
                    let bgWords = background.words
                    if bgWords.isEmpty {
                        let tokens = LyricTokenizer.tokens(from: background.text)
                        backgroundWords = tokens
                        backgroundWordTimings = estimateTimings(
                            tokens: tokens, startMs: background.startMs, endMs: bgEnd
                        )
                    } else {
                        backgroundWords = bgWords.map(\.text)
                        backgroundWordTimings = resolvedTimings(bgWords, lineEndMs: bgEnd)
                    }
                    activeBackgroundWordIndex = backgroundWordTimings.lastIndex { $0.timeMs <= pos }
                }
            }
        }
        let trackProgress = durationMs.flatMap { dur in
            dur > 0 ? min(1, max(0, Double(pos) / Double(dur))) : nil
        } ?? 0

        return LyricsPosition(
            positionMs: pos, lineIndex: index,
            currentLine: currentLine, nextLine: nextLine,
            lineProgress: lineProgress, trackProgress: trackProgress,
            words: words, activeWordIndex: activeWordIndex,
            isPlaying: isPlaying, trackKey: trackKey,
            isInstrumental: isInstrumental,
            instrumentalProgress: isInstrumental ? lineProgress : 0,
            lineSide: lineSide,
            lineStartMs: lineStartMs,
            lineEndMs: lineEndMs,
            wordTimings: wordTimings,
            backgroundText: backgroundText,
            backgroundWords: backgroundWords,
            backgroundWordTimings: backgroundWordTimings,
            activeBackgroundWordIndex: activeBackgroundWordIndex,
            nextLineIndex: nextIndex,
            nextLineSide: nextLineSide,
            nextLineTimeMs: nextLineTimeMs,
            lineDuet: lineDuet,
            nextLineDuet: nextLineDuet,
            upcomingLines: upcoming
        )
    }

    /// Word timings for one line with end times resolved. Real timings (enhanced
    /// LRC / LRCX / TTML) are preserved; line-only lyrics distribute the line
    /// duration across tokens by visible character count.
    static func timings(for line: LRCLine, lineEndMs end: Int) -> [LRCWord] {
        if !line.words.isEmpty {
            return resolvedTimings(line.words, lineEndMs: end)
        }
        let tokens = LyricTokenizer.tokens(from: line.text)
        return estimateTimings(tokens: tokens, startMs: line.timeMs, endMs: max(line.timeMs + 1, end))
    }

    static func resolvedTimings(_ words: [LRCWord], lineEndMs end: Int) -> [LRCWord] {
        var result: [LRCWord] = []
        for (index, word) in words.enumerated() {
            var wordEnd = word.endMs ?? -1
            if wordEnd <= word.timeMs {
                if index + 1 < words.count, words[index + 1].timeMs > word.timeMs {
                    wordEnd = words[index + 1].timeMs
                } else {
                    wordEnd = max(word.timeMs + 50, end)
                }
            }
            result.append(LRCWord(timeMs: word.timeMs, text: word.text, endMs: max(word.timeMs + 10, wordEnd)))
        }
        return result
    }

    static func estimateTimings(tokens: [String], startMs start: Int, endMs end: Int) -> [LRCWord] {
        guard !tokens.isEmpty else { return [] }
        let weights = tokens.map { max(1, LyricTokenizer.visibleLength($0)) }
        let total = weights.reduce(0, +)
        let span = Double(max(start + 1, end) - start)
        var cumulative = 0
        var result: [LRCWord] = []
        for (index, token) in tokens.enumerated() {
            let wordStart = start + Int((Double(cumulative) / Double(total) * span).rounded())
            cumulative += weights[index]
            let wordEnd = start + Int((Double(cumulative) / Double(total) * span).rounded())
            result.append(LRCWord(
                timeMs: wordStart, text: token,
                endMs: max(wordStart + 10, index == tokens.count - 1 ? end : wordEnd)
            ))
        }
        return result
    }

    /// Karaoke state for one line. Sources with real word timings (enhanced
    /// LRC / TTML) use them directly; plain LRC lines distribute the line's
    /// duration over its tokens by visible character count.
    static func karaoke(for line: LRCLine, positionMs pos: Int, lineEndMs: Int) -> (words: [String], activeWordIndex: Int?) {
        if !line.words.isEmpty {
            let words = line.words.map(\.text)
            var active: Int?
            for (index, word) in line.words.enumerated() where word.timeMs <= pos {
                active = index
            }
            return (words, active)
        }

        let tokens = LyricTokenizer.tokens(from: line.text)
        guard !tokens.isEmpty else { return ([], nil) }
        guard pos >= line.timeMs else { return (tokens, nil) }

        let start = line.timeMs
        let end = max(start + 1, lineEndMs)
        let weights = tokens.map { max(1, LyricTokenizer.visibleLength($0)) }
        let total = weights.reduce(0, +)
        let clamped = min(max(pos, start), end)
        let fraction = Double(clamped - start) / Double(end - start)
        let target = fraction * Double(total)
        var cumulative = 0.0
        var active = tokens.count - 1
        for (index, weight) in weights.enumerated() {
            if target < cumulative + Double(weight) {
                active = index
                break
            }
            cumulative += Double(weight)
        }
        if pos >= end {
            active = tokens.count - 1
        }
        return (tokens, active)
    }
}
