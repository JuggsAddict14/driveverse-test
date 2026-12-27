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
    static let minLineUpdateInterval: TimeInterval = 0.5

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
        let content = Self.content(state: state, position: matchedPosition, wordByWord: wordByWord)
        guard policy.shouldUpdate(
            trackKey: key,
            lineIndex: matchedPosition?.lineIndex,
            wordIndex: wordIndex,
            isPlaying: state.isPlaying,
            contentKey: Self.fingerprint(content)
        ) else { return }

        let critical = key != lastSentTrackKey || state.isPlaying != lastSentIsPlaying
        lastSentTrackKey = key
        lastSentIsPlaying = state.isPlaying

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
            content = Self.content(state: state, position: matchedPosition, wordByWord: wordByWord)
        } else {
            content = LyricsAttributes.ContentState(
                title: "DriveVerse", artist: "", sourceName: "",
                currentLine: "♪ Waiting for music…", nextLine: "",
                progress: 0, isPlaying: false,
                words: [], activeWordIndex: nil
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

    private static func content(state: NowPlayingState, position: LyricsPosition?, wordByWord: Bool) -> LyricsAttributes.ContentState {
        let position = matchingPosition(position, for: state)
        return LyricsAttributes.ContentState(
            title: state.title,
            artist: state.artist,
            sourceName: state.source.displayName,
            currentLine: position?.currentLine ?? "♪ \(state.title)",
            nextLine: position?.nextLine ?? "",
            progress: position?.trackProgress ?? 0,
            isPlaying: state.isPlaying,
            words: wordByWord ? (position?.words ?? []) : [],
            activeWordIndex: wordByWord ? position?.activeWordIndex : nil
        )
    }

    /// Content-visible fingerprint (progress is deliberately excluded since it
    /// is not rendered). Catches lyric reloads on the same line index, synced
    /// lyrics arriving during a long intro, and word-by-word toggles.
    private static func fingerprint(_ content: LyricsAttributes.ContentState) -> String {
        var result = content.currentLine
        result += "\u{1F}" + content.nextLine
        result += "\u{1F}" + (content.activeWordIndex.map(String.init) ?? "-")
        result += "\u{1F}" + content.words.joined(separator: "\u{1E}")
        return result
    }
}
#endif
