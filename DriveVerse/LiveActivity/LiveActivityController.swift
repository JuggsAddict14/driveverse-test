import Foundation

#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import os
import UIKit

/// Owns the lyrics Live Activity lifecycle.
///
/// One activity spans the whole listening session: iOS refuses
/// Activity.request from a backgrounded app, so the original
/// end-and-restart-per-track design lost the tile on every backgrounded song
/// change. Track changes are now plain updates (allowed from the background);
/// the activity ends only after playback has stopped for the grace period.
/// Lyric-less tracks keep the tile alive showing "♪ title" so a later track
/// with lyrics doesn't need a (background-impossible) fresh start.
/// On iOS 26 the lock-screen presentation is mirrored onto CarPlay for free.
@MainActor
final class LiveActivityController {
    static let endDelay: TimeInterval = 30
    /// Word-by-word mode can change the highlighted word twice a second.
    /// Updates closer together than this are coalesced (never dropped) and
    /// the newest content always lands via the trailing edge. Track changes
    /// and play/pause flips always send immediately.
    /// Spacing for non-critical updates (compact crawl progress, word index).
    /// Must stay comfortably above the 0.56 s rolodex transition so a compact
    /// progress update can never interrupt the expanded/lock rolodex mid-crawl
    /// (that interruption is what made the expanded lyrics look frozen/stuck).
    static let minLineUpdateInterval: TimeInterval = 0.8

    private static let log = Logger(subsystem: "com.praveetgupta.driveverse", category: "activity")

    private var activity: Activity<LyricsAttributes>?
    private var policy = LiveActivityUpdatePolicy()
    private var throttle = LiveActivityUpdateThrottle(minInterval: LiveActivityController.minLineUpdateInterval)
    private var requestGate = LiveActivityRequestGate()
    private var endTask: Task<Void, Never>?
    private var stateWatcher: Task<Void, Never>?
    private var pendingTask: Task<Void, Never>?
    private var pendingContent: LyricsAttributes.ContentState?
    private var lastSentTrackKey: String?
    private var lastSentIsPlaying: Bool?
    private var lastSentLineIndex: Int?
    /// Set after the user/system ends the activity so automatic sync can't
    /// immediately re-request it in a loop. Cleared by an explicit session
    /// start (intent or Drive Mode toggle), a new track, or foreground entry.
    private var autoStartSuspended = false
    private var dismissedTrackKey: String?
    /// Message for the UI when beginning a session is not possible.
    private(set) var lastStartError: String?
    /// Called synchronously on the main actor when the system ends/dismisses
    /// the session without our request.
    var onSessionLost: (@MainActor () -> Void)?

    /// Drive Mode's keep-alive only runs while an activity is actually up.
    var isActive: Bool { activity != nil }

    /// While Drive Mode is on the session must survive arbitrary pauses:
    /// hold the activity (pause glyph) instead of ending it after the grace
    /// period, because a fresh start would need the foreground.
    var holdWhilePaused = false

    private var isForeground: Bool {
        UIApplication.shared.applicationState == .active
    }

    init() {
        // Clean up activities orphaned by a previous app termination. Capture
        // the snapshot synchronously so a session requested later (for example
        // by StartDriveModeIntent during a background launch) can never be
        // swept up by this delayed cleanup task.
        let staleActivities = Activity<LyricsAttributes>.activities
        guard !staleActivities.isEmpty else { return }
        Task {
            for stale in staleActivities {
                await stale.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// Called when the app returns to the foreground: explicit/automatic
    /// starts are allowed again and prior backoff is cleared.
    func foregroundBecameActive() {
        autoStartSuspended = false
        dismissedTrackKey = nil
        requestGate.reset()
    }

    /// Single entry point, called from AppModel on every state/position change.
    func sync(state: NowPlayingState?, position: LyricsPosition?, hasSyncedLyrics: Bool, wordByWord: Bool) {
        guard let state else {
            if holdWhilePaused { cancelScheduledEnd() } else { scheduleEnd() }
            return
        }

        let key = Self.key(for: state)
        // A different track is a fresh session opportunity even if the user
        // dismissed the previous tile by hand.
        if autoStartSuspended, key != dismissedTrackKey {
            autoStartSuspended = false
            dismissedTrackKey = nil
            requestGate.reset()
        }
        // Never pair the new track's state with the previous track's position
        // (the position is delivered asynchronously via the main queue).
        let matchedPosition = Self.matchingPosition(position, for: state)

        guard let activity else {
            // Automatic starts only in the foreground (Activity.request throws
            // in the background) and only after the retry gate allows it, so a
            // dismissed/failed session cannot turn every 500 ms tick into a
            // failing request. The Start Drive Mode intent and the Drive Mode
            // toggle call beginSession directly.
            guard !autoStartSuspended,
                  state.isPlaying,
                  hasSyncedLyrics,
                  requestGate.canAttempt(now: Date(), isForeground: isForeground) else { return }
            _ = beginSession(state: state, position: matchedPosition, wordByWord: wordByWord)
            return
        }

        if state.isPlaying || holdWhilePaused {
            cancelScheduledEnd()
        } else {
            scheduleEnd()
        }

        let wordIndex = wordByWord ? matchedPosition?.activeWordIndex : nil
        let direction: Int = {
            guard let old = lastSentLineIndex, let new = matchedPosition?.lineIndex else { return 1 }
            return new < old ? -1 : 1
        }()
        let content = Self.content(
            state: state, position: matchedPosition,
            wordByWord: wordByWord, lineDirection: direction
        )
        guard policy.shouldUpdate(
            trackKey: key,
            lineIndex: matchedPosition?.lineIndex,
            wordIndex: wordIndex,
            isPlaying: state.isPlaying,
            contentKey: Self.fingerprint(content)
        ) else { return }

        let lineChanged = matchedPosition?.lineIndex != lastSentLineIndex
        // Line changes are critical too: a lyric line must reach the Lock
        // Screen / Dynamic Island immediately instead of waiting behind a
        // compact-crawl throttle window (that was the "everything is late"
        // feel on the Live Activity surfaces).
        let critical = key != lastSentTrackKey
            || state.isPlaying != lastSentIsPlaying
            || lineChanged
        lastSentTrackKey = key
        lastSentIsPlaying = state.isPlaying
        lastSentLineIndex = matchedPosition?.lineIndex

        switch throttle.decide(critical: critical, now: Date()) {
        case .sendNow:
            cancelPendingUpdate() // superseded by newer content
            Task {
                await activity.update(ActivityContent(state: content, staleDate: nil))
            }
        case .coalesce(let fireIn):
            pendingContent = content
            armPendingUpdate(after: fireIn, on: activity)
        }
    }

    /// Trailing edge of the throttle: deliver the newest coalesced content
    /// once the spacing interval elapses, so no line change is ever lost.
    private func armPendingUpdate(after delay: TimeInterval, on activity: Activity<LyricsAttributes>) {
        guard pendingTask == nil else { return } // armed — content already replaced
        pendingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, let content = self.pendingContent else { return }
            self.pendingContent = nil
            self.pendingTask = nil
            self.throttle.noteSent(now: Date())
            await activity.update(ActivityContent(state: content, staleDate: nil))
        }
    }

    private func cancelPendingUpdate() {
        pendingTask?.cancel()
        pendingTask = nil
        pendingContent = nil
    }

    /// Requests the session's activity. Reached from sync() once a lyric-
    /// bearing track plays in the foreground, from the Start Drive Mode
    /// intent, and from manually enabling Drive Mode — the intent path may run
    /// before any music plays; the placeholder content matters because a
    /// background app can only *update* from then on.
    ///
    /// Returns false (with `lastStartError` set) when Live Activities are
    /// disabled or Activity.request fails.
    @discardableResult
    func beginSession(state: NowPlayingState?, position: LyricsPosition?, wordByWord: Bool) -> Bool {
        guard activity == nil else { return true }
        let now = Date()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            requestGate.recordAttempt(at: now, succeeded: false)
            lastStartError = "Turn on Live Activities for DriveVerse in Settings to use Drive Mode."
            Self.log.error("Activity.request skipped: Live Activities are disabled")
            return false
        }

        let matchedPosition = state.flatMap { Self.matchingPosition(position, for: $0) }
        let content: LyricsAttributes.ContentState
        if let state {
            content = Self.content(state: state, position: matchedPosition, wordByWord: wordByWord, lineDirection: 1)
        } else {
            content = LyricsAttributes.ContentState(
                title: "DriveVerse", artist: "", sourceName: "",
                currentLine: "♪ Waiting for music…", nextLine: "",
                progress: 0, isPlaying: false,
                words: [], activeWordIndex: nil,
                compactLine: "♪ Waiting for music…"
            )
        }
        do {
            let requested = try Activity.request(
                attributes: LyricsAttributes(),
                content: ActivityContent(state: content, staleDate: nil)
            )
            activity = requested
            autoStartSuspended = false
            dismissedTrackKey = nil
            requestGate.recordAttempt(at: now, succeeded: true)
            lastStartError = nil
            watch(requested)
            throttle.noteSent(now: now)
            if let state {
                let key = Self.key(for: state)
                lastSentTrackKey = key
                lastSentIsPlaying = state.isPlaying
                lastSentLineIndex = matchedPosition?.lineIndex
                policy.seed(
                    trackKey: key,
                    lineIndex: matchedPosition?.lineIndex,
                    wordIndex: wordByWord ? matchedPosition?.activeWordIndex : nil,
                    isPlaying: state.isPlaying,
                    contentKey: Self.fingerprint(content)
                )
            } else {
                lastSentTrackKey = nil
                lastSentIsPlaying = nil
                lastSentLineIndex = nil
                policy.reset()
            }
            return true
        } catch {
            requestGate.recordAttempt(at: now, succeeded: false)
            lastStartError = "Couldn't start the Live Activity. Check that Live Activities are allowed for DriveVerse in Settings."
            Self.log.error("Activity.request failed: \(error.localizedDescription, privacy: .public)")
            activity = nil
            return false
        }
    }

    /// The system can end or dismiss the activity without asking us (user
    /// swipe, system policy). Without this watcher we'd keep "updating" a
    /// corpse while believing everything is fine.
    private func watch(_ requested: Activity<LyricsAttributes>) {
        stateWatcher?.cancel()
        stateWatcher = Task { [weak self] in
            for await state in requested.activityStateUpdates {
                guard let self, state == .ended || state == .dismissed else { continue }
                if self.activity?.id == requested.id {
                    self.activity = nil
                    self.policy.reset()
                    self.cancelPendingUpdate()
                    self.cancelScheduledEnd()
                    // Don't silently re-request on the next tick; wait for an
                    // explicit start, a new track, or foreground entry.
                    self.autoStartSuspended = true
                    self.dismissedTrackKey = self.lastSentTrackKey
                    Self.log.warning("activity ended outside the app — background restart impossible; reopen the app or rerun the CarPlay automation")
                    self.onSessionLost?()
                }
            }
        }
    }

    func endNow() async {
        endTask?.cancel()
        endTask = nil
        stateWatcher?.cancel()
        stateWatcher = nil
        cancelPendingUpdate()
        guard let activity else { return }
        self.activity = nil
        lastSentLineIndex = nil
        policy.reset()
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    // MARK: - Internals

    private func scheduleEnd() {
        guard endTask == nil, activity != nil else { return }
        endTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.endDelay))
            guard !Task.isCancelled else { return }
            await self?.endNow()
        }
    }

    private func cancelScheduledEnd() {
        endTask?.cancel()
        endTask = nil
    }

    private static func key(for state: NowPlayingState) -> String {
        state.trackKey
    }

    /// Returns the position only when it was computed against the same track
    /// as `state`. Prevents the async position delivery from pairing a new
    /// track's title with the previous track's lyric/words snapshot.
    private static func matchingPosition(_ position: LyricsPosition?, for state: NowPlayingState) -> LyricsPosition? {
        guard let position, position.trackKey == state.trackKey else { return nil }
        return position
    }

    private static func content(
        state: NowPlayingState,
        position: LyricsPosition?,
        wordByWord: Bool,
        lineDirection: Int
    ) -> LyricsAttributes.ContentState {
        let position = matchingPosition(position, for: state)
        let currentLine = position?.currentLine ?? "♪ \(state.title)"
        let compact = compactData(line: currentLine, position: position)
        return LyricsAttributes.ContentState(
            title: state.title,
            artist: state.artist,
            sourceName: state.source.displayName,
            currentLine: currentLine,
            nextLine: position?.nextLine ?? "",
            progress: position?.trackProgress ?? 0,
            isPlaying: state.isPlaying,
            words: wordByWord ? (position?.words ?? []) : [],
            activeWordIndex: wordByWord ? position?.activeWordIndex : nil,
            isInstrumental: position?.isInstrumental ?? false,
            currentLineRight: position?.lineSide == .right,
            currentDuet: position?.lineDuet ?? false,
            nextLineRight: position?.nextLineSide == .right,
            nextLineDuet: position?.nextLineDuet ?? false,
            backgroundText: position?.backgroundText,
            lineIndex: position?.lineIndex,
            nextLineIndex: position?.nextLineIndex,
            upcomingLines: (position?.upcomingLines ?? []).map {
                LiveRoloLine(
                    index: $0.index, text: $0.text,
                    isRight: $0.side == .right, isDuet: $0.duet
                )
            },
            lineDirection: lineDirection,
            compactLine: compact.line,
            compactWordStarts: compact.starts,
            compactWordEnds: compact.ends,
            compactActiveWordIndex: compact.activeIndex,
            compactWordProgress: compact.wordProgress,
            compactLineProgress: compact.lineProgress,
            compactHasWords: compact.hasWords
        )
    }

    private static func compactData(
        line: String,
        position: LyricsPosition?
    ) -> (line: String, starts: [Double], ends: [Double], activeIndex: Int?, wordProgress: Double, lineProgress: Double, hasWords: Bool) {
        if position?.isInstrumental == true {
            return ("• • •", [], [], nil, 0, 0, false)
        }
        let timings = position?.wordTimings ?? []
        guard !timings.isEmpty else {
            return (line, [], [], nil, 0, 0, false)
        }
        let chars = Array(line)
        let n = max(1, chars.count)
        var starts: [Double] = []
        var ends: [Double] = []
        var cursor = 0
        for timing in timings {
            let token = Array(timing.text)
            var found: Int?
            if !token.isEmpty, cursor <= chars.count - token.count {
                var i = cursor
                while i <= chars.count - token.count {
                    if Array(chars[i..<(i + token.count)]) == token {
                        found = i
                        break
                    }
                    i += 1
                }
            }
            let startIndex = found ?? min(cursor, chars.count)
            let endIndex = min(chars.count, startIndex + max(1, token.count))
            starts.append(Double(startIndex) / Double(n))
            ends.append(Double(endIndex) / Double(n))
            cursor = endIndex
        }
        let posMs = position?.positionMs ?? 0
        var active: Int?
        for (i, word) in timings.enumerated() where word.timeMs <= posMs {
            active = i
        }
        if active == nil { active = 0 }
        var wordProgress = 0.0
        if let idx = active, idx < timings.count {
            let word = timings[idx]
            let start = Double(word.timeMs)
            let end = Double(max(word.timeMs + 10, word.endMs ?? (word.timeMs + 50)))
            wordProgress = min(1, max(0, (Double(posMs) - start) / max(1, end - start)))
        }
        let firstStart = timings.first?.timeMs ?? 0
        let lastEnd = timings.last?.endMs ?? position?.lineEndMs ?? firstStart
        var lineProgress = 0.0
        if lastEnd > firstStart {
            lineProgress = min(1, max(0, Double(posMs - firstStart) / Double(lastEnd - firstStart)))
        } else if posMs >= lastEnd {
            lineProgress = 1
        }
        return (line, starts, ends, active, wordProgress, lineProgress, true)
    }

    /// Content-visible fingerprint (track progress is deliberately excluded
    /// since the system renders the progress bar itself). Catches lyric
    /// reloads, line changes, background vocals, duet sides and compact-crawl
    /// word/progress steps.
    private static func fingerprint(_ content: LyricsAttributes.ContentState) -> String {
        var result = content.currentLine
        result += "\u{1F}" + content.nextLine
        result += "\u{1F}" + (content.activeWordIndex.map(String.init) ?? "-")
        result += "\u{1F}" + content.words.joined(separator: "\u{1E}")
        result += "\u{1F}" + (content.lineIndex.map(String.init) ?? "-")
        result += "\u{1F}" + (content.nextLineIndex.map(String.init) ?? "-")
        result += "\u{1F}" + content.upcomingLines.map { "\($0.index):\($0.text)" }.joined(separator: "\u{1E}")
        result += "\u{1F}" + (content.isInstrumental ? "1" : "0")
        result += "\u{1F}" + (content.currentLineRight ? "R" : "L")
        result += "\u{1F}" + (content.currentDuet ? "D" : "-")
        result += "\u{1F}" + (content.nextLineRight ? "R" : "L")
        result += "\u{1F}" + (content.nextLineDuet ? "D" : "-")
        result += "\u{1F}" + (content.backgroundText ?? "")
        result += "\u{1F}" + content.compactLine
        result += "\u{1F}" + (content.compactActiveWordIndex.map(String.init) ?? "-")
        result += "\u{1F}" + String(Int((content.compactLineProgress * 20).rounded()))
        result += "\u{1F}" + String(Int((content.compactWordProgress * 10).rounded()))
        result += "\u{1F}" + content.compactWordStarts.map { String(format: "%.2f", $0) }.joined(separator: ",")
        return result
    }
}
#endif
