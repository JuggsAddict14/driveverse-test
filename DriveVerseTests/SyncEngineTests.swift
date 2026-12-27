import Testing
import Foundation
@testable import DriveVerse

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func state(
    title: String = "Track",
    positionMs: Int,
    isPlaying: Bool = true,
    durationMs: Int? = 240_000,
    capturedAt: Date = t0,
    source: MusicSource = .spotify
) -> NowPlayingState {
    NowPlayingState(
        title: title, artist: "Artist", album: nil,
        durationMs: durationMs, positionMs: positionMs,
        isPlaying: isPlaying, source: source, capturedAt: capturedAt
    )
}

@Suite struct SyncEngineExtrapolationTests {
    @Test func extrapolatesWhilePlaying() {
        let anchor = state(positionMs: 10_000)
        let pos = SyncEngine.extrapolatedPositionMs(anchor: anchor, at: t0.addingTimeInterval(2.5))
        #expect(pos == 12_500)
    }

    @Test func frozenWhilePaused() {
        let anchor = state(positionMs: 10_000, isPlaying: false)
        let pos = SyncEngine.extrapolatedPositionMs(anchor: anchor, at: t0.addingTimeInterval(30))
        #expect(pos == 10_000)
    }

    @Test func clampedToDuration() {
        let anchor = state(positionMs: 239_000, durationMs: 240_000)
        let pos = SyncEngine.extrapolatedPositionMs(anchor: anchor, at: t0.addingTimeInterval(10))
        #expect(pos == 240_000)
    }
}

@Suite struct SyncEngineLineIndexTests {
    let lines = [
        LRCLine(timeMs: 5_000, text: "one"),
        LRCLine(timeMs: 10_000, text: "two"),
        LRCLine(timeMs: 20_000, text: "three"),
        LRCLine(timeMs: 30_000, text: "four"),
    ]

    @Test func beforeFirstLineIsNil() {
        #expect(SyncEngine.lineIndex(forPositionMs: 0, in: lines) == nil)
        #expect(SyncEngine.lineIndex(forPositionMs: 4_999, in: lines) == nil)
    }

    @Test func exactTimestampSelectsLine() {
        #expect(SyncEngine.lineIndex(forPositionMs: 5_000, in: lines) == 0)
        #expect(SyncEngine.lineIndex(forPositionMs: 20_000, in: lines) == 2)
    }

    @Test func betweenTimestampsSelectsEarlier() {
        #expect(SyncEngine.lineIndex(forPositionMs: 12_345, in: lines) == 1)
    }

    @Test func afterLastSelectsLast() {
        #expect(SyncEngine.lineIndex(forPositionMs: 500_000, in: lines) == 3)
    }

    @Test func emptyLyrics() {
        #expect(SyncEngine.lineIndex(forPositionMs: 10_000, in: []) == nil)
    }
}

@Suite struct SyncEngineSeekTests {
    @Test func jitterWithinThresholdKeepsAnchor() {
        var fakeNow = t0
        let engine = SyncEngine(now: { fakeNow })
        engine.apply(state(positionMs: 10_000, capturedAt: t0))

        // 1 s later the report says 10.95 s where we extrapolate 11 s — within
        // the 80 ms jitter tolerance, so keep the smoother existing anchor.
        fakeNow = t0.addingTimeInterval(1)
        engine.apply(state(positionMs: 10_950, capturedAt: fakeNow))
        #expect(engine.anchor?.positionMs == 10_000)
        #expect(engine.anchor?.capturedAt == t0)
    }

    @Test func driftWithinSeekThresholdCorrectsSmoothly() {
        var fakeNow = t0
        let engine = SyncEngine(now: { fakeNow })
        engine.apply(state(positionMs: 10_000, capturedAt: t0))

        // 1 s later Spotify reports 10.5 s (e.g. stale progress_ms) where we
        // extrapolate 11 s: correct 75 % of the 500 ms lag (display ends at
        // 10.625 s, not hard-snapping to 10.5 s).
        fakeNow = t0.addingTimeInterval(1)
        engine.apply(state(positionMs: 10_500, capturedAt: fakeNow))
        #expect(engine.anchor?.positionMs == 10_625)
        #expect(engine.anchor?.capturedAt == fakeNow)

        // Subsequent reports converge until only jitter remains.
        fakeNow = t0.addingTimeInterval(2)
        engine.apply(state(positionMs: 11_500, capturedAt: fakeNow))
        let corrected = engine.anchor?.positionMs ?? 0
        #expect(corrected >= 11_500 && corrected <= 11_550)
    }

    @Test func seekBeyondThresholdSnaps() {
        var fakeNow = t0
        let engine = SyncEngine(now: { fakeNow })
        engine.apply(state(positionMs: 10_000, capturedAt: t0))

        // 1 s later the report says 25 s — a real seek, snap to it.
        fakeNow = t0.addingTimeInterval(1)
        engine.apply(state(positionMs: 25_000, capturedAt: fakeNow))
        #expect(engine.anchor?.positionMs == 25_000)
    }

    @Test func trackChangeAlwaysSnaps() {
        let engine = SyncEngine(now: { t0 })
        engine.apply(state(title: "Old", positionMs: 100_000))
        engine.apply(state(title: "New", positionMs: 500, capturedAt: t0.addingTimeInterval(0.1)))
        #expect(engine.anchor?.title == "New")
        #expect(engine.anchor?.positionMs == 500)
    }

    @Test func playPauseFlipAdoptsNewAnchor() {
        let engine = SyncEngine(now: { t0 })
        engine.apply(state(positionMs: 10_000, isPlaying: true))
        engine.apply(state(positionMs: 10_400, isPlaying: false, capturedAt: t0.addingTimeInterval(0.4)))
        #expect(engine.anchor?.isPlaying == false)
        #expect(engine.anchor?.positionMs == 10_400)
    }
}

@Suite struct SyncEnginePositionOutputTests {
    let lines = [
        LRCLine(timeMs: 5_000, text: "one"),
        LRCLine(timeMs: 10_000, text: "two"),
        LRCLine(timeMs: 20_000, text: "three"),
    ]

    @Test func publishesCurrentAndNextLine() {
        var fakeNow = t0
        let engine = SyncEngine(now: { fakeNow })
        engine.setLyrics(lines)
        engine.apply(state(positionMs: 10_000, capturedAt: t0))

        fakeNow = t0.addingTimeInterval(2) // extrapolated to 12 s
        engine.tick()

        let pos = try? #require(engine.positionSubject.value)
        #expect(pos?.lineIndex == 1)
        #expect(pos?.currentLine == "two")
        #expect(pos?.nextLine == "three")
        #expect(pos?.positionMs == 12_000)
        // line window 10 s → 20 s, position 12 s ⇒ 20 %
        #expect(abs((pos?.lineProgress ?? 0) - 0.2) < 0.001)
        // track 240 s, position 12 s ⇒ 5 %
        #expect(abs((pos?.trackProgress ?? 0) - 0.05) < 0.001)
    }

    @Test func beforeFirstLineShowsUpcoming() {
        let engine = SyncEngine(now: { t0 })
        engine.setLyrics(lines)
        engine.apply(state(positionMs: 1_000, capturedAt: t0))

        let pos = engine.positionSubject.value
        #expect(pos?.lineIndex == nil)
        #expect(pos?.currentLine == nil)
        #expect(pos?.nextLine == "one")
    }

    @Test func nilStateClearsPosition() {
        let engine = SyncEngine(now: { t0 })
        engine.setLyrics(lines)
        engine.apply(state(positionMs: 10_000))
        #expect(engine.positionSubject.value != nil)
        engine.apply(nil)
        #expect(engine.positionSubject.value == nil)
    }
}

@Suite struct SyncEngineKaraokeTests {
    @Test func realWordTimingsDriveActiveWord() {
        var fakeNow = t0
        let engine = SyncEngine(now: { fakeNow })
        engine.setLyrics(LRCParser.parse("[00:10.00]<00:10.00>Hello <00:11.00>world"))
        engine.apply(state(positionMs: 10_000, capturedAt: t0))

        let first = engine.positionSubject.value
        #expect(first?.words == ["Hello ", "world"])
        #expect(first?.activeWordIndex == 0)

        fakeNow = t0.addingTimeInterval(1.2)
        engine.tick()
        #expect(engine.positionSubject.value?.activeWordIndex == 1)
    }

    @Test func plainLRCEstimatesWordsByCharacterCount() {
        var fakeNow = t0
        let engine = SyncEngine(now: { fakeNow })
        engine.setLyrics([LRCLine(timeMs: 10_000, text: "Hello world")])
        engine.apply(state(positionMs: 10_000, durationMs: 20_000, capturedAt: t0))

        fakeNow = t0.addingTimeInterval(2) // 12 s: 20 % of the 10–20 s line
        engine.tick()
        var pos = engine.positionSubject.value
        #expect(pos?.words == ["Hello ", "world"])
        #expect(pos?.activeWordIndex == 0)

        fakeNow = t0.addingTimeInterval(4) // 14 s: 40 %, still in "Hello" (5 / 5 visible chars)
        engine.tick()
        pos = engine.positionSubject.value
        #expect(pos?.activeWordIndex == 0)

        fakeNow = t0.addingTimeInterval(5) // 15 s: 50 %, reaches "world"
        engine.tick()
        pos = engine.positionSubject.value
        #expect(pos?.activeWordIndex == 1)
    }

    @Test func lyricOffsetDelaysHighlight() {
        var fakeNow = t0
        let engine = SyncEngine(now: { fakeNow })
        engine.setLyrics([LRCLine(timeMs: 10_000, text: "line")])
        engine.lyricOffsetMs = 1_500
        engine.apply(state(positionMs: 10_000, capturedAt: t0))

        #expect(engine.positionSubject.value?.positionMs == 8_500)
        #expect(engine.positionSubject.value?.lineIndex == nil)

        fakeNow = t0.addingTimeInterval(1.5) // raw 11.5 s − 1.5 s offset = 10 s
        engine.tick()
        #expect(engine.positionSubject.value?.lineIndex == 0)
        #expect(engine.positionSubject.value?.positionMs == 10_000)
    }
}

@Suite struct SyncEngineTrackConsistencyTests {
    @Test func trackKeyIsStableAcrossPlaybackFlags() {
        let playing = state(title: "Track", positionMs: 10_000)
        #expect(playing.trackKey == playing.with(isPlaying: false).trackKey)
        #expect(playing.trackKey != state(title: "Other", positionMs: 10_000).trackKey)
    }

    @Test func positionCarriesTheAnchorTrackKey() {
        let old = state(title: "Old", positionMs: 10_000)
        let new = state(title: "New", positionMs: 10_000, capturedAt: t0.addingTimeInterval(1))
        let engine = SyncEngine(now: { t0 })
        engine.apply(old)
        #expect(engine.positionSubject.value?.trackKey == old.trackKey)

        engine.apply(new)
        #expect(engine.positionSubject.value?.trackKey == new.trackKey)
        #expect(engine.positionSubject.value?.trackKey != old.trackKey)
    }

    @Test func clearingLyricsBeforeNewAnchorDropsStaleLine() {
        // Mirrors AppModel.handle(_:) on a track change: the previous track's
        // lines are cleared before the new anchor is applied, so no position
        // built from old lyrics can carry the new track identity.
        let old = state(title: "Old", positionMs: 10_000)
        let new = state(title: "New", positionMs: 10_000, capturedAt: t0.addingTimeInterval(1))
        let engine = SyncEngine(now: { t0 })
        engine.setLyrics([LRCLine(timeMs: 5_000, text: "old line")])
        engine.apply(old)
        #expect(engine.positionSubject.value?.currentLine == "old line")

        engine.setLyrics([])
        engine.apply(new)
        let pos = engine.positionSubject.value
        #expect(pos?.trackKey == new.trackKey)
        #expect(pos?.currentLine == nil)
        #expect(pos?.words == [])
    }
}

@Suite struct SyncEngineRichPositionTests {
    @Test func instrumentalEventReportsDotsAndNextLyric() {
        let lines = [
            LRCLine(timeMs: 5_000, text: "one"),
            LRCLine(timeMs: 10_000, text: "", endMs: 15_000, kind: .instrumental),
            LRCLine(timeMs: 15_000, text: "two"),
        ]
        let pos = SyncEngine.position(
            atMs: 12_000, lines: lines, durationMs: 60_000,
            isPlaying: true, trackKey: "track"
        )
        #expect(pos.lineIndex == 1)
        #expect(pos.isInstrumental)
        #expect(pos.currentLine == nil)
        #expect(pos.nextLine == "two")
        #expect(pos.nextLineIndex == 2)
        #expect(pos.nextLineTimeMs == 15_000)
        #expect(abs(pos.instrumentalProgress - 0.4) < 0.001)
        #expect(pos.wordTimings.isEmpty)
        #expect(pos.words.isEmpty)
    }

    @Test func estimatedWordTimingsCoverTheLine() {
        let lines = [LRCLine(timeMs: 10_000, text: "Hello world", endMs: 14_000)]
        let pos = SyncEngine.position(
            atMs: 12_000, lines: lines, durationMs: 60_000, isPlaying: true
        )
        #expect(pos.words == ["Hello ", "world"])
        #expect(pos.wordTimings.map(\.text) == ["Hello ", "world"])
        #expect(pos.wordTimings.map(\.timeMs) == [10_000, 12_000])
        #expect(pos.wordTimings.compactMap(\.endMs) == [12_000, 14_000])
        #expect(pos.lineStartMs == 10_000)
        #expect(pos.lineEndMs == 14_000)
    }

    @Test func backgroundTimingsAndDuetFlagsPassThrough() {
        let bg = LyricBackground(text: "(oh yeah)", words: [], startMs: 11_000, endMs: 13_000)
        let lines = [
            LRCLine(
                timeMs: 10_000, text: "Hello world",
                words: [
                    LRCWord(timeMs: 10_000, text: "Hello"),
                    LRCWord(timeMs: 11_000, text: "world"),
                ],
                endMs: 14_000, background: bg, side: .right, duet: true
            ),
            LRCLine(timeMs: 14_000, text: "Next", side: .left, duet: true),
        ]
        let pos = SyncEngine.position(
            atMs: 12_000, lines: lines, durationMs: 60_000, isPlaying: true
        )
        #expect(pos.lineSide == .right)
        #expect(pos.lineDuet)
        #expect(pos.nextLineSide == .left)
        #expect(pos.nextLineDuet)
        #expect(pos.nextLineIndex == 1)
        #expect(pos.backgroundText == "(oh yeah)")
        #expect(pos.backgroundWords == ["(oh ", "yeah)"])
        #expect(pos.backgroundWordTimings.map(\.text) == ["(oh ", "yeah)"])
        #expect(pos.activeBackgroundWordIndex == 1)
        #expect(pos.wordTimings.map(\.text) == ["Hello", "world"])
        #expect(pos.wordTimings.compactMap(\.endMs) == [11_000, 14_000])
    }

    @Test func lineOnlyLyricsSkipInstrumentalGapsWhenFindingNextLine() {
        // Position inside the gap after "one": current event is instrumental,
        // and the next lyric is "two" even though the raw next index is itself.
        let lines = [
            LRCLine(timeMs: 1_000, text: "one", endMs: 5_000),
            LRCLine(timeMs: 5_000, text: "", endMs: 12_000, kind: .instrumental),
            LRCLine(timeMs: 12_000, text: "two", endMs: 16_000),
            LRCLine(timeMs: 16_000, text: "", endMs: 20_000, kind: .instrumental),
        ]
        let pos = SyncEngine.position(
            atMs: 18_000, lines: lines, durationMs: 40_000, isPlaying: false
        )
        #expect(pos.lineIndex == 3)
        #expect(pos.isInstrumental)
        #expect(pos.currentLine == nil)
        #expect(pos.nextLine == nil)
        #expect(pos.nextLineIndex == nil)
        #expect(pos.wordTimings.isEmpty)
    }
}
