import Foundation

/// Gate for Activity.update calls: update when the current line index, the
/// highlighted word (word-by-word mode), play/pause, or the track changes —
/// never on a bare 500 ms tick with nothing new to show.
/// Pure value type so the policy is unit-testable without ActivityKit.
struct LiveActivityUpdatePolicy {
    private struct Snapshot: Equatable {
        var trackKey: String
        var lineIndex: Int?
        var wordIndex: Int?
        var isPlaying: Bool
        /// Distinct rendered content beyond line/word index (e.g. a synced
        /// lyric arriving during an intro while lineIndex stays nil, or
        /// word-by-word being toggled while activeWordIndex is nil).
        var contentKey: String?
    }

    private var last: Snapshot?

    mutating func shouldUpdate(
        trackKey: String,
        lineIndex: Int?,
        wordIndex: Int? = nil,
        isPlaying: Bool,
        contentKey: String? = nil
    ) -> Bool {
        let snapshot = Snapshot(
            trackKey: trackKey, lineIndex: lineIndex, wordIndex: wordIndex,
            isPlaying: isPlaying, contentKey: contentKey
        )
        guard snapshot != last else { return false }
        last = snapshot
        return true
    }

    /// Call after starting a fresh activity whose initial content already
    /// reflects the given state, or after ending one.
    mutating func seed(
        trackKey: String,
        lineIndex: Int?,
        wordIndex: Int? = nil,
        isPlaying: Bool,
        contentKey: String? = nil
    ) {
        last = Snapshot(
            trackKey: trackKey, lineIndex: lineIndex, wordIndex: wordIndex,
            isPlaying: isPlaying, contentKey: contentKey
        )
    }

    mutating func reset() {
        last = nil
    }
}

/// Gates Activity.request attempts from the automatic sync path.
///
/// `Activity.request` is only legal while the app is foregrounded (the
/// explicit Start Drive Mode intent is the one background exception), so the
/// automatic path must never retry while backgrounded. Failures back off
/// exponentially to avoid a request/log storm on every 500 ms sync tick.
struct LiveActivityRequestGate {
    let baseDelay: TimeInterval
    let maxDelay: TimeInterval
    private var lastAttemptAt: Date?
    private var consecutiveFailures = 0

    init(baseDelay: TimeInterval = 5, maxDelay: TimeInterval = 60) {
        self.baseDelay = baseDelay
        self.maxDelay = maxDelay
    }

    func canAttempt(now: Date, isForeground: Bool) -> Bool {
        guard isForeground else { return false }
        guard let lastAttemptAt else { return true }
        let exponent = min(consecutiveFailures > 0 ? consecutiveFailures - 1 : 0, 10)
        let delay = min(maxDelay, baseDelay * pow(2, Double(exponent)))
        return now.timeIntervalSince(lastAttemptAt) >= delay
    }

    mutating func recordAttempt(at date: Date, succeeded: Bool) {
        lastAttemptAt = date
        if succeeded {
            consecutiveFailures = 0
        } else {
            consecutiveFailures += 1
        }
    }

    mutating func reset() {
        lastAttemptAt = nil
        consecutiveFailures = 0
    }
}
